# Splat-Kamera

iPhone-App zum Fotografieren für Gaussian Splatting. Für iPhone 18 Pro Max und iPhone 15 Pro Max ab iOS 27. Die Kamera muss auf jedem Gerät geprüft werden.

- **Zeigt im Raum, wo schon fotografiert wurde:** kleine Kamerapyramiden an jeder Aufnahmestelle, dazu eine Karte und farbige Flächen (rot = noch kein Foto, gelb = zu wenig, grün = gut).
- **Merkt sich Kameraeinstellungen je Umgebung.** Einmal einmessen und die Zielwerte für Weißabgleich, ISO, Verschlusszeit, Blende, Fokus und Objektiv als Profil speichern.
- **Nur 48 MP** ist bei jeder neuen Aufnahme eingeschaltet, auch bei **Scan ergänzen**. Auf dem 15 Pro Max kommt dafür nur die Hauptkamera (1x) infrage. Die App prüft vorab die verfügbaren Objektive und nach dem Foto die von iOS gemeldete RAW-Größe. Ob 48 MP und feste Werte zusammen möglich sind, muss auf dem Gerät getestet werden.
- **Sagt, was zu tun ist:** Objektiv, quer oder hochkant, wie weit bis zum nächsten Foto, zu weit weg, nur gedreht, Motiv außerhalb der Schärfe.

## Automatisch fotografieren

**Auto** ist im Sucher vorgewählt, auch bei **RAW 48 MP**. Die Kamera wartet auf **Start**. Das erste Foto entsteht, sobald der Standort erkannt ist und die Kamera ruhig genug ist. Bei einem fortgesetzten Projekt zählt der Abstand zum letzten Bild des Abschnitts.

- Langsam um das Motiv gehen. Die Zentimeteranzeige richtet sich nach Entfernung, Objektiv und Bewegungsrichtung. Ziel sind etwa 80 % Überlappung. Drehen am selben Ort und bloßes Warten lösen kein weiteres Bild aus.
- Bei **Kurz ruhig halten** kurz stehen bleiben. Beim RAW-Foto bis zur Rückkehr des Suchers warten. Die Ortung pausiert für jedes Bild. Wer zu schnell weitergeht, riskiert Lücken und unsichere Fotopositionen. Ohne fertige Raumkarte kann ein Foto bei stabiler Ortung trotzdem gespeichert werden.
- **Pause** hält die Automatik an. Bereits ausgelöste Bilder werden fertig gespeichert. Die Lautstärketasten bedienen dieselbe Funktion. Nach Galerie, Karte, Einstellungen oder App-Wechsel mit **Weiter** fortsetzen.
- **Einzelbild** erlaubt jederzeit ein Foto von Hand. Für mehrere RAW-Fotos am selben Standort unter **Mehr** die Serie wählen. Die Automatik ist dann aus.

## Volle Auflösung

Mit **Nur 48 MP** zählen ausschließlich DNGs mit mindestens 48 Millionen Pixeln zur Serie. Zu kleine oder unklare Dateien bleiben im Projekt unter `Abweichungen/`. Sie erhalten keine Bildnummer und gehen weder in die Abdeckung noch in den Export der Kamerapositionen ein. Das Projekt-ZIP enthält auch diese Originale. Es wird nichts hochgerechnet. Bei älteren Projekten gilt die Vorgabe beim Fortsetzen für neue Bilder. Die bisherigen Fotos bleiben unverändert.

Der Kameratest prüft Auflösung und feste Belichtung getrennt. Bei 48 MP hat die Auflösung Vorrang. Ohne bestätigten Kameratest startet das 15 Pro Max mit der 48-MP-Variante, bei der iOS die Belichtung anpassen darf. Weicht die Belichtung ab, wird das Bild markiert. Lehnt iOS die Einstellung ab oder liefert keine Datei, versucht die App bei geeigneten Kamerafehlern einmal die andere 48-MP-Variante. Bei einer gelieferten, aber zu kleinen Datei erfolgt ein weiterer Versuch erst beim nächsten Auslösen.

## Wo ist mein Foto?

Im Sucher auf das letzte Bild neben dem Auslöser tippen. Die Zahl darauf zählt die Fotos der ganzen Serie. In der Galerie steht, wie viele Originaldateien vorhanden und lesbar sind. Die App prüft die Dateigröße und den Zugriff, nicht alle Bilddaten. Eine fehlende oder leere Datei wird auch dann markiert, wenn noch ein Vorschaubild da ist. Über **Fertig** geht es zurück zur Kamera. In der Auswertung öffnet **Fotos im Projekt** dieselbe Galerie. **Letztes Foto löschen** liegt unter **Mehr**.

