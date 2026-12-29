"""Entwickelt alle DNGs eines Splat-Kamera-Projekts mit exakt denselben Einstellungen.

    python entwickeln.py <Projektordner> [--ausgabe ORDNER] [--breite 4032] [--tiff]

Ergebnis: aufrechte Bilder unter <Projektordner>/bilder/<Gruppe>/0001.jpg, genau so benannt wie in den
Posen-Dateien unter export/. Vorhandene Bilder werden übersprungen (mit --neu überschreiben).
Braucht: pip install rawpy pillow numpy
"""
import argparse
import json
import sys
from pathlib import Path

import numpy as np
import rawpy
from PIL import Image

TAG_ORIENTATION, TAG_EXIF, TAG_TIME, TAG_ISO, TAG_FNUMBER = 0x0112, 0x8769, 0x829A, 0x8827, 0x829D


def linear(path, weiss):
    """Lineares Bild in Sensorlage (H, B, 3), 0..1. Keine automatische Helligkeit, fester Weißabgleich."""
    with rawpy.imread(str(path)) as raw:
        rgb = raw.postprocess(gamma=(1, 1), no_auto_bright=True, output_bps=16, user_flip=0, user_wb=list(weiss),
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

    # Je Gruppe (gleiches Objektiv, gleiche Einstellungen) gilt der Weißabgleich des ersten Fotos für alle.
    weiss = {}
    for f in fotos:
        if f["group"] not in weiss:
            with rawpy.imread(str(a.projekt / f["file"])) as raw:
                w = np.array(raw.camera_whitebalance, dtype=float)
            if w[3] == 0:
                w[3] = w[1]
            weiss[f["group"]] = (w / w[1]).tolist() if w[1] > 0 else [1, 1, 1, 1]
    faktor = a.helligkeit or gemeinsame_helligkeit([(a.projekt / f["file"], f["group"]) for f in fotos], weiss)
    print(f"{len(fotos)} Fotos, gemeinsamer Helligkeitsfaktor {faktor:.3f}")

    auffaellig = [f["number"] for f in fotos if "exposureDiffers" in f["flags"]]
    if auffaellig:
        print("Achtung, diese Fotos hat iOS anders belichtet; im Trainer Belichtungsausgleich einschalten:", auffaellig)

    ziel = a.ausgabe or a.projekt / "bilder"
    for i, f in enumerate(fotos, 1):
        aus = ziel / f["group"] / f"{f['number']:04d}{'.tif' if a.tiff else '.jpg'}"
        if aus.exists() and not a.neu:
            continue
        aus.parent.mkdir(parents=True, exist_ok=True)
        bild = np.rot90(tonwerte(linear(a.projekt / f["file"], weiss[f["group"]]) * faktor), k=-f["clockwiseTurns"])
        if a.tiff:
            import tifffile
            tifffile.imwrite(aus, (bild * 65535 + 0.5).astype(np.uint16), photometric="rgb", compression="zlib")
        else:
            im = Image.fromarray((bild * 255 + 0.5).astype(np.uint8))
            if a.breite and max(im.size) > a.breite:
                s = a.breite / max(im.size)
                im = im.resize((round(im.width * s), round(im.height * s)), Image.LANCZOS)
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
    print("Fertig:", ziel)


if __name__ == "__main__":
    main()
