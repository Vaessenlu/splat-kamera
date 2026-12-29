import ScanCore
import SwiftUI

struct ProjectListView: View {
    @Environment(ProjectStore.self) private var store
    @State private var creating = false
    @State private var capturing: Project?
    @State private var deleting: Project?

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            List {
                ForEach(store.projects) { p in
                    NavigationLink(value: p.id) { ProjectRow(project: p) }
                        .swipeActions { Button("Löschen", systemImage: "trash") { deleting = p }.tint(.red) }
                }
            }
            .overlay {
                if store.projects.isEmpty {
                    ContentUnavailableView {
                        Label("Noch keine Aufnahme", systemImage: "camera.viewfinder")
                    } description: {
                        Text("Wähle dein Motiv. Objektiv, Belichtung, Weißabgleich und Fokus stellt die App selbst ein und hält sie fest.")
                    } actions: {
                        Button("Neue Aufnahme") { creating = true }.buttonStyle(.borderedProminent).foregroundStyle(.black)
                    }
                }
            }
            .navigationTitle("Splat-Kamera")
            .navigationDestination(for: UUID.self) { id in
                if let p = store.projects.first(where: { $0.id == id }) { ReviewView(project: p) { capturing = p } }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink { SettingsView() } label: { Label("Einstellungen", systemImage: "gearshape") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Neue Aufnahme", systemImage: "plus") { creating = true }
                }
            }
            .sheet(isPresented: $creating) {
                NewProjectView { capturing = $0 }
            }
            .confirmationDialog("Projekt mit allen Fotos löschen?", isPresented: .init(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("Endgültig löschen", role: .destructive) { if let d = deleting { store.delete(d) } }
            }
            .alert("Fehler", isPresented: .init(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {} message: { Text(store.message ?? "") }
        }
        .fullScreenCover(item: $capturing) { CaptureView(project: $0) }
        .onAppear { store.reload() }
    }
}

struct ProjectRow: View {
    var project: Project

    var body: some View {
        HStack(spacing: 12) {
            Thumb(url: project.session.photos.last.map { project.folder.appending(path: $0.thumbnail) })
                .frame(width: 64, height: 64)
                .clipShape(.rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                Text(project.session.name).font(.headline)
                Label(project.session.preset.title, systemImage: project.session.preset.symbol).font(.subheadline).foregroundStyle(.secondary)
                Text("\(project.session.photos.count) Fotos · \(project.session.created.formatted(date: .abbreviated, time: .omitted))")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

struct Thumb: View {
    var url: URL?
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            if let image { Image(uiImage: image).resizable().scaledToFill() } else { Image(systemName: "photo").foregroundStyle(.secondary) }
        }
        .task(id: url) {
            guard let url else { return }
            image = await UIImage(contentsOfFile: url.path)?.byPreparingThumbnail(ofSize: CGSize(width: 300, height: 300))
        }
        .accessibilityHidden(true)
    }
}

struct NewProjectView: View {
    var start: (Project) -> Void
    @Environment(ProjectStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var preset = Preset.room
    @State private var light = LightKind.lamps
    @State private var profileID: UUID?
    @State private var keepFocus = false
    private var profile: CameraProfile? { store.profiles.first { $0.id == profileID } }

    var body: some View {
        NavigationStack {
            Form {
                if !store.profiles.isEmpty {
                    ProfileSection(selection: $profileID, keepFocus: $keepFocus)
                }
                Section("Was nimmst du auf?") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                        ForEach(Preset.allCases) { p in
                            Button { preset = p; light = p.defaultLight } label: {
                                VStack(spacing: 6) {
                                    Image(systemName: p.symbol).font(.title2).frame(height: 28)
                                    Text(p.title).font(.caption.weight(.medium)).multilineTextAlignment(.center).lineLimit(2, reservesSpace: true)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(preset == p ? Theme.accent.opacity(0.25) : Color.white.opacity(0.06), in: .rect(cornerRadius: 12))
                                .overlay { if preset == p { RoundedRectangle(cornerRadius: 12).stroke(Theme.accent, lineWidth: 2) } }
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(preset == p ? .isSelected : [])
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10))
                }
                Section("Empfehlung") {
                    let f = Advisor.framing(preset: preset, depth: nil)
                    LabeledContent("Objektiv", value: f.lens.deviceTitle)
                    LabeledContent("Haltung", value: f.orientation?.title ?? "entlang des Motivs")
                    LabeledContent("Aufnahmeart", value: RawCapability.title(preset.defaultMode, lens: f.lens))
                    Text(preset.guide).font(.callout).foregroundStyle(.secondary)
                }
                if profile == nil {
                    Section {
                        Picker("Licht", selection: $light) { ForEach(LightKind.allCases, id: \.self) { Text($0.title).tag($0) } }
                            .pickerStyle(.segmented)
                    } header: { Text("Licht") } footer: {
                        Text(light == .daylight ? "Kurze Verschlusszeit gegen Verwackeln." : "1/100 s, damit Lampen keine Streifen im Bild erzeugen.")
                        if store.profiles.isEmpty { Text("Nach dem Einmessen kannst du unter „Mehr“ ein Umgebungsprofil speichern.") }
                    }
                }
                Section("Name") { TextField(preset.title, text: $name) }
                Section("Vorher prüfen") {
                    ForEach(Preset.checklist, id: \.self) { Label($0, systemImage: "checkmark").font(.callout) }
                }
            }
            .navigationTitle("Neue Aufnahme")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Starten") {
                        do {
                            let p = try store.create(name: name, preset: preset, light: light, profile: profile, keepFocus: keepFocus)
                            dismiss()
                            start(p)
                        } catch { store.message = error.localizedDescription; dismiss() }
                    }
                }
            }
        }
    }
}
