extension PhotoRecord {
    /// Ältere Serien konnten eine ungenaue Position ohne eigene Warnung speichern.
    public var reviewFlags: Set<PhotoFlag> {
        var result = flags
        if rawPositionIssue != nil || positionSigma > 0.1 { result.insert(.trackingLimited) }
        if sharpness?.isBlurry == true { result.insert(.imageBlurry) }
        return result
    }
}

/// Dateizahlen und Warnungen gelten für das ganze Projekt. Nur der letzte
/// Abschnitt hat eine aktuelle Karte und lässt sich direkt weiter aufnehmen.
public struct ProjectReview: Sendable {
    public private(set) var raw = 0, jpg = 0, large = 0, sharpnessOpen = 0
    public private(set) var lenses: [Lens: Int] = [:]
    public private(set) var warningCounts: [PhotoFlag: Int] = [:]
    public let active: [PhotoRecord]
    public let eligible: Int
    public let ring: RingCoverage?
    public let gap: Gap?
    public let retakes: [PhotoRecord]

    public init(_ session: ScanSession) {
        let current = session.activePhotos
        active = current
        eligible = current.count { $0.countsForCoverage }
        var ring = session.ring
        ring?.recount(current)
        self.ring = ring
        gap = ring.flatMap { Gap.largest(in: $0, photos: current) }
        retakes = current.filter { photo in
            guard !photo.countsForCoverage else { return false }
            // Für die gleiche Ringrichtung kann es inzwischen ein Ersatzfoto geben.
            guard let ring, photo.intrinsics.contains(photo.pose.toCamera(ring.centre)),
                  let cell = ring.cell(for: photo.pose) else { return true }
            return ring.counts[cell.band][cell.sector] == 0
        }
        for p in session.photos {
            if p.mode == .raw { raw += 1 } else { jpg += 1 }
            // Wie bei der Aufnahme zählt die gelieferte Bildgröße, nicht der RAW-Wunsch.
            if RawFormat.isFullSize(width: p.intrinsics.width, height: p.intrinsics.height) { large += 1 }
            lenses[p.lens, default: 0] += 1
            let flags = p.reviewFlags
            for flag in flags { warningCounts[flag, default: 0] += 1 }
            if p.sharpness?.verdict != .clear && !flags.contains(.imageBlurry) { sharpnessOpen += 1 }
        }
    }

    public struct Gap: Sendable {
        public let band: Int
        public let count: Int
        /// Nummern der Nachbarfotos zur Orientierung. Bei leerem Ring gibt es keine.
        public let before, after: Int?

        fileprivate static func largest(in ring: RingCoverage, photos: [PhotoRecord]) -> Gap? {
            let n = RingCoverage.sectors
            var best = 0, height = 0, start = 0
            // Bei gleich großen Lücken mit der mittleren Runde beginnen.
            for band in [1, 0, 2] {
                let cells = ring.counts[band]
                guard let first = cells.firstIndex(where: { $0 > 0 }) else {
                    return Gap(band: band, count: n, before: nil, after: nil)
                }
                var length = 0
                for step in 1..<n {
                    let sector = (first + step) % n
                    length = cells[sector] == 0 ? length + 1 : 0
                    if length > best {
                        best = length
                        height = band
                        start = (sector + n - length + 1) % n
                    }
                }
            }
            guard best > 0 else { return nil }
            func neighbour(_ sector: Int) -> Int? {
                photos.last { p in
                    guard p.countsForCoverage, p.intrinsics.contains(p.pose.toCamera(ring.centre)),
                          let cell = ring.cell(for: p.pose) else { return false }
                    return cell.band == height && cell.sector == sector
                }?.number
            }
            return Gap(band: height, count: best, before: neighbour((start + n - 1) % n),
                       after: neighbour((start + best) % n))
        }
    }
}
