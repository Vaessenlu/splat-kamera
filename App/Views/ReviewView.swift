import ScanCore
import SwiftUI

struct ReviewView: View {
    var project: Project
    var capture: () -> Void
    @State private var coverage: SurfaceCoverage?
    @State private var selection: PhotoRecord?
    @State private var working = false
    @State private var warningsOnly = false
    @State private var status: String?
    @State private var zip: URL?

    private var s: ScanSession { project.session }

    var body: some View {
        List {
            Section {
                SceneMapView(photos: s.activePhotos, current: nil, ring: s.ring, surface: coverage?.mapPoints(in: s.ring) ?? [], interactive: true)
                    .frame(height: 300)
                    .listRowInsets(EdgeInsets())
                    .overlay { if s.photos.isEmpty { Text("Noch keine Fotos").foregroundStyle(.secondary) } }
                Button("Weiter aufnehmen", systemImage: "camera.fill", action: capture).disabled(working)
            } footer: {
                Text("Ziehen zum Drehen, zwei Finger zum Vergrößern. Grün zeigt gemessene Standorte, Blau geschätzte. Orange markierte Fotos bitte prüfen.")
            }
            CoverageView(summary: coverage?.summary(in: s.ring) ?? .init(), ring: s.ring, current: nil)
            overview
            Section {
                ForEach(groups, id: \.name) { LabeledContent($0.name, value: "\($0.count)") }
            } header: { Text("Bilderordner") } footer: {
                Text("Ein Ordner pro Objektiv, Haltung und Einstellung. Der Export berücksichtigt unterschiedliche Bildmitten und Auflösungen.")
            }
            share
            Section("Fotos") {
                if !flagCounts.isEmpty { Toggle("Nur markierte Fotos", isOn: $warningsOnly) }
                grid
            }
        }
        .navigationTitle(s.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: s) { coverage = await DiskWriter.shared.loadCoverage(in: project.folder) }
        .onChange(of: s) { zip = nil; status = nil; warningsOnly = false } // neue Fotos: altes ZIP verwerfen
        .sheet(item: $selection) { photo in
            NavigationStack {
                List {
                    Thumb(url: project.folder.appending(path: photo.thumbnail))
                        .aspectRatio(photo.orientation == .landscape ? 4.0 / 3 : 3.0 / 4, contentMode: .fit)
                        .frame(maxHeight: 240).clipped()
                    Section {
                        SceneMapView(photos: s.photos.filter { $0.segment == photo.segment }, current: photo.pose,
                                     currentLens: photo.lens, ring: photo.segment == s.segment ? s.ring : nil,
                                     surface: photo.segment == s.segment ? (coverage?.mapPoints(in: s.ring) ?? []) : [],
                                     interactive: true)
                            .frame(height: 270).listRowInsets(EdgeInsets())
                    } footer: {
                        Text("Weiß zeigt Standort und Blickrichtung von Foto \(photo.number). Die Flächen zeigen die gemeinsame Abdeckung des Abschnitts.")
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
                    LabeledContent(photo.lens.deviceTitle, value: "\(photo.uprightIntrinsics.width) × \(photo.uprightIntrinsics.height)")
                    LabeledContent("Ziel", value: exposure(photo.wantedTime, photo.wantedISO, photo.wantedAperture))
                    LabeledContent("Datei", value: exposure(photo.time, photo.iso, photo.aperture))
                    ForEach(PhotoFlag.allCases.filter {
                        photo.flags.contains($0) && !($0 == .trackingLimited && photo.rawPositionIssue != nil)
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

    private var overview: some View {
        Section("Übersicht") {
            LabeledContent("Fotos", value: "\(s.photos.count)")
            if let ring = s.ring {
                ForEach(0..<3, id: \.self) { b in
                    LabeledContent("Größte Lücke " + ["unten", "mittig", "oben"][b],
                                   value: "\(Int(ring.largestGap(band: b)))°")
                }
            }
            ForEach(flagCounts, id: \.flag) { LabeledContent($0.flag.title, value: "\($0.count)").foregroundStyle(.orange) }
            if s.segment > 1 { LabeledContent("Abschnitte", value: "\(s.segment)") }
        }
    }

    private var share: some View {
        Section {
            Button("Posen-Dateien erzeugen", systemImage: "doc.badge.gearshape") { export() }.disabled(working || s.photos.isEmpty)
            Button("Ordner in „Dateien“ öffnen", systemImage: "folder") { openFolder() }
            if let zip { ShareLink("ZIP teilen", item: zip) }
            else { Button("Alles als ZIP packen", systemImage: "archivebox") { pack() }.disabled(working || s.photos.isEmpty) }
            if working { ProgressView() }
            if let status { Text(status).font(.footnote).foregroundStyle(.secondary) }
        } header: { Text("Weitergeben") } footer: {
            Text("Große RAW-Projekte am besten per USB-Kabel kopieren: Die Ordner liegen in „Dateien“ unter „Auf meinem iPhone“ → „Splat-Kamera“.")
        }
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 4)], spacing: 4) {
            ForEach(s.photos.filter { !warningsOnly || !$0.flags.isEmpty }.reversed()) { p in
                Button { selection = p } label: {
                    Color.clear.aspectRatio(1, contentMode: .fit)
                    .overlay { Thumb(url: project.folder.appending(path: p.thumbnail)) }
                    .clipped()
                    .overlay(alignment: .bottomLeading) { Text("\(p.number)").font(.caption2.bold()).padding(3).background(.black.opacity(0.6)) }
                    .overlay { if !p.flags.isEmpty { Rectangle().stroke(.orange, lineWidth: 2) } }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(label(p))
                .accessibilityHint("Standort anzeigen")
            }
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
    }

    private func label(_ p: PhotoRecord) -> String {
        p.flags.isEmpty ? "Foto \(p.number)" : "Foto \(p.number), bitte prüfen: " + p.flags.map(\.title).joined(separator: ", ")
    }

    private struct FlagCount { var flag: PhotoFlag; var count: Int }
    private var flagCounts: [FlagCount] {
        PhotoFlag.allCases.map { f in FlagCount(flag: f, count: s.photos.count { $0.flags.contains(f) }) }.filter { $0.count > 0 }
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

    private func openFolder() {
        guard var c = URLComponents(url: project.folder, resolvingAgainstBaseURL: false) else { return }
        c.scheme = "shareddocuments"
        if let u = c.url { UIApplication.shared.open(u) }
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
