# Splat-Kamera

iPhone-App zum Fotografieren für Gaussian Splatting. Entwickelt für das iPhone 18 Pro Max (iOS 27).

- **Zeigt im Raum, wo schon fotografiert wurde:** kleine Kamerapyramiden an jeder Aufnahmestelle, dazu eine Karte und farbige Flächen (rot = noch kein Foto, gelb = zu wenig, grün = gut).
- **Merkt sich Kameraeinstellungen je Umgebung.** Einmal einmessen und die Zielwerte für Weißabgleich, ISO, Verschlusszeit, Blende, Fokus und Objektiv als Profil speichern.
- **RAW mit 48 MP** als Ziel für 0,5x, 1x und 4x. Die App prüft die gemeldete Bildgröße, Zeit, ISO und Blende. Die Kombination muss auf dem iPhone getestet werden.
- **Sagt, was zu tun ist:** Objektiv, quer oder hochkant, wie weit bis zum nächsten Foto, zu weit weg, nur gedreht, Motiv außerhalb der Schärfe.

## Zwei Aufnahmearten

| | Rundgang | RAW 48 MP |
|---|---|---|
| Bild | JPG, 12 MP | DNG, 48 MP |
| Objektiv | nur 1x | 0,5x, 1x, 4x |
| Position | von ARKit je Foto gemessen | geschätzt (letzter Stand + Lagesensor) |
| Tempo | durchgehend, auf Wunsch automatisch | Raumverfolgung pausiert je Foto kurz |
| Geeignet für | Hallen, Außenbereiche, Personen, viele Fotos | Räume, Objekte, Fahrzeuge, Details, Scans ergänzen |

Grund für die Trennung: ARKit liefert die Raumposition, gibt aber kein RAW, keine 48 MP und kein anderes Objektiv frei.

## Empfehlungen in der App

| Motiv | Objektiv | Haltung |
|---|---|---|
| Scan ergänzen | 0,5x | **quer: rund 100° horizontal, wie beim Scanner** (hochkant nur etwa 86°) |
| Raum | 0,5x, bei viel Platz 1x | quer; sehr nah an der Wand hochkant |
| Flur, Treppe, WC | 0,5x | hochkant |
| Halle, Außenbereich, Fahrzeug | 1x | quer |
| Fassade, Person | 1x | hochkant |
| Objekt, Detail | 1x | lange Seite entlang des Motivs |

2x, 8x und 24 MP fehlen absichtlich: Das sind Ausschnitte oder verrechnete Bilder.

## Ablauf

1. Beim ersten Mal unter **Einstellungen → Kameratest** prüfen lassen, welches RAW-Format auf diesem Gerät die festen Werte einhält.
2. **Neue Aufnahme** öffnen und das Motiv wählen. Bei gleichem Licht ein gespeichertes Umgebungsprofil wählen. Den Fokus nur bei gleichem Abstand übernehmen.
3. Ohne Profil das Licht wählen und fünf Sekunden über das Motiv schwenken. Beim ersten Bild stellt die App scharf. Unter **Mehr → Umgebungsprofil speichern** einen Namen vergeben. Die Profile liegen getrennt von den Fotos auf dem Gerät.
4. Den Hinweisen folgen. Auslösen mit dem Knopf, einer Lautstärke-Taste oder der Kamerasteuerung.
5. In der Auswertung **Posen-Dateien erzeugen** und den Projektordner kopieren (USB oder „Dateien“ → „Auf meinem iPhone“ → „Splat-Kamera“).
6. Am PC die DNGs einheitlich entwickeln:

   ```
   pip install rawpy pillow numpy
   python werkzeuge/entwickeln.py <Projektordner>
   ```

   Für 16-Bit-TIFF zusätzlich `pip install tifffile` und dann `python werkzeuge/entwickeln.py <Projektordner> --tiff`. Mit `--breite 4032` die lange Bildseite begrenzen. Die angepassten Posen stehen unter `export-angepasst/`. Bei einem separaten Bildordner mit `--ausgabe` werden auch die Rundgang-JPGs dorthin kopiert. Die DNGs bleiben unverändert.

## Abdeckung prüfen

