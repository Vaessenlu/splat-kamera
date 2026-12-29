@preconcurrency import AVFoundation
import ImageIO
import ScanCore

struct Shot: Sendable {
    var data: Data
    var thumbnail: Data?
    var width: Int
    var height: Int
    var time: Double?
    var iso: Double?
    var aperture: Double?
    var baselineExposure: Double?
    var captureWarning: Bool = false

    var is48: Bool { RawFormat.isFullSize(width: width, height: height) }
}

struct MeterSample: Sendable {
    var time, iso, aperture, offsetEV: Double
    var temperature, tint: Double
    var steady: Bool
}

/// AVFoundation kann auch bei zuvor geprüften Werten eine Ausnahme auslösen.
/// Nur den einzelnen synchronen Aufruf umschließen, damit Swift Sperren freigibt.
private func cameraCall<T>(_ action: () -> T) throws -> T {
    var result: T?
    if let e = SKCatch({ result = action() }) {
        throw CameraError.rejected(e.reason ?? e.name.rawValue)
    }
    guard let result else { throw CameraError.setup }
    return result
}

/// Eigene Kamerasitzung für RAW-Fotos und zum Einmessen. Läuft nie gleichzeitig mit ARKit.
actor RawCamera {
    private let queue = DispatchSerialQueue(label: "splatkamera.raw", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    nonisolated(unsafe) let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private var device: AVCaptureDevice?
    private var pending: [Int64: PhotoDelegate] = [:]

    static func requestAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .video)
        default: false
        }
    }

    // MARK: Sitzung

    func start(_ lens: Lens) throws {
        guard let dev = lens.device else { throw CameraError.noDevice(lens) }
        if session.isRunning, device?.uniqueID == dev.uniqueID, session.sessionPreset == .photo { return }
        guard pending.isEmpty else { throw CameraError.busy }
        if session.isRunning { try cameraCall { session.stopRunning() } }
        // ARKit kann das aktive Format desselben Objektivs geändert haben.
        try configure(dev)
        try cameraCall { session.startRunning() }
        guard session.isRunning else { throw CameraError.setup }
    }

    func stop() {
        if session.isRunning { session.stopRunning() }
    }

    private func configureSession(_ change: () throws -> Void) throws {
        try cameraCall { session.beginConfiguration() }
        do {
            try change()
        } catch {
            try? cameraCall { session.commitConfiguration() }
            throw error
        }
        try cameraCall { session.commitConfiguration() }
    }

    private func configure(_ dev: AVCaptureDevice) throws {
        device = nil
        let input = try AVCaptureDeviceInput(device: dev)
        try configureSession {
            for old in session.inputs { try cameraCall { session.removeInput(old) } }
            guard session.canAddInput(input) else { throw CameraError.setup }
            try cameraCall { session.addInput(input) }
            if !session.outputs.contains(output) {
                guard session.canAddOutput(output) else { throw CameraError.setup }
                try cameraCall { session.addOutput(output) }
            }
            guard session.canSetSessionPreset(.photo) else { throw CameraError.setup }
            try cameraCall { session.sessionPreset = .photo }
        }
        // Erst nach dem Abschluss ist das endgültige Format aktiv, deshalb ein zweiter Durchgang.
        try configureSession {
            try cameraCall { output.isAppleProRAWEnabled = output.isAppleProRAWSupported }
            try cameraCall { output.maxPhotoQualityPrioritization = .balanced }
            if let d = Self.sizes(dev).last { try cameraCall { output.maxPhotoDimensions = d } }
            if output.isZeroShutterLagSupported { try cameraCall { output.isZeroShutterLagEnabled = false } }
            if output.isCameraSensorOrientationCompensationSupported {
                try cameraCall { output.isCameraSensorOrientationCompensationEnabled = false }
            }
            try dev.lockForConfiguration()
            defer { dev.unlockForConfiguration() }
            try cameraCall { dev.videoZoomFactor = 1 }
        }
        LensFOV.store(dev)
        device = dev
    }

    private static func sizes(_ d: AVCaptureDevice) -> [CMVideoDimensions] {
        d.activeFormat.supportedMaxPhotoDimensions.sorted { Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height) }
    }

    // MARK: Einmessen

    /// Automatik an, aber mit fester Blende.
    func startMetering() throws {
        guard let d = device else { throw CameraError.setup }
        try d.lockForConfiguration()
        defer { d.unlockForConfiguration() }
        CameraLock.quietAutomatics(d)
        let f = d.activeFormat
        if f.minLensAperture < f.maxLensAperture {
            let a = min(max(1.8, f.minLensAperture), f.maxLensAperture)
            d.autoExposureLensApertureRateLimit = 0 // Standard; ARKit-Betrieb kann die Blende angehalten haben
            if f.supportsExposureModeCustom(lensAperture: a, duration: AVCaptureDevice.autoExposureDuration, iso: AVCaptureDevice.autoISO) {
                d.setExposureModeCustom(lensAperture: a, duration: AVCaptureDevice.autoExposureDuration, iso: AVCaptureDevice.autoISO, completionHandler: nil)
            } else if d.isExposureModeSupported(.continuousAutoExposure) {
                d.exposureMode = .continuousAutoExposure
            }
        } else if d.isExposureModeSupported(.continuousAutoExposure) {
            d.exposureMode = .continuousAutoExposure
        }
        if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { d.whiteBalanceMode = .continuousAutoWhiteBalance }
        if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
    }

    func meter(greyCard: Bool) -> MeterSample? {
        // Ohne laufendes Bild melden die Werte 0 oder Reste von vorher.
        guard let d = device, session.isRunning, !session.isInterrupted,
              d.lensAperture > 0, d.iso > 0, d.exposureDuration.seconds > 0 else { return nil }
        let raw = greyCard ? d.grayWorldDeviceWhiteBalanceGains : d.deviceWhiteBalanceGains
        let m = d.maxWhiteBalanceGain
        let g = AVCaptureDevice.WhiteBalanceGains(redGain: min(max(raw.redGain, 1), m), greenGain: min(max(raw.greenGain, 1), m),
                                                  blueGain: min(max(raw.blueGain, 1), m))
        let tt = d.temperatureAndTintValues(for: g)
        return MeterSample(time: d.exposureDuration.seconds, iso: Double(d.iso), aperture: Double(d.lensAperture),
                           offsetEV: Double(d.exposureTargetOffset), temperature: Double(tt.temperature), tint: Double(tt.tint),
                           steady: !d.isAdjustingExposure && !d.isAdjustingWhiteBalance)
    }

    // MARK: Festsetzen

    func apply(_ r: LockRecord) async throws -> AppliedExposure {
        guard let d = device else { throw CameraError.setup }
        return try await CameraLock.apply(r, to: d)
    }

    func focusOnce() async throws -> Double {
        guard let d = device else { throw CameraError.setup }
        return try await CameraLock.focusOnce(d)
    }

    /// Kenngrößen des fertigen Fotos aus dem Bildwinkel, den iOS für dieses Format meldet.
    func intrinsics(width: Int, height: Int, corrected: Bool) -> Intrinsics? {
        guard let f = device?.activeFormat else { return nil }
        let deg = Double(corrected ? f.geometricDistortionCorrectedVideoFieldOfView : f.videoFieldOfView)
        guard deg > 1 else { return nil }
        let fx = Double(width) / 2 / tan(deg * .pi / 360)
        return Intrinsics(width: width, height: height, fx: fx, fy: fx, cx: Double(width) / 2, cy: Double(height) / 2)
    }

    // MARK: Aufnahme

    /// Für jede Aufnahme ein neues Objekt; Wiederverwenden führt zum Absturz.
    private func settings(_ format: RawFormat) throws -> AVCapturePhotoSettings {
        guard let d = device else { throw CameraError.setup }
        let sizes = Self.sizes(d)
        let size: CMVideoDimensions
        if format.is48 {
            // Nach jedem Kamerawechsel erneut prüfen. Die größte angebotene
            // Größe kann auf diesem Objektiv auch nur 12 MP betragen.
            guard session.sessionPreset == .photo, output.isAppleProRAWSupported, output.isAppleProRAWEnabled else {
                throw CameraError.rejected("48 MP in ProRAW sind mit diesem Objektiv gerade nicht verfügbar.")
            }
            let limit = output.maxPhotoDimensions
            guard let full = sizes.last(where: {
                $0.width <= limit.width && $0.height <= limit.height
                    && RawFormat.isFullSize(width: Int($0.width), height: Int($0.height))
            }) else {
                throw CameraError.rejected("Dieses Objektiv bietet derzeit keine 48 MP an. Anderes Objektiv wählen oder den Kameratest starten.")
            }
            size = full
        } else {
            guard let small = sizes.first else { throw CameraError.setup }
            size = small
        }
        let bayer = format == .bayer12
        guard let type = output.availableRawPhotoPixelFormatTypes.first(where: {
            bayer ? AVCapturePhotoOutput.isBayerRAWPixelFormat($0) : AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
        }) else {
            if format.is48 { throw CameraError.rejected("Für 48 MP fehlt das ProRAW-Format. Bitte den Kameratest starten.") }
            throw CameraError.noRaw
        }
        let s = try cameraCall { AVCapturePhotoSettings(rawPixelFormatType: type) }
        // Nur `.speed` hält die eingestellte Belichtung ein.
        try cameraCall { s.photoQualityPrioritization = format == .pro48Balanced ? .balanced : .speed }
        try cameraCall { s.maxPhotoDimensions = size }
        try cameraCall { s.flashMode = .off }
        if let p = s.availablePreviewPhotoPixelFormatTypes.first {
            // Ein Fehler der optionalen Vorschau darf das DNG nicht verhindern.
            try? cameraCall {
                s.previewPhotoFormat = [kCVPixelBufferPixelFormatTypeKey as String: p,
                                        kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 480]
            }
        }
        return s
    }

    private func activeConnection() async throws -> AVCaptureConnection {
        let deadline = ContinuousClock.now + .milliseconds(750)
        repeat {
            if session.isRunning, !session.isInterrupted,
               let connection = output.connection(with: .video), connection.isEnabled, connection.isActive {
                return connection
            }
            try await Task.sleep(for: .milliseconds(25))
        } while ContinuousClock.now < deadline
        // Vorübergehend, damit der Kameratest einen zweiten Versuch bekommt.
        throw CameraError.busy
    }

    /// - Parameter clockwiseTurns: nur Vermerk im DNG, die Pixel bleiben in Sensorlage.
    func shoot(_ format: RawFormat, clockwiseTurns: Int) async throws -> Shot {
        guard pending.isEmpty else { throw CameraError.busy }
        let connection = try await activeConnection()
        guard pending.isEmpty else { throw CameraError.busy }
        let angle = Double(clockwiseTurns * 90)
        if connection.isVideoRotationAngleSupported(angle) { try cameraCall { connection.videoRotationAngle = angle } }
        let s = try settings(format)
        let id = s.uniqueID
        defer { pending[id] = nil }
        return try await withCheckedThrowingContinuation { c in
            let delegate = PhotoDelegate(c, turns: clockwiseTurns)
            pending[id] = delegate
            if let e = SKCatch({ self.output.capturePhoto(with: s, delegate: delegate) }) {
                delegate.fail(CameraError.rejected(e.reason ?? e.name.rawValue))
            }
        }
    }
}

