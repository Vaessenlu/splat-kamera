import Foundation

/// Geschätzte Oberfläche in m². Eine Fotofläche gehört entweder zu Gelb
/// oder zu Grün. Wiederholte Fotos vergrößern die Fläche nicht.
public struct SurfaceArea: Equatable, Sendable {
    public fileprivate(set) var missing = 0.0
    public fileprivate(set) var weak = 0.0
    public fileprivate(set) var good = 0.0
    public fileprivate(set) var atLimit = false
    public var photographed: Double { good + weak }
    public var total: Double { photographed + missing }
    public var photographedShare: Double { total > 0 ? photographed / total : 0 }
    public init() {}

    fileprivate mutating func add(_ value: Double, level: CoverageLevel) {
        switch level {
        case .none: missing += value
        case .weak: weak += value
        case .good: good += value
        }
    }
}

extension SurfaceCoverage {
    /// Je Fläche auf die Ebene mit dem geringsten Schrägblick projizieren.
    /// Bei einer schrägen Wand kann ein Rasterfeld mehrere Tiefenzellen
    /// schneiden. Der Schnitt mit der Feldmitte trennt echte zweite Flächen
    /// von Mehrfachmessungen derselben Wand.
    public func area(in ring: RingCoverage?) -> SurfaceArea {
        struct Face {
            let axis, u, v: Int
            let depth, area: Double
            let level: CoverageLevel
        }
        var result = SurfaceArea()
        guard size > 0, size.isFinite else { return result }
        result.atLimit = patches.count >= Self.maxPatches
        var faces: [Face] = []
        for patch in selectedPatches(in: ring) {
            let n = patch.normal, p = patch.point
            var d = abs(n.y) > abs(n.x) ? 1 : 0
            if abs(n.z) > abs(n[d]) { d = 2 }
            guard abs(n[d]) >= 0.5, key(p) != nil else { continue }
            let a = (d + 1) % 3, b = (d + 2) % 3
            let u = floor(p[a] / size), v = floor(p[b] / size)
            let du = p[a] - (u + 0.5) * size, dv = p[b] - (v + 0.5) * size
            let depth = p[d] + (du * n[a] + dv * n[b]) / n[d]
            faces.append(Face(axis: n[d] > 0 ? d : d + 3, u: Int(u), v: Int(v),
                              depth: depth, area: size * size / abs(n[d]), level: patch.level))
        }
        faces.sort { ($0.axis, $0.u, $0.v, $0.depth) < ($1.axis, $1.u, $1.v, $1.depth) }
        var i = 0
        while i < faces.count {
            let first = faces[i]
            var level = first.level, area = first.area
            var j = i + 1
            while j < faces.count {
                let other = faces[j]
                guard other.axis == first.axis, other.u == first.u, other.v == first.v,
                      other.depth - first.depth < 0.75 * size else { break }
                // Ein Treffer zählt. Bei abweichender Bewertung kein Grün.
                if level != other.level { level = .weak }
                area += other.area
                j += 1
            }
            result.add(area / Double(j - i), level: level)
            i = j
        }
        return result
    }
}
