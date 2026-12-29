import Foundation

/// Die Weltkoordinaten der gewählten Flächen bleiben auch beim Wechsel der
/// Blickrichtung erhalten. Der letzte gute Blick hilft bei Verdeckung.
struct TargetSelection: Sendable, Codable {
    let centre: Vec3
    var eye: Vec3
    var surface: Vec3
    var keys: Set<SurfaceCoverage.Key> = []

    /// Für den Tiefenvergleich die Fläche nahe der angepeilten Mitte merken,
    /// auch wenn man inzwischen auf der anderen Seite des Objekts steht.
    mutating func follow(_ samples: [SurfaceSample], from position: Vec3) {
        let view = (centre - position).scanUnit
        var best = 0.997 // höchstens rund 4° von der Mitte
        for sample in samples {
            let alignment = (sample.point - position).scanUnit.scanDot(view)
            if alignment > best {
                best = alignment
                eye = position
                surface = sample.point
            }
        }
    }
}

extension DepthGrid {
    /// Zusammenhängende Flächen im aktuellen Tiefenbild. Die erste Auswahl
    /// beginnt am Fadenkreuz. Später dienen schon bekannte Flächen als Start.
    func connectedSurface(pose: Pose, ring: RingCoverage, target: TargetSelection,
                          isKnown: (SurfaceSample) -> Bool) -> [SurfaceSample] {
        let centre = pose.toCamera(ring.centre)
        guard let radius = ring.radius, columns > 1, rows > 1 else { return [] }
        var image = [SurfaceSample?](repeating: nil, count: depths.count)
        var queue: [Int] = []
        let reference = target.eye - target.centre
        let changedSide = reference.scanAngle(to: pose.position - ring.centre) > 40
        let front = reference.scanUnit
        let tolerance = min(0.10, max(0.025, radius * 0.06))
        let focal = min(intrinsics.fx, intrinsics.fy)
        guard focal > 0 else { return [] }

        // Neue Flächen am Rand nicht über Tiefensprünge oder die Auflagefläche
        // hinweg fortsetzen. Die Höhenachse bleibt auch im Hochformat dieselbe.
        for r in 0..<(rows - 1) {
            for c in 0..<(columns - 1) {
                guard let p = cameraPoint(c, r) else { continue }
                let delta = p - centre
                guard delta.scanDot(delta) <= radius * radius,
                      let right = cameraPoint(c + 1, r), let down = cameraPoint(c, r + 1) else { continue }
                let step = max(0.025, min(0.15, -p.z * 1.8 / focal))
                guard abs(right.z - p.z) < step, abs(down.z - p.z) < step else { continue }
                var n = (right - p).scanCross(down - p).scanUnit
                guard n.scanLength > 0.5 else { continue }
                if n.scanDot(p) > 0 { n = -n }
                // Ein Hintergrund hinter der Mitte zeigt nach innen.
                guard n.scanDot(delta) >= -tolerance else { continue }
                let point = pose.toWorld(p), normal = pose.rotation.rotate(n)
                if normal.y > 0.90 && point.y < ring.centre.y - tolerance { continue }
                let i = r * columns + c
                let sample = SurfaceSample(point: point, normal: normal)
                image[i] = sample
                if isKnown(sample) { queue.append(i) }
            }
        }

        // Auf einer neuen Seite gibt es anfangs ggf. keine Überlappung. Nur
        // direkt an der projizierten Mitte einen weiteren Startpunkt zulassen.
        // Bei fast gleicher Sicht keine Verdeckung als neues Motiv akzeptieren.
        if queue.isEmpty, intrinsics.contains(centre), let uv = intrinsics.project(centre) {
            let x = Int(uv.u.rounded()), y = Int(uv.v.rounded())
            var best = Double.infinity
            for r in [y - 1, y] where (0..<rows).contains(r) {
                for c in [x - 1, x] where (0..<columns).contains(c) {
                    let i = r * columns + c
                    guard let s = image[i] else { continue }
                    let delta = s.point - target.surface
                    guard changedSide || abs(delta.scanDot(front)) <= tolerance + 0.2 * delta.scanLength else { continue }
                    let dx = Double(c) + 0.5 - uv.u, dy = Double(r) + 0.5 - uv.v
                    let score = dx * dx + dy * dy
                    if score < best { queue = [i]; best = score }
                }
            }
        }

        // Vier Nachbarn je Messpunkt, keine diagonalen Brücken über Lücken.
        var out: [SurfaceSample] = []
        for i in queue { if let s = image[i] { out.append(s); image[i] = nil } }
        var cursor = 0
        while cursor < queue.count {
            let i = queue[cursor], s = out[cursor]
            cursor += 1
            let step = max(0.025, min(0.15, Double(depths[i]) * 1.8 / focal))
            for j in [i - 1, i + 1, i - columns, i + columns] {
                guard image.indices.contains(j), let next = image[j],
                      abs(Double(depths[i] - depths[j])) < step,
                      s.normal.scanDot(next.normal) > 0.5 else { continue }
                image[j] = nil
                out.append(next)
                queue.append(j)
            }
        }
        return out
    }
}
