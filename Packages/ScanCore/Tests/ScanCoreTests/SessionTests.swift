import Foundation
import Testing
@testable import ScanCore

func record(_ number: Int, _ pose: Pose, turns: Int = 0, group: String = "raw48_1x_quer") -> PhotoRecord {
    let lock = LockRecord(time: 0.01, iso: 200, aperture: 2.8, redGain: 2, greenGain: 1, blueGain: 2, temperature: 4000, tint: 0)
    return PhotoRecord(number: number, file: "raw/x.dng", thumbnail: "v.jpg", date: Date(timeIntervalSince1970: 1_798_500_000), mode: .raw,
                       rawFormat: .pro48Speed, lens: .wide, group: group, pose: pose, poseIsExact: false, positionSigma: 0.1, segment: 1,
                       intrinsics: Intrinsics(width: 8064, height: 6048, focal35mm: 24), clockwiseTurns: turns, pixelsUpright: false,
                       lock: lock, time: 0.01, iso: 200, aperture: 2.8,
                       depth: DepthSummary(median: 2, near: 1.5, far: 3), blurPixels: 0.3, flags: [])
}

@Suite struct SessionTests {
    @Test func exposureChecksEveryValueInTheFile() {
        let wanted = record(1, .identity).lockForTest
        #expect(wanted.exposureFlag(time: 0.01, iso: 200, aperture: 2.8, mode: .raw) == nil)
        // Die gleiche Helligkeit reicht nicht aus, wenn iOS Zeit oder ISO geändert hat.
        #expect(wanted.exposureFlag(time: 0.02, iso: 100, aperture: 2.8, mode: .raw) == .exposureDiffers)
        #expect(wanted.exposureFlag(time: 0.01, iso: 200, aperture: 1.8, mode: .walk) == .exposureDiffers)
        #expect(wanted.exposureFlag(time: 0.01, iso: 200, aperture: nil, mode: .raw) == .exposureUnknown)
        #expect(wanted.exposureFlag(time: nil, iso: 400, aperture: nil, mode: .walk) == .exposureDiffers)
    }

    @Test func roundTrip() throws {
        var s = ScanSession(name: "Küche", preset: .room, light: .lamps, device: "x", system: "27", created: Date(timeIntervalSince1970: 1_798_500_000))
        s.setLock(record(1, .identity).lockForTest, for: .wide)
        s.ring = RingCoverage(centre: Vec3(1, 2, 3))
        s.photos = [record(1, look(from: Vec3(0, 1, 2), at: .zero))]
        #expect(try SessionCoding.decode(SessionCoding.encode(s)) == s)
        #expect(s.mode == .raw && s.activeLens == .ultraWide)
        s.mode = .walk
        #expect(s.activeLens == .wide)
    }

    /// Projektion über die COLMAP-Zahlen muss dieselben Pixel liefern wie die ARKit-Pose.
    @Test(arguments: 0..<4) func colmapPoseProjectsLikeARKit(turns: Int) {
        let p = record(1, look(from: Vec3(1, 1.5, 2), at: Vec3(0, 1, 0)), turns: turns)
        let world = Vec3(0.2, 1.3, -0.3)
        let k = p.uprightIntrinsics
        let expected = k.project(p.uprightPose.toCamera(world))!
        let c = Exporter.colmapPose(p)
        let cam = c.q.rotate(Vec3(world.x, -world.z, world.y)) + c.t // Punkt in z-oben-Welt
        #expect(cam.z > 0)
        #expect(close(k.cx + k.fx * cam.x / cam.z, expected.u, 1e-6))
        #expect(close(k.cy + k.fy * cam.y / cam.z, expected.v, 1e-6))
    }

    @Test func exportFiles() throws {
        var s = ScanSession(name: "a", preset: .object, light: .lamps, device: "x", system: "27")
        s.photos = (1...3).map { record($0, look(from: Vec3(Double($0) * 0.3, 1, 2), at: Vec3(0, 1, 0))) }
        s.photos.append(record(4, look(from: Vec3(0, 1, 2), at: Vec3(0, 1, 0)), turns: 1, group: "raw48_1x_hoch"))
        let f = Exporter.files(for: s, segment: 1, points: [Vec3(0, 1, 0)])
        let cams = f["colmap/sparse/0/cameras.txt"]!.split(separator: "\n").filter { !$0.hasPrefix("#") }
        #expect(cams.count == 2 && cams[0].hasPrefix("1 OPENCV 6048 8064") && cams[1].hasPrefix("2 OPENCV 8064 6048"))
        #expect(f["colmap/sparse/0/points3D.txt"]!.contains("1 0.0000 0.0000 1.0000"))
        #expect(f["colmap/paare.txt"]!.contains("raw48_1x_quer/0001.jpg raw48_1x_quer/0002.jpg"))
        let j = try JSONSerialization.jsonObject(with: Data(f["transforms.json"]!.utf8)) as! [String: Any]
        let frames = j["frames"] as! [[String: Any]]
        #expect((frames[0]["file_path"] as! String).hasPrefix("../../bilder/"))
        #expect(frames.count == 4 && (frames[0]["transform_matrix"] as! [[Double]]).count == 4)
        #expect(Exporter.files(for: s, segment: 2, points: []).isEmpty)
    }

