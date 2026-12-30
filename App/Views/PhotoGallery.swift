import ScanCore
import SwiftUI

/// Die Zahl beschreibt die Serie. Beim Öffnen der Galerie werden die Originale
/// separat geprüft, auch wenn zu einer fehlenden Datei noch eine Vorschau da ist.
struct GalleryButtonLabel: View {
    let session: ScanSession
    let folder: URL

    var body: some View {
        Color.black.opacity(0.6)
            .frame(width: 54, height: 54)
            .overlay {
                if let last = session.photos.last {
                    GalleryThumbnail(photo: last, folder: folder)
                } else {
                    Image(systemName: "photo.on.rectangle").foregroundStyle(.white)
                }
            }
            .clipShape(.rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.7)) }
            .overlay(alignment: .bottomTrailing) {
                Text("\(session.photos.count)")
                    .font(.caption.bold().monospacedDigit()).foregroundStyle(.black)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Theme.accent, in: .capsule)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(session.photos.count == 1 ? "Galerie öffnen, ein Foto" : "Galerie öffnen, \(session.photos.count) Fotos in der Serie")
    }
}

struct PhotoGallery: View {
    let session: ScanSession
    let folder: URL
    var coverage: SurfaceCoverage?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var originals: [UUID: OriginalStatus] = [:]
    @State private var warningsOnly = false

    var body: some View {
        NavigationStack {
            ScrollView {
                if session.photos.isEmpty {
                    ContentUnavailableView("Noch keine Fotos in der Serie", systemImage: "photo.on.rectangle")
                } else {
                    summary.padding(.horizontal).padding(.vertical, 8)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 4)], spacing: 4) {
                        ForEach(session.photos.reversed()) { photo in
                            if !warningsOnly || needsReview(photo) {
                                NavigationLink(value: photo) { tile(photo) }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("Foto \(photo.number). \(originals[photo.id]?.title ?? "")")
                                    .accessibilityHint("Vorschau, Prüfung und Standort zeigen")
                            }
                        }
                    }
                    .padding(.horizontal, 4)
                }
            }
            .navigationTitle("Fotos im Projekt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
            .navigationDestination(for: PhotoRecord.self) { photo in
                PhotoDetail(photo: photo, session: session, folder: folder, coverage: coverage)
            }
            .task(id: phase) {
                guard phase == .active else { return }
                let results = await GalleryReader.shared.inspect(session.photos, folder: folder)
                if !Task.isCancelled { originals = results }
            }
        }
    }

    private func needsReview(_ photo: PhotoRecord) -> Bool {
        if let comparison = photo.overlap, !comparison.connected, comparison != .first { return true }
        return !photo.reviewFlags.isEmpty || originals[photo.id]?.problem == true
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 8) {
            if originals.isEmpty {
                ProgressView("Prüfe Originale …")
            } else {
                let present = originals.values.count { $0 == .present }
                let issues = originals.values.contains { $0.problem }
                let title = session.photos.count == 1 ? originals.values.first?.title : nil
                Label(title ?? "\(present) von \(session.photos.count) Originalen vorhanden",
                      systemImage: issues ? "exclamationmark.triangle" : "checkmark.circle")
                    .font(.headline).foregroundStyle(issues ? Color.orange : Theme.accent)
            }
            if session.photos.count > 1, session.photos.contains(where: { $0.overlap != nil }) {
                let linked = session.photos.count { $0.overlap?.connected == true }
                Text(linked == 0 ? "Noch keine gemeinsamen Details erkannt." : "\(linked) Fotos mit gemeinsamen Details")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if warningsOnly || session.photos.contains(where: needsReview) {
                Toggle("Nur markierte Fotos", isOn: $warningsOnly)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tile(_ photo: PhotoRecord) -> some View {
        Color.black.aspectRatio(1, contentMode: .fit)
            .overlay { GalleryThumbnail(photo: photo, folder: folder) }
            .overlay(alignment: .topTrailing) {
                if needsReview(photo) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).padding(5).background(.black.opacity(0.65), in: .circle).padding(3)
                }
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    if let status = originals[photo.id], status.problem {
                        Text(status.title).foregroundStyle(.orange)
                    }
                    let large = RawFormat.isFullSize(width: photo.intrinsics.width, height: photo.intrinsics.height)
                    Text("\(photo.number) · \(large ? "48 MP" : (photo.mode == .raw ? "RAW" : "JPG"))")
                }
                .font(.caption.bold().monospacedDigit()).foregroundStyle(.white)
                .padding(4).background(.black.opacity(0.72))
            }
    }
}

