import Foundation
import Testing
@testable import ScanCore

@Suite struct ProjectOriginalsTests {
    private var folder: URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }

    @Test func comparesWholePathsAndSkipsDevelopedImages() throws {
        let root = folder
        defer { try? FileManager.default.removeItem(at: root) }
        let files = ["raw/alt/0001.dng", "raw/andere/0001.DNG", "bilder/andere/0001.jpg",
                     "bilder/neu/0001.jpg", "bilder/neu/0002.jpg", "bilder/neu/0003.jpeg",
                     "bilder/raw48_1x_quer/0004.jpg", "bilder/raw12_1x_quer/0005.jpg", "bilder/alt/0001.tif",
                     "Abweichungen/klein.dng", "Abweichungen/älter/klein.DNG", "Abweichungen/klein.jpg",
                     "vorschau/0001.jpg", "bilder/vorschau/0002.jpg", "bilder/mini.jpg", "bilder/.verborgen.jpg"]
        for file in files { try ProjectOriginals.write(Data([1, 2, 3]), to: root.appendingPathComponent(file)) }
        var raw = record(1, .identity, group: "neu")
        raw.file = "raw/alt/0001.dng"
        raw.thumbnail = "bilder/mini.jpg"
        var jpg = record(2, .identity, group: "neu")
        jpg.mode = .walk
        jpg.file = "bilder/neu/0002.jpg"
        let found = try ProjectOriginals(in: root, photos: [raw, jpg, raw])
        #expect(found.deviations == ["Abweichungen/klein.dng", "Abweichungen/älter/klein.DNG"])
        #expect(found.unassigned == ["bilder/neu/0003.jpeg", "raw/andere/0001.DNG"])
        #expect(found.count == 4)
    }

    @Test func noSessionAndNoLinksOutsideProject() throws {
        let root = folder
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        try ProjectOriginals.write(Data([1]), to: root.appendingPathComponent("raw/a/b/c.dng"))
        try ProjectOriginals.write(Data([2]), to: root.appendingPathComponent("bilder/a/b/c.jpg"))
        try ProjectOriginals.write(Data([3]), to: root.appendingPathComponent("bilder/rundgang/0001.jpg"))
        try fm.createSymbolicLink(at: root.appendingPathComponent("Abweichungen"), withDestinationURL: root.appendingPathComponent("raw"))
        try fm.createSymbolicLink(at: root.appendingPathComponent("raw/kopie.dng"), withDestinationURL: root.appendingPathComponent("raw/a/b/c.dng"))
        let found = try ProjectOriginals(in: root, photos: [])
        #expect(found.unassigned == ["bilder/rundgang/0001.jpg", "raw/a/b/c.dng"])
        #expect(found.deviations.isEmpty)
    }

    @Test func noEmptyFilesOrOverwriting() throws {
        let root = folder
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("raw/gruppe/0001.dng")
        #expect(throws: (any Error).self) { try ProjectOriginals.write(Data(), to: url) }
        #expect(!FileManager.default.fileExists(atPath: url.path))
        let original = Data(repeating: 172, count: 8197)
        try ProjectOriginals.write(original, to: url)
        #expect(throws: (any Error).self) { try ProjectOriginals.write(Data([1]), to: url) }
        #expect(try Data(contentsOf: url) == original)
        #expect(try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path) == ["0001.dng"])
    }
}
