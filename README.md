# Splat-Kamera

iPhone-App zum Fotografieren für Gaussian Splatting. Für iPhone 18 Pro Max und iPhone 15 Pro Max ab iOS 27. Die Kamera muss auf jedem Gerät geprüft werden.

- **Zeigt im Raum, wo schon fotografiert wurde:** kleine Kamerapyramiden an jeder Aufnahmestelle, dazu eine Karte und farbige Flächen (rot = noch kein Foto, gelb = zu wenig, grün = gut).
- **Merkt sich Kameraeinstellungen je Umgebung.** Einmal einmessen und die Zielwerte für Weißabgleich, ISO, Verschlusszeit, Blende, Fokus und Objektiv als Profil speichern.
- **RAW mit 48 MP** als Ziel am 18 Pro Max für 0,5x, 1x und 4x. Beim 15 Pro Max sind es 48 MP an der Hauptkamera und 12 MP bei 0,5x und 5x. Die App prüft die gemeldete Bildgröße, Zeit, ISO und Blende. Die Kombination muss auf dem iPhone getestet werden.
- **Sagt, was zu tun ist:** Objektiv, quer oder hochkant, wie weit bis zum nächsten Foto, zu weit weg, nur gedreht, Motiv außerhalb der Schärfe.

## Zwei Aufnahmearten

| | Rundgang | RAW 48 MP |
|---|---|---|
| Bild | JPG, 12 MP | DNG, bis 48 MP |
| Objektiv | nur 1x | 0,5x, 1x, 4x oder 5x je Gerät |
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

## Vorgaben anpassen

Das Livebild bleibt beim Wählen einer Vorlage und beim Einstellen der Kamera sichtbar. Im Querformat stehen die Regler daneben. Die Vorschau zeigt das gewählte Objektiv. Ohne Profil nimmt die App eine kurze Lichtprobe. Beim Verstellen der Regler bleibt diese Probe gleich. Mit dem runden Pfeil kannst du am neuen Standort erneut messen. Für die Fotos folgt beim Start die vollständige Messung.

**Übernehmen** behält die Änderungen für das Projekt. **Abbrechen** verwirft den Entwurf. Während der Aufnahme pausiert die Raumverfolgung für die Vorschau unter **Mehr**. Bleib bis zur Rückkehr des Suchers am selben Ort. Die Vorschau speichert kein Foto. Helligkeit und Farben eines später entwickelten RAW-Fotos können abweichen.

- Unter **Neue Aufnahme → Deine Kamera** Aufnahmeart und Objektiv auswählen. Die Empfehlung darunter bleibt als Orientierung sichtbar. Im Rundgang steht nur die Hauptkamera zur Verfügung. 0,5x oder Tele wechselt zu RAW.
- **Kamerawerte anpassen** öffnet die Einstellungen für das gewählte Objektiv. ISO, Verschlusszeit, Farbtemperatur, Tönung und Fokus einzeln einstellen. Eine feste Blende wird nur angezeigt. Bei verstellbarer Blende bietet die App den vom Gerät gemeldeten Bereich an.
- Werte ohne eigene Vorgabe stammen aus dem Profil oder der Lichtmessung. Vor dem Start kann jedes Objektiv separat angepasst werden. **Zurücksetzen → Übernehmen** holt seine Vorgaben zurück. Das gespeicherte Profil bleibt unverändert.
- Auch beim Einmessen und während der Aufnahme unter **Mehr** kannst du die Werte anpassen. Bei RAW prüft die Kamera sie beim nächsten Foto. Falls das Gerät eine Kombination ablehnt oder die Datei andere Werte enthält, zeigt die App einen Hinweis.
- Bei einer laufenden Serie möglichst bei einem Objektiv und einer Einstellung bleiben. Ändert sich nach einem Foto ein Wert, entsteht für weitere Fotos dieses Objektivs ein neuer Bilderordner. Die bisherigen Dateien bleiben erhalten.

## Nach der Aufnahme

Beim Schließen einer neuen Aufnahme mit Fotos öffnet sich die Auswertung. Dort stehen die Anzahl der RAW- und JPG-Dateien, die gemeldeten Auflösungen und die verwendeten Objektive. Die Karte und die Vorschläge zum Nachholen beziehen sich auf den aktuellen Abschnitt. Ein Tipp auf eine Fotonummer zeigt das Bild und seinen Standort.