    @Test func deviceLensChoiceAndTeleFrame() {
        let older = "iPhone16,2"
        #expect(Lens.tele.title(on: older) == "5x")
        #expect(Lens.tele.nominalFocal35(on: older) == 120)
        #expect(Lens.tele.firstRawFormat(on: older) == .pro12Speed)
        #expect(Lens.ultraWide.firstRawFormat(on: older) == .pro12Speed)
        #expect(Lens.wide.firstRawFormat(on: older) == .pro48Speed)
        #expect(Lens.tele.title(on: "Standard") == "4x")
        #expect(Lens.tele.firstRawFormat(on: "Standard") == .pro48Speed)
        #expect(PhotoRecord.groupName(mode: .raw, format: .pro12Speed, lens: .tele,
                                      orientation: .landscape, generation: 1, device: older) == "raw12_5x_quer")
    }

    @Test func groupNames() {
        #expect(PhotoRecord.groupName(mode: .raw, format: .pro48Speed, lens: .ultraWide, orientation: .landscape, generation: 1) == "raw48_05x_quer")
        #expect(PhotoRecord.groupName(mode: .walk, format: nil, lens: .wide, orientation: .portrait, generation: 2) == "rundgang_1x_hoch_v2")
    }
}

extension PhotoRecord {
    var lockForTest: LockRecord {
        LockRecord(time: wantedTime, iso: wantedISO, aperture: wantedAperture, redGain: redGain, greenGain: greenGain, blueGain: blueGain, temperature: 4000, tint: 0)
    }
}

@Suite struct AdvisorTests {
    let main = Intrinsics(width: 4032, height: 3024, focal35mm: 24)
    let depth = DepthSummary(median: 2, near: 1.5, far: 3)

    @Test func stepMatchesHandCalculation() {
        #expect(close(Advisor.step(z: 2, fov: 56.8, overlap: 0.8, maxAngle: 15), 0.433, 0.003))
        #expect(close(Advisor.step(z: 2, fov: 106, overlap: 0.8, maxAngle: 15), 0.522, 0.003))
    }

    @Test func walkingSideways() {
        let start = look(from: Vec3(0, 1, 2), at: Vec3(0, 1, 0))
        func at(_ x: Double, turn: Double = 0) -> StepAdvice {
            var p = Pose(position: start.position + Vec3(x, 0, 0), rotation: start.rotation)
            p.rotation = Quat(axis: Vec3(0, 1, 0), radians: turn * .pi / 180) * p.rotation
            return Advisor.next(preset: .room, pose: p, shots: [start], depth: depth, sensor: main)
        }
        #expect(Advisor.next(preset: .room, pose: start, shots: [], depth: depth, sensor: main).shouldShoot)
        #expect(!at(0.1).shouldShoot && at(0.1).hint.text.hasPrefix("Noch"))
        #expect(at(0.55).shouldShoot)
        #expect(at(0.02, turn: 20).hint.level == .warning)  // nur gedreht
        #expect(at(0.02, turn: 80).hint.level == .problem)  // keine Verbindung mehr
        #expect(at(3).hint.level == .problem)               // zu weit weg
    }

    /// Drei Runden in verschiedenen Höhen: Jede muss von selbst wieder Fotos anfordern.
    @Test func everyHeightGetsPhotos() {
        for (half, z, k) in [(1.0, 3.5, Intrinsics(width: 4032, height: 3024, focal35mm: 13)), (5.0, 5.0, main)] {
            var shots: [Pose] = [], counts: [Int] = []
            for h in [0.6, 1.4, 2.1] {
                let before = shots.count
                for i in 0..<720 {
                    let a = Double(i) / 2 * .pi / 180
                    let eye = Vec3(half * cos(a), h, half * sin(a))
                    let p = look(from: eye, at: Vec3(0, h, 0))
                    if Advisor.next(preset: .room, pose: p, shots: shots, depth: DepthSummary(median: z, near: z * 0.6, far: z * 1.5), sensor: k).shouldShoot { shots.append(p) }
                }
                counts.append(shots.count - before)
            }
            #expect(counts.min()! >= 6 && Double(counts.min()!) > 0.6 * Double(counts.max()!), "\(counts)")
        }
    }

