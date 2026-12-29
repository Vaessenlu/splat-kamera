import Foundation
import Testing
@testable import ScanCore

func close(_ a: Vec3, _ b: Vec3, _ tol: Double = 1e-6) -> Bool { (a - b).scanLength < tol }
func close(_ a: Double, _ b: Double, _ tol: Double = 1e-6) -> Bool { abs(a - b) < tol }

/// Kamera an `eye`, blickt auf `target`, lange Bildseite waagerecht.
func look(from eye: Vec3, at target: Vec3) -> Pose {
    let z = (eye - target).scanUnit
    let x = Vec3(0, 1, 0).scanCross(z).scanUnit
    return Pose(position: eye, rotation: Quat(columns: x, z.scanCross(x), z))
}

@Suite struct GeometryTests {
    @Test func quaternionMatchesMatrixColumns() {
        for (axis, angle) in [(Vec3(1, 2, 3), 0.7), (Vec3(0, 1, 0), 3.0), (Vec3(1, 0, 0), 3.1), (Vec3(0, 0, 1), -2.9)] {
            let q = Quat(axis: axis, radians: angle)
            let r = Quat(columns: q.rotate(Vec3(1, 0, 0)), q.rotate(Vec3(0, 1, 0)), q.rotate(Vec3(0, 0, 1)))
            #expect(q.degrees(to: r) < 1e-4)
        }
    }

    @Test func composition() {
        let a = Quat(axis: Vec3(0, 1, 0), radians: 0.4), b = Quat(axis: Vec3(1, 0, 0), radians: 1.1)
        let v = Vec3(0.3, -0.2, 0.9)
        #expect(close((a * b).rotate(v), a.rotate(b.rotate(v))))
        #expect(close(a.inverse.rotate(a.rotate(v)), v))
    }

    @Test func lookAtProjectsTargetToCentre() {
        let k = Intrinsics(width: 4032, height: 3024, focal35mm: 24)
        let p = look(from: Vec3(1, 1.5, 3), at: Vec3(0, 1, 0))
        let uv = k.project(p.toCamera(Vec3(0, 1, 0)))!
        #expect(close(uv.u, 2016, 1e-3) && close(uv.v, 1512, 1e-3))
        // Ein höherer Punkt liegt weiter oben im Bild (kleineres v).
        #expect(k.project(p.toCamera(Vec3(0, 1.3, 0)))!.v < 1512)
    }

    @Test func fieldOfView() {
        let main = Intrinsics(width: 8064, height: 6048, focal35mm: 24)
        #expect(close(main.fovWidth, 71.6, 0.2) && close(main.fovHeight, 56.8, 0.2))
        let ultra = Intrinsics(width: 8064, height: 6048, focal35mm: 13)
        #expect(close(ultra.fovWidth, 106.2, 0.3))
    }

    /// Bild und Pose gemeinsam gedreht: Derselbe Weltpunkt muss auf demselben (gedrehten) Pixel landen.
    @Test(arguments: 0..<4) func rotatedImageAndPoseAgree(turns: Int) {
        let k = Intrinsics(width: 4000, height: 3000, fx: 2800, fy: 2790, cx: 2010, cy: 1490)
        let pose = look(from: Vec3(2, 1, 2), at: .zero)
        let world = Vec3(0.2, 0.3, -0.1)
        let a = k.project(pose.toCamera(world))!
        var expected = (u: a.u, v: a.v), w = 4000.0, h = 3000.0
        for _ in 0..<turns { expected = (h - expected.v, expected.u); swap(&w, &h) }
        let b = k.rotated(clockwiseTurns: turns).project(pose.rotated(clockwiseTurns: turns).toCamera(world))!
        #expect(close(b.u, expected.u, 1e-6) && close(b.v, expected.v, 1e-6))
    }

    @Test func uprightTurns() {
        let level = look(from: Vec3(0, 1, 2), at: Vec3(0, 1, 0))
        #expect(level.uprightClockwiseTurns == 0)
        // Hochformat: Kamera-x zeigt nach unten.
        let portrait = Pose(position: .zero, rotation: Quat(columns: Vec3(0, -1, 0), Vec3(1, 0, 0), Vec3(0, 0, 1)))
        #expect(portrait.uprightClockwiseTurns == 1)
        #expect(exifOrientation(clockwiseTurns: 1) == 6)
        // Nach dem Aufrichten zeigt "oben" im Bild wirklich nach oben.
        for p in [level, portrait] {
            #expect(p.rotated(clockwiseTurns: p.uprightClockwiseTurns!).up.y > 0.99)
        }
        let down = look(from: Vec3(0, 2, 0.01), at: .zero)
        #expect(down.uprightClockwiseTurns == nil)
    }

