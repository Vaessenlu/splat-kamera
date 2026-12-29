import ScanCore
import SwiftUI

/// Einmal je Projekt: Licht messen, danach bleibt alles fest.
struct MeterView: View {
    var model: CaptureModel
    var close: () -> Void
    @State private var light: LightKind = .lamps

    var body: some View {
        VStack {
            HStack {
                Button("Schließen", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly).font(.headline).foregroundStyle(.white)
                    .frame(width: 44, height: 44).background(.black.opacity(0.55), in: .circle)
                Spacer()
            }
            Spacer()
            ViewThatFits(in: .vertical) {
                card.fixedSize(horizontal: false, vertical: true)
                ScrollView { card }
            }
        }
        .padding(14)
        .onAppear { light = model.session.light }
        .cameraEditor(model, light: light)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let p = model.meterProgress {
                Text(model.meteringGrey ? "Graukarte ruhig in der Bildmitte halten" : "Langsam über das ganze Motiv schwenken").font(.headline)
                ProgressView(value: p)
            } else if let r = model.lock, model.applied != nil {
                Label("Belichtung eingestellt", systemImage: "slider.horizontal.3").font(.headline).foregroundStyle(Theme.accent)
                Text("\(Theme.shutter(r.time)) · ISO \(Int(r.iso.rounded())) · \(Theme.aperture(r.aperture)) · \(Int(r.temperature.rounded())) K")
                    .font(.title3.weight(.semibold).monospacedDigit())
                ForEach(model.meterNotes, id: \.self) {
                    Label(Theme.note($0), systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(.yellow)
                }
                CurrentCameraButton(model: model)
                HStack {
                    Button("Noch einmal") { model.remeter() }.buttonStyle(.bordered)
                    Button("Graukarte") { model.measure(light: light, greyCard: true) }.buttonStyle(.bordered)
                    Spacer()
                    Button("Weiter") { model.finishMetering() }.buttonStyle(.borderedProminent).foregroundStyle(.black)
                }
                .disabled(model.busy)
                Text("Graukarte: Karte in die Bildmitte halten und antippen. Nur nötig, wenn die Farben exakt stimmen müssen.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("Licht einmessen").font(.headline)
                Text("Tippe auf „Einmessen“ und schwenke fünf Sekunden über das Motiv. Die App speichert die Werte und prüft die Belichtung nach jedem Foto.")
                    .font(.subheadline).foregroundStyle(.secondary)
                CurrentCameraButton(model: model)
                Picker("Licht", selection: $light) { ForEach(LightKind.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                Button { model.measure(light: light, greyCard: false) } label: { Text("Einmessen").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).controlSize(.large).foregroundStyle(.black).disabled(model.busy)
            }
            if let t = model.toast { Text(t.text).font(.subheadline).foregroundStyle(Theme.color(t.level)) }
        }
        .padding(18)
        .frame(maxWidth: 460, alignment: .leading)
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
    }
}
