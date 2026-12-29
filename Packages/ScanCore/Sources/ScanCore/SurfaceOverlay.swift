/// Welche LiDAR-Flächen im Sucher markiert werden.
public enum OverlayMode: String, Sendable, CaseIterable {
    case gaps = "Lücken"
    case all = "Alle"
    case off = "Aus"
}

/// Eine farbige Markierung in der Ebene der gemessenen Oberfläche.
public struct SurfaceTile: Sendable {
    public let level: CoverageLevel
    public let centre, u, v: Vec3
}

extension SurfaceCoverage {
    /// Nur Flächen aus dem aktuellen Tiefenbild. Beim schnellen Schwenken
    /// dürfen weder alte Markierungen noch Rückseiten ins Bild ragen.
    public func tiles(grid: DepthGrid, pose: Pose, camera: Pose, in ring: RingCoverage?,
                      mode: OverlayMode) -> [SurfaceTile] {
        guard mode != .off, DepthGrid.isAligned(from: pose, to: camera, age: 0) else { return [] }
        var result: [SurfaceTile] = []
        let k = grid.intrinsics
        for patch in visiblePatches(grid: grid, pose: pose, in: ring) {
            if mode == .gaps && patch.level == .good { continue }
            let p = patch.point, n = patch.normal
            let local = camera.toCamera(p)
            guard k.contains(local), n.scanDot((camera.position - p).scanUnit) > 0.15 else { continue }
            // Auf kurze Entfernung begrenzen, damit die Farbe nicht weit über
            // die Kante eines kleinen Motivs hinausragt.
            let half = min(size * 0.45, -local.z * 0.045)
            let axis = abs(n.scanDot(camera.right)) < 0.9 ? camera.right : camera.up
            let v = n.scanCross(axis).scanUnit * half
            let u = v.scanCross(n).scanUnit * half
            result.append(SurfaceTile(level: patch.level, centre: p + n * min(0.004, half * 0.1), u: u, v: v))
        }
        return result
    }
}
