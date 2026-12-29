import Foundation

public enum LightKind: String, Sendable, Codable, CaseIterable {
    case lamps      // 50-Hz-Netzlicht
    case daylight
    case mixed

    public var title: String {
        switch self {
        case .lamps: "Lampenlicht"
        case .daylight: "Tageslicht"
        case .mixed: "Gemischt"
        }
    }
}

public struct ExposureLimits: Sendable, Hashable {
    public var minISO, maxISO: Double
    public var minTime, maxTime: Double
    public init(minISO: Double, maxISO: Double, minTime: Double, maxTime: Double) {
        self.minISO = minISO; self.maxISO = maxISO
        self.minTime = minTime; self.maxTime = maxTime
    }
}

public enum ExposureNote: String, Sendable, Codable, Hashable {
    case noisy          // ISO hoch: mehr Licht
    case tooDark        // am ISO-Anschlag, Bild wird unterbelichtet
    case tooBright      // selbst am unteren Anschlag überbelichtet
    case flickerRisk    // kürzer als 1/100 s unter Netzlicht
    case holdStill      // so lang, dass Verwackeln droht
    case highContrast   // Szene hat mehr Kontrast, als eine Belichtung fasst
}

public struct ExposurePlan: Sendable, Hashable {
    public var time: Double
    public var iso: Double
    public var notes: [ExposureNote]
}

/// Sammelt beim Einmessen Belichtungswerte und wählt daraus eine feste Belichtung für das ganze Set.
/// Gerechnet wird mit `Zeit x ISO / Blende²`, damit der Wert auch nach einem Blendenwechsel gilt.
public struct ExposureMeter: Sendable {
    public private(set) var values: [Double] = []
    public init() {}

    public static func product(time: Double, iso: Double, aperture: Double, offsetEV: Double) -> Double {
        // offsetEV > 0: aktuelle Belichtung ist heller als der Zielwert.
        time * iso * pow(2, -offsetEV) / (aperture * aperture)
    }

    public mutating func add(time: Double, iso: Double, aperture: Double, offsetEV: Double) {
        guard time > 0, iso > 0, aperture > 0 else { return }
        values.append(Self.product(time: time, iso: iso, aperture: aperture, offsetEV: offsetEV))
    }

    public func percentile(_ p: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        return s[min(s.count - 1, max(0, Int((Double(s.count - 1) * p).rounded())))]
    }

    /// Eher knapp belichten: ausgefressene Lichter sind verloren, Schatten lassen sich im RAW anheben.
    public var chosen: Double? { percentile(0.25) }

    /// Kontrastumfang der Szene in Blendenstufen (ohne die äußersten 5 %).
    public var spreadEV: Double {
        guard let lo = percentile(0.05), let hi = percentile(0.95), lo > 0 else { return 0 }
        return log2(hi / lo)
    }
}

public enum ExposurePlanner {
    /// - Parameters:
    ///   - product: Wert aus `ExposureMeter` (Zeit x ISO / Blende²)
    ///   - wanted: gewünschte Zeit bei Tageslicht
    public static func plan(product: Double, aperture: Double, light: LightKind, wanted: Double,
                            isoTarget: Double, limits l: ExposureLimits, spreadEV: Double = 0) -> ExposurePlan {
        let need = product * aperture * aperture // Zeit x ISO
        var notes: [ExposureNote] = []

        // Netzlicht pulsiert mit 100 Hz: nur ganze Vielfache von 1/100 s sind streifenfrei.
        let daySteps: [Double] = [wanted, 0.004, 0.008]
        let steps: [Double] = light == .daylight ? daySteps.filter { $0 >= wanted } : [0.01, 0.02]
        var time = steps[0]
        for s in steps where s <= l.maxTime {
            time = s
            if need / s <= isoTarget { break }
        }
        time = min(max(time, l.minTime), l.maxTime)

        // Zu hell für die kleinste ISO: Zeit verkürzen.
        if need / time < l.minISO {
            time = max(need / l.minISO, l.minTime)
            if light != .daylight { notes.append(.flickerRisk) }
        }
        let rawISO = need / time
        let iso = min(max(rawISO, l.minISO), l.maxISO)
        if rawISO > l.maxISO * 1.05 { notes.append(.tooDark) }
        if rawISO < l.minISO * 0.95 { notes.append(.tooBright) }
        if iso > isoTarget * 1.05 { notes.append(.noisy) }
        // Deutlich länger als aus der Hand sinnvoll (beim 4x schon bei 1/100 s).
        if time > 1.0 / 99 || time > wanted * 6 { notes.append(.holdStill) }
        if spreadEV > 4 { notes.append(.highContrast) }
        return ExposurePlan(time: time, iso: iso, notes: notes)
    }

    /// Abweichung der echten Belichtung vom Sollwert in Blendenstufen.
    public static func deviationEV(time: Double, iso: Double, aperture: Double,
                                   wantedTime: Double, wantedISO: Double, wantedAperture: Double) -> Double {
        log2((time * iso / (aperture * aperture)) / (wantedTime * wantedISO / (wantedAperture * wantedAperture)))
    }
}

public enum Blur {
    /// Erwartete Verwacklung in Pixeln der gespeicherten Datei.
    /// `rate` in rad/s in Geräteachsen (z = Achse durch das Display, also Rollen), `speed` in m/s.
    public static func pixels(rate: Vec3, speed: Double, nearDepth: Double, time: Double,
                              intrinsics k: Intrinsics) -> Double {
        let radius = Double(k.width * k.width + k.height * k.height).squareRoot() / 2
        let turn = k.fx * (rate.x * rate.x + rate.y * rate.y).squareRoot()
        let roll = radius * abs(rate.z)
        let rot = time * (turn * turn + roll * roll).squareRoot()
        let move = speed * time * k.fx / max(nearDepth, 0.1)
        return rot + move
    }

    /// Erlaubte Verwacklung: 1 px bei 12 MP, bei 48 MP etwas mehr (feinere Pixel, gleiche Unschärfe im Bild).
    public static func allowed(for k: Intrinsics) -> Double { k.width > 6000 ? 1.5 : 1.0 }
}
