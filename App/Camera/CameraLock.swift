@preconcurrency import AVFoundation
import ScanCore

enum CameraError: LocalizedError {
    case noPermission, noDevice(Lens), setup, noRaw, unsupportedCombination, notSettled, noData, busy
    case rejected(String)

    var errorDescription: String? {
        switch self {
        case .noPermission: "Kein Kamerazugriff. Bitte in den iPhone-Einstellungen erlauben."
        case .noDevice(let l): "Die Kamera \(l.title) ist auf diesem Gerät nicht vorhanden."
        case .setup: "Die Kamera ließ sich nicht einrichten."
        case .noRaw: "Dieses Objektiv liefert hier kein RAW."
        case .unsupportedCombination: "Die Kamera nimmt diese Kombination aus Blende, Zeit und ISO nicht an."
        case .notSettled: "Die Kamera hat die festen Werte nicht übernommen. Bitte noch einmal versuchen."
        case .noData: "Die Kamera hat kein Bild geliefert."
        case .busy: "Die Kamera ist noch beschäftigt."
        case .rejected(let s): "Aufnahme abgelehnt: \(s)"
        }
    }
}

extension Lens {
    var deviceType: AVCaptureDevice.DeviceType {
        switch self {
        case .ultraWide: .builtInUltraWideCamera
        case .wide: .builtInWideAngleCamera
        case .tele: .builtInTelephotoCamera
        }
    }

    /// Immer das einzelne Objektiv, nie die kombinierte Kamera: Die würde selbst umschalten.
    var device: AVCaptureDevice? { AVCaptureDevice.default(deviceType, for: .video, position: .back) }

    static var available: [Lens] { allCases.filter { $0.device != nil } }
}

/// Werte, die nach dem Festsetzen wirklich gelten. Jedes Foto wird damit verglichen.
struct AppliedExposure: Sendable, Codable {
    var time: Double
    var iso: Double
    var aperture: Double
}

/// Setzt Blende, Zeit, ISO, Weißabgleich und Fokus fest. Gilt für die eigene Kamerasitzung und für ARKit.
enum CameraLock {
    static func aperture(range f: AVCaptureDevice.Format) -> ClosedRange<Double> {
        Double(f.minLensAperture)...max(Double(f.minLensAperture), Double(f.maxLensAperture))
    }

    static func limits(_ f: AVCaptureDevice.Format, maxTime: Double) -> ExposureLimits {
        ExposureLimits(minISO: Double(f.minISO), maxISO: Double(f.maxISO),
                       minTime: f.minExposureDuration.seconds, maxTime: min(maxTime, f.maxExposureDuration.seconds))
    }

