import ScanCore
import SwiftUI

struct ProjectListView: View {
    @Environment(ProjectStore.self) private var store
    @State private var creating = false
    @State private var path: [UUID] = []
    @State private var showReview: UUID?
    @State private var capturing: Project?
    @State private var deleting: Project?

    var body: some View {
        @Bindable var store = store
        NavigationStack(path: $path) {
            List {
                ForEach(store.projects) { p in
                    NavigationLink(value: p.id) { ProjectRow(project: p) }
                        .swipeActions { Button("Löschen", systemImage: "trash") { deleting = p }.tint(.red) }
                }
                if !store.foldersWithoutSession.isEmpty {
                    Section("Ordner ohne lesbare Fotoliste") {
                        ForEach(store.foldersWithoutSession, id: \.self) { folder in
                            NavigationLink {
                                UnindexedFolderView(folder: folder)
                            } label: {
                                Label(folder.lastPathComponent, systemImage: "folder.badge.questionmark")
                            }
                        }
                    }
                }
            }
            .overlay {
                if store.projects.isEmpty && store.foldersWithoutSession.isEmpty {
                    ContentUnavailableView {
                        Label("Noch keine Aufnahme", systemImage: "camera.viewfinder")
                    } description: {
                        Text("Wähle dein Motiv. Du kannst den Vorschlag übernehmen oder Objektiv und Kamerawerte selbst einstellen.")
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
                NewProjectView { project in
                    showReview = project.id
                    capturing = project
                }
            }
            .confirmationDialog("Projekt mit allen Fotos löschen?", isPresented: .init(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
                Button("Endgültig löschen", role: .destructive) { if let d = deleting { store.delete(d) } }
            }
            .alert("Fehler", isPresented: .init(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {} message: { Text(store.message ?? "") }
        }
        .fullScreenCover(item: $capturing, onDismiss: {
            guard let id = showReview else { return }
            showReview = nil
            if let p = store.projects.first(where: { $0.id == id }), path.last != id,
               !p.session.photos.isEmpty || p.separateFileCount > 0 {
                path = [id]
            }
        }) { CaptureView(project: $0) }
        .onAppear { store.reload() }
    }
}

struct ProjectRow: View {
    var project: Project
    @State private var separateCount = 0
    @State private var checkFailed = false

    var body: some View {
        let count = project.session.photos.count
        let total = count == 1 ? "1 Foto" : "\(count) Fotos"
        HStack(spacing: 12) {
            Group {
                if let last = project.session.photos.last {
                    GalleryThumbnail(photo: last, folder: project.folder)
                } else {
                    Thumb(url: nil)
                }
            }
            .frame(width: 64, height: 64)
            .clipShape(.rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                Text(project.session.name).font(.headline)
                Label(project.session.preset.title, systemImage: project.session.preset.symbol).font(.subheadline).foregroundStyle(.secondary)
                if separateCount > 0 {
                    Text("\(total) in Serie · \(separateCount) separat")
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.orange)
                }
                if checkFailed { Text("Dateiprüfung fehlgeschlagen").font(.footnote).foregroundStyle(.orange) }
                Text((separateCount > 0 ? "" : total + " · ") + project.session.created.formatted(date: .abbreviated, time: .omitted))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .task(id: project) {
            let files = try? await DiskWriter.shared.inspectOriginals(in: project.folder, photos: project.session.photos)
            guard !Task.isCancelled else { return }
            separateCount = files?.count ?? 0
            checkFailed = files == nil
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
    @State private var only48 = true
    @State private var setup: CaptureSetup = {
        var initial = CaptureSetup(preset: .room)
        initial.prefer48(available: RawCapability.fullSizeLenses)
        return initial
    }()
    private var lenses: [Lens] { only48 ? RawCapability.fullSizeLenses : Lens.available }
    private var profile: CameraProfile? { store.profiles.first { $0.id == profileID } }

    @State private var preview = CaptureModel.SettingsPreview()
    @State private var editing = false
    @State private var leaving = false
    @State private var draft = ManualAdjustments()

    private var settings: PreviewSettings {
        PreviewSettings(lens: setup.activeLens, light: profile?.light ?? light, reference: reference,
                        edits: editing ? draft : setup.current)
    }

    private var reference: LockRecord? {
        guard var value = profile?.lock(setup.activeLens) else { return nil }
        if !keepFocus { value.lensPosition = nil; value.focusDistance = nil }
        return value
    }

    private var cameraChoice: some View {
        Section {
            Toggle("Nur 48 MP · RAW", isOn: $only48)
                .onChange(of: only48) {
                    if only48 { setup.prefer48(available: lenses) }
                }
            if !only48 {
                Picker("Aufnahmeart", selection: $setup.mode) {
                    Text("Rundgang").tag(CaptureMode.walk)
                    Text("RAW").tag(CaptureMode.raw)
                }.pickerStyle(.segmented)
            }
            if lenses.isEmpty {
                Text("Kein Objektiv mit 48 MP verfügbar.").foregroundStyle(.orange)
            } else if lenses.count == 1, let l = lenses.first {
                LabeledContent("Objektiv", value: l.deviceTitle)
            } else {
                Picker("Objektiv", selection: Binding(get: { setup.activeLens }, set: { setup.select($0) })) {
                    ForEach(lenses) { l in Text(l.deviceTitle).tag(l) }
                }.pickerStyle(.segmented)
            }
            Button(setup.current.isEmpty ? "Kamerawerte anpassen" : "Kamerawerte ändern", systemImage: "slider.horizontal.3") {
                draft = setup.current
                editing = true
            }
            .disabled(CameraLock.manualLimits(setup.activeLens) == nil)
            if let base = reference, let limits = CameraLock.manualLimits(setup.activeLens) {
                let r = setup.current.applying(to: base, limits: limits)
                Text("\(Theme.shutter(r.time)) · ISO \(Int(r.iso.rounded())) · \(Theme.aperture(r.aperture)) · \(Int(r.temperature.rounded())) K")
                    .font(.subheadline.monospacedDigit())
            }
            let changed = Lens.available.filter { setup.isEdited($0) }
            if !changed.isEmpty {
                Text("Eigene Werte für " + changed.map(\.deviceTitle).joined(separator: ", ")).font(.footnote).foregroundStyle(Theme.accent)
            }
        } header: {
            Text("Deine Kamera")
        } footer: {
            if only48 {
                if preset == .scanSupplement {
                    Text("Quer halten. Nach dem ersten Foto bleibt das Objektiv für diese Serie gleich.")
                }
                if lenses == [.wide] {
                    Text("Nur die Hauptkamera liefert hier 48 MP. Für mehr Bildausschnitt etwas zurückgehen.")
                }
                Text("Die App prüft jedes Foto. Kleinere Dateien bleiben separat im Ordner „Abweichungen“.")
            } else if setup.mode == .walk {
                Text("Rundgang nutzt 1x. Bei einem anderen Objektiv wechselt die App zu RAW.")
            } else {
                Text("\(RawCapability.title(.raw, lens: setup.activeLens)) als Ziel. Die Datei wird nach dem Foto geprüft.")
            }
            Text(profile == nil ? "Werte ohne eigene Vorgabe werden vor dem ersten Foto eingemessen." : "Die Änderungen gelten nur für diese Aufnahme.")
        }
    }

    var body: some View {
        NavigationStack {
            SettingsPane(preview: preview, settings: settings) {
                if editing, let limits = CameraLock.manualLimits(setup.activeLens) {
                    CameraAdjustmentsView(lens: setup.activeLens, limits: limits,
                                          base: reference ?? preview.basis, draft: $draft)
                } else {
                    projectForm
                }
            }
            .onChange(of: profileID) {
                setup = CaptureSetup(preset: preset, profile: profile)
                if only48 { setup.prefer48(available: lenses) }
            }
            .navigationTitle(editing ? "Kamera " + setup.activeLens.deviceTitle : "Neue Aufnahme")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") {
                        if editing { editing = false } else { finish(create: false) }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing ? "Übernehmen" : "Starten") {
                        if editing {
                            setup.set(draft)
                            editing = false
                        } else { finish(create: true) }
                    }
                    .disabled(!preview.ready || !lenses.contains(setup.activeLens))
                }
            }
            .disabled(leaving)
        }
        .interactiveDismissDisabled()
        .onDisappear { if !leaving { Task { await preview.stop() } } }
    }

    private func finish(create: Bool) {
        guard !leaving else { return }
        leaving = true
        Task {
            await preview.stop()
            guard create else { dismiss(); return }
            try? await Task.sleep(for: .milliseconds(150))
            do {
                let p = try store.create(name: name, preset: preset, light: light, profile: profile,
                                         keepFocus: keepFocus, setup: setup, only48: only48)
                dismiss()
                start(p)
            } catch { store.message = error.localizedDescription; dismiss() }
        }
    }

    private var projectForm: some View {
        Form {
            if !store.profiles.isEmpty {
                ProfileSection(selection: $profileID, keepFocus: $keepFocus, fullSizeLens: only48 ? setup.activeLens : nil)
            }
            Section("Was nimmst du auf?") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                    ForEach(Preset.allCases) { p in
                        Button {
                            guard preset != p else { return }
                            preset = p
                            light = p.defaultLight
                            if profile == nil {
                                setup.mode = p.defaultMode
                                setup.select(p.defaultLens)
                                if only48 { setup.prefer48(available: lenses) }
                            }
                        } label: {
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
            cameraChoice
            Section("Empfehlung für \(preset.title)") {
                let f = Advisor.framing(preset: preset, depth: nil, fullSizeLens: only48 ? setup.activeLens : nil)
                LabeledContent("Objektiv", value: f.lens.deviceTitle)
                LabeledContent("Haltung", value: f.orientation?.title ?? "entlang des Motivs")
                LabeledContent("Aufnahmeart", value: only48 ? "RAW 48 MP" : RawCapability.title(preset.defaultMode, lens: f.lens))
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
    }
}