struct GalleryThumbnail: View {
    let photo: PhotoRecord
    let folder: URL
    @State private var image: CGImage?

    var body: some View {
        Color.black.opacity(0.55)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").foregroundStyle(.white)
                }
            }
            .clipped()
            .task(id: photo.id) {
                image = nil
                let result = await GalleryReader.shared.read(photo, folder: folder, detail: false)
                if !Task.isCancelled { image = result }
            }
            .onDisappear { image = nil }
            .accessibilityHidden(true)
    }
}

/// Eine größere Vorschau nur beim Öffnen eines einzelnen Fotos laden.
struct GalleryPreview: View {
    let photo: PhotoRecord
    let folder: URL
    @Environment(\.scenePhase) private var phase
    @State private var image: CGImage?
    @State private var status: OriginalStatus?
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let image {
                Button { expanded = true } label: {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 340)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .padding(9).background(.black.opacity(0.65), in: .circle).padding(8)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Vorschau vergrößern")
                .fullScreenCover(isPresented: $expanded) {
                    ZStack(alignment: .topTrailing) {
                        Color.black.ignoresSafeArea()
                        Image(decorative: image, scale: 1).resizable().scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        Button("Schließen", systemImage: "xmark") { expanded = false }
                            .labelStyle(.iconOnly).buttonStyle(.bordered).buttonBorderShape(.circle).padding()
                    }
                }
            } else if status == nil {
                ProgressView("Lade Vorschau …")
            } else {
                Label("Keine Vorschau verfügbar", systemImage: "photo")
            }
            if let status {
                Label(status.title, systemImage: status.problem ? "exclamationmark.triangle" : "checkmark.circle")
                    .foregroundStyle(status.problem ? Color.orange : Theme.accent)
            }
            Text(photo.file).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
        }
        .task(id: phase) {
            guard phase == .active else { return }
            let state = await GalleryReader.shared.inspect([photo], folder: folder)
            let result = await GalleryReader.shared.read(photo, folder: folder, detail: true)
            if !Task.isCancelled { status = state[photo.id]; image = result }
        }
    }
}

private enum OriginalStatus: Sendable {
    case present, missing, unreadable
    var problem: Bool { self != .present }
    var title: String {
        switch self {
        case .present: "Original vorhanden"
        case .missing: "Original fehlt"
        case .unreadable: "Original nicht lesbar"
        }
    }
}

/// Bilddaten nacheinander und außerhalb der Oberfläche lesen. Die Originale
/// bleiben unangetastet, auch wenn das kleine JPG fehlt.
private actor GalleryReader {
    static let shared = GalleryReader()

    func inspect(_ photos: [PhotoRecord], folder: URL) -> [UUID: OriginalStatus] {
        var statuses = [UUID: OriginalStatus]()
        for photo in photos {
            if Task.isCancelled { break }
            let url = folder.appending(path: photo.file)
            do {
                let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .isReadableKey])
                statuses[photo.id] = info.isRegularFile == true && info.isSymbolicLink != true
                    && info.isReadable == true && (info.fileSize ?? 0) > 0
                    ? .present : .unreadable
            } catch CocoaError.fileReadNoSuchFile {
                statuses[photo.id] = .missing
            } catch {
                statuses[photo.id] = .unreadable
            }
        }
        return statuses
    }

    func read(_ photo: PhotoRecord, folder: URL, detail: Bool) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        return autoreleasepool {
            LocalFeatures.image(for: photo, folder: folder, maxSize: detail ? 1920 : 360,
                                preferOriginal: detail, allowRAWDecode: detail)
        }
    }
}
