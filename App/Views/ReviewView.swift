import ScanCore
import SwiftUI

struct ReviewView: View {
    var project: Project
    var capture: () -> Void
    @State private var coverage: SurfaceCoverage?
    @State private var working = false
    @State private var status: String?
    @State private var zip: URL?

    private var s: ScanSession { project.session }

    var body: some View {
        List {
            Section {
                SceneMapView(photos: s.activePhotos, current: nil, ring: s.ring, surface: surface, interactive: true)
                    .frame(height: 300)
                    .listRowInsets(EdgeInsets())
                    .overlay { if s.photos.isEmpty { Text("Noch keine Fotos").foregroundStyle(.secondary) } }
                Button("Weiter aufnehmen", systemImage: "camera.fill", action: capture).disabled(working)
            } footer: {
                Text("Ziehen zum Drehen, zwei Finger zum Vergrößern. Grün: exakte Position, blau: geschätzt (RAW), orange: bitte prüfen.")
            }
            overview
            Section {
                ForEach(groups, id: \.name) { LabeledContent($0.name, value: "\($0.count)") }
            } header: { Text("Bilderordner") } footer: {
                Text("Je Ordner eine Kamera: gleiches Objektiv, gleiche Haltung, gleiche Einstellungen.")
            }
            share
            Section("Fotos") { grid }
        }
        .navigationTitle(s.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: s) { coverage = await DiskWriter.shared.loadCoverage(in: project.folder) }
        .onChange(of: s) { zip = nil; status = nil } // neue Fotos: altes ZIP verwerfen
    }

    private var overview: some View {
        Section("Übersicht") {
            LabeledContent("Fotos", value: "\(s.photos.count)")
            if let coverage, !coverage.patches.isEmpty {
                LabeledContent("Gut abgedeckte Fläche", value: percent(coverage.goodShare))
            }
            if let ring = s.ring {
                ForEach(0..<3, id: \.self) { b in
                    LabeledContent(["Ring unten", "Ring Mitte", "Ring oben"][b],
                                   value: "\(percent(ring.share(band: b))), größte Lücke \(Int(ring.largestGap(band: b)))°")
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
            ForEach(s.photos.reversed()) { p in
                Color.clear.aspectRatio(1, contentMode: .fit)
                    .overlay { Thumb(url: project.folder.appending(path: p.thumbnail)) }
                    .clipped()
                    .overlay(alignment: .bottomLeading) { Text("\(p.number)").font(.caption2.bold()).padding(3).background(.black.opacity(0.6)) }
                    .overlay { if !p.flags.isEmpty { Rectangle().stroke(.orange, lineWidth: 2) } }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(label(p))
            }
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 6, bottom: 6, trailing: 6))
    }

    private func label(_ p: PhotoRecord) -> String {
        p.flags.isEmpty ? "Foto \(p.number)" : "Foto \(p.number), bitte prüfen: " + p.flags.map(\.title).joined(separator: ", ")
    }

    private func percent(_ v: Double) -> String { v.formatted(.percent.precision(.fractionLength(0))) }

    private struct FlagCount { var flag: PhotoFlag; var count: Int }
    private var flagCounts: [FlagCount] {
        PhotoFlag.allCases.map { f in FlagCount(flag: f, count: s.photos.count { $0.flags.contains(f) }) }.filter { $0.count > 0 }
    }

    private struct Group { var name: String; var count: Int }
    private var groups: [Group] {
        Dictionary(grouping: s.photos, by: \.group).map { Group(name: $0.key, count: $0.value.count) }.sorted { $0.name < $1.name }
    }

    private var surface: [SurfaceCoverage.Patch] {
        guard let c = coverage else { return [] }
        let all = Array(c.patches.values)
        let step = max(1, all.count / 6000) // genug für die Ansicht, bleibt flüssig
        return stride(from: 0, to: all.count, by: step).map { all[$0] }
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
