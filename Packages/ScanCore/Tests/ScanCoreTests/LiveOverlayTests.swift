import Foundation
import Testing
@testable import ScanCore

extension AdvisorTests {
    @Test func overlayShowsOnlyVisibleGapsAtTheirSurface() throws {
        var c = SurfaceCoverage(preset: .object)
        let k = Intrinsics(width: 32, height: 24, focal35mm: 24)
        let grid = DepthGrid(columns: 32, rows: 24, depths: Array(repeating: 1, count: 768), intrinsics: k)
        c.addSeen(grid: grid, pose: .identity, in: nil)
        func tiles(_ mode: OverlayMode, _ eye: Pose = .identity) -> [SurfaceTile] {
            c.tiles(grid: grid, pose: .identity, camera: eye, in: nil, mode: mode)
        }
        let red = tiles(.gaps)
        #expect(!red.isEmpty && red.allSatisfy { $0.level == .none })
        #expect(red.allSatisfy { abs($0.centre.z + 1) < 0.006 && $0.u.scanLength > 0.01 && abs($0.u.scanDot($0.v)) < 1e-8 })
        #expect(tiles(.off).isEmpty)
        #expect(tiles(.all, look(from: Vec3(0, 0, -2), at: .zero)).isEmpty)
        let samples = grid.samples(pose: .identity)
        c.addPhoto(from: .zero, samples: samples)
        #expect(tiles(.gaps).allSatisfy { $0.level == .weak })
        for i in [-2, -1, 1, 2] { c.addPhoto(from: Vec3(0.2 * Double(i), 0, 0), samples: samples) }
        #expect(tiles(.all).contains { $0.level == .good })
        #expect(tiles(.gaps).allSatisfy { $0.level != .good })
    }

    @Test func pendingRawNeverClosesGapAndReopensWithoutDataLoss() throws {
        var original = record(1, .identity)
        original.checkSharpness(SharpnessCheck(verdict: .uncertain, previewOnly: true))
        let pending = original.checkedPosition(.notRecovered)
        #expect(!pending.countsForCoverage && pending.rawPositionIssue == .notRecovered)
        let good = original.checkedPosition(nil)
        #expect(good.countsForCoverage && good.flags.isEmpty)
        var s = ScanSession(name: "Test", preset: .object, light: .lamps, device: "Test", system: "27",
                            created: original.date)
        original.rawPositionIssue = .turned
        let shifted = original.checkedPosition(.shifted)
        #expect(shifted.flags.contains(.trackingLimited) && shifted.rawPositionIssue == .shifted)
        #expect(!shifted.countsForCoverage && shifted.pose == good.pose)
        var blurry = good
        blurry.checkSharpness(SharpnessCheck(verdict: .blurry, previewOnly: true))
        #expect(!blurry.countsForCoverage && blurry.flags.contains(.imageBlurry))
        s.photos = [record(2, .identity), blurry, shifted, pending]
        let restored = try SessionCoding.decode(SessionCoding.encode(s))
        #expect(restored == s)
        #expect(restored.photos.first?.sharpness == nil && restored.photos.first?.rawPositionIssue == nil)
    }
}
