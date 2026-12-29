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

    /// Bei leerer Liste bleibt RAW aktiv, der Start muss gesperrt bleiben.
    @discardableResult
    public mutating func prefer48(available: [Lens]) -> Bool {
        let choice = activeLens.forFullSize(in: available)
        mode = .raw
        guard let choice else { return false }
        rawLens = choice
        return true
    }

    public mutating func set(_ value: ManualAdjustments) {
        values[activeLens.rawValue] = value.isEmpty ? nil : value
    }

    public func isEdited(_ lens: Lens) -> Bool { values[lens.rawValue] != nil }
    var changes: [String: ManualAdjustments]? { values.isEmpty ? nil : values }
}

private extension Lens {
    func forFullSize(in available: [Lens]) -> Lens? {
        if available.contains(self) { return self }
        return available.contains(.wide) ? .wide : available.first
    }
}

extension ScanSession {
    /// Auch bei fehlender 48-MP-Kamera keinen kleineren Modus zulassen.
    @discardableResult
    public mutating func prefer48(available: [Lens]) -> Bool {
        let choice = activeLens.forFullSize(in: available)
        only48 = true
        mode = .raw
        guard let choice else { return false }
        lens = choice
        return true
    }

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
