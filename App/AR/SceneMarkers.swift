import RealityKit
import ScanCore
import SwiftUI
import UIKit

enum MarkerKind: Hashable {
    case exact, estimated, problem

    init(_ p: PhotoRecord) {
        if !p.flags.isEmpty { self = .problem }
        else { self = p.poseIsExact ? .exact : .estimated }
    }

    var color: UIColor {
        switch self {
        case .exact: UIColor(red: 0.18, green: 0.85, blue: 0.65, alpha: 1)
        case .estimated: UIColor(red: 0.30, green: 0.70, blue: 1.0, alpha: 1)
        case .problem: UIColor(red: 1.0, green: 0.58, blue: 0.15, alpha: 1)
        }
    }
}

/// Zeichnet je Foto eine kleine Kamerapyramide an der Aufnahmestelle, dazu die Flächenabdeckung.
@MainActor final class SceneMarkers {
    private let root = AnchorEntity(world: .zero)
    private let photoRoot = Entity()
    private var coverageEntity: ModelEntity?
    private var centreEntity: ModelEntity?
    private var entities: [UUID: Entity] = [:]
    private var frames: [Lens: MeshResource] = [:]
    private var panes: [Lens: MeshResource] = [:]
    var showImages = false

    /// Länge der Pyramide in Metern.
    private static let depth: Float = 0.12

    init(_ view: ARView) {
        root.addChild(photoRoot)
        view.scene.addAnchor(root)
    }

    // MARK: Fotos

    private static func halfExtent(_ l: Lens) -> SIMD2<Float> {
        let k = Intrinsics(width: 4, height: 3, focal35mm: l.nominalFocal35)
        // Das 0,5x wäre in voller Breite unübersichtlich groß: Pyramide wird verkürzt, Winkel bleibt.
        return SIMD2(Float(2 / k.fx), Float(1.5 / k.fy))
    }

    private static func length(_ l: Lens) -> Float {
        switch l {
        case .ultraWide: depth * 0.6
        case .wide: depth
        case .tele: depth * 1.8
        }
    }

    private func frameMesh(_ l: Lens) -> MeshResource? {
        if let m = frames[l] { return m }
        let d = Self.length(l), h = Self.halfExtent(l) * d
        let tip = SIMD3<Float>.zero
        let c = [SIMD3(-h.x, h.y, -d), SIMD3(h.x, h.y, -d), SIMD3(h.x, -h.y, -d), SIMD3(-h.x, -h.y, -d)]
        var lines: [(SIMD3<Float>, SIMD3<Float>)] = []
        for i in 0..<4 { lines.append((tip, c[i])); lines.append((c[i], c[(i + 1) % 4])) }
        let m = Self.lineMesh(lines, radius: 0.0012)
        frames[l] = m
        return m
    }

    /// Dünne Stäbe mit quadratischem Querschnitt.
    static func lineMesh(_ lines: [(SIMD3<Float>, SIMD3<Float>)], radius r: Float) -> MeshResource? {
        var pos: [SIMD3<Float>] = [], idx: [UInt32] = []
        for (a, b) in lines {
            let dir = simd_normalize(b - a)
            let helper: SIMD3<Float> = abs(dir.y) < 0.9 ? [0, 1, 0] : [1, 0, 0]
            let u = simd_normalize(simd_cross(dir, helper)) * r, v = simd_normalize(simd_cross(dir, u)) * r
            let o = UInt32(pos.count)
            for p in [a, b] { pos += [p + u + v, p - u + v, p - u - v, p + u - v] }
            for i in 0..<UInt32(4) {
                let j = (i + 1) % 4
                idx += [o + i, o + j, o + 4 + j, o + i, o + 4 + j, o + 4 + i]
                idx += [o + i, o + 4 + j, o + j, o + i, o + 4 + i, o + 4 + j] // auch von innen sichtbar
            }
        }
        var d = MeshDescriptor(name: "linien")
        d.positions = MeshBuffer(pos)
        d.primitives = .triangles(idx)
        return try? MeshResource.generate(from: [d])
    }

