/// Position desselben Bilddetails in zwei Fotos. Pixelmitten ab der linken
/// oberen Ecke, jeweils durch die eigene Bildbreite bzw. -höhe geteilt.
public struct ImageMatch: Sendable {
    public let source, target: SIMD2<Double>

    public init(source: SIMD2<Double>, target: SIMD2<Double>) {
        self.source = source
        self.target = target
    }
}

/// Lokaler Vergleich kleiner Graustufenbilder. Die Punkte zeigen nur,
/// wo tatsächlich gemeinsame Details gefunden wurden.
public struct ImageFeatures: Sendable {
    private struct Feature: Sendable {
        let point: SIMD2<Double>
        let bits: SIMD4<UInt64>

        /// Die vier Vierteldrehungen durch zyklisches Vertauschen der
        /// Bitgruppen prüfen. So darf sich die Haltung des Handys ändern.
        func closestRotation(to other: Feature) -> (distance: Int, turn: Int) {
            var a = other.bits
            var best = 257, turn = 0
            for i in 0..<4 {
                let d = a ^ bits
                let score = d.x.nonzeroBitCount + d.y.nonzeroBitCount + d.z.nonzeroBitCount + d.w.nonzeroBitCount
                if score < best { best = score; turn = i }
                a = SIMD4(a.y, a.z, a.w, a.x)
            }
            return (best, turn)
        }
    }

    private let features: [Feature]
    private let aspect: SIMD2<Double>
    public var count: Int { features.count }

    /// Eine Zeile besteht aus genau width Bytes. Beide Bilder mit der gleichen
    /// langen Seite (empfohlen 512 Pixel) und ohne Verzerrung verkleinern.
    public init(gray: [UInt8], width: Int, height: Int) {
        guard (48...1024).contains(width), (48...1024).contains(height), gray.count == width * height else {
            features = []
            aspect = .zero
            return
        }
        let dimensions = SIMD2(Double(width), Double(height))
        aspect = dimensions / Double(max(width, height))

        // In einem 5×5-Fenster die Helligkeit und die Änderungen entlang
        // beider Achsen sammeln. Nur zwei kräftige Richtungen ergeben eine Ecke.
        func pixel(_ i: Int) -> SIMD4<Int32> {
            let dx = Int32(gray[i + 1]) - Int32(gray[i - 1])
            let dy = Int32(gray[i + width]) - Int32(gray[i - width])
            return SIMD4(dx * dx, dx * dy, dy * dy, Int32(gray[i]))
        }
        var columns = [SIMD4<Int32>](repeating: .zero, count: width)
        var smooth = [UInt16](repeating: 0, count: gray.count)
        var scores = [Int](repeating: 0, count: gray.count)
        for y in 1..<(height - 1) {
            var box = SIMD4<Int32>.zero
            for x in 1..<(width - 1) {
                let i = y * width + x
                columns[x] &+= pixel(i)
                if y > 5 { columns[x] &-= pixel(i - 5 * width) }
                box &+= columns[x]
                if x > 5 { box &-= columns[x - 5] }
                guard x >= 5, y >= 5 else { continue }
                let centre = i - 2 * width - 2
                smooth[centre] = UInt16(box.w)
                let a = Int(box.x), b = Int(box.y), c = Int(box.z)
                let score = (a * c - b * b) / max(1, a + c)
                if score >= 25 * 100 { scores[centre] = score }
            }
        }

        // Stärkste Ecken je Feld. So verdrängt eine besonders strukturreiche
        // Stelle nicht alle anderen Teile des Motivs.
        let side = max(width, height) / 8 + 1
        var cells = [[Int]](repeating: [], count: 64)
        let neighbours = [-width - 1, -width, -width + 1, -1, 1, width - 1, width, width + 1]
        for y in 14..<(height - 14) {
            for x in 14..<(width - 14) {
                let i = y * width + x
                guard scores[i] > 0, !neighbours.contains(where: { scores[i + $0] > scores[i] }) else { continue }
                cells[(y / side) * 8 + x / side].append(i)
            }
        }
        let pairs = Self.pattern.map { a, b in
            (a.x + width * a.y, b.x + width * b.y)
        }
        var selected: [Feature] = []
        var taken = [Bool](repeating: false, count: gray.count)
        for cell in cells {
            var remaining = 10
            for i in cell.sorted(by: { scores[$0] > scores[$1] }) where !taken[i] {
                var bits = SIMD4<UInt64>.zero
                for (j, pair) in pairs.enumerated() where smooth[i + pair.0] < smooth[i + pair.1] {
                    bits[j / 64] |= 1 << (j % 64)
                }
                let p = SIMD2(Double(i % width) + 0.5, Double(i / width) + 0.5)
                selected.append(Feature(point: p / dimensions, bits: bits))
                for dy in -5...5 {
                    for dx in -5...5 { taken[i + dy * width + dx] = true }
                }
                remaining -= 1
                if remaining == 0 { break }
            }
        }
        features = selected
    }

