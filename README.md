# Splat-Kamera

iPhone-App zum Fotografieren für Gaussian Splatting. Entwickelt für das iPhone 18 Pro Max (iOS 27).

- **Zeigt im Raum, wo schon fotografiert wurde:** kleine Kamerapyramiden an jeder Aufnahmestelle, dazu eine Karte und farbige Flächen (rot = noch kein Foto, gelb = zu wenig, grün = gut).
- **Stellt die Kamera einmal ein und hält alles fest:** Weißabgleich, ISO, Verschlusszeit, Blende, Fokus, Objektiv. Gilt für das ganze Projekt, auch beim Weitermachen am nächsten Tag.
- **RAW mit 48 MP** auf 0,5x, 1x und 4x. Jede Datei wird danach geprüft, ob sie die festen Werte wirklich eingehalten hat.
- **Sagt, was zu tun ist:** Objektiv, quer oder hochkant, wie weit bis zum nächsten Foto, zu weit weg, nur gedreht, Motiv außerhalb der Schärfe.

## Zwei Aufnahmearten

| | Rundgang | RAW 48 MP |
|---|---|---|
| Bild | JPG, 12 MP | DNG, 48 MP |
| Objektiv | nur 1x | 0,5x, 1x, 4x |
| Position | exakt je Foto | geschätzt (letzter Stand + Lagesensor) |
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
2. **Neue Aufnahme**, Motiv und Licht wählen.
3. **Einmessen:** fünf Sekunden über das Motiv schwenken. Danach ändert sich nichts mehr.
4. Den Hinweisen folgen. Auslösen mit dem Knopf, einer Lautstärke-Taste oder der Kamerasteuerung.
5. In der Auswertung **Posen-Dateien erzeugen** und den Projektordner kopieren (USB oder „Dateien“ → „Auf meinem iPhone“ → „Splat-Kamera“).
6. Am PC die DNGs einheitlich entwickeln:

   ```
   pip install rawpy pillow numpy
   python werkzeuge/entwickeln.py <Projektordner>
   ```

   Mit `--breite 4032` werden die Bilder kleiner und es entstehen passende Posen-Dateien unter `export-angepasst/`.

## Projektordner

```
session.json      alles Wichtige je Foto: Pose, Kamera, Soll- und Ist-Belichtung, Markierungen
raw/<Gruppe>/     DNG in Sensorlage
bilder/<Gruppe>/  fertige, aufrechte JPGs (Rundgang direkt, RAW nach dem Entwickeln)
export/abschnitt-N/  COLMAP (sparse/0, kamerazentren.txt, paare.txt), transforms.json, realityscan.csv
export-angepasst/ dasselbe, passend zu verkleinerten Bildern oder TIFFs
karte.arworldmap  damit die App den Ort wiedererkennt
```

Eine Gruppe ist eine Kamera: gleiches Objektiv, gleiche Haltung, gleiche Einstellungen. Die Posen sind Startwerte; COLMAP oder das Splat-Programm sollte Brennweite und Lage verfeinern.

## Bauen und installieren

Es ist kein Mac nötig. Jeder Push auf `main` testet den Rechenteil und baut eine unsignierte `SplatKamera-<Nr>.ipa` (GitHub → Actions → letzter Lauf → Artifacts → `ipa`).

Zum Installieren muss die Datei signiert werden:

- **Apple Developer Program (99 USD/Jahr), empfohlen:** Verteilung über TestFlight, läuft 90 Tage je Version, kein Kabel. Der Upload-Schritt ist noch nicht eingerichtet.
- **Kostenlose Apple-ID:** IPA unter Windows mit Sideloadly oder iloader installieren. Läuft 7 Tage, dann neu installieren. Ende Dezember 2026 gab es bei diesen Programmen gehäuft Anmeldefehler.

Aufbau und Regeln für die Weiterentwicklung: [AGENTS.md](AGENTS.md).
