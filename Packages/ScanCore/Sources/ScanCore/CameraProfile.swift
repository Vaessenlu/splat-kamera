import Foundation

/// Nur die Einstellungen einer Umgebung. Fotos und Ortsdaten bleiben im Quellprojekt.
public struct CameraProfile: Codable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let device: String
    public let light: LightKind
    public let mode: CaptureMode
    public let activeLens: Lens
    private let sceneExposure: Double?
    private let contrastEV: Double?
    private let locks: [String: LockRecord]

    public init?(name: String, session s: ScanSession) {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, s.lock(s.activeLens) != nil else { return nil }
        id = UUID()
        self.name = title
        device = s.device
        light = s.light
        mode = s.mode
        activeLens = s.activeLens
        sceneExposure = s.sceneExposure
        contrastEV = s.contrastEV
        locks = s.locks
    }

    public func lock(_ lens: Lens) -> LockRecord? { locks[lens.rawValue] }
    public var hasFocus: Bool { locks.values.contains { $0.lensPosition != nil } }

    /// Die Werte gelten je Objektiv und Gerätemodell. Bei einem anderen Abstand
    /// stellt die App wie nach dem Einmessen beim ersten Bild je Objektiv scharf.
    public func newSession(name: String, preset: Preset, device: String, system: String, keepFocus: Bool = false) -> ScanSession? {
        guard self.device == device, lock(activeLens) != nil else { return nil }
        var s = ScanSession(name: name, preset: preset, light: light, device: device, system: system)
        s.mode = mode
        s.lens = activeLens
        s.sceneExposure = sceneExposure
        s.contrastEV = contrastEV
        for lens in Lens.allCases {
            guard var r = lock(lens) else { continue }
            r.generation = 1
            if !keepFocus || r.lensPosition == nil {
                r.lensPosition = nil
                r.focusDistance = nil
            }
            s.setLock(r, for: lens)
        }
        return s
    }
}
