import Foundation

public enum HintLevel: Int, Sendable, Comparable {
    case info, good, warning, problem
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public struct Hint: Sendable, Hashable {
    public var text: String
    public var level: HintLevel
    public init(_ text: String, _ level: HintLevel) { self.text = text; self.level = level }
}

/// Empfehlung für Objektiv und Bildausrichtung samt Begründung.
public struct FramingAdvice: Sendable, Hashable {
    public var lens: Lens
    public var orientation: ImageOrientation?   // nil = egal, das Motiv entscheidet
    public var reason: String
}

public struct StepAdvice: Sendable, Hashable {
    public var hint: Hint
    public var step: Double             // Zielabstand zum nächsten Foto in Metern
    public var progress: Double         // 0...1 bis zum nächsten Foto
    public var shouldShoot: Bool

    public init(hint: Hint, step: Double, progress: Double, shouldShoot: Bool) {
        self.hint = hint; self.step = step
        self.progress = progress; self.shouldShoot = shouldShoot
    }
}

public enum Advisor {
    /// Schrittweite in Metern bei Abstand `z` und Bildwinkel `fov` (Grad) entlang der Bewegung.
    public static func step(z: Double, fov: Double, overlap: Double, maxAngle: Double) -> Double {
        let byOverlap = 2 * z * tan(fov * .pi / 360) * (1 - overlap)
        let byAngle = 2 * z * sin(maxAngle * .pi / 360)
        return min(byOverlap, byAngle)
    }

    /// Abstand, ab dem ein 2,5 m hoher Raum bei 1,5 m Kamerahöhe ganz ins Bild passt.
    public static func roomFitDistance(verticalFOV: Double) -> Double {
        1.5 / tan(verticalFOV * .pi / 360)
    }

    /// - Parameter current: Objektiv der laufenden Serie. Mitten in einer Runde wird kein Wechsel empfohlen.
    /// - Parameter fullSizeLens: Für 48 MP gewähltes Objektiv. Hat Vorrang vor früheren Aufnahmen.
    public static func framing(preset: Preset, depth: DepthSummary?, longFOV: [Lens: Double] = [:],
                               current: Lens? = nil, fullSizeLens: Lens? = nil) -> FramingAdvice {
        func vertical(_ l: Lens, _ o: ImageOrientation) -> Double {
            let nominal = Intrinsics(width: 4, height: 3, focal35mm: l.nominalFocal35).fovWidth
            let long = longFOV[l] ?? nominal
            return o == .portrait ? long : 2 * atan(0.75 * tan(long * .pi / 360)) * 180 / .pi
        }
        let z = depth?.median
        let roomLens: Lens = current ?? ((z ?? 0) > 3.2 ? .wide : .ultraWide)
        let lens = fullSizeLens ?? (preset == .room ? roomLens : preset.defaultLens)
        switch preset {
        case .scanSupplement:
            let reason: String = switch lens {
            case .wide: "Bei 1x quer halten und für mehr Übersicht den Abstand vergrößern."
            case .tele: "Quer halten und mit mehr Abstand beginnen. Die Bilder großzügig überlappen lassen."
            case .ultraWide: "Quer halten und die Bilder großzügig überlappen lassen."
            }
            return FramingAdvice(lens: lens, orientation: .landscape, reason: reason)
        case .corridor:
            return FramingAdvice(lens: lens, orientation: .portrait, reason: "Hochkant bleibt mehr Platz für Boden und Decke.")
        case .room, .hall:
            let fits = z.map { $0 >= roomFitDistance(verticalFOV: vertical(lens, .landscape)) } ?? true
            return FramingAdvice(lens: lens, orientation: fits ? .landscape : .portrait,
                                 reason: fits ? "Quer passt mehr vom Raum ins Bild." : "Hochkant erfasst du mehr von der Raumhöhe.")
        case .facade:
            return FramingAdvice(lens: lens, orientation: .portrait, reason: "Beim Seitwärtsgehen hochkant halten. Lange, niedrige Fassaden quer aufnehmen.")
        case .outdoor:
            return FramingAdvice(lens: lens, orientation: .landscape, reason: "Quer bleibt mehr Platz für die Umgebung.")
        case .vehicle:
            return FramingAdvice(lens: lens, orientation: .landscape, reason: "Die lange Bildseite am Fahrzeug ausrichten.")
        case .person:
            return FramingAdvice(lens: lens, orientation: .portrait, reason: "Hochkant die ganze Person ins Bild nehmen.")
        case .object, .detail:
            return FramingAdvice(lens: lens, orientation: nil, reason: "Lange Bildseite entlang des Motivs halten")
        }
    }

    /// Winkel zwischen Wandern und Drehen, damit genug Parallaxe entsteht.
    static let minParallax = 3.0

