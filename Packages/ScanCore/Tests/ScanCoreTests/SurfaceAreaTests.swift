import Foundation
import Testing
@testable import ScanCore

@Suite struct SurfaceAreaTests {
    /// 1 m × 1 m auf einer 20-cm-Karte. Rechts fehlen drei Spalten.
    @Test func measuredOnceDespiteRepeatedPasses() throws {
        var c = SurfaceCoverage(size: 0.2)
        #expect(c.area(in: nil).total == 0)
        var samples = [SurfaceSample]()
        for x in 0..<5 {
            for y in 0..<5 {
                samples.append(SurfaceSample(point: Vec3(Double(x) * 0.2 + 0.1, Double(y) * 0.2 + 0.1, -2),
                                             normal: Vec3(0, 0, 1)))
            }
        }
        let left = Array(samples.prefix(10))
        for _ in 0..<12 {
            c.addSeen(samples)
            c.addPhoto(from: Vec3(0.5, 0.5, 0), samples: left)
        }
        let first = c.area(in: nil)
        #expect(abs(first.total - 1) < 1e-8)
        #expect(abs(first.photographed - 0.4) < 1e-8)
        #expect(abs(first.missing - 0.6) < 1e-8)
        #expect(first.good == 0)
        for x in [-0.5, 0.1, 0.9, 1.5] {
            c.addPhoto(from: Vec3(x, 0.5, 0), samples: left)
        }
        let next = c.area(in: nil)
        #expect(abs(next.good - 0.4) < 1e-8)
        #expect(next.weak == 0)
        #expect(abs(next.photographedShare - 0.4) < 1e-8)
        let reopened = try JSONDecoder().decode(SurfaceCoverage.self, from: JSONEncoder().encode(c))
        #expect(reopened.area(in: nil) == next)
    }

    @Test func wallStraddlingCellBoundaryAndSeparateSide() {
        var c = SurfaceCoverage(size: 0.1)
        for z in [-2.002, -1.998, -2.302] {
            c.addSeen([.init(point: Vec3(0.05, 0.05, z), normal: Vec3(0, 0, 1))])
        }
        #expect(abs(c.area(in: nil).total - 0.02) < 1e-8)
        let ring = RingCoverage(preset: .object, camera: .identity, aimPoint: Vec3(0, 0, -0.5))
        #expect(c.area(in: ring).total == 0)
    }

    @Test func tiltedSurfaceUsesItsOwnArea() {
        var c = SurfaceCoverage(size: 0.1)
        for axis in 0..<3 {
            var n = Vec3.zero
            n[axis] = 0.8
            n[(axis+1)%3] = 0.6
            c.addSeen([.init(point: Vec3(Double(axis), 0.25, -2), normal: n)])
        }
        #expect(abs(c.area(in: nil).total - 3 * 0.01 / 0.8) < 1e-8)
    }
}
