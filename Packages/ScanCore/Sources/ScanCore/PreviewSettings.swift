/// Gewählte Vorgaben für die Vorschau. Die erste Lichtmessung bleibt beim
/// Schieben der Regler die gemeinsame Grundlage für alle Änderungen.
public struct PreviewSettings: Equatable, Sendable {
    public let lens: Lens
    public let light: LightKind
    public let reference: LockRecord?
    public let edits: ManualAdjustments

    public init(lens: Lens, light: LightKind, reference: LockRecord?, edits: ManualAdjustments) {
        self.lens = lens
        self.light = light
        self.reference = reference
        self.edits = edits
    }

    public func needsMeasurement(after previous: PreviewSettings?) -> Bool {
        guard reference == nil else { return false }
        guard let previous else { return true }
        return previous.reference != nil || lens != previous.lens || light != previous.light
    }

    /// Die Vorschau darf auch bei fehlenden Messwerten keine Übereinstimmung
    /// melden. Die endgültige Prüfung erfolgt an der aufgenommenen Datei.
    public func exposureDiffers(time: Double, iso: Double, aperture: Double, target: LockRecord) -> Bool {
        target.exposureFlag(time: time, iso: iso, aperture: aperture, mode: .raw) != nil
    }
}