- Bei Objekt, Fahrzeug und Person die Mitte mit dem Fadenkreuz anpeilen und setzen. Die App schätzt die Mitte hinter der gemessenen Oberfläche. Bei Bedarf unter **Mehr** neu setzen.
- Außen im Kreis liegen die unteren, innen die oberen Standorte. Weiß zeigt den aktuellen Blickwinkel, Türkis belegte Richtungen und Gelb die nächste Lücke. Pro Höhe gibt es 30 Felder.
- Auf die kleine Karte tippen, um Standorte, Blickrichtungen und Flächen zu vergrößern. Die automatische Aufnahme pausiert dabei. In der Auswertung zeigt ein Tipp auf ein Foto dessen Standort in Weiß und vergleicht Zielwerte mit den Angaben in der Datei.
- Die Prozentzahl gilt nur für die mit LiDAR erkannten Flächen im aktuellen Abschnitt. Bei gesetzter Mitte wird ein geschätzter Umkreis verwendet. Eine ungesehene Rückseite fehlt in der Rechnung. Deshalb immer auch die Ringe prüfen. Grün erfordert mindestens fünf Fotos und 15° zwischen zwei Blickrichtungen.
- Fotos mit Verwacklungswarnung, unsicherer Ortung oder zu großem Abstand zum Schärfebereich zählen für neue Aufnahmen nicht mit. Bei RAW-Serien zählt nur die erste Aufnahme am Standort. Während des RAW-Fotos pausiert die Tiefenmessung.

## Exporte nachprüfen

```
python werkzeuge/testszene.py testprojekt --docker
python -m unittest werkzeuge.test_entwickeln
```

Der erste Befehl erzeugt vier künstliche Ansichten in einem neuen Ordner. Er braucht Pillow und Docker oder ohne `--docker` ein lokales Swift. Ist COLMAP installiert, liest es das Modell und die Bilder ein. Mit `--nerfstudio` prüft ein lokal installiertes nerfstudio zusätzlich die Kameras und drei bekannte Punkte. Der zweite Test braucht die Pakete für die TIFF-Ausgabe und verwendet künstliche Bilddaten.

Beim Import in nerfstudio 1.1.5 für unveränderte Koordinaten `--orientation-method none --center-method none --auto-scale-poses False --downscale-factor 1` verwenden. Wenn `points3D.txt` keine Punkte enthält, die automatische Umwandlung ablehnen oder `--load-3D-points False` wählen. Der getestete Bildleser verarbeitet TIFFs mit 8 Bit je Farbkanal.

## Projektordner

```
session.json      alles Wichtige je Foto: Pose, Kamera, Soll- und Ist-Belichtung, Markierungen
raw/<Gruppe>/     DNG in Sensorlage
bilder/<Gruppe>/  fertige, aufrechte JPGs (Rundgang direkt, RAW nach dem Entwickeln)
export/abschnitt-N/  COLMAP (sparse/0, kamerazentren.txt, paare.txt), transforms.json, realityscan.csv
export-angepasst/ dasselbe, passend zu verkleinerten Bildern oder TIFFs
karte.arworldmap  damit die App den Ort wiedererkennt
```

Eine Gruppe fasst gleiches Objektiv, gleiche Haltung und gleiche Einstellungen zusammen. COLMAP erhält bei abweichenden Bildgrößen, Brennweiten oder Bildmitten getrennte Kameras. Die Posen sind Startwerte; COLMAP oder das Splat-Programm sollte Brennweite und Lage verfeinern.

## Bauen und installieren

Es ist kein Mac nötig. Jeder Push auf `main` testet den Rechenteil und baut eine unsignierte `SplatKamera-<Nr>.ipa` (GitHub → Actions → letzter Lauf → Artifacts → `ipa`).

Zum Installieren muss die Datei signiert werden:

- **Apple Developer Program (99 USD/Jahr), empfohlen:** Verteilung über TestFlight, läuft 90 Tage je Version, kein Kabel. Der Upload-Schritt ist noch nicht eingerichtet.
- **Kostenlose Apple-ID:** IPA unter Windows mit Sideloadly oder iloader installieren. Läuft 7 Tage, dann neu installieren. Ende Dezember 2026 gab es bei diesen Programmen gehäuft Anmeldefehler.

Aufbau und Regeln für die Weiterentwicklung: [AGENTS.md](AGENTS.md).
