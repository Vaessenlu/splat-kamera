/// Schätzt die Schärfe aus sichtbaren Kanten. Eine glatte Fläche oder eine fehlende
/// Vorschau reichen weder für eine Warnung noch für die Bestätigung der Schärfe aus.
public struct SharpnessCheck: Codable, Hashable, Sendable {
    public enum Verdict: String, Codable, Hashable, Sendable { case clear, blurry, uncertain }
    public let verdict: Verdict
    public let previewOnly: Bool

    public var isBlurry: Bool { verdict == .blurry }
    public var title: String {
        switch verdict {
        case .blurry: previewOnly ? "Vorschau wirkt unscharf" : "Foto wirkt unscharf"
        case .clear: previewOnly ? "Klare Kanten in der Vorschau" : "Klare Kanten im Foto"
        case .uncertain: previewOnly ? "Schärfe in der Vorschau nicht prüfbar" : "Schärfe nicht prüfbar"
        }
    }

    /// Graustufen, ein Byte pro Pixel ohne Zeilenabstand. In neun Feldern sitzen
    /// jeweils mehrere Messlinien. Die äußersten Bildränder gehören oft zum Hintergrund.
    public static func measure(_ pixels: [UInt8], width: Int, height: Int, previewOnly: Bool = false) -> Self {
        let unknown = Self(verdict: .uncertain, previewOnly: previewOnly)
        guard width >= 96, height >= 96, pixels.count / width == height, pixels.count % width == 0 else { return unknown }
        var tiles = [Tile](repeating: Tile(), count: 9)
        for vertical in [false, true] {
            let length = vertical ? height : width
            let lines = vertical ? width : height
            let along = vertical ? width : 1
            let across = vertical ? 1 : width
            var line = [Int](repeating: 0, count: length)
            let inset = length / 8
            for y in stride(from: lines / 8 + 1, to: lines - lines / 8 - 1, by: max(4, lines / 120)) {
                // Drei benachbarte Zeilen mitteln, damit Bildrauschen wenig Einfluss hat.
                for x in inset..<(length - inset) {
                    let i = y * across + x * along
                    line[x] = Int(pixels[i - across]) + Int(pixels[i]) + Int(pixels[i + across])
                }
                for x in (inset + 7)..<(length - inset - 7) {
                    let jump = abs(line[x + 1] - line[x - 1])
                    guard jump >= 3 * 6, jump >= abs(line[x] - line[x - 2]), jump >= abs(line[x + 2] - line[x]) else { continue }
                    // Wie viel vom gesamten Kontrast über acht Pixel liegt in den
                    // mittleren zwei? Lichtverläufe und flache Blickwinkel auslassen.
                    let contrast = abs(line[x + 4] - line[x - 4])
                    guard contrast >= 3 * 36, abs(line[x + 7] - line[x - 7]) * 10 <= 16 * contrast else { continue }
                    let i = y * across + x * along
                    guard abs(Int(pixels[i + across]) - Int(pixels[i - across])) * 2 <= jump else { continue }
                    let a = (x - inset) * 3 / (length - 2 * inset)
                    let b = (y - lines / 8) * 3 / (lines - 2 * (lines / 8))
                    let tile = vertical ? 3 * a + b : 3 * b + a
                    tiles[tile].add(jump: jump, contrast: contrast)
                }
            }
        }
        // Nur warnen, wenn mindestens drei Felder genügend Kanten enthalten,
        // mindestens 80 % davon weich wirken und kein Feld klare Details zeigt.
        let usable = tiles.filter { $0.count >= 6 }
        guard usable.count >= 3 else { return unknown }
        let soft = usable.filter { $0.soft * 4 >= $0.count * 3 }.count
        let sharp = usable.filter { $0.sharp * 4 >= $0.count }.count
        if soft * 5 >= usable.count * 4, sharp == 0 { return Self(verdict: .blurry, previewOnly: previewOnly) }
        if sharp * 2 >= usable.count, soft == 0 { return Self(verdict: .clear, previewOnly: previewOnly) }
        return unknown
    }

    private struct Tile {
        var count = 0, sharp = 0, soft = 0
        mutating func add(jump: Int, contrast: Int) {
            count += 1
            if jump * 100 >= 58 * contrast { sharp += 1 }
            if jump * 100 <= 41 * contrast { soft += 1 }
        }
    }
}