**Foto gespeichert** erscheint erst nach dem Schreiben von Bild und Fotoliste. Während die Kamera arbeitet, zeigt die App den aktuellen Schritt und lässt sich über das Kreuz erst danach schließen. Ohne brauchbare Raumkarte bleibt das RAW-Foto erhalten, sein Standort bleibt unsicher.

Die Originale liegen in **Dateien → Auf meinem iPhone → Splat-Kamera → Projektordner**, getrennt von der Fotos-App. Die Auswertung zeigt auch separat gespeicherte Dateien und Originale ohne Eintrag in der Fotoliste. Ordner mit unlesbarer Fotoliste lassen sich zur Prüfung öffnen. Fehlende Standorte werden nicht ergänzt.

Bei einem Fehler bleibt die Meldung bis zum nächsten Versuch im Sucher. Die letzten 40 Versuche stehen lokal in „Aufnahmeprotokoll.txt“ im Projektordner. Die Datei enthält die Kameraschritte und Fehlermeldungen. Beim Teilen des ganzen Ordners oder ZIPs ist sie enthalten.

## Zwei Aufnahmearten

Wer kleinere Bilder ausdrücklich zulassen möchte, kann **Nur 48 MP** vor Projektstart ausschalten. Erst dann ist der Rundgang auswählbar.

| | Rundgang | RAW |
|---|---|---|
| Bild | JPG, 12 MP | DNG, bis 48 MP |
| Objektiv | nur 1x | 0,5x, 1x, 4x oder 5x je Gerät |
| Position | von ARKit je Foto gemessen | geschätzt (letzter Stand + Lagesensor) |
| Auslösen | automatisch oder einzeln | automatisch oder einzeln, Ortung pausiert je Foto |
| Geeignet für | Hallen, Außenbereiche, Personen, viele Fotos | Räume, Objekte, Fahrzeuge, Details, Scans ergänzen |

Grund für die Trennung: ARKit liefert die Raumposition, gibt aber kein RAW, keine 48 MP und kein anderes Objektiv frei.

## Empfehlungen in der App

| Motiv | Objektiv | Haltung |
|---|---|---|
| Scan ergänzen | 1x am 15 Pro Max, sonst auch 0,5x bei 48 MP | quer, bei 1x mehr Abstand, durchgehend dasselbe Objektiv |
| Raum | 1x oder 0,5x bei 48 MP | quer, sehr nah an der Wand hochkant |
| Flur, Treppe, WC | 1x oder 0,5x bei 48 MP | hochkant |
| Halle, Außenbereich, Fahrzeug | 1x | quer |
| Fassade, Person | 1x | hochkant |
| Objekt, Detail | 1x | lange Seite entlang des Motivs |

2x, 8x und 24 MP fehlen absichtlich: Das sind Ausschnitte oder verrechnete Bilder.

## Ablauf

1. Beim ersten Mal unter **Einstellungen → Kameratest** prüfen lassen, welches RAW-Format auf diesem Gerät die festen Werte einhält.
2. **Neue Aufnahme** öffnen und das Motiv wählen. Bei gleichem Licht ein gespeichertes Umgebungsprofil wählen. Den Fokus nur bei gleichem Abstand übernehmen.
3. Ohne Profil das Licht wählen und fünf Sekunden über das Motiv schwenken. Beim ersten Bild stellt die App scharf. Unter **Mehr → Umgebungsprofil speichern** einen Namen vergeben. Die Profile liegen getrennt von den Fotos auf dem Gerät.
4. Unter **Auto** einmal **Start** drücken und den Hinweisen im Sucher folgen. Für einzelne Fotos **Einzelbild** wählen. Die Speicherbestätigung und die Rückkehr des Suchers abwarten.
5. In der Auswertung **Posen-Dateien erzeugen** und den Projektordner kopieren (USB oder „Dateien“ → „Auf meinem iPhone“ → „Splat-Kamera“).
6. Am PC die DNGs einheitlich entwickeln:

   ```
   pip install rawpy pillow numpy
   python werkzeuge/entwickeln.py <Projektordner>
   ```

   Für zusätzliche Detailaufnahmen die JPGs aus einer Serie in voller Größe verwenden. Dafür das Skript ohne `--breite` aufrufen. Bei einer 48-MP-Serie prüft es dann auch die Größe schon vorhandener Ausgaben. Falls sie kleiner sind, mit `--ausgabe Bilder-neu` in einen frischen Ordner entwickeln.

   Für 16-Bit-TIFF zusätzlich `pip install tifffile` und dann `python werkzeuge/entwickeln.py <Projektordner> --tiff`. Mit `--breite 4032` die lange Bildseite begrenzen. Die angepassten Posen stehen unter `export-angepasst/`. Bei einem separaten Bildordner mit `--ausgabe` werden auch die Rundgang-JPGs dorthin kopiert. Die DNGs bleiben unverändert.

