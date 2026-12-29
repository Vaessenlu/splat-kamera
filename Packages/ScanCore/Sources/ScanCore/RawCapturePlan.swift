/// Jeder Versuch fordert die volle Größe an. Erst eine tatsächlich gelieferte Datei
/// beendet den Versuch. Ihre Größe wird vor der Aufnahme in die Serie geprüft.
public struct RawCapturePlan: Sendable {
    public let first: RawFormat

    public init(device: String, preferred: RawFormat, verified: RawFormat?, only48: Bool) {
        if !only48 {
            first = preferred
        } else if let verified, verified.is48 {
            first = verified
        } else if device == "iPhone16,2" {
            first = .pro48Balanced
        } else {
            first = RawFormat.preferred48(tested: preferred)
        }
    }

    /// Nur bei fehlender Datei einmal mit der anderen 48-MP-Einstellung auslösen.
    /// Bei einer kleineren Datei bleibt ein neuer Versuch eine bewusste Entscheidung.
    public static func alternative(to format: RawFormat) -> RawFormat? {
        switch format {
        case .pro48Speed: .pro48Balanced
        case .pro48Balanced: .pro48Speed
        case .pro12Speed, .bayer12: nil
        }
    }

    public static func capture<T: Sendable>(
        first: RawFormat,
        isolation: isolated (any Actor)? = #isolation,
        retryIf: (any Error) -> Bool,
        shoot: (RawFormat) async throws -> T
    ) async throws -> (T, RawFormat) {
        do { return (try await shoot(first), first) }
        catch {
            guard !(error is CancellationError), !Task.isCancelled,
                  let second = alternative(to: first), retryIf(error) else { throw error }
            return (try await shoot(second), second)
        }
    }
}
