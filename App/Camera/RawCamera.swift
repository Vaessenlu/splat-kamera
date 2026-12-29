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

    /// Größte Abweichung von Zeit, ISO und Blende in Blendenstufen; nil, wenn die Datei keine Werte nennt.
    func deviation(from a: AppliedExposure) -> Double? {
        guard let time, let iso, time > 0, iso > 0 else { return nil }
        var d = max(abs(log2(time / a.time)), abs(log2(iso / a.iso)))
        if let aperture, aperture > 0 { d = max(d, abs(log2(aperture / a.aperture))) }
        return d
    }

    var is48: Bool { width * height > 40_000_000 }
}

struct MeterSample: Sendable {
    var time, iso, aperture, offsetEV: Double
    var temperature, tint: Double
    var steady: Bool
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
        if device?.uniqueID != dev.uniqueID { try configure(dev) }
        if !session.isRunning { session.startRunning() }
        guard session.isRunning else { throw CameraError.setup }
    }

    func stop() {
        if session.isRunning { session.stopRunning() }
    }

    private func configure(_ dev: AVCaptureDevice) throws {
        let input = try AVCaptureDeviceInput(device: dev)
        device = nil
        do {
            session.beginConfiguration()
            defer { session.commitConfiguration() }
            session.inputs.forEach { session.removeInput($0) }
            session.sessionPreset = .photo // nur dieser Modus liefert 48 MP; activeFormat nie selbst setzen
            guard session.canAddInput(input) else { throw CameraError.setup }
            session.addInput(input)
            if !session.outputs.contains(output) {
                guard session.canAddOutput(output) else { throw CameraError.setup }
                session.addOutput(output)
            }
        }
        // Erst nach dem Abschluss ist das endgültige Format aktiv, deshalb ein zweiter Durchgang.
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        output.isAppleProRAWEnabled = output.isAppleProRAWSupported
        output.maxPhotoQualityPrioritization = .balanced
        if let d = Self.sizes(dev).last { output.maxPhotoDimensions = d }
        if output.isZeroShutterLagSupported { output.isZeroShutterLagEnabled = false } // kein Bild von vor dem Auslösen
        if output.isCameraSensorOrientationCompensationSupported { output.isCameraSensorOrientationCompensationEnabled = false }
        try dev.lockForConfiguration()
        dev.videoZoomFactor = 1
        dev.unlockForConfiguration()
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

    func prepare(_ format: RawFormat) throws {
        output.setPreparedPhotoSettingsArray([try settings(format)], completionHandler: nil)
    }

    /// Für jede Aufnahme ein neues Objekt; Wiederverwenden führt zum Absturz.
    private func settings(_ format: RawFormat) throws -> AVCapturePhotoSettings {
        guard let d = device, let small = Self.sizes(d).first, let large = Self.sizes(d).last else { throw CameraError.setup }
        let bayer = format == .bayer12
        guard let type = output.availableRawPhotoPixelFormatTypes.first(where: {
            bayer ? AVCapturePhotoOutput.isBayerRAWPixelFormat($0) : AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
        }) else { throw CameraError.noRaw }
        let s = AVCapturePhotoSettings(rawPixelFormatType: type)
        // Nur `.speed` hält die eingestellte Belichtung ein.
        s.photoQualityPrioritization = format == .pro48Balanced ? .balanced : .speed
        s.maxPhotoDimensions = format.is48 ? large : small
        s.flashMode = .off
        if let p = s.availablePreviewPhotoPixelFormatTypes.first {
            s.previewPhotoFormat = [kCVPixelBufferPixelFormatTypeKey as String: p,
                                    kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 480]
        }
        return s
    }

    /// - Parameter clockwiseTurns: nur Vermerk im DNG, die Pixel bleiben in Sensorlage.
    func shoot(_ format: RawFormat, clockwiseTurns: Int) async throws -> Shot {
        guard pending.isEmpty else { throw CameraError.busy }
        guard session.isRunning, let connection = output.connection(with: .video), connection.isActive else { throw CameraError.setup }
        let angle = Double(clockwiseTurns * 90)
        if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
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
        if let error { failure = error; return }
        guard photo.isRawPhoto, let data = photo.fileDataRepresentation() else { return }
        let exif = photo.metadata[kCGImagePropertyExifDictionary as String] as? [String: Any]
        let dng = photo.metadata[kCGImagePropertyDNGDictionary as String] as? [String: Any]
        func number(_ k: CFString) -> Double? { (exif?[k as String] as? NSNumber)?.doubleValue }
        let size = photo.resolvedSettings.rawPhotoDimensions
        shot = Shot(data: data, thumbnail: photo.previewCGImageRepresentation().flatMap { ImageFiles.thumbnail($0, turns: turns) },
                    width: Int(size.width), height: Int(size.height),
                    time: number(kCGImagePropertyExifExposureTime),
                    iso: (exif?[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber])?.first?.doubleValue,
                    aperture: number(kCGImagePropertyExifFNumber),
                    baselineExposure: (dng?[kCGImagePropertyDNGBaselineExposure as String] as? NSNumber)?.doubleValue)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor s: AVCaptureResolvedPhotoSettings, error: (any Error)?) {
        if let e = error ?? failure { finish(.failure(e)) }
        else if let shot { finish(.success(shot)) }
        else { finish(.failure(CameraError.noData)) }
    }
}