## Vorgaben anpassen

Das Livebild bleibt beim Wählen einer Vorlage und beim Einstellen der Kamera sichtbar. Im Querformat stehen die Regler daneben. Die Vorschau zeigt das gewählte Objektiv. Ohne Profil nimmt die App eine kurze Lichtprobe. Beim Verstellen der Regler bleibt diese Probe gleich. Mit dem runden Pfeil kannst du am neuen Standort erneut messen. Für die Fotos folgt beim Start die vollständige Messung.

**Übernehmen** behält die Änderungen für das Projekt. **Abbrechen** verwirft den Entwurf. Während der Aufnahme pausiert die Raumverfolgung für die Vorschau unter **Mehr**. Bleib bis zur Rückkehr des Suchers am selben Ort. Die Vorschau speichert kein Foto. Helligkeit und Farben eines später entwickelten RAW-Fotos können abweichen.

- Unter **Neue Aufnahme → Deine Kamera** das Objektiv auswählen. Die Empfehlung darunter berücksichtigt die Auswahl bei 48 MP. Für **Scan ergänzen** bleibt das Objektiv bei 48 MP ab dem ersten Bild gleich.
- **Kamerawerte anpassen** öffnet die Einstellungen für das gewählte Objektiv. ISO, Verschlusszeit, Farbtemperatur, Tönung und Fokus einzeln einstellen. Eine feste Blende wird nur angezeigt. Bei verstellbarer Blende bietet die App den vom Gerät gemeldeten Bereich an.
- Werte ohne eigene Vorgabe stammen aus dem Profil oder der Lichtmessung. Vor dem Start kann jedes Objektiv separat angepasst werden. **Zurücksetzen → Übernehmen** holt seine Vorgaben zurück. Das gespeicherte Profil bleibt unverändert.
- Auch beim Einmessen und während der Aufnahme unter **Mehr** kannst du die Werte anpassen. Bei RAW prüft die Kamera sie beim nächsten Foto. Falls das Gerät eine Kombination ablehnt oder die Datei andere Werte enthält, zeigt die App einen Hinweis.
- Bei einer laufenden Serie möglichst bei einem Objektiv und einer Einstellung bleiben. Ändert sich nach einem Foto ein Wert, entsteht für weitere Fotos dieses Objektivs ein neuer Bilderordner. Die bisherigen Dateien bleiben erhalten.

## Nach der Aufnahme

Beim Schließen einer neuen Aufnahme mit Fotos öffnet sich die Auswertung. Dort stehen die Anzahl der RAW- und JPG-Dateien, die gemeldeten Auflösungen und die verwendeten Objektive. Die Karte und die Vorschläge zum Nachholen beziehen sich auf den aktuellen Abschnitt. Ein Tipp auf eine Fotonummer zeigt das Bild und seinen Standort.

Für den Bildimport am PC den ganzen Projektordner übertragen. RAW mit dem obigen Befehl ohne `--tiff` in voller Auflösung als JPG entwickeln. Bei reinen Rundgängen entfällt dieser Schritt. Zum Import die Bilder aus `bilder/` verwenden. Die Dateien in `vorschau/` sind verkleinert. Die LiDAR-Karte dient der Aufnahmehilfe. Ein fertiges 3D-Modell entsteht erst am PC.

## Abdeckung prüfen