    /// Bewertet den aktuellen Standort gegenüber den schon gemachten Fotos.
    /// - Parameter shots: Posen der gültigen Fotos im aktuellen Kartenabschnitt
    /// - Parameter sensor: Kenngrößen des Fotos in Sensorlage (lange Seite = Breite)
    public static func next(preset: Preset, pose: Pose, shots: [Pose], depth: DepthSummary?,
                            sensor: Intrinsics) -> StepAdvice {
        // Ohne Tiefe (Himmel, Glas, zu weit) mit einem vorsichtigen Abstand rechnen.
        let z = min(max(depth?.median ?? 2.5, 0.2), 8)
        guard !shots.isEmpty else {
            return StepAdvice(hint: Hint("Bereit für das erste Foto", .good),
                              step: step(z: z, fov: sensor.fovHeight, overlap: preset.overlap, maxAngle: preset.maxAngle),
                              progress: 1, shouldShoot: true)
        }

        // Erlaubter Schritt je Kameraachse. Beim Herangehen (z) zählt der nahe Bereich, höchstens etwa halbieren.
        let sx = step(z: z, fov: sensor.fovWidth, overlap: preset.overlap, maxAngle: preset.maxAngle)
        let sy = step(z: z, fov: sensor.fovHeight, overlap: preset.overlap, maxAngle: preset.maxAngle)
        let sz = 0.6 * min(max(depth?.near ?? z, 0.2), z)
        func units(_ s: Pose) -> Double {
            let d = pose.rotation.inverse.rotate(pose.position - s.position)
            return Vec3(d.x / sx, d.y / sy, d.z / sz).scanLength
        }

        // Nur Fotos mit ähnlicher Blickrichtung zählen: Auf dem Rückweg im Flur sind die vom Hinweg keine Nachbarn.
        let limit = min(35, 0.8 * min(sensor.fovWidth, sensor.fovHeight))
        let aligned = shots.filter { $0.forward.scanAngle(to: pose.forward) < limit }
        let near = aligned.min { units($0) < units($1) } ?? shots[shots.count - 1]
        let nearDistance = (near.position - pose.position).scanLength
        let u = units(near), last = units(shots[shots.count - 1])
        let turned = near.forward.scanAngle(to: pose.forward)
        let parallax = atan2(nearDistance, z) * 180 / .pi
        let target = u > 1e-6 ? nearDistance / u : min(sx, sy)
        // Zweite Bedingung: neue Runde in anderer Höhe. Sie liegt näher an der alten Runde als ein voller Schritt.
        let ready = u >= 0.95 || (u >= 0.45 && last >= 0.95) || (u >= 0.5 && turned >= 15)

        func advice(_ t: String, _ l: HintLevel, shoot: Bool = false) -> StepAdvice {
            StepAdvice(hint: Hint(t, l), step: target, progress: min(1, u), shouldShoot: shoot)
        }

        if aligned.isEmpty { return advice("Neue Blickrichtung – langsam drehen oder hier von Hand auslösen", .problem) }
        if u > 2.5 { return advice("Zu weit weg – näher an die letzten Fotos", .problem) }
        if turned > min(10, limit / 2) && parallax < minParallax {
            return advice("Nicht nur drehen – einen Schritt gehen", .warning)
        }
        if ready { return advice("Jetzt auslösen", .good, shoot: true) }
        let cm = max(1, Int(((0.95 - u) * target * 100).rounded()))
        return advice("Noch \(cm) cm weiter", .info)
    }
}

public enum ApertureChoice {
    /// Hauptkamera: f/2,8 für mehr Schärfentiefe, wenn das Licht reicht, sonst f/1,8.
    /// f/1,48 ist am Rand weich, f/4 kostet zu viel Licht.
    public static func pick(product: Double, time: Double, range: ClosedRange<Double>) -> Double {
        let wide = min(max(1.8, range.lowerBound), range.upperBound)
        let closed = min(max(2.8, range.lowerBound), range.upperBound)
        return product * closed * closed / time <= 400 ? closed : wide
    }

    /// Scharfer Bereich in Metern bei Zerstreuungskreis `circle` Pixel.
    public static func sharpRange(focus: Double, aperture: Double, lens: Lens, circle: Double = 2) -> ClosedRange<Double> {
        // Echte Brennweite und Pixelgröße (48 MP) in Metern.
        let (f, pixel): (Double, Double) = switch lens {
        case .ultraWide: (2.22e-3, 0.7e-6)
        case .wide: (6.93e-3, 1.22e-6)
        case .tele: (16.89e-3, 0.7e-6)
        }
        let h = f * f / (aperture * circle * pixel) + f
        let near = focus * (h - f) / (h + focus - 2 * f)
        let far = focus >= h ? 1000 : focus * (h - f) / (h - focus)
        return near...max(near, far)
    }
}
