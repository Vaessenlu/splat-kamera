/// Während der RAW-Aufnahme kennt das Telefon nur seine Drehung. Ein Versatz
/// nach dem Foto ist ein Warnzeichen, erlaubt aber keine nachträgliche Korrektur.
public enum RawPositionIssue: String, Sendable, Codable, Hashable {
    case weakStart, noMap, noMotion, moving, turned, stale, series
    case shifted, orientationMismatch, slowRecovery, notRecovered

    public var title: String {
        switch self {
        case .weakStart: "Standort vor dem Foto unsicher"
        case .noMap: "Raum vor dem Foto zu wenig erfasst"
        case .noMotion: "Drehung nicht zuverlässig erfasst"
        case .moving: "Beim Kamerawechsel in Bewegung"
        case .turned: "Vor dem Foto stark gedreht"
        case .stale: "Letzte Standortmessung zu lange her"
        case .series: "Standort vom ersten Serienbild übernommen"
        case .shifted: "Standort nach dem Foto versetzt"
        case .orientationMismatch: "Blickrichtung nach dem Foto abweichend"
        case .slowRecovery: "Standort erst spät wiedererkannt"
        case .notRecovered: "Standort nach dem Foto unbestätigt"
        }
    }

    /// Vorsichtige Gewichtung im Export in Metern, keine gemessene Genauigkeit.
    public var positionSigma: Double {
        switch self {
        case .notRecovered, .weakStart, .noMap: 1
        case .shifted, .orientationMismatch, .noMotion, .stale: 0.5
        case .moving, .turned, .series, .slowRecovery: 0.3
        }
    }

    /// Geschwindigkeit in m/s beim Pausieren, Alter der letzten Messung in Sekunden
    /// beim Auslösen. Normales Umschalten und Fokussieren dürfen einige Sekunden dauern.
    public static func atCapture(hasMap: Bool, trackingOK: Bool, speed: Double, elapsed: Double,
                                 turnedDegrees: Double, inSeries: Bool, motionOK: Bool = true) -> Self? {
        guard trackingOK, speed.isFinite, speed >= 0 else { return .weakStart }
        guard hasMap else { return .noMap }
        guard motionOK, (0...180).contains(turnedDegrees) else { return .noMotion }
        if speed >= 0.3 { return .moving }
        if inSeries { return .series }
        if turnedDegrees >= 15 { return .turned }
        if !(0...8).contains(elapsed) { return .stale }
        return nil
    }

    /// Beim ersten stabilen Standort mit der bis dahin weitergeführten Drehung
    /// vergleichen. Die Zeit läuft erst ab dem Neustart der Raumverfolgung.
    /// `distance` ist der Abstand zur anvisierten Oberfläche in Metern vor der Pause.
    /// Richtwerte für ein ruhig gehaltenes Telefon. Zwischenzeitliche Bewegung
    /// mit Rückkehr an dieselbe Stelle bleibt ohne weitere Messung unerkannt.
    public static func afterResume(predicted: Pose?, actual: Pose?, elapsed: Double,
                                   distance: Double? = nil) -> Self? {
        guard let actual, valid(actual), elapsed.isFinite, elapsed >= 0 else { return .notRecovered }
        guard let predicted, valid(predicted) else { return .noMotion }
        // 5 % seitlicher Versatz entsprechen knapp 3° am Motiv.
        // Ohne verlässliche Tiefe gilt vorsichtshalber die Grenze für ein nahes Motiv.
        let tolerance: Double
        if let distance, distance.isFinite, distance > 0 {
            tolerance = min(0.10, max(0.02, distance * 0.05))
        } else {
            tolerance = 0.025
        }
        if (actual.position - predicted.position).scanLength > tolerance { return .shifted }
        if predicted.rotation.degrees(to: actual.rotation) > 3 { return .orientationMismatch }
        if elapsed > 12 { return .slowRecovery }
        return nil
    }

    private static func valid(_ pose: Pose) -> Bool {
        let q = pose.rotation
        let normSquared = q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w
        return pose.position.scanLength.isFinite && (0.95...1.05).contains(normSquared)
    }
}

extension PhotoRecord {
    /// Eine Warnung entwertet nur die Standortschätzung. Das Foto bleibt erhalten.
    public mutating func markPositionIssue(_ issue: RawPositionIssue?) {
        guard mode == .raw, let issue else { return }
        flags.insert(.trackingLimited)
        poseIsExact = false
        positionSigma = max(positionSigma, issue.positionSigma)
    }
}