    @Test func corridorBackAndForth() {
        let k = Intrinsics(width: 4032, height: 3024, focal35mm: 13), d = DepthSummary(median: 2, near: 1, far: 5)
        var shots: [Pose] = []
        for i in 0..<200 {
            let p = look(from: Vec3(0, 1.4, -Double(i) * 0.05), at: Vec3(0, 1.4, -100))
            if Advisor.next(preset: .corridor, pose: p, shots: shots, depth: d, sensor: k).shouldShoot { shots.append(p) }
        }
        #expect(shots.count > 8)
        let turned = look(from: Vec3(0, 1.4, -9.9), at: Vec3(0, 1.4, 100))
        #expect(Advisor.next(preset: .corridor, pose: turned, shots: shots, depth: d, sensor: k).hint.level == .problem)
        shots.append(turned) // von Hand ausgelöst
        let before = shots.count
        for i in 0..<200 {
            let p = look(from: Vec3(0, 1.4, -9.9 + Double(i) * 0.05), at: Vec3(0, 1.4, 100))
            let a = Advisor.next(preset: .corridor, pose: p, shots: shots, depth: d, sensor: k)
            #expect(a.hint.level != .problem)
            if a.shouldShoot { shots.append(p) }
        }
        #expect(shots.count - before > 8)
    }

    @Test func gettingCloserInStages() {
        func at(_ z: Double) -> StepAdvice {
            Advisor.next(preset: .detail, pose: look(from: Vec3(0, 1, z), at: Vec3(0, 1, 0)), shots: [look(from: Vec3(0, 1, 1), at: Vec3(0, 1, 0))],
                         depth: DepthSummary(median: z, near: z, far: z), sensor: main)
        }
        #expect(at(0.6).shouldShoot && at(0.5).shouldShoot && at(0.3).hint.level == .problem)
    }

    @Test func seriesKeepsItsLens() {
        let far = DepthSummary(median: 5, near: 2, far: 6)
        #expect(Advisor.framing(preset: .room, depth: far, current: .ultraWide).lens == .ultraWide)
        #expect(Advisor.framing(preset: .room, depth: depth, current: .wide).lens == .wide)
    }

    @Test func teleNeedsStillness() {
        let l = ExposureLimits(minISO: 15, maxISO: 7680, minTime: 1 / 60000, maxTime: 1 / 50)
        #expect(ExposurePlanner.plan(product: 0.1, aperture: 2.8, light: .lamps, wanted: Lens.tele.daylightShutter, isoTarget: 400, limits: l).notes.contains(.holdStill))
        #expect(!ExposurePlanner.plan(product: 0.1, aperture: 2.2, light: .lamps, wanted: Lens.ultraWide.daylightShutter, isoTarget: 400, limits: l).notes.contains(.holdStill))
    }

    @Test func framing() {
        #expect(Advisor.framing(preset: .scanSupplement, depth: depth).orientation == .landscape)
        #expect(Advisor.framing(preset: .corridor, depth: nil).orientation == .portrait)
        #expect(Advisor.framing(preset: .room, depth: depth) .lens == .ultraWide)
        #expect(Advisor.framing(preset: .room, depth: DepthSummary(median: 1.2, near: 1, far: 2)).orientation == .portrait)
        #expect(Advisor.framing(preset: .room, depth: DepthSummary(median: 5, near: 1, far: 6)).lens == .wide)
    }

    @Test func apertureFollowsLight() {
        #expect(ApertureChoice.pick(product: 0.1, time: 0.01, range: 1.48...4) == 2.8)
        #expect(ApertureChoice.pick(product: 1, time: 0.01, range: 1.48...4) == 1.8)
        #expect(ApertureChoice.pick(product: 0.1, time: 0.01, range: 2.2...2.2) == 2.2)
        let r = ApertureChoice.sharpRange(focus: 3, aperture: 2.8, lens: .wide)
        #expect(close(r.lowerBound, 2.1, 0.1) && close(r.upperBound, 5.3, 0.3))
        #expect(ApertureChoice.sharpRange(focus: 1.7, aperture: 2.2, lens: .ultraWide).upperBound == 1000)
    }
}