    @Test func gyroBridgeTurnsTheRightWay() {
        // Hochformat, Blick entlang -z. Drehung nach links (um die Hochachse) = +y im Gerät.
        let start = Pose(position: Vec3(1, 1, 1), rotation: Quat(columns: Vec3(0, -1, 0), Vec3(1, 0, 0), Vec3(0, 0, 1)))
        var g = GyroBridge(start: start)
        for i in 0...100 { g.add(rate: Vec3(0, .pi / 4, 0), time: Double(i) * 0.01) }
        #expect(close(g.turnedDegrees, 45, 0.01))
        let s = 0.5.squareRoot()
        #expect(close(g.pose.forward, Vec3(-s, 0, -s), 1e-3))
        #expect(close(g.pose.position, start.position))
        // Nach oben kippen (um Gerät +x): Blick geht nach oben.
        var t = GyroBridge(start: start)
        for i in 0...100 { t.add(rate: Vec3(.pi / 6, 0, 0), time: Double(i) * 0.01) }
        #expect(close(t.pose.forward.y, 0.5, 1e-3))
    }
}

@Suite struct ExposureTests {
    let limits = ExposureLimits(minISO: 55, maxISO: 12000, minTime: 1 / 60000, maxTime: 1)

    @Test func meterIsApertureIndependentAndSignCorrect() {
        let a = ExposureMeter.product(time: 1 / 100, iso: 200, aperture: 1.8, offsetEV: 0)
        // Eine Blende heller als Soll: Der Zielwert ist halb so groß.
        let b = ExposureMeter.product(time: 1 / 50, iso: 200, aperture: 1.8, offsetEV: 1)
        #expect(close(a, b, 1e-9))
    }

    @Test func lampsStayFlickerFree() {
        let p = ExposurePlanner.plan(product: 2 / (1.8 * 1.8), aperture: 1.8, light: .lamps, wanted: 1 / 500, isoTarget: 800, limits: limits)
        #expect(close(p.time, 0.01) && close(p.iso, 200, 1e-6) && p.notes.isEmpty)
        let dark = ExposurePlanner.plan(product: 12 / (1.8 * 1.8), aperture: 1.8, light: .lamps, wanted: 1 / 500, isoTarget: 800, limits: limits)
        #expect(close(dark.time, 0.02) && close(dark.iso, 600, 1e-6) && dark.notes == [.holdStill])
    }

    @Test func brightDaylightShortensTime() {
        let p = ExposurePlanner.plan(product: 0.02 / (1.8 * 1.8), aperture: 1.8, light: .daylight, wanted: 1 / 500, isoTarget: 400, limits: limits)
        #expect(close(p.iso, 55, 1e-6) && close(p.time, 0.02 / 55, 1e-9))
    }

    @Test func darkSceneIsReported() {
        let p = ExposurePlanner.plan(product: 1000, aperture: 1.8, light: .lamps, wanted: 1 / 500, isoTarget: 800, limits: limits)
        #expect(p.iso == 12000 && p.notes.contains(.tooDark))
    }

    @Test func blurIncludesRollAndWalking() {
        let k = Intrinsics(width: 8064, height: 6048, focal35mm: 24)
        // 1 °/s bei 1/100 s auf der Hauptkamera mit 48 MP: etwa 1 px.
        #expect(close(Blur.pixels(rate: Vec3(.pi / 180, 0, 0), speed: 0, nearDepth: 1, time: 0.01, intrinsics: k), 0.98, 0.03))
        #expect(Blur.pixels(rate: Vec3(0, 0, .pi / 180), speed: 0, nearDepth: 1, time: 0.01, intrinsics: k) > 0.8)
        #expect(close(Blur.pixels(rate: .zero, speed: 0.018, nearDepth: 1, time: 0.01, intrinsics: k), 1, 0.03))
    }
}

@Suite struct CoverageTests {
    /// Ebene Wand bei z = 0, Kamera in 2 m Abstand.
    func grid(at x: Double) -> (Pose, DepthGrid) {
        let k = Intrinsics(width: 32, height: 24, focal35mm: 24)
        return (look(from: Vec3(x, 1, 2), at: Vec3(x, 1, 0)), DepthGrid(columns: 32, rows: 24, depths: [Float](repeating: 2, count: 32 * 24), intrinsics: k))
    }