    /// Übernimmt die Werte und wartet, bis die Kamera sie wirklich verwendet.
    /// - Parameter plainFallback: Nimmt das Format keine feste Blende an (denkbar unter ARKit), werden nur Zeit und ISO gesetzt.
    static func apply(_ r: LockRecord, to d: AVCaptureDevice, plainFallback: Bool = false) async throws -> AppliedExposure {
        let f = d.activeFormat
        let wanted = CMTime(seconds: r.time, preferredTimescale: 1_000_000_000)
        let time = CMTimeMinimum(CMTimeMaximum(wanted, f.minExposureDuration), f.maxExposureDuration)
        // Wird die Zeit begrenzt (ARKit mit 60 Bildern/s), gleicht die ISO aus.
        let iso = min(max(Float(r.iso * r.time / time.seconds), f.minISO), f.maxISO)
        let variable = f.minLensAperture < f.maxLensAperture
        let aperture = variable ? min(max(Float(r.aperture), f.minLensAperture), f.maxLensAperture)
                                : AVCaptureDevice.currentLensAperture

        var apertureFixed = variable
        try d.lockForConfiguration()
        do {
            defer { d.unlockForConfiguration() }
            quietAutomatics(d)
            // Vorher fragen: Eine nicht unterstützte Kombination löst sonst einen Absturz aus.
            guard d.isExposureModeSupported(.custom) else { throw CameraError.unsupportedCombination }
            if f.supportsExposureModeCustom(lensAperture: aperture, duration: time, iso: iso) {
                d.setExposureModeCustom(lensAperture: aperture, duration: time, iso: iso, completionHandler: nil)
            } else if plainFallback {
                apertureFixed = false
                d.setExposureModeCustom(duration: time, iso: iso, completionHandler: nil)
            } else { throw CameraError.unsupportedCombination }

            if d.isLockingWhiteBalanceWithCustomDeviceGainsSupported {
                d.setWhiteBalanceModeLocked(with: clamp(gains: r, for: d), completionHandler: nil)
            }
            if let p = r.lensPosition, d.isLockingFocusWithCustomLensPositionSupported {
                d.setFocusModeLocked(lensPosition: min(max(Float(p), 0), 1), completionHandler: nil)
            } else if d.isFocusModeSupported(.continuousAutoFocus) {
                d.focusMode = .continuousAutoFocus
            }
        }

        let start = ContinuousClock.now
        while ContinuousClock.now - start < .seconds(2) {
            let apertureOK = !apertureFixed || abs(log2(Double(d.lensAperture) / Double(aperture))) < 0.05
            if apertureOK, d.exposureMode == .custom,
               abs(log2(Double(d.iso) / Double(iso))) < 0.05,
               abs(log2(d.exposureDuration.seconds / time.seconds)) < 0.1,
               r.lensPosition == nil || !d.isAdjustingFocus {
                return AppliedExposure(time: d.exposureDuration.seconds, iso: Double(d.iso), aperture: Double(d.lensAperture))
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw CameraError.notSettled
    }

    static func clamp(gains r: LockRecord, for d: AVCaptureDevice) -> AVCaptureDevice.WhiteBalanceGains {
        let m = d.maxWhiteBalanceGain
        func c(_ v: Double) -> Float { min(max(Float(v), 1), m) }
        return AVCaptureDevice.WhiteBalanceGains(redGain: c(r.redGain), greenGain: c(r.greenGain), blueGain: c(r.blueGain))
    }

    /// Einmal scharfstellen und die Linsenstellung einfrieren. Liefert die Stellung (0...1).
    static func focusOnce(_ d: AVCaptureDevice) async throws -> Double {
        guard d.isFocusModeSupported(.autoFocus) else { return Double(d.lensPosition) }
        try d.lockForConfiguration()
        if d.isFocusPointOfInterestSupported { d.focusPointOfInterest = CGPoint(x: 0.5, y: 0.5) }
        d.focusMode = .autoFocus
        d.unlockForConfiguration()
        try await Task.sleep(for: .milliseconds(150))
        let start = ContinuousClock.now
        while d.isAdjustingFocus, ContinuousClock.now - start < .seconds(2) {
            try await Task.sleep(for: .milliseconds(30))
        }
        let p = d.lensPosition
        if d.isLockingFocusWithCustomLensPositionSupported {
            try d.lockForConfiguration()
            d.setFocusModeLocked(lensPosition: p, completionHandler: nil)
            d.unlockForConfiguration()
        }
        return Double(p)
    }

    /// Alles abschalten, was Bilder einer Serie unterschiedlich machen könnte. Nur mit gehaltener Gerätesperre aufrufen.
    static func quietAutomatics(_ d: AVCaptureDevice) {
        d.isSubjectAreaChangeMonitoringEnabled = false
        if d.isSmoothAutoFocusSupported { d.isSmoothAutoFocusEnabled = false }
        if d.isLowLightBoostSupported { d.automaticallyEnablesLowLightBoostWhenAvailable = false }
        if d.activeFormat.isVideoHDRSupported {
            d.automaticallyAdjustsVideoHDREnabled = false // Reihenfolge ist wichtig, sonst Ausnahme
            d.isVideoHDREnabled = false
        }
        // Die Verzeichnungskorrektur bleibt an: Das 0,5x wäre sonst stark gekrümmt.
    }

    /// Rechnet die eingemessene Szene auf ein Objektiv um. Farbwerte gelten nur je Kamera, deshalb der Weg über Kelvin/Tönung.
    static func plan(lens: Lens, product: Double, light: LightKind, spreadEV: Double,
                     temperature: Double, tint: Double, previous: LockRecord?) throws -> (LockRecord, [ExposureNote]) {
        guard let d = lens.device else { throw CameraError.noDevice(lens) }
        let range = aperture(range: d.activeFormat)
        let probeTime = light == .daylight ? lens.daylightShutter : 0.01
        let fNumber = lens == .wide ? ApertureChoice.pick(product: product, time: probeTime, range: range) : range.lowerBound
        // Hauptkamera höchstens 1/60 s, damit ARKit dieselbe Belichtung verwenden kann.
        let plan = ExposurePlanner.plan(product: product, aperture: fNumber, light: light, wanted: lens.daylightShutter,
                                        isoTarget: lens.isoTarget,
                                        limits: limits(d.activeFormat, maxTime: lens == .wide ? 1.0 / 60 : 1.0 / 50),
                                        spreadEV: spreadEV)
        let g = d.deviceWhiteBalanceGains(for: .init(temperature: Float(temperature), tint: Float(tint)))
        let m = Double(d.maxWhiteBalanceGain)
        func c(_ v: Float) -> Double { min(max(Double(v), 1), m) }
        return (LockRecord(time: plan.time, iso: plan.iso, aperture: fNumber,
                           redGain: c(g.redGain), greenGain: c(g.greenGain), blueGain: c(g.blueGain),
                           temperature: temperature, tint: tint, generation: (previous?.generation ?? 0) + 1), plan.notes)
    }
}
