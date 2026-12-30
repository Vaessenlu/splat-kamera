import Foundation
import ScanCore

/// Die Zuordnung zum Tiefenbild wartet auf die Rückkehr der Raumortung.
/// Die eigentlichen Bildpunkte werden danach nicht mehr benötigt.
struct PhotoComparison: Sendable {
    var status: PhotoOverlap
    var pairs: [UUID: [ImageMatch]] = [:]
}

extension LocalFeatures {
    func compare(_ photo: PhotoRecord, with previous: [PhotoRecord], folder: URL) -> PhotoComparison {
        guard !previous.isEmpty else { return PhotoComparison(status: .first) }
        guard let source = features(for: photo, folder: folder) else { return PhotoComparison(status: .unavailable) }
        guard source.count >= PhotoOverlap.minimum else { return PhotoComparison(status: .fewDetails) }
        var result = PhotoComparison(status: .unavailable)
        for reference in previous {
            guard let target = features(for: reference, folder: folder) else { continue }
            result.status = .noMatch
            let matches = source.matches(to: target)
            if matches.count >= PhotoOverlap.minimum { result.pairs[reference.id] = matches }
        }
        return result
    }
}
