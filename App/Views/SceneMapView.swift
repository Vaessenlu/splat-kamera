import ScanCore
import SwiftUI

/// Karte der Fotopositionen. Von oben (Minikarte) oder frei drehbar (Auswertung).
struct SceneMapView: View {
    var photos: [PhotoRecord]
    var current: Pose?
    var currentLens: Lens = .wide
    var ring: RingCoverage?
    var surface: [SurfaceCoverage.Patch] = []
    var interactive = false

    @State private var yaw = 0.6
    @State private var pitch = 0.9
    @State private var zoom = 1.0
    @GestureState private var drag = CGSize.zero
    @GestureState private var pinch = 1.0

    var body: some View {
        Canvas { ctx, size in
            var positions = photos.map(\.pose.position) + (current.map { [$0.position] } ?? [])
            if let centre = ring?.centre { positions.append(centre) }
            if interactive { positions += surface.map(\.point) }
            guard let first = positions.first else { return }
            var lo = first, hi = first
            for p in positions { lo = Vec3(min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z)); hi = Vec3(max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z)) }
            let mid = (lo + hi) / 2
            let extent = max((hi - lo).scanLength, 1.5) * (interactive ? 1.5 : 1.15)
            let scale = min(size.width, size.height) / extent * zoom * pinch
            let y = interactive ? yaw + drag.width * 0.01 : 0
            let p = interactive ? min(max(pitch + drag.height * 0.01, 0), .pi / 2) : .pi / 2 // 90° = senkrecht von oben

            func project(_ w: Vec3) -> CGPoint {
                let d = w - mid
                let x = d.x * cos(y) - d.z * sin(y), z = d.x * sin(y) + d.z * cos(y)
                return CGPoint(x: size.width / 2 + x * scale, y: size.height / 2 + (z * sin(p) - d.y * cos(p)) * scale)
            }

            for s in surface {
                let c: Color = switch s.level {
                case .none: .red.opacity(0.5)
                case .weak: .yellow.opacity(0.45)
                case .good: .green.opacity(0.35)
                }
                let q = project(s.point), r = max(1, 0.05 * scale)
                ctx.fill(Path(CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r)), with: .color(c))
            }

            let size0 = interactive ? 0.18 : max(0.18, 9 / scale)
            for photo in photos { draw(photo.pose, lens: photo.lens, color: Color(MarkerKind(photo).color), length: size0, width: 1.2) }
            if let c = ring?.centre {
                let q = project(c)
                ctx.stroke(Path(ellipseIn: CGRect(x: q.x - 5, y: q.y - 5, width: 10, height: 10)), with: .color(.white), lineWidth: 1.5)
            }
            if let current { draw(current, lens: currentLens, color: .white, length: size0 * 1.5, width: 2.2) }

            func draw(_ pose: Pose, lens: Lens, color: Color, length: Double, width: Double) {
                let k = Intrinsics(width: 4, height: 3, focal35mm: lens.nominalFocal35(on: DeviceInfo.model))
                let hx = min(2 / k.fx, 1.1) * length, hy = min(1.5 / k.fy, 0.8) * length
                let tip = project(pose.position)
                let c = [Vec3(-hx, hy, -length), Vec3(hx, hy, -length), Vec3(hx, -hy, -length), Vec3(-hx, -hy, -length)].map { project(pose.toWorld($0)) }
                var face = Path()
                face.addLines(c)
                face.closeSubpath()
                var edges = Path()
                for q in c { edges.move(to: tip); edges.addLine(to: q) }
                ctx.fill(face, with: .color(color.opacity(0.25)))
                ctx.stroke(face, with: .color(color), lineWidth: width)
                ctx.stroke(edges, with: .color(color.opacity(0.8)), lineWidth: width * 0.7)
            }
        }
        .clipped()
        .gesture(DragGesture().updating($drag) { v, s, _ in s = v.translation }
            .onEnded { yaw += $0.translation.width * 0.01; pitch = min(max(pitch + $0.translation.height * 0.01, 0), .pi / 2) },
            isEnabled: interactive)
        .simultaneousGesture(MagnifyGesture().updating($pinch) { v, s, _ in s = v.magnification }
            .onEnded { zoom = min(max(zoom * $0.magnification, 0.5), 12) }, isEnabled: interactive)
        .accessibilityLabel("Karte mit \(photos.count) Fotopositionen")
    }
}

/// Rundum-Anzeige: innen der obere, außen der untere Ring.
struct RingView: View {
    var ring: RingCoverage
    var current: Pose?

    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2), r = min(size.width, size.height) / 2
            let here = current.flatMap { ring.cell(for: $0) }
            let next = current.flatMap { ring.nextGap(from: $0) }
            for band in 0..<3 {
                let outer = r * (1 - Double(band) * 0.27), inner = outer - r * 0.22
                for s in 0..<RingCoverage.sectors {
                    let a = Angle.degrees(Double(s) * 12 + 0.8), b = Angle.degrees(Double(s + 1) * 12 - 0.8)
                    var path = Path()
                    path.addArc(center: c, radius: outer, startAngle: a, endAngle: b, clockwise: false)
                    path.addArc(center: c, radius: inner, startAngle: b, endAngle: a, clockwise: true)
                    path.closeSubpath()
                    let active = here?.band == band && here?.sector == s
                    let target = next?.band == band && next?.sector == s
                    ctx.fill(path, with: .color(target ? .yellow : (ring.counts[band][s] > 0 ? Theme.accent : .white.opacity(0.18))))
                    if active { ctx.stroke(path, with: .color(.white), lineWidth: 2) }
                }
            }
        }
        .accessibilityLabel("Rundum-Abdeckung: unten \(Int(ring.share(band: 0) * 100)) Prozent, Mitte \(Int(ring.share(band: 1) * 100)), oben \(Int(ring.share(band: 2) * 100))")
    }
}
