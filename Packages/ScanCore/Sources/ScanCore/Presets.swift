import Foundation

public enum Lens: String, Sendable, Codable, CaseIterable, Identifiable {
    case ultraWide, wide, tele
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .ultraWide: "0,5x"
        case .wide: "1x"
        case .tele: "4x"
        }
    }

    /// Das iPhone 15 Pro Max hat ein anderes Teleobjektiv. Der Kameratest
    /// und der tatsächlich gemessene Bildwinkel haben immer Vorrang.
    public func title(on device: String) -> String {
        self == .tele && device == "iPhone16,2" ? "5x" : title
    }

    public func nominalFocal35(on device: String) -> Double {
        self == .tele && device == "iPhone16,2" ? 120 : nominalFocal35
    }

    public func firstRawFormat(on device: String) -> RawFormat {
        device == "iPhone16,2" && self != .wide ? .pro12Speed : .pro48Speed
    }

    /// Für Ordnernamen.
    public var tag: String {
        switch self {
        case .ultraWide: "05x"
        case .wide: "1x"
        case .tele: "4x"
        }
    }

    /// Kleinbild-Brennweite laut Hersteller; nur Startwert, zur Laufzeit gilt der gemessene Bildwinkel.
    public var nominalFocal35: Double {
        switch self {
        case .ultraWide: 13
        case .wide: 24
        case .tele: 100
        }
    }

    /// Bei Tageslicht aus der Hand unter 1 px Verwacklung bei 48 MP und ruhiger Haltung.
    public var daylightShutter: Double {
        switch self {
        case .ultraWide: 1 / 200
        case .wide: 1 / 320
        case .tele: 1 / 1250
        }
    }

    /// Ab dieser ISO wird mehr Licht empfohlen. Die Hauptkamera hat den deutlich größeren Sensor.
    public var isoTarget: Double { self == .wide ? 800 : 400 }
}

public enum CaptureMode: String, Sendable, Codable, CaseIterable, Identifiable {
    /// ARKit läuft durch: 12 MP, exakte Pose, nur Hauptkamera.
    case walk
    /// ARKit pausiert kurz: RAW in voller Auflösung, alle Objektive, geschätzte Pose.
    case raw
    public var id: String { rawValue }
    public var title: String { self == .walk ? "Rundgang" : "RAW 48 MP" }
}

public enum ImageOrientation: String, Sendable, Codable {
    case landscape, portrait
    public var title: String { self == .landscape ? "Querformat" : "Hochformat" }
    public var tag: String { self == .landscape ? "quer" : "hoch" }
}

public enum Preset: String, Sendable, Codable, CaseIterable, Identifiable {
    case room, corridor, hall, object, vehicle, facade, outdoor, person, detail, scanSupplement
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .room: "Raum"
        case .corridor: "Flur, Treppe, WC"
        case .hall: "Halle"
        case .object: "Objekt"
        case .vehicle: "Fahrzeug"
        case .facade: "Fassade"
        case .outdoor: "Außenbereich"
        case .person: "Person"
        case .detail: "Detail"
        case .scanSupplement: "Scan ergänzen"
        }
    }

    public var symbol: String {
        switch self {
        case .room: "sofa"
        case .corridor: "stairs"
        case .hall: "building.columns"
        case .object: "cube"
        case .vehicle: "car.side"
        case .facade: "building.2"
        case .outdoor: "tree"
        case .person: "figure.stand"
        case .detail: "magnifyingglass"
        case .scanSupplement: "viewfinder"
        }
    }

    public var defaultMode: CaptureMode {
        switch self {
        case .hall, .outdoor, .person: .walk // viele Fotos oder Zeitdruck
        default: .raw
        }
    }

    public var defaultLens: Lens {
        switch self {
        case .room, .corridor, .scanSupplement: .ultraWide
        default: .wide
        }
    }

    public var defaultLight: LightKind {
        switch self {
        case .facade, .outdoor, .vehicle: .daylight
        default: .lamps
        }
    }

    /// Größter Winkelschritt um das Motiv herum in Grad.
    public var maxAngle: Double {
        switch self {
        case .object, .vehicle, .person, .detail: 12
        default: 15
        }
    }

    public var overlap: Double { 0.8 }

    /// Wird das Motiv umrundet?
    public var usesRing: Bool { self == .object || self == .vehicle || self == .person }

    /// Grenzwinkel der Höhenringe. Um ein Auto oder eine Person kommt man aus der Hand nicht höher als etwa 25°.
    public var ringLimits: [Double]? { self == .vehicle || self == .person ? [5, 17] : nil }

    /// Wie weit die Motivmitte hinter der angepeilten Oberfläche liegt, in Metern.
    public func centreOffset(distance z: Double) -> Double {
        switch self {
        case .vehicle: 0.9
        case .person: 0.15
        default: 0.25 * z
        }
    }

    public var guide: String {
        switch self {
        case .room:
            "Rücken zur Wand, quer durch den Raum fotografieren. Drei Runden: Knie-, Brust- und Überkopfhöhe. Danach Ecken, Boden und Decke."
        case .corridor:
            "Hochkant, damit Boden und Decke zusammen im Bild sind. Vorwärts und rückwärts durchgehen, an Türen langsam."
        case .hall:
            "Runde an der Wand entlang, dann Bahnen durch die Mitte. Zwei bis drei Höhen."
        case .object:
            "Objekt füllt 60–80 % des Bildes. Drei Ringe: tief, mittig, von oben. Zum Schluss ein weiter Ring für die Umgebung."
        case .vehicle:
            "So weit zurückgehen, bis das Fahrzeug ins Bild passt. Auf Kniehöhe, Brusthöhe und über Kopf umrunden. Den Innenraum separat aufnehmen."
        case .facade:
            "Gleichmäßiger Abstand, seitlich gehen. Danach zwei Bahnen mit etwa 30° schrägem Blick."
        case .outdoor:
            "In Schleifen gehen und am Ende wieder am Startpunkt ankommen. Bewölkter Himmel ist ideal."
        case .person:
            "Die Person bleibt still. Drei Ringe in 2–3 m Abstand, zusammen höchstens 90 Sekunden."
        case .detail:
            "In Stufen herangehen, je Stufe den Abstand etwa halbieren. Mindestens 20 zusammenhängende Fotos."
        case .scanSupplement:
            "Quer halten und am bisherigen Scanstandort beginnen. Bei engem Bildausschnitt den Abstand vergrößern. Danach mit überlappenden Fotos näher herangehen."
        }
    }

    public static let checklist = [
        "Linse geputzt",
        "Alle Lampen an oder alle aus – nichts mehr ändern",
        "Ventilatoren aus, Vorhänge ruhig, keine Personen im Bild",
        "Spiegel und Glas abgedeckt oder bewusst ausgelassen",
    ]
}