nonisolated final class PhotoDelegate: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    // Alle Rückrufe kommen nacheinander aus derselben Warteschlange; `lock` schützt nur gegen doppeltes Fortsetzen.
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Shot, any Error>?
    private let turns: Int
    private var shot: Shot?
    private var failure: (any Error)?

    init(_ c: CheckedContinuation<Shot, any Error>, turns: Int) {
        continuation = c
        self.turns = turns
    }

    func fail(_ e: any Error) { finish(.failure(e)) }

    private func finish(_ r: Result<Shot, any Error>) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(with: r)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
        if let error { failure = error }
        guard photo.isRawPhoto else { return }
        let data: Data
        do {
            guard let file = try cameraCall({ photo.fileDataRepresentation() }), !file.isEmpty else { return }
            data = file
        } catch {
            failure = error
            return
        }
        let exif = photo.metadata[kCGImagePropertyExifDictionary as String] as? [String: Any]
        let dng = photo.metadata[kCGImagePropertyDNGDictionary as String] as? [String: Any]
        func positive(_ number: NSNumber?) -> Double? {
            guard let value = number?.doubleValue, value.isFinite, value > 0 else { return nil }
            return value
        }
        let baseline = (dng?[kCGImagePropertyDNGBaselineExposure as String] as? NSNumber)?.doubleValue
        let size = photo.resolvedSettings.rawPhotoDimensions
        var width = Int(size.width), height = Int(size.height)
        // Der gelieferte RAW-Puffer hat Vorrang vor den angekündigten Maßen.
        // Ohne verlässliche Größe sichert das Projekt die Datei separat.
        if let buffer = photo.pixelBuffer {
            let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
            if w > 0, h > 0 { width = w; height = h }
        }
        let preview = try? cameraCall { photo.previewCGImageRepresentation() }
        shot = Shot(data: data, thumbnail: preview.flatMap { ImageFiles.thumbnail($0, turns: turns) },
                    width: width, height: height,
                    time: positive(exif?[kCGImagePropertyExifExposureTime as String] as? NSNumber),
                    iso: positive((exif?[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber])?.first),
                    aperture: positive(exif?[kCGImagePropertyExifFNumber as String] as? NSNumber),
                    baselineExposure: baseline?.isFinite == true ? baseline : nil)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor s: AVCaptureResolvedPhotoSettings, error: (any Error)?) {
        // Auch bei einer späten Fehlermeldung zuerst das erhaltene DNG sichern.
        if var shot {
            shot.captureWarning = error != nil || failure != nil
            finish(.success(shot))
        } else {
            finish(.failure(error ?? failure ?? CameraError.noData))
        }
    }
}
