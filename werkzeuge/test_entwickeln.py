"""Aufruf im Projektordner: python -m unittest werkzeuge.test_entwickeln"""
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import numpy as np
from PIL import Image
import tifffile

if __package__:
    from . import entwickeln
else:
    import entwickeln


class Entwicklung(unittest.TestCase):
    def test_48_mp_schuetzt_vor_zu_kleiner_ausgabe(self):
        for tiff in (False, True):
            with self.subTest(tiff=tiff), tempfile.TemporaryDirectory() as ordner:
                projekt = Path(ordner)
                foto = dict(number=1, file="1.dng", group="hoch", clockwiseTurns=1, flags=[],
                            intrinsics=dict(width=8064, height=6048))
                (projekt / "1.dng").write_bytes(b"Test")
                (projekt / "session.json").write_text(json.dumps(dict(only48=True, photos=[foto])))
                aus = projekt / "bilder/hoch" / ("0001.tif" if tiff else "0001.jpg")
                args = ["entwickeln.py", str(projekt), "--helligkeit", "1"] + (["--tiff"] if tiff else [])
                with patch("sys.argv", args), patch.object(entwickeln.rawpy, "imread") as lesen:
                    raw = lesen.return_value.__enter__.return_value
                    raw.camera_whitebalance = [1, 1, 1, 1]
                    raw.postprocess.return_value = np.zeros((6, 8, 3), dtype=np.uint16)
                    with self.assertRaisesRegex(SystemExit, "48 MP.*--ausgabe"):
                        entwickeln.main()
                    self.assertFalse(aus.exists())
                    aus.parent.mkdir(parents=True, exist_ok=True)
                    Image.new("RGB", (6, 8)).save(aus)
                    original = aus.read_bytes()
                    for option in ([], ["--neu"]):
                        with patch("sys.argv", args + option), self.assertRaisesRegex(SystemExit, "48 MP.*--ausgabe"):
                            entwickeln.main()
                        self.assertEqual(aus.read_bytes(), original)
                    self.assertEqual((projekt / "1.dng").read_bytes(), b"Test")

    def test_48_mp_beruecksichtigt_alte_fotos_und_ausrichtung(self):
        foto = dict(clockwiseTurns=1, intrinsics=dict(width=8064, height=6048))
        self.assertEqual(entwickeln.erwartete_groesse(foto, True, 0), (6048, 8064))
        self.assertIsNone(entwickeln.erwartete_groesse(foto, False, 0))
        self.assertIsNone(entwickeln.erwartete_groesse(foto, True, 4032))
        foto["clockwiseTurns"] = 2
        self.assertEqual(entwickeln.erwartete_groesse(foto, True, 9000), (8064, 6048))
        foto["intrinsics"] = dict(width=4032, height=3024)
        self.assertIsNone(entwickeln.erwartete_groesse(foto, True, 0))
        self.assertIsNone(entwickeln.erwartete_groesse({}, True, 0))

    def test_gemischtes_projekt(self):
        with tempfile.TemporaryDirectory() as ordner:
            projekt = Path(ordner) / "Test mit Leerzeichen"
            ziel = Path(ordner) / "Andere Bilder"
            quelle = projekt / "export/abschnitt-1"
            modell = quelle / "colmap/sparse/0"
            modell.mkdir(parents=True)
            jpg = projekt / "bilder/rundgang/0003.jpg"
            jpg.parent.mkdir(parents=True)
            Image.new("RGB", (16, 12), "blue").save(jpg)

            # Dieselbe RAW-Gruppe enthält zwei Auflösungen. Nur das erste Bild wird kleiner.
            namen = ["hoch/0001.jpg", "hoch/0002.jpg", "rundgang/0003.jpg"]
            fotos, frames, kameras, bilder = [], [], [], []
            for i, (name, w, h) in enumerate(zip(namen, [13, 5, 16], [19, 8, 12]), 1):
                datei = f"raw/{i}.dng" if i < 3 else f"bilder/{name}"
                if i < 3:
                    (projekt / "raw").mkdir(exist_ok=True)
                    (projekt / datei).write_bytes(b"Test")
                fotos.append(dict(number=i, file=datei, group=name.split("/")[0], clockwiseTurns=1, flags=[]))
                frames.append(dict(file_path=f"../../bilder/{name}", w=w, h=h, fl_x=w - 1, fl_y=h - 1, cx=2, cy=3))
                kameras.append(f"{i} OPENCV {w} {h} {w-1} {h-1} 2 3 0 0 0 0\n")
                bilder.append(f"{i} 1 0 0 0 0 0 0 {i} {name}\n\n")
            (projekt / "session.json").write_text(json.dumps({"photos": fotos}))
            (quelle / "transforms.json").write_text(json.dumps({"frames": frames}))
            (modell / "cameras.txt").write_text("".join(kameras))
            (modell / "images.txt").write_text("".join(bilder))
            (quelle / "colmap/paare.txt").write_text(f"{namen[0]} {namen[2]}\n{namen[2]} {namen[1]}\n")
            (quelle / "colmap/kamerazentren.txt").write_text("".join(f"{n} 0 0 0\n" for n in namen))
            (quelle / "realityscan.csv").write_text("#name,x,y,alt\n0001.jpg,1,2,3\n0002.jpg,4,5,6\n0003.jpg,7,8,9\n")
            originale = {p: p.read_bytes() for p in projekt.rglob("*") if p.is_file()}

            # Nur der DNG-Leser ist simuliert. Drehung, TIFF und alle Exporte laufen unverändert.
            klein = np.zeros((5, 8, 3), dtype=np.uint16)
            klein[0, 0, 0] = 65535
            befehl = ["entwickeln.py", str(projekt), "--ausgabe", str(ziel), "--tiff", "--breite", "11", "--helligkeit", "1"]
            with patch("sys.argv", befehl), patch.object(entwickeln.rawpy, "imread") as lesen:
                raw = lesen.return_value.__enter__.return_value
                raw.camera_whitebalance = [1, 1, 1, 1]
                raw.postprocess.side_effect = [np.zeros((13, 19, 3), dtype=np.uint16), klein]
                entwickeln.main()
                entwickeln.main()  # Bereits entwickelte TIFFs wiederverwenden.
                self.assertEqual(raw.postprocess.call_count, 2)
            for pfad, inhalt in originale.items():
                self.assertEqual(pfad.read_bytes(), inhalt)

            d = projekt / "export-angepasst/abschnitt-1"
            neu = json.loads((d / "transforms.json").read_text())["frames"]
            pfade = [ziel / "hoch/0001.tif", ziel / "hoch/0002.tif", ziel / namen[2]]
            self.assertEqual([(d / f["file_path"]).resolve() for f in neu], [p.resolve() for p in pfade])
            self.assertEqual([(f["w"], f["h"]) for f in neu], [(8, 11), (5, 8), (16, 12)])
            self.assertEqual(pfade[2].read_bytes(), jpg.read_bytes())
            self.assertEqual(neu[2], dict(frames[2], file_path=neu[2]["file_path"]))
            self.assertEqual(tifffile.imread(pfade[0]).shape, (11, 8, 3))
            foto = tifffile.imread(pfade[1])
            self.assertEqual(foto.dtype, np.uint16)
            self.assertEqual(foto.shape, (8, 5, 3))
            self.assertEqual(np.unravel_index(foto.argmax(), foto.shape), (0, 4, 0))  # Nach rechts gedreht.

            modell = d / "colmap/sparse/0"
            daten = [z.split() for z in (modell / "cameras.txt").read_text().splitlines()]
            self.assertEqual([z[2:4] for z in daten], [["8", "11"], ["5", "8"], ["16", "12"]])
            for i, werte in enumerate([[12*8/13, 18*11/19, 2*8/13, 3*11/19], [4, 7, 2, 3], [15, 11, 2, 3]]):
                for k, wert, feld in zip(("fl_x", "fl_y", "cx", "cy"), werte, daten[i][4:8]):
                    self.assertAlmostEqual(neu[i][k], wert, delta=0.00005)
                    self.assertAlmostEqual(float(feld), wert, delta=0.0005)
            a, b, c = "hoch/0001.tif", "hoch/0002.tif", "rundgang/0003.jpg"
            self.assertEqual([z.split()[9] for z in (modell / "images.txt").read_text().splitlines() if z], [a, b, c])
            self.assertEqual((d / "colmap/paare.txt").read_text(), f"{a} {c}\n{c} {b}\n")
            self.assertEqual((d / "colmap/kamerazentren.txt").read_text(), f"{a} 0 0 0\n{b} 0 0 0\n{c} 0 0 0\n")
            self.assertEqual((d / "realityscan.csv").read_text(), "#name,x,y,alt\n0001.tif,1,2,3\n0002.tif,4,5,6\n0003.jpg,7,8,9\n")


if __name__ == "__main__":
    unittest.main()
