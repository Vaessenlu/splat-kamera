import ScanCore
import SwiftUI

/// Alle Änderungen bleiben bis zum Übernehmen im Entwurf dieses Objektivs.
struct CameraAdjustmentsView: View {
    let lens: Lens
    let limits: ManualLimits
    let base: LockRecord?
    let apply: (ManualAdjustments) -> Void
    @State private var draft: ManualAdjustments
    @Environment(\.dismiss) private var dismiss

    init(lens: Lens, limits: ManualLimits, base: LockRecord?, initial: ManualAdjustments,
         apply: @escaping (ManualAdjustments) -> Void) {
        self.lens = lens
        self.limits = limits
        self.base = base
        self.apply = apply
        _draft = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    adjustment("ISO", $draft.iso, base: base?.iso, fallback: 100, range: limits.iso, step: 1) {
                        $0.formatted(.number.precision(.fractionLength(0)))
                    }
                    shutterPicker
                    adjustment("Blende", $draft.aperture, base: base?.aperture, fallback: limits.aperture.lowerBound,
                               range: limits.aperture, step: 0.1, format: Theme.aperture)
                } header: {
                    Text("Belichtung")
                } footer: {
                    Text("Schalte nur die Werte ein, die du selbst festlegen möchtest. Die übrigen kommen aus dem Profil oder der Lichtmessung.")
                }

                Section("Weißabgleich") {
                    if limits.canBalance {
                        adjustment("Farbtemperatur", $draft.temperature, base: base?.temperature, fallback: 5500,
                                   range: 2500...9000, step: 50) {
                            $0.formatted(.number.precision(.fractionLength(0))) + " K"
                        }
                        adjustment("Tönung", $draft.tint, base: base?.tint, fallback: 0, range: -100...100, step: 1) {
                            $0.formatted(.number.precision(.fractionLength(0)).sign(strategy: .always(includingZero: false)))
                        }
                    } else {
                        Text("Dieses Objektiv lässt den Weißabgleich nicht von Hand einstellen.").foregroundStyle(.secondary)
                    }
                }

                focusSection

                Section {
                    Button("Zurücksetzen", systemImage: "arrow.counterclockwise") {
                        draft = ManualAdjustments()
                    }
                    .disabled(draft.isEmpty)
                } footer: {
                    Text("Stellt die Vorgaben für \(lens.deviceTitle) wieder her. Dein gespeichertes Profil bleibt erhalten.")
                }
            }
            .navigationTitle("Kamera \(lens.deviceTitle)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Übernehmen") {
                        apply(draft)
                        dismiss()
                    }
                }
            }
        }
    }

    @ViewBuilder private var shutterPicker: some View {
        let times = limits.shutterTimes
        if limits.time.lowerBound == limits.time.upperBound {
            LabeledContent("Verschlusszeit", value: shutter(limits.time.lowerBound) + " · fest")
        } else {
            Picker("Verschlusszeit", selection: $draft.time) {
                Text(base.map { "Vorgabe · " + shutter($0.time) } ?? "Vorgabe").tag(nil as Double?)
                if let time = draft.time, !times.contains(time) {
                    Text(shutter(time)).tag(Optional(time))
                }
                ForEach(times, id: \.self) { time in
                    Text(shutter(time)).tag(Optional(time))
                }
            }
            .pickerStyle(.menu)
            .monospacedDigit()
        }
    }

    private func shutter(_ value: Double) -> String {
        guard value.isFinite, value > 0 else { return "Vorgabe" }
        let digits = FloatingPointFormatStyle<Double>.number.grouping(.never).precision(.fractionLength(0...2))
        if value < 1 { return "1/" + (1 / value).formatted(digits) + " s" }
        return value.formatted(digits) + " s"
    }

    private enum Focus { case inherited, firstPhoto, manual }
    private var focus: Binding<Focus> {
        Binding {
            draft.refocus ? .firstPhoto : (draft.lensPosition == nil ? .inherited : .manual)
        } set: { choice in
            draft.refocus = choice == .firstPhoto
            draft.lensPosition = choice == .manual ? (draft.lensPosition ?? base?.lensPosition ?? 0.5) : nil
        }
    }

    private var focusSection: some View {
        Section {
            if limits.canFocus {
                Picker("Scharfstellen", selection: focus) {
                    Text("Vorgabe").tag(Focus.inherited)
                    Text("Beim ersten Foto").tag(Focus.firstPhoto)
                    Text("Manuell").tag(Focus.manual)
                }
                if focus.wrappedValue == .manual {
                    let position = value($draft.lensPosition, fallback: 0.5, range: 0...1)
                    VStack {
                        HStack {
                            Text("Nah")
                            Spacer()
                            Text(position.wrappedValue.formatted(.number.precision(.fractionLength(2)))).monospacedDigit()
                            Spacer()
                            Text("Fern")
                        }
                        .font(.subheadline)
                        Slider(value: position, in: 0...1, step: 0.01) { Text("Fokus von nah bis fern") }
                    }
                }
            } else {
                Text("Dieses Objektiv lässt sich nicht von Hand scharfstellen.").foregroundStyle(.secondary)
            }
        } header: {
            Text("Fokus")
        } footer: {
            if limits.canFocus {
                switch focus.wrappedValue {
                case .manual: Text("Die Zahl beschreibt die Stellung der Linse. Prüfe die Schärfe am Motiv.")
                case .firstPhoto: Text("Beim nächsten Foto stellt die Kamera einmal neu scharf.")
                case .inherited:
                    Text(base?.lensPosition == nil ? "Die Kamera stellt beim ersten Foto scharf." : "Die bisherige Schärfe bleibt eingestellt.")
                }
            }
        }
    }

    @ViewBuilder private func adjustment(_ name: String, _ field: Binding<Double?>, base: Double?, fallback: Double,
                                         range: ClosedRange<Double>, step: Double,
                                         format: @escaping (Double) -> String) -> some View {
        if range.lowerBound == range.upperBound {
            LabeledContent(name, value: format(range.lowerBound) + " · fest")
        } else {
            let number = value(field, fallback: base ?? fallback, range: range)
            let manual = Binding(get: { field.wrappedValue != nil }, set: { enabled in
                field.wrappedValue = enabled ? number.wrappedValue : nil
            })
            VStack(spacing: 8) {
                Toggle(isOn: manual) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name)
                        Text(manual.wrappedValue ? format(number.wrappedValue) : base.map { "Vorgabe · " + format($0) } ?? "Vorgabe")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(manual.wrappedValue ? Theme.accent : Color.secondary)
                    }
                }
                if manual.wrappedValue {
                    let increment = min(step, range.upperBound - range.lowerBound)
                    HStack {
                        Slider(value: number, in: range, step: increment) { Text(name) }
                            .accessibilityValue(format(number.wrappedValue))
                        Stepper(name, value: number, in: range, step: increment)
                            .labelsHidden()
                            .accessibilityValue(format(number.wrappedValue))
                    }
                }
            }
        }
    }

    private func value(_ field: Binding<Double?>, fallback: Double, range: ClosedRange<Double>) -> Binding<Double> {
        func bounded(_ v: Double) -> Double { min(max(v, range.lowerBound), range.upperBound) }
        return Binding(get: { bounded(field.wrappedValue ?? fallback) }, set: { field.wrappedValue = bounded($0) })
    }
}
