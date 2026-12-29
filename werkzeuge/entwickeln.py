"""Entwickelt alle DNGs eines Splat-Kamera-Projekts mit exakt denselben Einstellungen.

    python entwickeln.py <Projektordner> [--ausgabe ORDNER] [--breite 4032] [--tiff]

Ergebnis: aufrechte Bilder unter <Projektordner>/bilder/<Gruppe>/0001.jpg, genau so benannt wie in den
Posen-Dateien unter export/. Vorhandene Bilder werden übersprungen (mit --neu überschreiben).
Mit --breite oder --tiff entstehen dazu passende Posen-Dateien unter export-angepasst/.
Helligkeit und Weißabgleich stehen in bilder/entwicklung.json und gelten auch für spätere Fotos desselben Projekts.
Braucht: pip install rawpy pillow numpy   (für --tiff zusätzlich tifffile)
"""
import argparse
import json
import shutil
import sys
from pathlib import Path

import numpy as np
import rawpy
from PIL import Image

TAG_ORIENTATION, TAG_EXIF, TAG_TIME, TAG_ISO, TAG_FNUMBER = 0x0112, 0x8769, 0x829A, 0x8827, 0x829D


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


def posen_anpassen(projekt, faktor, tiff, dng_gruppen):
    """Kopie von export/, deren Bildgrößen, Brennweiten und Dateiendungen zu den entwickelten Bildern passen."""
    quelle, ziel = projekt / "export", projekt / "export-angepasst"
    if not quelle.exists():
        print("Hinweis: In der App erst „Posen-Dateien erzeugen“, danach dieses Skript noch einmal starten.")
        return
    shutil.rmtree(ziel, ignore_errors=True)
    shutil.copytree(quelle, ziel)

    def name(text):
        if tiff:
            for g in dng_gruppen:
                text = "\n".join(z.replace(".jpg", ".tif") if g + "/" in z else z for z in text.split("\n"))
        return text

    for d in ziel.glob("abschnitt-*"):
        t = json.loads((d / "transforms.json").read_text(encoding="utf-8"))
        for f in t["frames"]:
            g = f["file_path"].split("/")[-2]
            if g in dng_gruppen:
                s = faktor[g]
                f["w"], f["h"] = round(f["w"] * s), round(f["h"] * s)
                for k in ("fl_x", "fl_y", "cx", "cy"):
                    f[k] = round(f[k] * s, 4)
                f["file_path"] = name(f["file_path"])
        (d / "transforms.json").write_text(json.dumps(t, indent=1), encoding="utf-8")

        bilder = (d / "colmap/sparse/0/images.txt").read_text(encoding="utf-8")
        gruppe = {z.split()[8]: z.split()[9].split("/")[0] for z in bilder.split("\n") if len(z.split()) == 10 and not z.startswith("#")}
        zeilen = []
        for z in (d / "colmap/sparse/0/cameras.txt").read_text(encoding="utf-8").split("\n"):
            w = z.split()
            if w and not z.startswith("#") and gruppe.get(w[0]) in dng_gruppen:
                s = faktor[gruppe[w[0]]]
                w[2:4] = [str(round(int(v) * s)) for v in w[2:4]]
                w[4:8] = [f"{float(v) * s:.3f}" for v in w[4:8]]
                z = " ".join(w)
            zeilen.append(z)
        (d / "colmap/sparse/0/cameras.txt").write_text("\n".join(zeilen), encoding="utf-8")
        for n in ("colmap/sparse/0/images.txt", "colmap/paare.txt", "colmap/kamerazentren.txt"):
            (d / n).write_text(name((d / n).read_text(encoding="utf-8")), encoding="utf-8")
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

    sitzung = json.loads((a.projekt / "session.json").read_text(encoding="utf-8"))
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
    skala = {}
    for i, f in enumerate(fotos, 1):
        aus = ziel / f["group"] / f"{f['number']:04d}{'.tif' if a.tiff else '.jpg'}"
        with rawpy.imread(str(a.projekt / f["file"])) as raw:
            lang = max(raw.sizes.width, raw.sizes.height)
        s = min(1.0, a.breite / lang) if a.breite else 1.0
        skala[f["group"]] = s
        if aus.exists() and not a.neu:
            continue
        aus.parent.mkdir(parents=True, exist_ok=True)
        bild = np.rot90(tonwerte(linear(a.projekt / f["file"], weiss[f["group"]]) * faktor), k=-f["clockwiseTurns"])
        if s < 1:
            groesse = (round(bild.shape[1] * s), round(bild.shape[0] * s))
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
        print(f"[{i}/{len(fotos)}] {aus.relative_to(ziel)}", flush=True)
    if a.breite or a.tiff:
        posen_anpassen(a.projekt, skala, a.tiff, set(skala))
    print("Fertig:", ziel)


if __name__ == "__main__":
    main()