    @Test func depthGridHitsTheWall() {
        let (pose, g) = grid(at: 0)
        let s = g.samples(pose: pose)
        #expect(s.count == 31 * 23)
        #expect(s.allSatisfy { abs($0.point.z) < 1e-6 && close($0.normal, Vec3(0, 0, 1), 1e-6) })
        #expect(close(g.summary!.median, 2))
    }

    @Test func coverageNeedsPhotosFromDifferentPlaces() {
        var cov = SurfaceCoverage()
        let (pose, g) = grid(at: 0)
        cov.addSeen(g.samples(pose: pose))
        #expect(!cov.patches.isEmpty && cov.patches.values.allSatisfy { $0.level == .none })
        for _ in 0..<8 { cov.addPhoto(from: pose.position, samples: g.samples(pose: pose)) }
        #expect(cov.goodShare == 0) // nur auf der Stelle fotografiert
        for i in 1...6 {
            let (p, h) = grid(at: Double(i) * 0.15)
            cov.addPhoto(from: p.position, samples: h.samples(pose: p))
        }
        #expect(cov.goodShare > 0.4)
        #expect(!cov.nearest(to: Vec3(0, 1, 0), radius: 1, limit: 10).isEmpty)
    }

    @Test func coverageMatchesTheLens() {
        let (pose, g) = grid(at: 0)
        var tele = SurfaceCoverage(), wide = SurfaceCoverage(), ultra = SurfaceCoverage()
        // Vorher eine breite Wand sehen, damit das 0,5x etwas am Rand kennt.
        for x in stride(from: -3.0, through: 3, by: 1) { let (p, h) = grid(at: x); ultra.addSeen(h.samples(pose: p)) }
        func shot(_ c: inout SurfaceCoverage, _ f: Double) -> Int {
            c.addPhoto(pose: pose, intrinsics: Intrinsics(width: 4032, height: 3024, focal35mm: f), grid: g, gridPose: pose).count
        }
        let t = shot(&tele, 100), w = shot(&wide, 24), u = shot(&ultra, 13)
        #expect(t * 6 < w && u == w)
        #expect(ultra.patches.values.contains { $0.photos == 0 })
        let empty = DepthGrid(columns: 32, rows: 24, depths: Array(repeating: 0, count: 768), intrinsics: g.intrinsics)
        let extra = ultra.addPhoto(pose: pose, intrinsics: Intrinsics(width: 4032, height: 3024, focal35mm: 13),
                                   grid: empty, gridPose: pose)
        #expect(extra.isEmpty)
    }

    @Test func removingAPhotoRestoresCoverage() {
        var c = SurfaceCoverage()
        let (a, g) = grid(at: 0)
        c.addPhoto(from: a.position, samples: g.samples(pose: a))
        let before = c.patches.mapValues { [$0.photos, Int($0.spread * 100)] }
        let (b, h) = grid(at: 0.4)
        let keys = c.addPhoto(from: b.position, samples: h.samples(pose: b))
        c.removePhoto(from: b.position, keys: keys)
        for (k, v) in before { #expect([c.patches[k]!.photos, Int(c.patches[k]!.spread * 100)] == v) }
    }

    @Test func vehicleRingsAreReachableByHand() {
        let ring = RingCoverage(centre: Vec3(0, 0.7, 0), limits: Preset.vehicle.ringLimits)
        let bands = [0.5, 1.4, 2.2].map { ring.cell(for: look(from: Vec3(3.4, $0, 0), at: Vec3(0, 0.7, 0)))?.band }
        #expect(bands == [0, 1, 2])
    }

    @Test func ringFillsUp() {
        var ring = RingCoverage(centre: .zero)
        #expect(ring.largestGap(band: 0) == 360)
        for i in 0..<30 where i < 20 {
            let a = (Double(i) * 12 + 6) * .pi / 180
            ring.add(look(from: Vec3(2 * cos(a), 0.1, 2 * sin(a)), at: .zero))
        }
        #expect(close(ring.share(band: 0), 20.0 / 30) && ring.largestGap(band: 0) == 120)
        // Weggedreht zählt nicht.
        #expect(ring.cell(for: look(from: Vec3(2, 0, 0), at: Vec3(4, 0, 0))) == nil)
    }
}