    private func paneMesh(_ l: Lens) -> MeshResource? {
        if let m = panes[l] { return m }
        let d = Self.length(l), h = Self.halfExtent(l) * d
        var m = MeshDescriptor(name: "bild")
        m.positions = MeshBuffer([SIMD3(-h.x, h.y, -d), SIMD3(h.x, h.y, -d), SIMD3(h.x, -h.y, -d), SIMD3(-h.x, -h.y, -d)])
        m.textureCoordinates = MeshBuffer([SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)])
        m.primitives = .triangles([0, 3, 2, 0, 2, 1, 0, 2, 3, 0, 1, 2]) // beidseitig
        let r = try? MeshResource.generate(from: [m])
        panes[l] = r
        return r
    }

    func show(_ p: PhotoRecord, thumbnail: URL?) {
        entities[p.id]?.removeFromParent()
        let e = Entity()
        let color = MarkerKind(p).color
        if let m = frameMesh(p.lens) { e.addChild(ModelEntity(mesh: m, materials: [UnlitMaterial(color: color)])) }
        if let m = paneMesh(p.lens) {
            var material = UnlitMaterial(color: color.withAlphaComponent(0.22))
            material.blending = .transparent(opacity: 0.22)
            if showImages, let thumbnail, let texture = Self.texture(thumbnail, turnsBack: p.clockwiseTurns) {
                material = UnlitMaterial(texture: texture)
            }
            e.addChild(ModelEntity(mesh: m, materials: [material]))
        }
        e.transform = Transform(matrix: p.pose.matrix)
        photoRoot.addChild(e)
        entities[p.id] = e
    }

    /// Vorschaubilder sind aufrecht gespeichert, die Pyramide liegt in Sensorlage: zurückdrehen.
    private static func texture(_ url: URL, turnsBack: Int) -> TextureResource? {
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        let landscape = turnsBack % 2 == 0
        let size = CGSize(width: 320, height: 240)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let turned = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            ctx.cgContext.translateBy(x: size.width / 2, y: size.height / 2)
            ctx.cgContext.rotate(by: -CGFloat(turnsBack) * .pi / 2)
            let s = landscape ? size : CGSize(width: size.height, height: size.width)
            image.draw(in: CGRect(x: -s.width / 2, y: -s.height / 2, width: s.width, height: s.height))
        }
        guard let cg = turned.cgImage else { return nil }
        return try? TextureResource(image: cg, options: .init(semantic: .color))
    }

    func move(_ id: UUID, to pose: Pose) { entities[id]?.transform = Transform(matrix: pose.matrix) }

    func remove(_ id: UUID) { entities.removeValue(forKey: id)?.removeFromParent() }

    func clear() {
        entities.values.forEach { $0.removeFromParent() }
        entities = [:]
        coverageEntity?.removeFromParent()
        coverageEntity = nil
        setCentre(nil)
    }

    /// Pyramiden direkt vor der Linse ausblenden, sie würden das Bild verdecken.
    func updateVisibility(camera: Vec3) {
        let c = SIMD3<Float>(Float(camera.x), Float(camera.y), Float(camera.z))
        for e in entities.values { e.isEnabled = simd_distance(e.position, c) > 0.25 }
    }

    // MARK: Abdeckung

    struct CoverageMesh: Sendable {
        var positions: [[SIMD3<Float>]] = [[], [], []]
        var indices: [[UInt32]] = [[], [], []]
    }

    /// Kleine Kacheln auf den erkannten Flächen: rot = noch kein Foto, gelb = zu wenig, grün = gut.
    nonisolated static func coverageMesh(_ c: SurfaceCoverage, around p: Vec3, in ring: RingCoverage?) -> CoverageMesh {
        var out = CoverageMesh()
        let half = c.size * 0.175
        for patch in c.nearest(to: p, radius: 6, limit: 3000, in: ring) {
            let i = patch.level.rawValue
            let n = patch.normal
            guard n.scanLength > 0.5 else { continue }
            let helper = abs(n.y) < 0.9 ? Vec3(0, 1, 0) : Vec3(1, 0, 0)
            let u = n.scanCross(helper).scanUnit * half, v = n.scanCross(u).scanUnit * half
            let m = patch.point + n * 0.01
            let o = UInt32(out.positions[i].count)
            for q in [m + u + v, m - u + v, m - u - v, m + u - v] { out.positions[i].append(SIMD3(Float(q.x), Float(q.y), Float(q.z))) }
            out.indices[i] += [o, o + 1, o + 2, o, o + 2, o + 3, o, o + 2, o + 1, o, o + 3, o + 2]
        }
        return out
    }

    func showCoverage(_ m: CoverageMesh?) {
        guard let m else {
            coverageEntity?.removeFromParent()
            coverageEntity = nil
            return
        }
        let colors: [UIColor] = [.systemRed, .systemYellow, .systemGreen]
        var parts: [MeshDescriptor] = [], materials: [any RealityKit.Material] = []
        for i in 0..<3 where !m.positions[i].isEmpty {
            var d = MeshDescriptor(name: "stufe\(i)")
            d.positions = MeshBuffer(m.positions[i])
            d.primitives = .triangles(m.indices[i])
            d.materials = .allFaces(UInt32(materials.count))
            parts.append(d)
            var material = UnlitMaterial(color: colors[i])
            material.blending = .transparent(opacity: i == 2 ? 0.35 : 0.7)
            materials.append(material)
        }
        guard !parts.isEmpty, let mesh = try? MeshResource.generate(from: parts) else {
            showCoverage(nil)
            return
        }
        if let e = coverageEntity {
            e.model = ModelComponent(mesh: mesh, materials: materials)
        } else {
            let e = ModelEntity(mesh: mesh, materials: materials)
            root.addChild(e)
            coverageEntity = e
        }
    }

    // MARK: Objektmitte

    func setCentre(_ p: Vec3?) {
        centreEntity?.removeFromParent()
        centreEntity = nil
        guard let p else { return }
        let e = ModelEntity(mesh: .generateSphere(radius: 0.03), materials: [UnlitMaterial(color: .white)])
        e.position = SIMD3(Float(p.x), Float(p.y), Float(p.z))
        root.addChild(e)
        centreEntity = e
    }
}
