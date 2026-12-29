import ScanCore
import SwiftUI

struct SettingsView: View {
    @State private var tester = CameraTest()

    var body: some View {
        Form {
            Section {
                ForEach(Lens.available) { l in
                    LabeledContent(l.deviceTitle, value: RawCapability.tested(l)?.title ?? "nicht geprüft")
                }
                Button(tester.running ? "Test läuft …" : "Kameratest starten", systemImage: "checklist") { tester.start() }.disabled(tester.running)
                if tester.running { Button("Test abbrechen", role: .cancel) { tester.cancel() } }
                if tester.running { ProgressView(value: tester.progress) }
                ForEach(tester.lines, id: \.self) { Text($0).font(.footnote.monospaced()) }
            } header: { Text("RAW-Format je Objektiv") } footer: {
                Text("Der Test macht je Objektiv einige Fotos mit absichtlich verstellter Belichtung und prüft in den Dateien, ob 48 MP und feste Werte zusammen eingehalten werden. Telefon dafür bei normalem Raumlicht ruhig aufstellen. Nach jedem iOS-Update wiederholen.")
            }
            Section("Gut zu wissen") {
                Label("Rundgang: 12 MP mit exakter Position, nur 1x. ARKit gibt keine höhere Auflösung und kein RAW frei.", systemImage: "figure.walk")
                Label("RAW: Die Raumverfolgung pausiert für jedes Foto kurz. Die Position wird aus dem letzten Stand und dem Lagesensor geschätzt.", systemImage: "camera.aperture")
                Label("2x und 8x fehlen absichtlich: Das sind nur Ausschnitte mit 12 MP.", systemImage: "crop")
            }
            .font(.callout)
            Section("Gerät") {
                LabeledContent("Modell", value: DeviceInfo.model)
                LabeledContent("iOS", value: DeviceInfo.system)
                LabeledContent("Freier Speicher", value: "\(Int(DeviceInfo.freeGigabytes)) GB")
                LabeledContent("App-Version", value: "\(info("CFBundleShortVersionString")) (\(info("CFBundleVersion")))")
            }
        }
        .navigationTitle("Einstellungen")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(tester.running) // sonst liefe die Kamera weiter, während ARKit startet
        .onDisappear { tester.cancel() }
    }

    private func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "?" }
}
