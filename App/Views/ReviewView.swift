import ScanCore
import SwiftUI

struct ReviewView: View {
    var project: Project
    var capture: () -> Void
    private let report: ProjectReview
    @State private var coverage: SurfaceCoverage?
    @State private var area = SurfaceArea()
    @State private var selection: PhotoRecord?
    @State private var working = false
    @State private var warningsOnly = false
    @State private var separateFiles: ProjectOriginals?
    @State private var fileCheckFailed = false
    @State private var status: String?
    @State private var zip: URL?

    private var s: ScanSession { project.session }

    init(project: Project, capture: @escaping () -> Void) {
        self.project = project
        self.capture = capture
        report = ProjectReview(project.session)
    }

    var body: some View {
        List {
            overview
            if let separateFiles, separateFiles.count > 0 {
                SeparateFilesSection(files: separateFiles, folder: project.folder)
            }
            if fileCheckFailed {
                Label("Weitere Dateien konnten nicht geprüft werden. Öffne den Projektordner in „Dateien“.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            if !report.active.isEmpty {
                CoverageView(area: area, ring: report.ring, current: nil)
            }
            nextSteps
            if !report.active.isEmpty {
                Section {
                    SceneMapView(photos: report.active, current: nil, ring: report.ring,
                                 surface: coverage?.mapPoints(in: report.ring) ?? [], interactive: true)
                        .frame(height: 280)
                        .listRowInsets(EdgeInsets())
                } header: { Text("Standorte · Abschnitt \(s.segment)") } footer: {
                    Text("Ziehen zum Drehen, zwei Finger zum Vergrößern. Grün zeigt gemessene Standorte, Blau geschätzte. Orange markierte Fotos bitte prüfen.")
                }
            }
            if !s.photos.isEmpty {
                Section {
                    DisclosureGroup("Bilderordner") {
                        ForEach(groups, id: \.name) { LabeledContent($0.name, value: "\($0.count)") }
                        Text("Ein Ordner pro Objektiv, Haltung und Einstellung. Der Export berücksichtigt unterschiedliche Bildmitten und Auflösungen.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            share
            Section("Fotos im Projekt") {
                if !report.warningCounts.isEmpty { Toggle("Nur markierte Fotos", isOn: $warningsOnly) }
                grid
            }
        }
        .navigationTitle(s.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: project) {
            let found = try? await DiskWriter.shared.inspectOriginals(in: project.folder, photos: s.photos)
            guard !Task.isCancelled else { return }
            if found != separateFiles { zip = nil }
            separateFiles = found
            fileCheckFailed = found == nil
        }
        .task(id: s) {
            coverage = nil
            area = SurfaceArea()
            let loaded = await DiskWriter.shared.loadCoverage(in: project.folder)
            let ring = report.ring
            let estimate = await Task.detached { loaded?.area(in: ring) ?? .init() }.value
            if !Task.isCancelled { coverage = loaded; area = estimate }
        }
        .onChange(of: s) { zip = nil; status = nil; warningsOnly = false } // neue Fotos: altes ZIP verwerfen
        .sheet(item: $selection) { photo in
            NavigationStack {
                List {
                    Thumb(url: project.folder.appending(path: photo.thumbnail))
                        .aspectRatio(photo.orientation == .landscape ? 4.0 / 3 : 3.0 / 4, contentMode: .fit)
                        .frame(maxHeight: 240).clipped()
                    Section {
                        SceneMapView(photos: s.photos.filter { $0.segment == photo.segment }, current: photo.pose,
                                     currentLens: photo.lens, ring: photo.segment == s.segment ? report.ring : nil,
                                     surface: photo.segment == s.segment ? (coverage?.mapPoints(in: report.ring) ?? []) : [],
                                     interactive: true)
                            .frame(height: 270).listRowInsets(EdgeInsets())
                    } footer: {
                        Text("Weiß zeigt Standort und Blickrichtung von Foto \(photo.number) in Abschnitt \(photo.segment).")
                        if photo.segment != s.segment { Text("Die Flächen sind nur für den aktuellen Abschnitt gespeichert.") }
                    }
                    LabeledContent("Standort", value: photo.poseIsExact ? "Gemessen" : "Geschätzt")
                    if let issue = photo.rawPositionIssue {
                        Label(issue.title, systemImage: "location.slash").foregroundStyle(.orange)
                    }
                    if let check = photo.sharpness {
                        Label(check.title, systemImage: "viewfinder")
                            .foregroundStyle(check.isBlurry ? Color.orange : Color.secondary)
                    }
                    if !photo.countsForCoverage {
                        Text("Dieses Foto bleibt im Projekt und zählt nicht zur Abdeckung.").font(.footnote)
                    }
                    LabeledContent(photo.lens.title(on: s.device), value: "\(photo.uprightIntrinsics.width) × \(photo.uprightIntrinsics.height)")
                    LabeledContent("Ziel", value: exposure(photo.wantedTime, photo.wantedISO, photo.wantedAperture))
                    LabeledContent("Datei", value: exposure(photo.time, photo.iso, photo.aperture))
                    ForEach(PhotoFlag.allCases.filter {
                        photo.reviewFlags.contains($0) && !($0 == .trackingLimited && photo.rawPositionIssue != nil)
                            && !($0 == .imageBlurry && photo.sharpness != nil)
                    }, id: \.self) {
                        Label($0.title, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                    }
                }
                .navigationTitle("Foto \(photo.number)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { selection = nil } } }
            }
        }
    }

    private func exposure(_ time: Double?, _ iso: Double?, _ aperture: Double?) -> String {
        let t = time.flatMap { $0 > 0 ? Theme.shutter($0) : nil } ?? "–"
        let i = iso.map { String(Int($0.rounded())) } ?? "–"
        return "\(t) · ISO \(i) · \(aperture.map(Theme.aperture) ?? "–")"
    }

    private var lensCounts: String {
        Lens.allCases.compactMap { lens -> String? in
            guard let count = report.lenses[lens] else { return nil }
            return "\(lens.title(on: s.device)) (\(count))"
        }.joined(separator: "   ·   ")
    }

    private var overview: some View {
        Section("Gesamtes Projekt") {
            VStack(alignment: .leading, spacing: 6) {
                Label(s.photos.count == 1 ? "1 Foto in Serie" : "\(s.photos.count) Fotos in Serie", systemImage: s.preset.symbol)
                    .font(.title2.bold())
                if !s.photos.isEmpty {
                    Text("\(report.raw) RAW · \(report.jpg) JPG · \(report.large) mit 48 MP")
                    Text("Objektive · \(lensCounts)").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .monospacedDigit()
            if !s.photos.isEmpty {
                DisclosureGroup {
                    ForEach(PhotoFlag.allCases, id: \.self) { flag in
                        if flag != .imageBlurry && flag != .trackingLimited, let count = report.warningCounts[flag] {
                            LabeledContent(flag.title, value: "\(count)").foregroundStyle(.orange)
                        }
                    }
                    if report.sharpnessOpen > 0 {
                        LabeledContent("Schärfe ungeklärt", value: "\(report.sharpnessOpen)")
                    }
                    Text("Ein Foto kann mehrere Hinweise haben. Bei RAW prüft die App nur die Vorschau. Die Bilder bleiben im Export.")
                        .font(.footnote).foregroundStyle(.secondary)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Bildprüfung")
                        Text("\(report.warningCounts[.imageBlurry, default: 0]) mit Unschärfeverdacht · \(report.warningCounts[.trackingLimited, default: 0]) mit unsicherem Standort")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var nextSteps: some View {
        Section {
            if report.active.isEmpty {
                Text("Noch keine Fotos in diesem Abschnitt.").foregroundStyle(.secondary)
            } else {
                LabeledContent("Für die Abdeckung geeignet", value: "\(report.eligible) von \(report.active.count)")
                    .monospacedDigit()
                nextGap
                if !report.retakes.isEmpty {
                    DisclosureGroup {
                        Text("Diese Bilder zählen nicht zur Abdeckung. Wiederhole die Ansicht, falls sie noch fehlt. Der Standort kann abweichen.")
                            .font(.footnote).foregroundStyle(.secondary)
                        ForEach(report.retakes) { photo in
                            Button { selection = photo } label: {
                                HStack(spacing: 10) {
                                    Thumb(url: project.folder.appending(path: photo.thumbnail))
                                        .frame(width: 48, height: 48).clipShape(.rect(cornerRadius: 6))
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("Foto \(photo.number) · \(photo.lens.title(on: s.device))")
                                        Text(reason(for: photo)).font(.footnote).foregroundStyle(.orange)
                                    }
                                }
                            }
                            .accessibilityHint("Foto und Standort anzeigen")
                        }
                    } label: {
                        Label("Zum Nachholen (\(report.retakes.count))", systemImage: "arrow.trianglehead.clockwise")
                            .foregroundStyle(.orange)
                    }
                }
            }
            Button("Weiter aufnehmen", systemImage: "camera.fill", action: capture).disabled(working)
        } header: {
            Text(s.segment > 1 ? "Aktueller Abschnitt \(s.segment)" : "Nächste Schritte")
        }
    }

    @ViewBuilder private var nextGap: some View {
        if let gap = report.gap {
            VStack(alignment: .leading, spacing: 6) {
                Label(["Unterer Ring", "Mittlerer Ring", "Oberer Ring"][gap.band], systemImage: "circle.dashed")
                    .font(.headline).foregroundStyle(.yellow)
                if gap.count == RingCoverage.sectors {
                    Text("Hier fehlt noch die ganze Runde.")
                } else {
                    Text(gap.count == 1 ? "Hier fehlt noch eine Blickrichtung." : "Hier fehlen \(gap.count) Blickrichtungen am Stück.")
                    if let before = gap.before, let after = gap.after {
                        HStack {
                            Text(before == after ? "Ab" : "Zwischen")
                            neighbour(before)
                            if before != after {
                                Text("und")
                                neighbour(after)
                            }
                        }
                        .buttonStyle(.borderless)
                        .font(.subheadline)
                    }
                }
            }
        } else if area.total > 0 {
            if area.missing > 0 {
                Label("Zuerst die rot markierten Flächen fotografieren.", systemImage: "viewfinder")
            } else if area.weak > 0 {
                Label("Gelbe Flächen von weiteren Seiten fotografieren.", systemImage: "viewfinder")
            } else {
                Label("Gemessene Flächen gut erfasst. Verdeckte Seiten prüfen.", systemImage: "checkmark.circle")
            }
        }
    }

    private func neighbour(_ number: Int) -> some View {
        Button("Foto \(number)") { selection = report.active.first { $0.number == number } }
    }

    private func reason(for photo: PhotoRecord) -> String {
        let flags = photo.reviewFlags
        if flags.contains(.imageBlurry) { return photo.sharpness?.title ?? PhotoFlag.imageBlurry.title }
        if flags.contains(.outOfFocusRange) { return PhotoFlag.outOfFocusRange.title }
        if flags.contains(.blurRisk) { return PhotoFlag.blurRisk.title }
        return photo.rawPositionIssue?.title ?? PhotoFlag.trackingLimited.title
    }

    private var share: some View {
        Section {
            Button("Posen-Dateien erzeugen", systemImage: "doc.badge.gearshape") { export() }.disabled(working || s.photos.isEmpty)
            Button("Ordner in „Dateien“ öffnen", systemImage: "folder") { openDocumentsFolder(project.folder) }
            if let zip { ShareLink("ZIP teilen", item: zip) }
            else { Button("Alles als ZIP packen", systemImage: "archivebox") { pack() }.disabled(working || (s.photos.isEmpty && (separateFiles?.count ?? 0) == 0)) }
            if working { ProgressView() }
            if let status { Text(status).font(.footnote).foregroundStyle(.secondary) }
        } header: { Text("Weitergeben") } footer: {
            Text("Den ganzen Projektordner per USB auf den PC kopieren. Du findest ihn unter „Dateien“ → „Auf meinem iPhone“ → „Splat-Kamera“.")
            if report.raw > 0 {
                Text("RAW am PC als JPG in voller Größe entwickeln. Für den Bildimport die Fotos aus „bilder“ nehmen. Die kleinen Vorschauen weglassen.")
            } else if report.jpg > 0 {
                Text("Die JPGs im Ordner „bilder“ sind schon aufrecht und bereit zum Import.")
            }
        }
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 4)], spacing: 4) {
            ForEach(s.photos.filter { !warningsOnly || !$0.reviewFlags.isEmpty }.reversed()) { p in
                Button { selection = p } label: {
                    Color.clear.aspectRatio(1, contentMode: .fit)
                    .overlay { Thumb(url: project.folder.appending(path: p.thumbnail)) }
                    .clipped()
                    .overlay(alignment: .bottomLeading) { Text("\(p.number)").font(.caption2.bold()).padding(3).background(.black.opacity(0.6)) }
                    .overlay { if !p.reviewFlags.isEmpty { Rectangle().stroke(.orange, lineWidth: 2) } }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(label(p))
                .accessibilityHint("Standort anzeigen")
            }
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
    }

    private func label(_ p: PhotoRecord) -> String {
        p.reviewFlags.isEmpty ? "Foto \(p.number)" : "Foto \(p.number), bitte prüfen. " + p.reviewFlags.map(\.title).joined(separator: ", ")
    }

    private struct Group { var name: String; var count: Int }
    private var groups: [Group] {
        Dictionary(grouping: s.photos, by: \.group).map { Group(name: $0.key, count: $0.value.count) }.sorted { $0.name < $1.name }
    }

    private func export() {
        working = true
        Task {
            do {
                try await DiskWriter.shared.export(s, coverage: coverage, in: project.folder)
                zip = nil
                status = "Im Ordner „export“ gespeichert: COLMAP, transforms.json und RealityScan-CSV."
            } catch { status = error.localizedDescription }
            working = false
        }
    }

    private func pack() {
        working = true
        let folder = project.folder
        Task {
            do { zip = try await makeZip(folder) } catch { status = error.localizedDescription }
            working = false
        }
    }
}

/// Keine Standorte ergänzen. Ein Tipp auf den Dateinamen öffnet den zugehörigen Ordner.
private struct SeparateFilesSection: View {
    let files: ProjectOriginals
    let folder: URL

    var body: some View {
        Section {
            if !files.deviations.isEmpty {
                fileList("Andere oder unbekannte Bildgröße", files.deviations)
            }
            if !files.unassigned.isEmpty {
                fileList("Ohne Eintrag in der Fotoliste", files.unassigned)
            }
        } header: {
            Label("Separat gespeichert · \(files.count)", systemImage: "folder")
                .foregroundStyle(.orange)
        } footer: {
            Text("Tippe auf einen Dateinamen, um den Ordner zu öffnen. Diese Dateien bleiben außerhalb der Serie und zählen nicht zur Abdeckung.")
        }
    }

    private func fileList(_ title: String, _ paths: [String]) -> some View {
        DisclosureGroup("\(title) (\(paths.count))") {
            ForEach(paths, id: \.self) { path in
                Button {
                    openDocumentsFolder(folder.appending(path: path).deletingLastPathComponent())
                } label: {
                    Label(path, systemImage: "folder")
                        .font(.footnote).multilineTextAlignment(.leading)
                }
                .accessibilityHint("Enthaltenden Ordner in Dateien öffnen")
            }
        }
    }
}

/// Auch wenn die Fotoliste fehlt, bleiben die Originale zugänglich.
struct UnindexedFolderView: View {
    let folder: URL
    @State private var files: ProjectOriginals?
    @State private var failed = false

    var body: some View {
        List {
            Text("Die Fotoliste fehlt oder ist nicht lesbar. Die Dateien bleiben unverändert.")
            Button("Projektordner öffnen", systemImage: "folder") { openDocumentsFolder(folder) }
            if let files {
                if files.count > 0 { SeparateFilesSection(files: files, folder: folder) }
                else { Text("Keine Originaldateien gefunden.") }
            } else if failed {
                Text("Der Ordner konnte nicht geprüft werden.").foregroundStyle(.orange)
            } else { ProgressView() }
        }
        .navigationTitle(folder.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: folder) {
            files = try? await DiskWriter.shared.inspectOriginals(in: folder, photos: [])
            failed = files == nil
        }
    }
}

@MainActor private func openDocumentsFolder(_ folder: URL) {
    guard var c = URLComponents(url: folder, resolvingAgainstBaseURL: false) else { return }
    c.scheme = "shareddocuments"
    if let url = c.url { UIApplication.shared.open(url) }
}

@concurrent private func makeZip(_ folder: URL) async throws -> URL {
    var outer: NSError?
    var result: Result<URL, any Error> = .failure(CocoaError(.fileWriteUnknown))
    NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &outer) { tmp in
        result = Result {
            let target = FileManager.default.temporaryDirectory.appending(path: folder.lastPathComponent + ".zip")
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: tmp, to: target)
            return target
        }
    }
    if let outer { throw outer }
    return try result.get()
}