- **Fläche** zeigt, wie viel der bisher von LiDAR erkannten Oberfläche im aktuellen Abschnitt auf brauchbaren Fotos liegt. Eine Stelle zählt auch nach vielen Bildern nur einmal. Die Quadratmeter sind grob geschätzt und umfassen z. B. auch Wände und Möbel. Eine verdeckte Rückseite fehlt in der Rechnung. Beim Weitergehen kann die erkannte Fläche wachsen.
- Die farbigen Felder liegen im Sucher auf dem Motiv. Rot bedeutet, dass noch ein Foto fehlt. Gelb bedeutet, dass es Fotos gibt, aber noch Blickwinkel fehlen. Für Grün braucht es fünf Fotos, davon drei Richtungen mit mindestens 5° Abstand voneinander. Zwei Richtungen müssen mindestens 15° auseinanderliegen. Außerdem müssen an dieser Stelle übereinstimmende Bilddetails aus zwei brauchbaren Fotos vorliegen. Bereits vorhandene Flächen aus älteren Projekten bleiben ohne Bildnachweis höchstens gelb. Oben zwischen **Alle**, **Lücken** und **Aus** wechseln. Auf den Fotos bleiben die Markierungen unsichtbar.
- Auf **Fläche** tippen, um die Karte mit den Standorten zu öffnen. Darunter steht die geschätzte Fläche je Farbe. Die automatische Aufnahme pausiert dabei. In der Auswertung zeigt ein Tipp auf eine Fotonummer den Standort und die Angaben zum Foto.
- Optional bei Objekt, Fahrzeug und Person die Mitte mit dem Fadenkreuz anpeilen und unter **Mehr → Nur das Motiv markieren** eingrenzen. Boden und Hintergrund können die Schätzung beeinflussen. Über **Mitte neu setzen** die Auswahl ändern oder mit **Alle Flächen anzeigen** wieder aufheben. Die Ringe in der Karte zeigen zusätzlich belegte Blickrichtungen in drei Höhen.
- Fotos zählen nur dort zur Fläche, wo eine passende Tiefenmessung vorliegt. Bei 0,5x bleibt deshalb der zusätzliche Bildrand ungeprüft. Alte Karten können frühere Randtreffer enthalten, die sich nachträglich nicht trennen lassen.
- Fotos mit Verwacklungswarnung, unsicherer Ortung oder zu großem Abstand zum Schärfebereich zählen für neue Aufnahmen nicht mit. Bei RAW-Serien zählt nur die erste Aufnahme am Standort. Während des RAW-Fotos pausiert die Tiefenmessung.

## Fotos überprüfen

- Nach dem Speichern vergleicht die App das neue Foto mit bis zu drei vorherigen Fotos desselben Abschnitts. Sie nutzt aufrechte Vorschauen auf dem iPhone. Es werden keine Bilder hochgeladen. Die RAW-Originale bleiben unverändert.
- Ab sechs zusammenpassenden Details verbindet die App zwei Bilder. Ein Tipp auf ein Foto zeigt die Anzahl der Details und die Nummer des besten Vergleichsbilds. Das ist keine Prozentangabe zur Überlappung. Für grüne Flächen müssen die Details in beiden Fotos zu derselben LiDAR-Messstelle passen. Die geschätzten Kamerapositionen bleiben unverändert.
- Bei **Mehr Überlappung** einen kleineren Schritt machen und Teile des letzten Motivs mit aufnehmen. Glatte oder sich wiederholende Flächen, fehlende Vorschauen und große Wechsel des Blickwinkels können den Vergleich verhindern. Der Sucher zeigt dann keine Bestätigung. Auch ein Foto ohne Treffer bleibt gespeichert.

- Die App prüft die Kanten im verkleinerten Rundgang-JPG. Bei RAW prüft sie die mitgelieferte Vorschau. Die volle Schärfe einer 48-MP-Datei lässt sich daran nicht beurteilen. Ohne klare Kanten oder Vorschau bleibt das Ergebnis offen.
- Bei RAW bis zur Rückkehr des Kamerabilds ruhig halten. Die App prüft Bewegung und Drehung sowie die Position nach dem Wechsel. Sie warnt auch bei fehlender Karte, alten Messungen und weiteren Fotos einer Serie. Ein Hinweis bedeutet, dass der geschätzte Standort abweichen kann.
- Ein RAW-Foto zählt erst nach der Wiedererkennung zur Abdeckung. Bei Unschärfe oder unsicherer Position bleibt die Stelle offen. Die Fotos bleiben gespeichert und im Export. Die Automatik im Rundgang pausiert bei einem für die Abdeckung ungeeigneten Bild.
- In der Auswertung **Fotos im Projekt → Nur markierte Fotos** wählen und auf ein Foto tippen. Dort stehen der Grund und das Ergebnis der Schärfeprüfung.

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
