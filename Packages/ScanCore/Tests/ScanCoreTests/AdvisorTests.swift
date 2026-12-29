import Foundation
import Testing
@testable import ScanCore

extension AdvisorTests {
    /// Seitlich ein zweites Objekt in gleicher Tiefe, die Wand nur 14 cm hinter
    /// der Vorderseite. Alle drei liegen im bisherigen Zielradius.
    private func testGrid(foreground: Float = 1) -> DepthGrid {
        var values = [Float](repeating: 1.14, count: 32 * 24)
        for y in 7...16 {
            for x in 12...19 { values[y * 32 + x] = foreground }
            for x in 6...8 { values[y * 32 + x] = 1 }
        }
        // Auflagefläche unter dem Motiv in Weltkoordinaten.
        for y in 17..<24 {
            for x in 0..<32 { values[y * 32 + x] = Float(0.24 * 24 / (Double(y) + 0.5 - 12)) }
        }
        return DepthGrid(columns: 32, rows: 24, depths: values,
                         intrinsics: Intrinsics(width: 32, height: 24, fx: 24, fy: 24, cx: 16, cy: 12))
    }

    @Test func objectLeavesWallFloorAndNeighbourOut() throws {
        let grid = testGrid()
        let ring = RingCoverage(preset: .object, camera: .identity, aimPoint: try #require(grid.aimPoint))
        var c = SurfaceCoverage(preset: .object)
        c.addSeen(grid: grid, pose: .identity, in: nil)
        let all = c.summary(in: ring).total
        let accepted = c.selectTarget(grid: grid, pose: .identity, ring: ring)
        try #require(accepted)
        c.addSeen(grid: grid, pose: .identity, in: ring)
        let shot = c.addPhoto(pose: .identity, intrinsics: grid.intrinsics,
                              grid: grid, gridPose: .identity, in: ring)
        #expect(c.exportPoints(in: ring).count == shot.count)
        let selected = c.mapPoints(in: ring)
        #expect(selected.count > 16 && selected.count < all)
        #expect(selected.allSatisfy { abs($0.point.x) < 0.18 && abs($0.point.z + 1) < 0.001 && $0.point.y > -0.22 })
        #expect(selected.count == shot.count && selected.count == c.summary(in: ring).weak)
        #expect(c.visiblePatches(grid: grid, pose: .identity, in: ring).count == selected.count)
        #expect(c.nearest(to: .zero, radius: 3, limit: 500, in: ring).count == selected.count)
        let saved = try PropertyListEncoder().encode(c)
        var reopened = try PropertyListDecoder().decode(SurfaceCoverage.self, from: saved)
        let hidden = testGrid(foreground: 0.8)
        #expect(reopened.visiblePatches(grid: hidden, pose: .identity, in: ring).isEmpty)
        reopened.addSeen(grid: hidden, pose: .identity, in: ring)
        #expect(reopened.addPhoto(pose: .identity, intrinsics: grid.intrinsics,
                                  grid: hidden, gridPose: .identity, in: ring).isEmpty)
        #expect(reopened.summary(in: ring) == c.summary(in: ring))
        let changed = reopened.selectTarget(grid: testGrid(foreground: .nan), pose: .identity, ring: ring)
        #expect(!changed)
        #expect(reopened.summary(in: ring) == c.summary(in: ring))
        reopened.removePhoto(from: .zero, keys: shot)
        #expect(reopened.summary(in: ring).unseen == selected.count)
    }

    @Test func selectionRetainsEarlierPhotosWhenSpaceIsTight() throws {
        let grid = testGrid()
        let ring = RingCoverage(preset: .object, camera: .identity, aimPoint: try #require(grid.aimPoint))
        var c = SurfaceCoverage(preset: .object)
        c.addPhoto(pose: .identity, intrinsics: grid.intrinsics, grid: grid, gridPose: .identity)
        let wall = (0..<SurfaceCoverage.maxPatches).map { i in
            SurfaceSample(point: Vec3(Double(i % 200) * 0.06, Double(i / 200) * 0.06, -4), normal: Vec3(0, 0, 1))
        }
        c.addSeen(wall)
        let accepted = c.selectTarget(grid: grid, pose: .identity, ring: ring)
        try #require(accepted)
        #expect(c.summary(in: ring).weak > 16)
        #expect(c.summary(in: ring).unseen == 0)
        #expect(c.exportPoints(in: ring).allSatisfy { abs($0.x) < 0.18 && abs($0.z + 1) < 0.001 })
    }

    @Test func followsSphereThroughThreeHeightRings() throws {
        let k = Intrinsics(width: 32, height: 24, focal35mm: 24)
        // Kugel um den Ursprung. Abstand und Blickrichtung bleiben auf jeder
        // Höhe gleich zur Kugel. Hinter ihr steht eine nahe Wand.
        var depths: [Float] = []
        for y in 0..<24 {
            for x in 0..<32 {
                let ray = Vec3((Double(x) + 0.5 - k.cx) / k.fx, (Double(y) + 0.5 - k.cy) / k.fy, -1)
                let a = ray.scanDot(ray)
                let disc = 1.25 * 1.25 - a * (1.25 * 1.25 - 0.25 * 0.25)
                depths.append(disc < 0 ? 1.6 : Float((1.25 - disc.squareRoot()) / a))
            }
        }
        let grid = DepthGrid(columns: 32, rows: 24, depths: depths, intrinsics: k)
        let first = look(from: Vec3(0, 0, 1.25), at: .zero)
        let ring = RingCoverage(preset: .object, camera: first, aimPoint: try #require(grid.aimPoint))
        var c = SurfaceCoverage(preset: .object)
        let accepted = c.selectTarget(grid: grid, pose: first, ring: ring)
        try #require(accepted)
        for elevation in [0.0, 0.4, 0.8] {
            for i in 0..<30 {
                let a = Double(i) * 2 * .pi / 30
                let eye = Vec3(sin(a) * cos(elevation), sin(elevation), cos(a) * cos(elevation)) * 1.25
                let pose = look(from: eye, at: .zero)
                c.addSeen(grid: grid, pose: pose, in: ring)
                let keys = c.addPhoto(pose: pose, intrinsics: k, grid: grid, gridPose: pose, in: ring)
                #expect(keys.count > 8)
                // Auch bei geänderter Blickrichtung darf ein kurz verdecktes
                // Motiv nicht durch die Person davor ersetzt werden.
                if i == 15 {
                    let hidden = DepthGrid(columns: 32, rows: 24,
                                           depths: [Float](repeating: 0.8, count: 768), intrinsics: k)
                    let before = c.summary(in: ring)
                    c.addSeen(grid: hidden, pose: pose, in: ring)
                    #expect(c.summary(in: ring) == before)
                }
            }
        }
        let points = c.mapPoints(in: ring)
        #expect(points.allSatisfy { abs($0.point.scanLength - 0.25) < 0.015 })
        #expect(points.contains { $0.point.z < -0.21 } && points.contains { $0.point.y > 0.21 })
        #expect(c.summary(in: ring).good > 100)
    }

    @Test func roomKeepsWholeSceneAndHidesOccludedSurfaces() {
        let grid = testGrid()
        var c = SurfaceCoverage(preset: .room)
        c.addSeen(grid: grid, pose: .identity, in: nil)
        let visible = c.visiblePatches(grid: grid, pose: .identity, in: nil)
        #expect(!visible.isEmpty)
        #expect(visible.contains { $0.point.z < -1.1 })
        let empty = DepthGrid(columns: 32, rows: 24, depths: [Float](repeating: 0, count: 768), intrinsics: grid.intrinsics)
        #expect(c.visiblePatches(grid: empty, pose: .identity, in: nil).isEmpty)
    }

    @Test func followsACornerOntoTheNextFace() throws {
        let k = Intrinsics(width: 32, height: 24, focal35mm: 24)
        func box(_ pose: Pose) -> DepthGrid {
            var depths: [Float] = []
            for y in 0..<24 {
                for x in 0..<32 {
                    let ray = pose.rotation.rotate(Vec3((Double(x) + 0.5 - k.cx) / k.fx,
                                                        (k.cy - Double(y) - 0.5) / k.fy, -1))
                    let a = (Vec3(repeating: -0.25) - pose.position) / ray
                    let b = (Vec3(repeating: 0.25) - pose.position) / ray
                    let near = max(min(a.x, b.x), min(a.y, b.y), min(a.z, b.z))
                    let far = min(max(a.x, b.x), max(a.y, b.y), max(a.z, b.z))
                    depths.append(near < far ? Float(near) : 1.6)
                }
            }
            return DepthGrid(columns: 32, rows: 24, depths: depths, intrinsics: k)
        }
        let first = look(from: Vec3(0, 0, 1.25), at: .zero)
        let ring = RingCoverage(preset: .object, camera: first, aimPoint: try #require(box(first).aimPoint))
        var c = SurfaceCoverage(preset: .object)
        let accepted = c.selectTarget(grid: box(first), pose: first, ring: ring)
        try #require(accepted)
        for i in 1...8 {
            let a = Double(i) * .pi / 16
            let pose = look(from: Vec3(sin(a), 0, cos(a)) * 1.25, at: .zero)
            let grid = box(pose)
            c.addSeen(grid: grid, pose: pose, in: ring)
            let visible = c.visiblePatches(grid: grid, pose: pose, in: ring)
            #expect(visible.count > 16, "Schritt \\(i)")
            if i >= 5 { #expect(visible.contains { $0.point.x > 0.24 && $0.point.z < 0.1 }) }
        }
    }
}
