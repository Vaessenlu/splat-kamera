import Foundation

/// Der Bildvergleich ist unabhängig von Speicherung, Schärfe und Raumortung.
/// Nur die Verweise und die Anzahl wiedererkannter Details bleiben im Projekt.
public struct PhotoOverlap: Sendable, Codable, Hashable {
    private enum Result: String, Codable { case first, unavailable, fewDetails, noMatch }
    private struct Link: Sendable, Codable, Hashable {
        let id: UUID
        let number, details: Int
    }
    private let result: Result
    private var links: [Link] = []
    public static let first = Self(result: .first)
    public static let unavailable = Self(result: .unavailable)
    public static let fewDetails = Self(result: .fewDetails)
    public static let noMatch = Self(result: .noMatch)
    public static let minimum = 6

    public var connected: Bool { !links.isEmpty }
    public var title: String {
        if let best = links.max(by: { $0.details < $1.details }) {
            return "\(best.details) gemeinsame Details mit Foto \(best.number)"
        }
        switch result {
        case .first: return "Erstes Foto im Abschnitt"
        case .unavailable: return "Bildvergleich nicht möglich"
        case .fewDetails: return "Zu wenig erkennbare Details"
        case .noMatch: return "Keine gemeinsamen Details gefunden"
        }
    }

    fileprivate mutating func add(_ photo: PhotoRecord, count: Int) {
        links.removeAll { $0.id == photo.id }
        links.append(Link(id: photo.id, number: photo.number, details: count))
    }

    fileprivate mutating func remove(_ id: UUID) { links.removeAll { $0.id == id } }
}

extension ScanSession {
    /// Eine kurze Folge spart Rechenzeit. Keine Vergleiche über Abschnittsgrenzen.
    public func references(for photo: PhotoRecord) -> [PhotoRecord] {
        photos.reversed().lazy.filter { $0.segment == photo.segment && $0.number < photo.number }
            .prefix(3).map { $0 }
    }

    public mutating func connect(_ id: UUID, with other: UUID, count: Int) {
        guard id != other, count >= PhotoOverlap.minimum,
              let i = photos.lastIndex(where: { $0.id == id }),
              let j = photos.lastIndex(where: { $0.id == other }),
              photos[i].segment == photos[j].segment else { return }
        let a = photos[i], b = photos[j]
        if a.overlap == nil { photos[i].overlap = .noMatch }
        if b.overlap == nil { photos[j].overlap = .noMatch }
        photos[i].overlap?.add(b, count: count)
        photos[j].overlap?.add(a, count: count)
    }

    public mutating func disconnect(_ id: UUID) {
        for i in photos.indices { photos[i].overlap?.remove(id) }
    }
}

/// Die normierten Bildstellen liegen in der aufrechten Vorschau. Ein Treffer
/// muss in BEIDEN Ansichten an dasselbe vermessene Stück passen.
struct MatchProjection {
    let pose: Pose
    let camera: Intrinsics
    init(_ photo: PhotoRecord) {
        pose = photo.uprightPose
        camera = photo.uprightIntrinsics.scaled(toWidth: 1, height: 1)
    }

    func footprint(_ world: Vec3, size: Double) -> Footprint? {
        let c = pose.toCamera(world)
        guard camera.contains(c), let uv = camera.project(c), camera.fx > 0, camera.fy > 0 else { return nil }
        // Etwa eine halbe Felddiagonale plus etwas Spiel für die geschätzte
        // RAW-Position. Bei Nahaufnahmen nie großflächig über Kanten färben.
        let radius = min(size * 0.75 / -c.z, 0.055) + 0.012
        return Footprint(centre: SIMD2(uv.u, uv.v), scale: SIMD2(1 / camera.fx, 1 / camera.fy) / radius)
    }

    struct Footprint {
        let centre, scale: SIMD2<Double>
        func contains(_ uv: SIMD2<Double>) -> Bool {
            let d = (uv - centre) * scale
            return d.x * d.x + d.y * d.y <= 1
        }
    }
}
