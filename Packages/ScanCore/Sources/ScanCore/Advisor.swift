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

    public static func framing(preset: Preset, depth: DepthSummary?, longFOV: [Lens: Double] = [:]) -> FramingAdvice {
        func vertical(_ l: Lens, _ o: ImageOrientation) -> Double {
            let nominal = Intrinsics(width: 4, height: 3, focal35mm: l.nominalFocal35).fovWidth
            let long = longFOV[l] ?? nominal
            return o == .portrait ? long : 2 * atan(0.75 * tan(long * .pi / 360)) * 180 / .pi
        }
        let z = depth?.median
        switch preset {
        case .scanSupplement:
            return FramingAdvice(lens: .ultraWide, orientation: .landscape,
                                 reason: "0,5x quer: rund 100° horizontal, passend zum Scanner")
        case .corridor:
            return FramingAdvice(lens: .ultraWide, orientation: .portrait,
                                 reason: "Hochkant: Boden und Decke zusammen im Bild")
        case .room:
            if let z, z > 3.2 {
                let fits = z >= roomFitDistance(verticalFOV: vertical(.wide, .landscape))
                return FramingAdvice(lens: .wide, orientation: fits ? .landscape : .portrait,
                                     reason: "Genug Abstand: 1x zeigt mehr Details")
            }
            if let z, z < roomFitDistance(verticalFOV: vertical(.ultraWide, .landscape)) {
                return FramingAdvice(lens: .ultraWide, orientation: .portrait,
                                     reason: "Wand sehr nah: hochkant passt der Raum in der Höhe ins Bild")
            }
            return FramingAdvice(lens: .ultraWide, orientation: .landscape,
                                 reason: "0,5x quer: viel Raum und gute Verknüpfung der Bilder")
        case .hall:
            let fits = z.map { $0 >= roomFitDistance(verticalFOV: vertical(.wide, .landscape)) } ?? true
            return FramingAdvice(lens: .wide, orientation: fits ? .landscape : .portrait,
                                 reason: fits ? "1x quer: große Flächen, viele Details" : "Hochkant: mehr Höhe im Bild")
        case .facade:
            return FramingAdvice(lens: .wide, orientation: .portrait,
                                 reason: "Hochkant beim Seitwärtsgehen; nur bei flachen, langen Fassaden quer")
        case .outdoor:
            return FramingAdvice(lens: .wide, orientation: .landscape, reason: "1x quer: weniger Himmel, mehr Umgebung")
        case .vehicle:
            return FramingAdvice(lens: .wide, orientation: .landscape, reason: "1x quer: lange Bildseite entlang des Fahrzeugs")
        case .person:
            return FramingAdvice(lens: .wide, orientation: .portrait, reason: "1x hochkant: Person füllt das Bild")
        case .object, .detail:
            return FramingAdvice(lens: .wide, orientation: nil, reason: "Lange Bildseite entlang des Motivs halten")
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

        var near = shots[0], nearDistance = Double.infinity
        var linked = Double.infinity // nächstes Foto mit ähnlicher Blickrichtung
        for s in shots {
            let d = (s.position - pose.position).scanLength
            if d < nearDistance { nearDistance = d; near = s }
            if s.forward.scanAngle(to: pose.forward) < 35 { linked = min(linked, d) }
        }

        // Bildwinkel entlang der Bewegung seit dem nächsten Foto.
        let move = pose.rotation.inverse.rotate(pose.position - near.position)
        let fov = abs(move.x) >= abs(move.y) ? sensor.fovWidth : sensor.fovHeight
        let target = step(z: z, fov: fov, overlap: preset.overlap, maxAngle: preset.maxAngle)
        let turned = near.forward.scanAngle(to: pose.forward)
        let parallax = atan2(nearDistance, z) * 180 / .pi
        let progress = min(1, nearDistance / target)
        let ready = nearDistance >= target * 0.95 || (nearDistance >= target * 0.5 && turned >= 15)

        func advice(_ t: String, _ l: HintLevel, shoot: Bool = false) -> StepAdvice {
            StepAdvice(hint: Hint(t, l), step: target, progress: progress, shouldShoot: shoot)
        }

        if linked == .infinity || linked > target * 2.5 {
            // Ein Foto hier verbindet sich kaum noch mit den anderen.
            let text = linked == .infinity ? "Zu weit gedreht – langsam zurückdrehen" : "Zu weit weg – näher an die letzten Fotos"
            return advice(text, .problem)
        }
        if turned > 10 && parallax < minParallax {
            return advice("Nicht nur drehen – einen Schritt gehen", .warning)
        }
        if ready { return advice("Jetzt auslösen", .good, shoot: true) }
        let cm = max(1, Int(((target * 0.95 - nearDistance) * 100).rounded()))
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