    /// 64 feste Helligkeitsvergleiche in vier Richtungen. Die Reihenfolge
    /// der Helligkeiten bleibt auch bei leicht veränderter Belichtung stabil.
    private static let pattern: [(SIMD2<Int>, SIMD2<Int>)] = {
        var seed: UInt32 = 718
        func coordinate() -> Int {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return Int(seed >> 16) % 23 - 11
        }
        var pairs: [(SIMD2<Int>, SIMD2<Int>)] = []
        while pairs.count < 64 {
            let a = SIMD2(coordinate(), coordinate()), b = SIMD2(coordinate(), coordinate())
            if abs(a.x - b.x) + abs(a.y - b.y) >= 6 { pairs.append((a, b)) }
        }
        for i in 0..<192 {
            let (a, b) = pairs[i]
            pairs.append((SIMD2(-a.y, a.x), SIMD2(-b.y, b.x)))
        }
        return pairs
    }()

    private struct Best {
        var index = -1, distance = 257, second = 257, turn = 0

        mutating func add(_ i: Int, _ d: Int, _ rotation: Int) {
            if d < distance {
                second = distance
                distance = d
                index = i
                turn = rotation
            } else if d < second { second = d }
        }

        // Auch die zweitbeste Stelle muss deutlich schlechter passen.
        var clear: Bool { distance <= 68 && distance * 5 < second * 4 }
    }

    public func matches(to other: ImageFeatures) -> [ImageMatch] {
        guard count >= PhotoOverlap.minimum, other.count >= PhotoOverlap.minimum else { return [] }
        var forward = [Best](repeating: Best(), count: count)
        var backward = [Best](repeating: Best(), count: other.count)
        for (i, a) in features.enumerated() {
            for (j, b) in other.features.enumerated() {
                let (d, turn) = a.closestRotation(to: b)
                forward[i].add(j, d, turn)
                backward[j].add(i, d, turn)
            }
        }

        // Gegenseitige, eindeutige Treffer in ein gemeinsames Maß bringen.
        var candidates: [(match: ImageMatch, turn: Int, source: SIMD2<Double>, target: SIMD2<Double>)] = []
        for (i, f) in forward.enumerated() where f.clear && backward[f.index].clear && backward[f.index].index == i {
            let match = ImageMatch(source: features[i].point, target: other.features[f.index].point)
            var p = match.source * aspect
            for _ in 0..<f.turn { p = SIMD2(-p.y, p.x) }
            candidates.append((match, f.turn, p, match.target * other.aspect))
        }

        // Nachbarpunkte müssen sich ähnlich bewegen. Der erlaubte Fehler
        // wächst mit dem Abstand, damit schräge Ansichten möglich bleiben.
        func length(_ p: SIMD2<Double>) -> Double { (p.x * p.x + p.y * p.y).squareRoot() }
        var result: [ImageMatch] = []
        for a in candidates {
            var support = 0, span = 0.0
            for b in candidates where a.turn == b.turn {
                let u = a.source - b.source, v = a.target - b.target
                let d = min(length(u), length(v))
                guard d > 0, d < 0.4, length(u - v) < 0.008 + min(0.04, 0.25 * d) else { continue }
                support += 1
                span = max(span, d)
                if support >= 3, span >= 0.055 {
                    result.append(a.match)
                    break
                }
            }
        }
        return result.count >= PhotoOverlap.minimum ? result : []
    }
}
