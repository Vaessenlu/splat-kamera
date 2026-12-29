import ScanCore
import SwiftUI

struct SaveProfileButton: View {
    let session: ScanSession
    @Environment(ProjectStore.self) private var store
    @State private var showing = false
    @State private var name = ""
    @State private var error: String?

    private var profile: CameraProfile? { CameraProfile(name: name, session: session) }
    private var replacing: Bool {
        guard let profile else { return false }
        return store.profiles.contains { $0.name.localizedCaseInsensitiveCompare(profile.name) == .orderedSame }
    }

    var body: some View {
        Button("Umgebungsprofil speichern", systemImage: "bookmark") {
            name = ""
            error = nil
            showing = true
        }
        .disabled(session.device != DeviceInfo.model || session.lock(session.activeLens) == nil ||
                  Lens.available.contains { session.lock($0) == nil })
        .sheet(isPresented: $showing) {
            NavigationStack {
                Form {
                    Section {
                        TextField("z. B. Studio bei Tageslicht", text: $name)
                        if replacing { Text("Ein Profil mit diesem Namen gibt es schon. Beim Ersetzen bleiben deine Projekte unverändert.").foregroundStyle(.orange) }
                        if let error { Text(error).foregroundStyle(.orange) }
                    } header: { Text("Name") }
                    Section {
                        ProfileValues(mode: session.mode, lens: session.activeLens, light: session.light, lock: session.lock(session.activeLens), only48: session.requires48)
                    } footer: {
                        Text("Die App speichert die Werte für jedes Objektiv. Beim nächsten Projekt kannst du den Fokus übernehmen oder neu scharfstellen.")
                    }
                }
                .navigationTitle("Umgebungsprofil")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { showing = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(replacing ? "Ersetzen" : "Speichern") {
                            guard let profile else { return }
                            do {
                                try store.saveProfile(profile)
                                showing = false
                            } catch { self.error = error.localizedDescription }
                        }
                        .disabled(profile == nil)
                    }
                }
            }
        }
    }
}

struct ProfileSection: View {
    @Environment(ProjectStore.self) private var store
    @Binding var selection: UUID?
    @Binding var keepFocus: Bool
    let fullSizeLens: Lens?
    @State private var deleting = false
    @State private var error: String?

    private var profile: CameraProfile? { store.profiles.first { $0.id == selection } }

    var body: some View {
        Section {
            Picker("Umgebungsprofil", selection: $selection) {
                Text("Neu einmessen").tag(nil as UUID?)
                ForEach(store.profiles) { Text($0.name).tag(Optional($0.id)) }
            }
            .onChange(of: selection) { keepFocus = false; error = nil }
            if let p = profile {
                let lens = fullSizeLens ?? p.activeLens
                ProfileValues(mode: p.mode, lens: lens, light: p.light, lock: p.lock(lens), only48: fullSizeLens != nil)
                if p.hasFocus { Toggle("Fokus übernehmen", isOn: $keepFocus) }
                Button("Profil löschen", systemImage: "trash", role: .destructive) { deleting = true }
                    .confirmationDialog("Profil „\(p.name)“ löschen?", isPresented: $deleting, titleVisibility: .visible) {
                        Button("Profil löschen", role: .destructive) {
                            do {
                                try store.deleteProfile(p.id)
                                selection = nil
                                error = nil
                            } catch { self.error = error.localizedDescription }
                        }
                    } message: { Text("Deine Projekte behalten ihre Einstellungen.") }
                if let error { Text(error).foregroundStyle(.orange) }
            }
        } footer: {
            if profile != nil {
                Text("Bei gleichem Licht verwenden. Unter „Deine Kamera“ kannst du die Vorgaben für diese Aufnahme ändern.")
                Text(keepFocus ? "Nur bei gleichem Abstand übernehmen. Ohne gespeicherten Fokus stellt die App beim ersten Foto scharf." : "Die App stellt beim ersten Foto je Objektiv neu scharf.")
            }
        }
    }
}

private struct ProfileValues: View {
    let mode: CaptureMode
    let lens: Lens
    let light: LightKind
    let lock: LockRecord?
    let only48: Bool

    var body: some View {
        LabeledContent("Profilvorgabe", value: "\(only48 ? "RAW 48 MP" : RawCapability.title(mode, lens: lens)) · \(lens.deviceTitle)")
        if let r = lock {
            Text("\(Theme.shutter(r.time)) s · ISO \(Int(r.iso.rounded())) · \(Theme.aperture(r.aperture))")
                .monospacedDigit()
            LabeledContent(light.title, value: "\(Int(r.temperature.rounded())) K")
            if let z = r.focusDistance, r.lensPosition != nil {
                LabeledContent("Gespeicherter Fokus", value: "\(z.formatted(.number.precision(.fractionLength(1...2)))) m")
            }
        }
    }
}
