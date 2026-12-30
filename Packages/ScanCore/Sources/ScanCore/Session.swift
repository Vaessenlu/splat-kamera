import Foundation

/// Welches Dateiformat die Kamera bei RAW liefert.
public enum RawFormat: String, Sendable, Codable, CaseIterable, Identifiable {
    case pro48Speed      // ProRAW 48 MP, Einzelbild; feste Belichtung (Kameratest prüft das)
    case pro48Balanced   // ProRAW 48 MP; iOS darf die Belichtung verändern
    case pro12Speed      // ProRAW 12 MP, Einzelbild
    case bayer12         // Bayer-RAW 12 MP; von Apple dokumentiert fest
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .pro48Speed: "ProRAW 48 MP"
        case .pro48Balanced: "ProRAW 48 MP (Belichtung durch iOS)"
        case .pro12Speed: "ProRAW 12 MP"
        case .bayer12: "Bayer-RAW 12 MP"
        }
    }
    public var is48: Bool { self == .pro48Speed || self == .pro48Balanced }

    /// Die Pixelzahl der gespeicherten Datei prüfen, unabhängig vom Formatnamen.
    public static func isFullSize(width: Int, height: Int) -> Bool {
        guard width > 0, height > 0 else { return false }
        let (pixels, overflow) = width.multipliedReportingOverflow(by: height)
        return !overflow && pixels >= 48_000_000
    }

    /// Ohne verlässliche Maße ist auch keine Projektion auf die Oberfläche möglich.
    public static func accepts(width: Int, height: Int, only48: Bool) -> Bool {
        guard width > 0, height > 0 else { return false }
        return !only48 || isFullSize(width: width, height: height)
    }

    /// Ein früherer 12-MP-Test ist kein Nachweis für 48 MP. In diesem Fall
    /// die zweite RAW-Variante versuchen und anschließend die Datei prüfen.
    public static func preferred48(tested: RawFormat?) -> RawFormat {
        switch tested {
        case nil, .pro48Speed: .pro48Speed
        case .pro48Balanced, .pro12Speed, .bayer12: .pro48Balanced
        }
    }
}

/// Feste Kameraeinstellungen eines Objektivs. Gelten für das ganze Projekt und werden nie automatisch geändert.
public struct LockRecord: Sendable, Codable, Hashable {
    public var time: Double
    public var iso: Double
    public var aperture: Double
    public var redGain, greenGain, blueGain: Double
    public var temperature, tint: Double
    public var lensPosition: Double?     // nil = beim ersten Einsatz scharfstellen
    public var focusDistance: Double?    // Meter, aus LiDAR beim Scharfstellen
    public var generation: Int           // zählt hoch, wenn neu eingemessen wird -> eigener Bilderordner

    public init(time: Double, iso: Double, aperture: Double, redGain: Double, greenGain: Double, blueGain: Double,
                temperature: Double, tint: Double, lensPosition: Double? = nil, focusDistance: Double? = nil, generation: Int = 1) {
        self.time = time; self.iso = iso; self.aperture = aperture
        self.redGain = redGain; self.greenGain = greenGain; self.blueGain = blueGain
        self.temperature = temperature; self.tint = tint
        self.lensPosition = lensPosition; self.focusDistance = focusDistance
        self.generation = generation
    }

    /// Mit den Zielwerten vergleichen, auch wenn die Kamera schon beim Setzen
    /// ausweichen musste. Fehlende Angaben sind kein Nachweis.
    public func exposureFlag(time: Double?, iso: Double?, aperture: Double?, mode: CaptureMode) -> PhotoFlag? {
        let tolerance = mode == .raw ? 0.10 : 0.15
        var incomplete = false
        for (value, expected, scale) in [(time, self.time, 1.0), (iso, self.iso, 1.0), (aperture, self.aperture, 2.0)] {
            guard let value, value.isFinite, value > 0, expected > 0 else { incomplete = true; continue }
            if abs(log2(value / expected)) * scale > tolerance { return .exposureDiffers }
        }
        return incomplete ? .exposureUnknown : nil
    }
}

