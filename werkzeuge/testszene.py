"""Erzeugt vier künstliche Ansichten und prüft die Exporte. Braucht Pillow und Swift oder Docker."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from PIL import Image, ImageDraw

PUNKTE = [(0, 0, 1), (0.25, 0.5, 1.25), (-0.5, -0.25, 0.75)]


def exportieren(ziel, docker):
    paket = Path(__file__).resolve().parents[1] / "Packages" / "ScanCore"
    test = ["swift", "test", "--filter", "ExportTests"]
    if docker:
        subprocess.run(["docker", "run", "--rm", "-v", f"{paket}:/w:ro", "-v", f"{ziel}:/szene",
                        "-w", "/w", "-e", "SPLAT_TEST_EXPORT=/szene", "swift:6.4.4",
                        *test, "--scratch-path", "/tmp/build"], check=True)
    else:
        subprocess.run(test, cwd=paket, env=dict(os.environ, SPLAT_TEST_EXPORT=str(ziel)), check=True)


def marker(ziel, frames):
    # Die drei Testpunkte aus ExportTests.fourViews, von vier Seiten betrachtet.
    for i, f in enumerate(frames):
        bild = Image.new("RGB", (f["w"], f["h"]), (32, 32, 32))
        pinsel = ImageDraw.Draw(bild)
        for (x, y, z), farbe in zip(PUNKTE, ["red", "lime", "blue"]):
            rechts, tiefe = [(x, 3 + y), (y, 3 - x), (-x, 3 - y), (-y, 3 + x)][i]
            u = int(f["cx"] + f["fl_x"] * rechts / tiefe)
            v = int(f["cy"] + f["fl_y"] * (1 - z) / tiefe)
            pinsel.ellipse((u - 5, v - 5, u + 5, v + 5), fill=farbe)
        gruppe = "raw48_1x_quer" if i % 2 == 0 else "raw48_1x_hoch"
        ordner = ziel / "bilder" / gruppe
        ordner.mkdir(parents=True, exist_ok=True)
        bild.save(ordner / f"{i + 1:04d}.jpg", quality=100, subsampling=0)


def colmap_pruefen(ziel, modell):
    with tempfile.TemporaryDirectory() as temp:
        pfad = Path(temp)
        for art, quelle, ausgabe in [("BIN", modell, pfad / "bin"), ("TXT", pfad / "bin", pfad / "txt")]:
            ausgabe.mkdir()
            subprocess.run(["colmap", "model_converter", "--input_path", str(quelle),
                            "--output_path", str(ausgabe), "--output_type", art], check=True)
        subprocess.run(["colmap", "model_analyzer", "--path", str(pfad / "bin")], check=True)
        subprocess.run(["colmap", "image_undistorter", "--input_path", str(pfad / "bin"),
                        "--image_path", str(ziel / "bilder"), "--output_path", str(pfad / "test")], check=True)
        for name, anzahl in [("cameras", 4), ("images", 4), ("points3D", 3)]:
            text = (pfad / "txt" / f"{name}.txt").read_text(encoding="utf-8")
            if sum(1 for z in text.splitlines() if z.strip() and not z.startswith("#")) != anzahl:
                raise ValueError(f"Unerwartete Anzahl Einträge in {name}.txt")
        if len(list((pfad / "test/images").rglob("*.jpg"))) != 4:
            raise ValueError("COLMAP konnte nicht alle vier Bilder einlesen.")
        print("COLMAP hat vier Ansichten und drei Punkte eingelesen.")


def nerfstudio_pruefen(ziel):
    import torch
    from nerfstudio.data.dataparsers.nerfstudio_dataparser import NerfstudioDataParserConfig
    from nerfstudio.data.datasets.base_dataset import InputDataset
    from unittest.mock import patch

    # nerfstudio ergänzt beim Import der COLMAP-Punkte Dateien. Nur auf der Testkopie erlauben.
    with tempfile.TemporaryDirectory() as temp:
        export = shutil.copytree(ziel, Path(temp) / "szene") / "export/abschnitt-1"
        parser = NerfstudioDataParserConfig(data=export, orientation_method="none", center_method="none",
                                            auto_scale_poses=False, load_3D_points=True).setup()
        with patch("rich.prompt.Confirm.ask", return_value=True):
            daten = parser.get_dataparser_outputs()
        bilder = InputDataset(daten)
        punkte = torch.tensor(PUNKTE, dtype=torch.float32)
        torch.testing.assert_close(daten.metadata["points3D_xyz"], punkte)
        orte = torch.tensor([[0, -3, 1], [3, 0, 1], [0, 3, 1], [-3, 0, 1]], dtype=torch.float32)
        if sorted(int(p.stem) for p in daten.image_filenames) != [1, 2, 3, 4]:
            raise ValueError("nerfstudio hat nicht alle vier Bilder eingelesen.")
        for i, pfad in enumerate(daten.image_filenames):
            ort = orte[int(pfad.stem) - 1]  # nerfstudio sortiert nach Ordner und Dateiname.
            bild = bilder[i]["image"]
            pixel = torch.stack([(kanal > 0.75).nonzero().float().mean(0) + 0.5 for kanal in bild.unbind(2)])
            strahlen = daten.cameras.generate_rays(i, coords=pixel)
            torch.testing.assert_close(strahlen.origins, ort.expand_as(punkte))
            # Die gezeichneten Markierungen liegen höchstens einen halben Pixel je Achse daneben.
            richtungen = torch.nn.functional.normalize(punkte - ort)
            torch.testing.assert_close(strahlen.directions, richtungen, atol=0.0015, rtol=0)
        print("nerfstudio hat vier Kamerapositionen, drei Punkte und zwölf Blickrichtungen geprüft.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ziel", type=Path, help="Neuer Ordner für die Testszene")
    parser.add_argument("--docker", action="store_true", help="ScanCore in Docker testen")
    parser.add_argument("--nerfstudio", action="store_true", help="Mit lokal installiertem nerfstudio prüfen")
    args = parser.parse_args()
    ziel = args.ziel.absolute()
    try:
        ziel.mkdir(parents=True)
    except FileExistsError:
        parser.error("Bitte einen neuen Zielordner wählen. Vorhandene Ordner bleiben unverändert.")
    exportieren(ziel, args.docker)
    export = ziel / "export/abschnitt-1"
    marker(ziel, json.loads((export / "transforms.json").read_text(encoding="utf-8"))["frames"])
    if shutil.which("colmap"):
        colmap_pruefen(ziel, export / "colmap/sparse/0")
    else:
        print("COLMAP nicht gefunden. Import übersprungen.")
    if args.nerfstudio:
        nerfstudio_pruefen(ziel)
    print("Testszene:", ziel)


if __name__ == "__main__":
    main()
