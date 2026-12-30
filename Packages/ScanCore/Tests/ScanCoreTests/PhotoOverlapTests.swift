import Foundation
import Testing
@testable import ScanCore

extension AdvisorTests {
    @Test func onlyMatchedSurfaceTurnsGreenAndUndoSurvivesReload() throws {
        let k = Intrinsics(width: 32, height: 24, focal35mm: 24)
        let grid = DepthGrid(columns: 32, rows: 24, depths: Array(repeating: 1, count: 768), intrinsics: k)
        let photos = (-2...2).map { i in
            record(i + 3, Pose(position: Vec3(Double(i) * 0.1, 0, 0), rotation: .identity), turns: i + 2)
        }
        let a = photos[4], b = photos[3]
        var c = SurfaceCoverage(preset: .object)
        var keys = Set<SurfaceCoverage.Key>()
        for photo in photos {
            keys = c.addPhoto(pose: photo.pose, intrinsics: photo.intrinsics,
                              grid: grid, gridPose: .identity, photoID: photo.id)
        }
        #expect(c.area(in: nil).good == 0)
        let centre = Vec3(0, 0, -1)
        func uv(_ p: PhotoRecord, _ point: Vec3) throws -> SIMD2<Double> {
            let camera = p.uprightIntrinsics
            let v = try #require(camera.project(p.uprightPose.toCamera(point)))
            return SIMD2(v.u / Double(camera.width), v.v / Double(camera.height))
        }
        let matches = try (-3...3).map { i in
            let p = centre + Vec3(Double(i) * 0.06, i.isMultiple(of: 2) ? 0.06 : 0, 0)
            return try ImageMatch(source: uv(a, p), target: uv(b, p))
        }
        var wrong = b
        wrong.segment += 1
        c.confirm(matches, current: a, previous: wrong, hits: keys)
        wrong = b
        wrong.flags.insert(.imageBlurry)
        c.confirm(matches, current: a, previous: wrong, hits: keys)
        let shifted = matches.map { ImageMatch(source: $0.source, target: $0.target + SIMD2(0, 0.25)) }
        c.confirm(shifted, current: a, previous: b, hits: keys)
        c.confirm(Array(matches.prefix(1)), current: a, previous: b, hits: keys)
        #expect(c.area(in: nil).good == 0)
        c.confirm(matches, current: a, previous: b, hits: keys)
        let green = c.patches.values.filter { $0.level == .good }
        #expect(!green.isEmpty && green.allSatisfy { ($0.point - centre).scanLength < 0.28 })
        #expect(c.area(in: nil).weak > c.area(in: nil).good)
        let tiles = c.tiles(grid: grid, pose: .identity, camera: .identity, in: nil, mode: .all)
        #expect(tiles.contains { $0.level == .good })
        var restored = try PropertyListDecoder().decode(SurfaceCoverage.self, from: PropertyListEncoder().encode(c))
        #expect(restored.area(in: nil) == c.area(in: nil))
        restored.removePhoto(id: a.id)
        #expect(restored.area(in: nil).good == 0)
        #expect(restored.patches.values.allSatisfy { $0.photos <= 4 })
    }

    @Test func photoLinksAreLocalToSectionAndSeparateFromSaving() throws {
        var s = ScanSession(name: "Probe", preset: .object, light: .lamps, device: "Test", system: "27",
                            created: Date(timeIntervalSince1970: 1_798_500_000))
        s.photos = (1...7).map { record($0, .identity) }
        s.photos[5].segment = 2
        let photo = s.photos[6]
        #expect(s.references(for: photo).map(\.number) == [5, 4, 3])
        let first = s.photos[0]
        #expect(s.references(for: first).isEmpty)
        s.photos[0].overlap = .first
        s.photos[4].overlap = .noMatch
        s.photos[6].overlap = .noMatch
        s.connect(photo.id, with: s.photos[4].id, count: 12)
        #expect(s.photos[6].overlap?.connected == true)
        #expect(s.photos[4].overlap?.connected == true)
        var restored = try SessionCoding.decode(SessionCoding.encode(s))
        #expect(restored == s)
        restored.disconnect(photo.id)
        #expect(restored.photos[4].overlap == .noMatch)
        #expect(restored.photos.count == 7)
        #expect(restored.photos[1].overlap == nil)
    }
}

extension AdvisorTests {
    @Test func oldCoverageKeepsAreaWithoutInventingMatches() {
        var c = SurfaceCoverage(preset: .object)
        let sample = SurfaceSample(point: Vec3(0, 0, -1), normal: Vec3(0, 0, 1))
        for i in -2...2 { c.addPhoto(from: Vec3(Double(i) * 0.1, 0, 0), samples: [sample]) }
        let before = c.area(in: nil)
        #expect(before.good > 0)
        c.requireImageMatches()
        #expect(c.area(in: nil).weak == before.good && c.area(in: nil).good == 0)
    }
}