public enum PhotoFlag: String, Sendable, Codable, Hashable, CaseIterable {
    case exposureDiffers   // Datei hat andere Belichtung als eingestellt
    case exposureUnknown
    case smallerThanWanted // z. B. 12 statt 48 MP
    case blurRisk
    case imageBlurry
    case outOfFocusRange
    case trackingLimited

    public var title: String {
        switch self {
        case .exposureDiffers: "Belichtung weicht ab"
        case .exposureUnknown: "Belichtung nicht vollständig prüfbar"
        case .smallerThanWanted: "Weniger Megapixel als verlangt"
        case .blurRisk: "Verwacklungsgefahr"
        case .imageBlurry: "Bild wirkt unscharf"
        case .outOfFocusRange: "Außerhalb des Schärfebereichs"
        case .trackingLimited: "Position unsicher"
        }
    }
}

public struct PhotoRecord: Sendable, Codable, Hashable, Identifiable {
    public var id: UUID
    public var number: Int
    public var file: String            // relativ zum Projektordner, z. B. raw/raw_05x_quer/0012.dng
    public var thumbnail: String
    public var date: Date
    public var mode: CaptureMode
    public var rawFormat: RawFormat?
    public var lens: Lens
    public var group: String           // ein Ordner = eine Kamera im SfM

    /// Pose der Sensorlage (nicht gedreht), ARKit-Weltkoordinaten des Abschnitts.
    public var pose: Pose
    public var poseIsExact: Bool       // false: letzte ARKit-Pose + Gyro
    public var positionSigma: Double   // Meter, für Pose-Priors
    public var segment: Int            // Fotos verschiedener Abschnitte haben getrennte Koordinaten

    /// Kenngrößen in Sensorlage.
    public var intrinsics: Intrinsics
    /// Vierteldrehungen im Uhrzeigersinn, bis das Bild aufrecht steht.
    public var clockwiseTurns: Int
    /// true: Pixel in der Datei sind schon aufrecht (JPG). false: Sensorlage (DNG).
    public var pixelsUpright: Bool

    public var wantedTime, wantedISO, wantedAperture: Double
    public var time, iso, aperture: Double?
    public var redGain, greenGain, blueGain: Double
    public var lensPosition: Double?
    public var depth: DepthSummary?
    public var blurPixels: Double?
    public var sharpness: SharpnessCheck?
    public var overlap: PhotoOverlap?
    public var rawPositionIssue: RawPositionIssue?
    public var flags: Set<PhotoFlag>

    public init(id: UUID = UUID(), number: Int, file: String, thumbnail: String, date: Date, mode: CaptureMode,
                rawFormat: RawFormat?, lens: Lens, group: String, pose: Pose, poseIsExact: Bool, positionSigma: Double,
                segment: Int, intrinsics: Intrinsics, clockwiseTurns: Int, pixelsUpright: Bool, lock: LockRecord,
                time: Double?, iso: Double?, aperture: Double?, depth: DepthSummary?, blurPixels: Double?, flags: Set<PhotoFlag>) {
        self.id = id; self.number = number; self.file = file; self.thumbnail = thumbnail; self.date = date
        self.mode = mode; self.rawFormat = rawFormat; self.lens = lens; self.group = group
        self.pose = pose; self.poseIsExact = poseIsExact; self.positionSigma = positionSigma; self.segment = segment
        self.intrinsics = intrinsics; self.clockwiseTurns = clockwiseTurns; self.pixelsUpright = pixelsUpright
        wantedTime = lock.time; wantedISO = lock.iso; wantedAperture = lock.aperture
        self.time = time; self.iso = iso; self.aperture = aperture
        redGain = lock.redGain; greenGain = lock.greenGain; blueGain = lock.blueGain
        lensPosition = lock.lensPosition
        self.depth = depth; self.blurPixels = blurPixels; self.flags = flags
    }

    /// Die Warnungen ändern weder die Bilddatei noch die geschätzte Position.
    public mutating func checkSharpness(_ result: SharpnessCheck) {
        sharpness = result
        if result.isBlurry { flags.insert(.imageBlurry) }
        else { flags.remove(.imageBlurry) }
    }

