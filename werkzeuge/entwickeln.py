"""Entwickelt alle DNGs eines Splat-Kamera-Projekts mit exakt denselben Einstellungen.

    python entwickeln.py <Projektordner> [--ausgabe ORDNER] [--breite 4032] [--tiff]

Ergebnis: aufrechte Bilder unter <Projektordner>/bilder/<Gruppe>/0001.jpg, genau so benannt wie in den
Posen-Dateien unter export/. Vorhandene Bilder werden übersprungen (mit --neu überschreiben).
Mit --breite oder --tiff entstehen dazu passende Posen-Dateien unter export-angepasst/.
Helligkeit und Weißabgleich stehen in bilder/entwicklung.json und gelten auch für spätere Fotos desselben Projekts.
Braucht: pip install rawpy pillow numpy   (für --tiff zusätzlich tifffile)
"""
import argparse
import filecmp
import json
import os
import shutil
import sys
from pathlib import Path

import numpy as np
import rawpy
from PIL import Image

TAG_ORIENTATION, TAG_EXIF, TAG_TIME, TAG_ISO, TAG_FNUMBER = 0x0112, 0x8769, 0x829A, 0x8827, 0x829D


def erwartete_groesse(foto, nur48, breite):
    """Die tatsächlich gemeldeten Maße verwenden. Ältere 12-MP-Fotos bleiben erlaubt."""
    kamera = foto.get("intrinsics") or {}
    w, h = kamera.get("width", 0), kamera.get("height", 0)
    if not nur48 or w * h < 48_000_000 or 0 < breite < max(w, h):
        return None
    return (h, w) if foto["clockwiseTurns"] % 2 else (w, h)


def pruefe_groesse(datei, groesse, erwartet):
    if erwartet and groesse != erwartet:
        sys.exit(f"{datei} hat {groesse[0]} × {groesse[1]} Pixel. Für 48 MP erwartet die App "
                 f"{erwartet[0]} × {erwartet[1]}. Bitte das DNG prüfen und mit --ausgabe Bilder-neu "
                 "in einen leeren Ordner entwickeln.")


def linear(path, weiss):
    """Lineares Bild in Sensorlage (H, B, 3), 0..1. Keine automatische Helligkeit, fester Weißabgleich."""
    with rawpy.imread(str(path)) as raw:
        # adjust_maximum_thr=0: LibRaw würde sonst einzelne Fotos je nach hellstem Pixel verschieden aufhellen.
        rgb = raw.postprocess(gamma=(1, 1), no_auto_bright=True, adjust_maximum_thr=0.0, output_bps=16, user_flip=0, user_wb=list(weiss),
                              output_color=rawpy.ColorSpace.sRGB)
    return rgb.astype(np.float32) / 65535


def tonwerte(x):
    """Feste Kurve für alle Fotos: bis 0,5 linear, darüber laufen Lampen und Fenster weich aus. Dann sRGB."""
    x = np.where(x > 0.5, 1 - 0.5 * np.exp(-(x - 0.5) / 0.5), np.maximum(x, 0))
    return np.where(x <= 0.0031308, 12.92 * x, 1.055 * np.power(x, 1 / 2.4) - 0.055)


