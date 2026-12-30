import Testing
@testable import ScanCore

@Suite struct ImageFeaturesTests {
    /// Eine Wand aus unterschiedlich hellen Kacheln. Zwei Ausschnitte können
    /// exakt über dieselben Wandkoordinaten verglichen werden.
    private func wall(_ x: Int, _ y: Int) -> UInt8 {
        var seed = UInt32(truncatingIfNeeded: x / 7) &* 2_654_435_761 &+ UInt32(truncatingIfNeeded: y / 6)
        seed = (seed ^ (seed >> 16)) &* 2_246_822_519
        seed = (seed ^ (seed >> 13)) &* 3_266_489_917
        return UInt8((seed >> 25) + 32)
    }

    private func photo(_ width: Int = 512, _ height: Int = 384,
                       pixel: (Int, Int) -> UInt8) -> ImageFeatures {
        var gray = [UInt8]()
        for y in 0..<height {
            for x in 0..<width { gray.append(pixel(x, y)) }
        }
        return ImageFeatures(gray: gray, width: width, height: height)
    }

    @Test func overlapInSensorCoordinates() {
        let first = photo(pixel: wall)
        let next = photo { x, y in wall(x + 157, y + 31) + 20 }
        let matches = first.matches(to: next)
        #expect(matches.count > 30)
        #expect(matches.allSatisfy {
            abs(($0.source.x - $0.target.x) * 512 - 157) < 2 &&
            abs(($0.source.y - $0.target.y) * 384 - 31) < 2
        })
        #expect(next.matches(to: first).count == matches.count)
    }

    @Test func tiltedView() {
        let first = photo(pixel: wall)
        func project(_ x: Double, _ y: Double) -> SIMD2<Double> {
            SIMD2(x + 64, y + 42) / (1 + x * 0.00015)
        }
        let next = photo { x, y in
            let p = project(Double(x), Double(y))
            return wall(Int(p.x), Int(p.y))
        }
        let matches = first.matches(to: next)
        let size = SIMD2<Double>(512, 384)
        let correct = matches.filter {
            let p = $0.target * size
            let error = $0.source * size - project(p.x, p.y)
            return abs(error.x) < 3 && abs(error.y) < 3
        }
        #expect(matches.count >= 20)
        #expect(correct.count * 10 >= matches.count * 9)
    }

    @Test func portraitAndLandscape() {
        let first = photo(320, 240, pixel: wall)
        let next = photo(240, 320) { x, y in wall(y, 239 - x) }
        let matches = first.matches(to: next)
        #expect(matches.count > 20)
        #expect(matches.allSatisfy {
            abs($0.source.x - $0.target.y) < 0.01 && abs($0.source.y + $0.target.x - 1) < 0.01
        })
    }

    @Test func noEvidence() {
        let plain = photo(160, 120) { _, _ in 120 }
        #expect(plain.count == 0)
        #expect(plain.matches(to: plain).isEmpty)
        #expect(ImageFeatures(gray: [], width: Int.max, height: Int.max).count == 0)
        #expect(ImageFeatures(gray: [1, 2], width: 128, height: 128).count == 0)
        let repeated = photo(320, 240) { x, y in (x / 8 + y / 8).isMultiple(of: 2) ? 0 : 255 }
        #expect(repeated.matches(to: repeated).isEmpty)
        let first = photo(320, 240, pixel: wall)
        let unrelated = photo(320, 240) { x, y in wall(x + 640, y + 480) }
        #expect(first.matches(to: unrelated).isEmpty)
    }
}

extension ImageFeaturesTests {
    /// Fünf Kameras fahren vor einer Wand entlang. Nur die linke Hälfte
    /// hat Struktur. Der Tiefensensor allein sieht beide Seiten gleich gut.
    @Test func wallWithBlankHalf() {
        let k = Intrinsics(width: 480, height: 360, fx: 320, fy: 320, cx: 240, cy: 180)
        let grid = DepthGrid(columns: 48, rows: 36, depths: Array(repeating: 1, count: 48 * 36),
                             intrinsics: k.scaled(toWidth: 48, height: 36))
        var coverage = SurfaceCoverage(preset: .object)
        var previous: (PhotoRecord, ImageFeatures)?
        for i in -2...2 {
            let camera = Pose(position: Vec3(Double(i) * 0.1, 0, 0), rotation: .identity)
            var p = record(i + 3, camera)
            p.intrinsics = k
            let current = photo(480, 360) { x, y in
                let u = x + 32 * (i + 2)
                return u < 304 ? wall(u, y) : 120
            }
            let hits = coverage.addPhoto(pose: camera, intrinsics: k, grid: grid, gridPose: camera, photoID: p.id)
            if let (prior, features) = previous {
                let matches = current.matches(to: features)
                #expect(matches.count > 30)
                coverage.confirm(matches, current: p, previous: prior, hits: hits)
            }
            previous = (p, current)
        }
        let visible = coverage.tiles(grid: grid, pose: .identity, camera: .identity, in: nil, mode: .all)
        #expect(visible.contains { $0.centre.x < -0.1 && $0.level == .good })
        let blank = visible.filter { $0.centre.x > 0.1 && $0.centre.x < 0.4 }
        #expect(!blank.isEmpty && blank.allSatisfy { $0.level == .weak })
    }
}