    /// Der erste Stand wird bis zur Wiedererkennung vorsichtig gespeichert.
    /// Bei einer Unterbrechung bleibt das Foto so als unbestätigt erkennbar.
    public func checkedPosition(_ recovery: RawPositionIssue?) -> Self {
        guard mode == .raw else { return self }
        var photo = self
        if let recovery, recovery.positionSigma > (rawPositionIssue?.positionSigma ?? 0) {
            photo.rawPositionIssue = recovery
        }
        photo.markPositionIssue(photo.rawPositionIssue)
        return photo
    }

    /// Name des fertigen, aufrechten Bildes in allen Exporten. DNGs entwickelt `werkzeuge/entwickeln.py` dorthin.
    public var developedName: String { "\(group)/\(String(format: "%04d", number)).jpg" }

    public var uprightPose: Pose { pose.rotated(clockwiseTurns: clockwiseTurns) }
    public var uprightIntrinsics: Intrinsics { intrinsics.rotated(clockwiseTurns: clockwiseTurns) }
    public var orientation: ImageOrientation { clockwiseTurns % 2 == 0 ? .landscape : .portrait }

    public static func groupName(mode: CaptureMode, format: RawFormat?, lens: Lens, orientation: ImageOrientation, generation: Int, device: String = "") -> String {
        let kind = mode == .walk ? "rundgang" : (format?.is48 == true ? "raw48" : "raw12")
        let lensTag = lens == .tele ? lens.title(on: device) : lens.tag
        return "\(kind)_\(lensTag)_\(orientation.tag)" + (generation > 1 ? "_v\(generation)" : "")
    }
}

/// Inhalt von `session.json`, der maßgeblichen Datei eines Projekts.
public struct ScanSession: Sendable, Codable, Hashable, Identifiable {
    public static let currentVersion = 1
    public var version = ScanSession.currentVersion
    public var id: UUID
    public var name: String
    public var created: Date
    public var preset: Preset
    public var light: LightKind
    public var mode: CaptureMode
    public var lens: Lens
    /// Bei alten Projekten fehlt diese Vorgabe. Frühere Fotos bleiben erhalten.
    public var only48: Bool?
    public var requires48: Bool { only48 == true }
    public var device: String
    public var system: String
    /// Szenenhelligkeit aus dem Einmessen (Zeit x ISO / Blende²); nil = noch nicht eingemessen.
    public var sceneExposure: Double?
    public var contrastEV: Double?
    var manualOverrides: [String: ManualAdjustments]?
    var referenceLocks: [String: LockRecord]?
    public var locks: [String: LockRecord] // Schlüssel: Lens.rawValue
    public var segment: Int
    public var nextNumber: Int
    public var ring: RingCoverage?
    public var photos: [PhotoRecord]

    public init(name: String, preset: Preset, light: LightKind, device: String, system: String, created: Date = Date()) {
        id = UUID(); self.name = name; self.created = created
        self.preset = preset; self.light = light
        mode = preset.defaultMode; lens = preset.defaultLens
        self.device = device; self.system = system
        locks = [:]; segment = 1; nextNumber = 1; photos = []
    }

    public func lock(_ l: Lens) -> LockRecord? { locks[l.rawValue] }
    public mutating func setLock(_ r: LockRecord?, for l: Lens) { locks[l.rawValue] = r }

    /// Rundgang geht nur mit der Hauptkamera: ARKit gibt keine andere frei.
    public var activeLens: Lens { mode == .walk ? .wide : lens }

    public var activePhotos: [PhotoRecord] { photos.filter { $0.segment == segment } }
}

public enum SessionCoding {
    public static func encode(_ s: ScanSession) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return try e.encode(s)
    }

    public static func decode(_ d: Data) throws -> ScanSession {
        let j = JSONDecoder()
        j.dateDecodingStrategy = .iso8601
        return try j.decode(ScanSession.self, from: d)
    }
}