extension AdvisorTests {
    @Test func backgroundCannotCrowdOutTheObject() {
        var c = SurfaceCoverage(preset: .object)
        let ring = RingCoverage(preset: .object, camera: .identity, aimPoint: Vec3(0, 0, -1))
        let wall = (0..<SurfaceCoverage.maxPatches).map { i in
            SurfaceSample(point: Vec3(Double(i % 200) * 0.06, Double(i / 200) * 0.06, -4), normal: Vec3(0, 0, 1))
        }
        c.addSeen(wall)
        #expect(c.patches.count == SurfaceCoverage.maxPatches)
        c.reserveSpace(for: ring)
        c.addSeen(wall, in: ring)
        let k = Intrinsics(width: 32, height: 24, focal35mm: 24)
        var depths = Array(repeating: Float(4), count: 32 * 24)
        for y in 9...14 { for x in 13...18 { depths[y * 32 + x] = 1 } }
        let grid = DepthGrid(columns: 32, rows: 24, depths: depths, intrinsics: k)
        c.addPhoto(pose: .identity, intrinsics: k, grid: grid, gridPose: .identity, in: ring)
        #expect(!c.patches.isEmpty && c.patches.values.allSatisfy { ring.includes($0.point) })
        #expect(c.summary(in: ring).weak > 0)
    }

    @Test func lidarTargetsTheObjectInsteadOfTheBackground() throws {
        let k = Intrinsics(width: 32, height: 24, focal35mm: 24)
        var values = [Float](repeating: 4, count: 32 * 24)
        func grid() -> DepthGrid { DepthGrid(columns: 32, rows: 24, depths: values, intrinsics: k) }
        for y in 11...12 { for x in 15...16 { values[y * 32 + x] = 1 } }
        #expect(grid().summary?.median == 4)
        let point = try #require(grid().aimPoint)
        #expect(close(point, Vec3(0, 0, -1)))
        let ring = RingCoverage(preset: .object, camera: .identity, aimPoint: point)
        #expect(close(ring.centre, Vec3(0, 0, -1.25)))
        var coverage = SurfaceCoverage(preset: .object)
        #expect(coverage.size < SurfaceCoverage().size)
        let samples = [SurfaceSample(point: point, normal: Vec3(0, 0, 1)),
                       SurfaceSample(point: Vec3(0, 0, -4), normal: Vec3(0, 0, 1))]
        coverage.addSeen(samples)
        #expect(coverage.summary(in: ring).unseen == 1)
        #expect(coverage.summary(in: nil).unseen == 2)
        #expect(coverage.mapPoints(in: ring).map(\.point) == [point])
        coverage.addPhoto(from: .zero, samples: samples)
        #expect(coverage.summary(in: ring).weak == 1)
        for i in 1...4 { coverage.addPhoto(from: Vec3(0.1 * Double(i), 0, 0), samples: samples) }
        #expect(coverage.summary(in: ring).good == 1)
        #expect(coverage.summary(in: ring).goodShare == 1)
        for y in 11...12 { for x in 15...16 { values[y * 32 + x] = .nan } }
        #expect(grid().aimPoint == nil)
    }

    @Test func noCoverageFromStaleDepthOrBadPhotos() {
        let view = Pose.identity
        #expect(DepthGrid.isAligned(from: view, to: view, age: 0.3))
        #expect(!DepthGrid.isAligned(from: view, to: view, age: 1.5))
        #expect(!DepthGrid.isAligned(from: view, to: Pose(position: Vec3(0.5, 0, 0), rotation: .identity), age: 0.1))
        var ring = RingCoverage(centre: Vec3(0, 0, -2))
        var p = record(1, view)
        for flag in [PhotoFlag.blurRisk, .trackingLimited, .outOfFocusRange] {
            p.flags = [flag]
            ring.add(p)
        }
        p.flags = []
        p.intrinsics = Intrinsics(width: 4032, height: 3024, focal35mm: 100)
        p.pose.rotation = Quat(axis: Vec3(0, 1, 0), radians: 0.4)
        ring.add(p) // Mitte liegt außerhalb des 4x-Fotos
        #expect(ring.share(band: 0) == 0)
        p.pose = view
        ring.add(p)
        #expect(close(ring.share(band: 0), 1.0 / 30))
    }

    @Test func ringGuideCrossesZeroAndChangesHeight() throws {
        var ring = RingCoverage(centre: .zero)
        func camera(_ i: Int, height: Double = 0) -> Pose {
            let a = Double(i * 12 + 6) * .pi / 180
            return look(from: Vec3(cos(a), height, sin(a)), at: .zero)
        }
        #expect(ring.nextGap(from: camera(0))?.steps == 0)
        for i in 0..<29 { ring.add(camera(i)) }
        let gap = try #require(ring.nextGap(from: camera(0)))
        #expect(gap.steps == -1 && gap.sector == 29 && gap.band == 0)
        ring.add(camera(29))
        #expect(ring.nextGap(from: camera(0))?.band == 1)
        for h in [0.5, 1.5] { for i in 0..<30 { ring.add(camera(i, height: h)) } }
        #expect(ring.nextGap(from: camera(0)) == nil)
    }
}
