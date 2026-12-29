import Foundation

/// Tatsächliche Grenzen des Objektivs für die gerade gewählte Aufnahmeart.
public struct ManualLimits: Sendable, Equatable {
    public let iso, time, aperture: ClosedRange<Double>
    public let canFocus, canBalance: Bool

    public init(iso: ClosedRange<Double>, time: ClosedRange<Double>, aperture: ClosedRange<Double>,
                canFocus: Bool, canBalance: Bool) {
        self.iso = iso
        self.time = time
        self.aperture = aperture
        self.canFocus = canFocus
        self.canBalance = canBalance
    }

    /// Kurze Zeiten zuerst. Auch ein schmaler Bereich ohne übliche Stufe
    /// lässt sich über die tatsächlichen Grenzen der Kamera nutzen.
    public var shutterTimes: [Double] {
        let denominators: [Double] = [64000, 50000, 40000, 32000, 25000, 20000, 16000, 12800, 10000,
                                      8000, 6400, 5000, 4000, 3200, 2500, 2000, 1600, 1250, 1000,
                                      800, 640, 500, 400, 320, 250, 200, 160, 125, 100, 80, 60, 50,
                                      40, 30, 25, 20, 15, 13, 10, 8, 6, 5, 4, 3, 2, 1]
        let choices = denominators.map { 1 / $0 } + [time.lowerBound, time.upperBound]
        return Set(choices.filter { $0.isFinite && $0 > 0 && time.contains($0) }).sorted()
    }
}

/// Nur abweichende Vorgaben speichern. Ein leeres Feld behält den Vorschlag.
public struct ManualAdjustments: Codable, Hashable, Sendable {
    public var iso, time, aperture, temperature, tint, lensPosition: Double?
    public var refocus = false

    public init() {}

    public var isEmpty: Bool {
        iso == nil && time == nil && aperture == nil && temperature == nil
            && tint == nil && lensPosition == nil && !refocus
    }

    /// Den Weißabgleich rechnet die App erst am jeweiligen Objektiv in
    /// Farbverstärkungen um. Eine verstellte Linse verliert die alte Distanz.
    public func applying(to base: LockRecord, limits: ManualLimits) -> LockRecord {
        func bounded(_ value: Double?, _ range: ClosedRange<Double>) -> Double? {
            guard let value, value.isFinite, range.lowerBound.isFinite, range.upperBound.isFinite else { return nil }
            return min(max(value, range.lowerBound), range.upperBound)
        }
        var result = base
        if let n = bounded(iso, limits.iso), n > 0 { result.iso = n }
        if let n = bounded(time, limits.time), n > 0 { result.time = n }
        if let n = bounded(aperture, limits.aperture), n > 0 { result.aperture = n }
        if limits.canBalance {
            if let n = bounded(temperature, 2500...9000) { result.temperature = n }
            if let n = bounded(tint, -100...100) { result.tint = n }
        }
        if limits.canFocus {
            if refocus {
                result.lensPosition = nil
                result.focusDistance = nil
            } else if let n = bounded(lensPosition, 0...1), n != base.lensPosition {
                result.lensPosition = n
                result.focusDistance = nil
            }
        }
        return result
    }
}

extension ScanSession {
    /// Eine belegte Gruppe erhält bei neuen Zielwerten genau eine Nachfolgerin.
    /// Weitere Änderungen vor dem ersten Foto bleiben in derselben Gruppe.
    public mutating func setAdjustedLock(_ lock: LockRecord, for lens: Lens) {
        var next = lock
        if let previous = self.lock(lens) {
            next.generation = previous.generation
            if !previous.sameSettings(as: next), previous.generation < Int.max,
               photos.contains(where: { photo in
                   guard photo.lens == lens else { return false }
                   let suffix = photo.group.split(separator: "_").last
                   let number = suffix.flatMap { $0.first == "v" ? Int($0.dropFirst()) : nil } ?? 1
                   return number == previous.generation
               }) {
                next.generation += 1
            }
        }
        setLock(next, for: lens)
    }
}

private extension LockRecord {
    /// Rundungsfehler der Kamera und ein neu gemessener Abstand allein ändern
    /// die Einstellungen nicht. Entscheidend für den Fokus ist die Linsenposition.
    func sameSettings(as other: Self) -> Bool {
        func same(_ a: Double, _ b: Double) -> Bool {
            abs(a - b) <= 1e-6 * max(abs(a), abs(b), 0.001)
        }
        let sameFocus = switch (lensPosition, other.lensPosition) {
        case (nil, nil): true
        case let (a?, b?): same(a, b)
        default: false
        }
        return sameFocus && same(iso, other.iso) && same(time, other.time) && same(aperture, other.aperture)
            && same(temperature, other.temperature) && same(tint, other.tint)
            && same(redGain, other.redGain) && same(greenGain, other.greenGain) && same(blueGain, other.blueGain)
    }
}