Für den Bildimport am PC den ganzen Projektordner übertragen. RAW mit dem obigen Befehl ohne `--tiff` in voller Auflösung als JPG entwickeln. Bei reinen Rundgängen entfällt dieser Schritt. Zum Import die Bilder aus `bilder/` verwenden. Die Dateien in `vorschau/` sind verkleinert. Die LiDAR-Karte dient der Aufnahmehilfe. Ein fertiges 3D-Modell entsteht erst am PC.

## Abdeckung prüfen

- **Auf Fotos** zeigt, wie viel der bisher von LiDAR erkannten Oberfläche im aktuellen Abschnitt auf brauchbaren Fotos liegt. Eine Stelle zählt auch nach vielen Bildern nur einmal. Die Quadratmeter sind grob geschätzt und umfassen z. B. auch Wände und Möbel. Eine verdeckte Rückseite fehlt in der Rechnung. Beim Weitergehen kann die erkannte Fläche wachsen.
- Die farbigen Felder liegen im Sucher auf dem Motiv. Rot bedeutet, dass noch ein Foto fehlt. Gelb bedeutet, dass es Fotos gibt, aber noch Blickwinkel fehlen. Für Grün braucht es fünf Fotos, davon drei Richtungen mit mindestens 5° Abstand voneinander. Zwei Richtungen müssen mindestens 15° auseinanderliegen. Oben zwischen **Alle**, **Lücken** und **Aus** wechseln. Auf den Fotos bleiben die Markierungen unsichtbar.
- Auf **Auf Fotos** tippen, um die Karte mit den Standorten zu öffnen. Darunter steht die geschätzte Fläche je Farbe. Die automatische Aufnahme pausiert dabei. In der Auswertung zeigt ein Tipp auf eine Fotonummer den Standort und die Angaben zum Foto.
- Optional bei Objekt, Fahrzeug und Person die Mitte mit dem Fadenkreuz anpeilen und unter **Mehr → Nur das Motiv markieren** eingrenzen. Boden und Hintergrund können die Schätzung beeinflussen. Über **Mitte neu setzen** die Auswahl ändern oder mit **Alle Flächen anzeigen** wieder aufheben. Die Ringe in der Karte zeigen zusätzlich belegte Blickrichtungen in drei Höhen.
- Fotos zählen nur dort zur Fläche, wo eine passende Tiefenmessung vorliegt. Bei 0,5x bleibt deshalb der zusätzliche Bildrand ungeprüft. Alte Karten können frühere Randtreffer enthalten, die sich nachträglich nicht trennen lassen.
- Fotos mit Verwacklungswarnung, unsicherer Ortung oder zu großem Abstand zum Schärfebereich zählen für neue Aufnahmen nicht mit. Bei RAW-Serien zählt nur die erste Aufnahme am Standort. Während des RAW-Fotos pausiert die Tiefenmessung.

## Fotos überprüfen

- Die App prüft die Kanten im verkleinerten Rundgang-JPG. Bei RAW prüft sie die mitgelieferte Vorschau. Die volle Schärfe einer 48-MP-Datei lässt sich daran nicht beurteilen. Ohne klare Kanten oder Vorschau bleibt das Ergebnis offen.
- Bei RAW bis zur Rückkehr des Kamerabilds ruhig halten. Die App prüft Bewegung und Drehung sowie die Position nach dem Wechsel. Sie warnt auch bei fehlender Karte, alten Messungen und weiteren Fotos einer Serie. Ein Hinweis bedeutet, dass der geschätzte Standort abweichen kann.
- Ein RAW-Foto zählt erst nach der Wiedererkennung zur Abdeckung. Bei Unschärfe oder unsicherer Position bleibt die Stelle offen. Die Fotos bleiben gespeichert und im Export. Die Automatik im Rundgang pausiert bei einem für die Abdeckung ungeeigneten Bild.
- In der Auswertung **Nur markierte Fotos** wählen und auf ein Foto tippen. Dort stehen der Grund und das Ergebnis der Schärfeprüfung.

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
