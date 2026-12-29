/// Nur der Entwurf für ein neues Projekt. Ein gespeichertes Profil bleibt unverändert.
public struct CaptureSetup: Sendable {
    public var mode: CaptureMode
    public private(set) var rawLens: Lens
    private var values: [String: ManualAdjustments] = [:]
    public var activeLens: Lens { mode == .walk ? .wide : rawLens }
    public var current: ManualAdjustments { values[activeLens.rawValue] ?? ManualAdjustments() }

    public init(preset: Preset, profile: CameraProfile? = nil) {
        mode = profile?.mode ?? preset.defaultMode
        rawLens = profile?.activeLens ?? preset.defaultLens
    }

    public mutating func select(_ lens: Lens) {
        if lens != .wide { mode = .raw }
        rawLens = lens
    }

    public mutating func set(_ value: ManualAdjustments) {
        values[activeLens.rawValue] = value.isEmpty ? nil : value
    }

    public func isEdited(_ lens: Lens) -> Bool { values[lens.rawValue] != nil }
    var changes: [String: ManualAdjustments]? { values.isEmpty ? nil : values }
}

extension ScanSession {
    public mutating func applySetup(_ setup: CaptureSetup) {
        mode = setup.mode
        lens = setup.rawLens
        manualOverrides = setup.changes
        if !locks.isEmpty { referenceLocks = locks }
    }

    public func adjustments(_ lens: Lens) -> ManualAdjustments {
        manualOverrides?[lens.rawValue] ?? ManualAdjustments()
    }

    /// Die Vorgabe ist der Wert vom Einmessen oder aus der Profilkopie.
    public func reference(_ lens: Lens) -> LockRecord? {
        referenceLocks?[lens.rawValue] ?? lock(lens)
    }

    public mutating func setReference(_ r: LockRecord, for lens: Lens) {
        if referenceLocks == nil { referenceLocks = [:] }
        referenceLocks?[lens.rawValue] = r
    }

    public mutating func remember(_ edits: ManualAdjustments, for lens: Lens) {
        if referenceLocks?[lens.rawValue] == nil, let r = lock(lens) { setReference(r, for: lens) }
        if manualOverrides == nil { manualOverrides = [:] }
        manualOverrides?[lens.rawValue] = edits.isEmpty ? nil : edits
        if manualOverrides?.isEmpty == true { manualOverrides = nil }
    }
}
