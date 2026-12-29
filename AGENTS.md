# Anleitung für Codex, Claude und andere Agenten

Lies zuerst `README.md`. Sprache in App, Doku und Commits: Deutsch, kurz, mit echten Umlauten.

## Worum es geht

Fotografiert wird mit einem iPhone 18 Pro Max für Gaussian Splatting. Gewünscht ist:
sehen, wo im Raum schon fotografiert wurde; feste Kameraeinstellungen ohne Nachstellen; 48-MP-RAW; Hinweise zu Objektiv, Quer- und Hochformat.

## Aufbau

- `Packages/ScanCore` – reine Logik ohne Apple-Frameworks: Posen, Belichtungsplan, Abdeckung, Hinweise, Sitzungsformat, Export. **Neue Rechenlogik gehört hierher und bekommt einen Test.**
- `App/Model/CaptureModel.swift` – Ablaufsteuerung. Nur diese Klasse entscheidet, wem die Kamera gehört.
- `App/Camera` – `RawCamera` (eigene Kamerasitzung), `CameraLock` (feste Werte), `CameraTest` (Prüfung auf dem Gerät), `MotionTracker`.
- `App/AR` – `ARBridge` (ARKit), `SceneMarkers` (Anzeige im Raum).
- `werkzeuge/entwickeln.py` – entwickelt DNGs am PC mit einer gemeinsamen Einstellung.
- Die geprüften Quellen zu Kamera, ARKit, Blickwinkel und Bauen liegen im privaten Repo `splat-kamera-intern` unter `doku/recherche`. Vor Änderungen an der Kamera lesen. **Nichts daraus hierher kopieren: Dieses Repo ist öffentlich.**

## Prüfen

```
# Rechenteil, überall mit Docker
docker run --rm -v "$PWD/Packages/ScanCore:/w" -w /w swift:6.4.4 swift test --scratch-path /tmp/build
```

Die App selbst lässt sich nur auf macOS übersetzen: Push auf `main` baut sie in GitHub Actions. Das Repo ist öffentlich, damit sind die Build-Minuten kostenlos. Kamera und AR laufen nicht im Simulator; `-demo aufnahme|neu|auswertung|liste` zeigt die Oberfläche mit Beispieldaten.

## Regeln, die nicht verletzt werden dürfen

1. **ARKit und `AVCaptureSession` laufen nie gleichzeitig.** Reihenfolge: Weltkarte sichern, `pause()`, 150 ms warten, eigene Sitzung starten; zurück mit `initialWorldMap`.
2. Feste Belichtung gilt laut Apple nur mit `photoQualityPrioritization = .speed`. 48 MP mit festen Werten ist nicht von Apple dokumentiert, deshalb prüft die App jede Datei. **Nie „gesperrt“ behaupten, wenn die Datei abweicht.**
3. `.quality` nie mit RAW oder während ARKit verwenden (Absturz). Fotoeinstellungen nie wiederverwenden (Absturz). Werte vor dem Setzen auf den erlaubten Bereich begrenzen und `supportsExposureModeCustom` fragen (Absturz).
4. In `async`-Funktionen bei `setExposureModeCustom`, `setWhiteBalanceModeLocked`, `setFocusModeLocked` das Argument `completionHandler:` immer ausschreiben, sonst wählt Swift die `async`-Variante. Die Befehle wirken verzögert: `CameraLock.apply` wartet auf alle Rückmeldungen.
5. Nach Objektivwechsel, Neustart der Sitzung oder Unterbrechung misst iOS neu: feste Werte erneut setzen.
6. Weißabgleich-Verstärkungen gelten nur für eine Kamera. Zwischen Objektiven über Kelvin und Tönung umrechnen.
7. `activeFormat` nie selbst setzen; nur die Voreinstellung `.photo` liefert 48 MP.
8. ARFrames nicht aufbewahren, nur Werte daraus kopieren.
9. DNG-Pixel bleiben in Sensorlage. `clockwiseTurns` in `session.json` sagt, wie gedreht werden muss. Alle Exporte beziehen sich auf aufrechte Bilder. Beides nie mischen.
10. Fotos nie automatisch löschen, nur markieren.
11. `session.json` ist das maßgebliche Format. Neue Felder optional anlegen, damit alte Projekte lesbar bleiben.

12. Das Repo ist öffentlich: keine Kundennamen, persönlichen Daten, Zugangsdaten oder Herstellernamen von Scannern einchecken.

13. Hinweise und Abdeckung sind mit simulierten Rundgängen getestet (`AdvisorTests`). Bei Änderungen dort zuerst den Test erweitern.

## Noch offen (braucht das echte Gerät)

- Ergebnis des Kameratests (Protokoll liegt auf dem iPhone unter `Kameratest/`).
- Dauer und Zuverlässigkeit des Wechsels ARKit → RAW → ARKit.
- Ob ARKit eine feste Blende annimmt; sonst greift `plainFallback`.
- Genauigkeit der geschätzten RAW-Positionen gegenüber COLMAP.
- TestFlight-Upload, sobald ein Apple-Entwicklerkonto da ist.