def gemeinsame_helligkeit(dateien, weiss, ziel=0.16):
    """Ein einziger Faktor für das ganze Projekt, aus höchstens 12 gleichmäßig verteilten Fotos."""
    probe = dateien[:: max(1, len(dateien) // 12)][:12]
    # Mittlere Bildhelligkeit statt Spitzlicht: Sonst machen Lampen im Bild alles dunkel.
    hell = [np.median(linear(d, weiss[g])[::8, ::8] @ (0.2126, 0.7152, 0.0722)) for d, g in probe]
    return float(np.clip(ziel / max(np.median(hell), 1e-4), 0.25, 32))


def posen_anpassen(projekt, ausgabe, bilder):
    """Übernimmt je Foto den echten Dateinamen und die aufrechte Größe, auch bei gemischten Projekten."""
    quelle, ziel = projekt / "export", projekt / "export-angepasst"
    if not quelle.exists():
        print("Hinweis: In der App erst „Posen-Dateien erzeugen“, danach dieses Skript noch einmal starten.")
        return

    def relativ(pfad, basis):
        try:
            return Path(os.path.relpath(pfad, basis)).as_posix()
        except ValueError:  # Getrennte Laufwerke unter Windows
            return pfad.absolute().as_posix()

    # In paare.txt kann links ein RAW und rechts ein unverändertes Rundgang-JPG stehen.
    namen = {alt: relativ(pfad, ausgabe) for alt, (pfad, _, _) in bilder.items()}
    kurz = {Path(alt).name: Path(neu).name for alt, neu in namen.items()}

    for original in quelle.glob("abschnitt-*"):
        d = ziel / original.name
        shutil.copytree(original, d, dirs_exist_ok=True)
        t = json.loads((d / "transforms.json").read_text(encoding="utf-8"))
        for f in t["frames"]:
            alt = "/".join(f["file_path"].split("/")[-2:])
            if alt not in bilder:
                # Alle COLMAP-Namen relativ zu einem einzigen Bilderordner halten.
                # Sonst können Leerzeichen im Projektpfad die Bildpaare trennen.
                jpg = projekt / "bilder" / alt
                kopie = ausgabe / alt
                if jpg.is_file() and jpg.resolve() != kopie.resolve():
                    if not jpg.resolve().is_relative_to((projekt / "bilder").resolve()) or not kopie.resolve().is_relative_to(ausgabe.resolve()):
                        sys.exit("Ungültiger Bildpfad im Export.")
                    kopie.parent.mkdir(parents=True, exist_ok=True)
                    if not kopie.exists():
                        shutil.copyfile(jpg, kopie)
                    elif not filecmp.cmp(jpg, kopie, shallow=False):
                        sys.exit(f"Im Ausgabeordner liegt schon ein anderes Bild: {alt}")
                    f["file_path"] = relativ(kopie, d)
                continue
            pfad, breite, hoehe = bilder[alt]
            sx, sy = breite / f["w"], hoehe / f["h"]
            f["w"], f["h"] = breite, hoehe
            for k, skala in zip(("fl_x", "fl_y", "cx", "cy"), (sx, sy, sx, sy)):
                f[k] = round(f[k] * skala, 4)
            f["file_path"] = relativ(pfad, d)
        (d / "transforms.json").write_text(json.dumps(t, indent=1), encoding="utf-8")

        modell = d / "colmap/sparse/0"
        groessen = {}
        for z in (modell / "images.txt").read_text(encoding="utf-8").splitlines():
            w = z.split()
            if len(w) == 10 and not z.startswith("#") and w[9] in bilder:
                mass = bilder[w[9]][1:]
                if groessen.setdefault(w[8], mass) != mass:
                    sys.exit("Mehrere Bildgrößen für eine Kamera. Posen in der App neu erzeugen.")
        zeilen = []
        for z in (modell / "cameras.txt").read_text(encoding="utf-8").split("\n"):
            w = z.split()
            if w and w[0] in groessen:
                breite, hoehe = groessen[w[0]]
                sx, sy = breite / int(w[2]), hoehe / int(w[3])
                w[2:4] = [str(breite), str(hoehe)]
                w[4:8] = [f"{float(v) * s:.3f}" for v, s in zip(w[4:8], (sx, sy, sx, sy))]
                z = " ".join(w)
            zeilen.append(z)
        (modell / "cameras.txt").write_text("\n".join(zeilen), encoding="utf-8")
        for datei in (modell / "images.txt", d / "colmap/paare.txt", d / "colmap/kamerazentren.txt"):
            zeilen = datei.read_text(encoding="utf-8").split("\n")
            datei.write_text("\n".join(" ".join(namen.get(w, w) for w in z.split(" ")) for z in zeilen), encoding="utf-8")
        csv = d / "realityscan.csv"
        zeilen = []
        for z in csv.read_text(encoding="utf-8").split("\n"):
            alt, komma, rest = z.partition(",")
            zeilen.append(kurz.get(alt, alt) + komma + rest)
        csv.write_text("\n".join(zeilen), encoding="utf-8")
    print("Passende Posen-Dateien:", ziel)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("projekt", type=Path)
    p.add_argument("--ausgabe", type=Path, help="Standard: <Projekt>/bilder")
    p.add_argument("--breite", type=int, default=0, help="lange Bildseite in Pixeln; 0 = volle Auflösung")
    p.add_argument("--helligkeit", type=float, help="fester Faktor statt gemeinsamer Automatik")
    p.add_argument("--tiff", action="store_true", help="16-Bit-TIFF statt JPG")
    p.add_argument("--neu", action="store_true", help="vorhandene Bilder überschreiben")
    a = p.parse_args()

    if a.breite < 0:
        p.error("Die Breite muss mindestens 0 sein.")
    sitzung = json.loads((a.projekt / "session.json").read_text(encoding="utf-8"))
    nur48 = sitzung.get("only48") is True
    fotos = [f for f in sitzung["photos"] if f["file"].lower().endswith(".dng")]
    fehlt = [f["file"] for f in fotos if not (a.projekt / f["file"]).exists()]
    if fehlt:
        print(f"Achtung: {len(fehlt)} DNG-Dateien fehlen, z. B. {fehlt[0]}")
    fotos = [f for f in fotos if (a.projekt / f["file"]).exists()]
    if not fotos:
        sys.exit("Keine DNG-Dateien in diesem Projekt.")

    ziel = a.ausgabe or a.projekt / "bilder"
    merkzettel = ziel / "entwicklung.json"
    alt = json.loads(merkzettel.read_text(encoding="utf-8")) if merkzettel.exists() and not a.neu else {}
    if alt and a.helligkeit and abs(a.helligkeit - alt["faktor"]) > 1e-6:
        sys.exit("Die vorhandenen Bilder haben eine andere Helligkeit. Bitte zusätzlich --neu angeben.")
    if alt and (alt["breite"], alt["tiff"]) != (a.breite, a.tiff):
        if nur48 and not a.breite:
            sys.exit("Für 48 MP in voller Größe bitte mit --ausgabe Bilder-neu in einen leeren Ordner entwickeln.")
        sys.exit("Die vorhandenen Bilder haben eine andere Größe oder ein anderes Format. Bitte --neu oder --ausgabe angeben.")

    # Je Gruppe (gleiches Objektiv, gleiche Einstellungen) gilt der Weißabgleich des ersten Fotos für alle.
    weiss = dict(alt.get("weiss", {}))
    for f in fotos:
        if f["group"] not in weiss:
            with rawpy.imread(str(a.projekt / f["file"])) as raw:
                w = np.array(raw.camera_whitebalance, dtype=float)
            if w[3] == 0:
                w[3] = w[1]
            weiss[f["group"]] = (w / w[1]).tolist() if w[1] > 0 else [1, 1, 1, 1]
    faktor = a.helligkeit or alt.get("faktor") or gemeinsame_helligkeit([(a.projekt / f["file"], f["group"]) for f in fotos], weiss)
    print(f"{len(fotos)} Fotos, gemeinsamer Helligkeitsfaktor {faktor:.3f}")

    auffaellig = [f["number"] for f in fotos if "exposureDiffers" in f["flags"]]
    if auffaellig:
        print("Achtung, diese Fotos hat iOS anders belichtet; im Trainer Belichtungsausgleich einschalten:", auffaellig)

    ziel.mkdir(parents=True, exist_ok=True)
    merkzettel.write_text(json.dumps({"faktor": faktor, "weiss": weiss, "breite": a.breite, "tiff": a.tiff}, indent=1), encoding="utf-8")
    bilder = {}
    for i, f in enumerate(fotos, 1):
        aus = ziel / f["group"] / f"{f['number']:04d}{'.tif' if a.tiff else '.jpg'}"
        name = f"{f['group']}/{f['number']:04d}.jpg"
        erwartet = erwartete_groesse(f, nur48, a.breite)
        if aus.exists() and (not a.neu or erwartet):
            with Image.open(aus) as im:
                pruefe_groesse(aus, im.size, erwartet)
                if not a.neu:
                    bilder[name] = (aus, *im.size)
                    continue
        aus.parent.mkdir(parents=True, exist_ok=True)
        bild = np.rot90(tonwerte(linear(a.projekt / f["file"], weiss[f["group"]]) * faktor), k=-f["clockwiseTurns"])
        pruefe_groesse(f["file"], (bild.shape[1], bild.shape[0]), erwartet)
        s = min(1.0, a.breite / max(bild.shape[:2])) if a.breite else 1.0
        if s < 1:
            groesse = (max(1, round(bild.shape[1] * s)), max(1, round(bild.shape[0] * s)))
            bild = np.clip(np.dstack([np.asarray(Image.fromarray(k).resize(groesse, Image.LANCZOS)) for k in np.moveaxis(bild.astype(np.float32), 2, 0)]), 0, 1)
        if a.tiff:
            import tifffile
            tifffile.imwrite(aus, (bild * 65535 + 0.5).astype(np.uint16), photometric="rgb", compression="zlib")
        else:
            im = Image.fromarray((bild * 255 + 0.5).astype(np.uint8))
            exif = Image.Exif()
            exif[TAG_ORIENTATION] = 1
            ifd = exif.get_ifd(TAG_EXIF)
            for tag, wert in ((TAG_TIME, f.get("time")), (TAG_FNUMBER, f.get("aperture"))):
                if wert:
                    ifd[tag] = wert
            if f.get("iso"):
                ifd[TAG_ISO] = round(f["iso"])
            im.save(aus, quality=97, subsampling=0, exif=exif)
        bilder[name] = (aus, bild.shape[1], bild.shape[0])
        print(f"[{i}/{len(fotos)}] {aus.relative_to(ziel)}", flush=True)
    if a.breite or a.tiff or a.ausgabe:
        posen_anpassen(a.projekt, ziel, bilder)
    print("Fertig:", ziel)


if __name__ == "__main__":
    main()
