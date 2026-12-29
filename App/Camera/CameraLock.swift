@preconcurrency import AVFoundation
import ScanCore
import Synchronization

/// Zählt Rückmeldungen der Kamera, die von einer anderen Warteschlange kommen.
final class HitCounter: Sendable {
    private let n = Mutex(0)
    func hit() { n.withLock { $0 += 1 } }
    var count: Int { n.withLock { $0 } }
}

enum CameraError: LocalizedError {
    case noPermission, noDevice(Lens), setup, noRaw, unsupportedCombination, notSettled, noFocus, noData, busy
    case rejected(String)

    var errorDescription: String? {
        switch self {
        case .noPermission: "Kein Kamerazugriff. Bitte in den iPhone-Einstellungen erlauben."
        case .noDevice(let l): "Die Kamera \(l.deviceTitle) ist auf diesem Gerät nicht vorhanden."
        case .setup: "Die Kamera ließ sich nicht einrichten."
        case .noRaw: "Dieses Objektiv liefert hier kein RAW."
        case .unsupportedCombination: "Die Kamera nimmt diese Kombination aus Blende, Zeit und ISO nicht an."
        case .notSettled: "Die Kamera hat die festen Werte nicht übernommen. Bitte noch einmal versuchen."
        case .noFocus: "Kein Schärfepunkt gefunden. Auf eine Stelle mit klarer Struktur zielen und noch einmal auslösen."
        case .noData: "Die Kamera hat kein Bild geliefert."
        case .busy: "Die Kamera ist noch beschäftigt."
        case .rejected(let s): "Aufnahme abgelehnt: \(s)"
        }
    }
}

extension Lens {
    var deviceTitle: String { title(on: DeviceInfo.model) }

    var deviceType: AVCaptureDevice.DeviceType {
        switch self {
        case .ultraWide: .builtInUltraWideCamera
        case .wide: .builtInWideAngleCamera
        case .tele: .builtInTelephotoCamera
        }
    }

    /// Immer das einzelne Objektiv, nie die kombinierte Kamera: Die würde selbst umschalten.
    var device: AVCaptureDevice? { AVCaptureDevice.default(deviceType, for: .video, position: .back) }

    #if targetEnvironment(simulator)
    static var available: [Lens] { allCases } // der Simulator hat keine Kameras, die Oberfläche soll trotzdem vollständig sein
    #else
    static var available: [Lens] { allCases.filter { $0.device != nil } }
    #endif
}

/// Bildwinkel der Objektive, wie iOS sie für die Fotoeinstellung meldet. Bis zur ersten Messung gilt der Nennwert.
enum LensFOV {
    private static func key(_ l: Lens) -> String { "bildwinkel.\(DeviceInfo.model).\(l.rawValue)" }

    static func store(_ d: AVCaptureDevice) {
        guard let l = Lens.allCases.first(where: { $0.deviceType == d.deviceType }) else { return }
        UserDefaults.standard.set(Double(d.activeFormat.geometricDistortionCorrectedVideoFieldOfView), forKey: key(l))
    }

    static func intrinsics(_ l: Lens, width: Int, height: Int) -> Intrinsics {
        let deg = UserDefaults.standard.double(forKey: key(l))
        guard deg > 1 else { return Intrinsics(width: width, height: height, focal35mm: l.nominalFocal35(on: DeviceInfo.model)) }
        let f = Double(width) / 2 / tan(deg * .pi / 360)
        return Intrinsics(width: width, height: height, fx: f, fy: f, cx: Double(width) / 2, cy: Double(height) / 2)
    }

    static var teleFrameScale: Double {
        intrinsics(.wide, width: 4, height: 3).fx / intrinsics(.tele, width: 4, height: 3).fx
    }

    static var all: [Lens: Double] {
        Dictionary(uniqueKeysWithValues: Lens.allCases.map { ($0, intrinsics($0, width: 4032, height: 3024).fovWidth) })
    }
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
        var time = CMTimeMinimum(CMTimeMaximum(wanted, f.minExposureDuration), f.maxExposureDuration)
        // Wird die Zeit begrenzt (ARKit mit 60 Bildern/s), gleicht die ISO aus.
        var iso = min(max(Float(r.iso * r.time / time.seconds), f.minISO), f.maxISO)
        let variable = f.minLensAperture < f.maxLensAperture
        let aperture = variable ? min(max(Float(r.aperture), f.minLensAperture), f.maxLensAperture)
                                : AVCaptureDevice.currentLensAperture

        var apertureFixed = variable
        // Alle Setzbefehle wirken verzögert. Erst wenn jeder zurückgemeldet hat, gelten die Werte wirklich.
        let done = HitCounter()
        var expected = 1
        try d.lockForConfiguration()
        do {
            defer { d.unlockForConfiguration() }
            quietAutomatics(d)
            // Vorher fragen: Eine nicht unterstützte Kombination löst sonst einen Absturz aus.
            guard d.isExposureModeSupported(.custom) else { throw CameraError.unsupportedCombination }
            if variable, f.supportsExposureModeCustom(lensAperture: aperture, duration: time, iso: iso) {
                d.setExposureModeCustom(lensAperture: aperture, duration: time, iso: iso, completionHandler: { _ in done.hit() })
            } else if !variable || plainFallback {
                // Blende nicht einstellbar: Zeit und ISO auf die vorhandene umrechnen, sonst wäre das Bild zu hell.
                apertureFixed = false
                var ap = AVCaptureDevice.currentLensAperture
                if variable, !f.supportsExposureModeCustom(lensAperture: ap, duration: time, iso: iso) {
                    // „Alles fest“ ist hier nicht erlaubt: Blende formal auf Automatik, aber ohne Bewegung (1 = steht).
                    ap = AVCaptureDevice.autoLensAperture
                    d.autoExposureLensApertureRateLimit = 1
                }
                let now = Double(d.lensAperture)
                if now > 0, r.aperture > 0 {
                    let need = r.time * r.iso * (now * now) / (r.aperture * r.aperture)
                    iso = min(max(Float(need / time.seconds), f.minISO), f.maxISO)
                    if need / Double(iso) < time.seconds {
                        time = CMTimeMaximum(CMTime(seconds: need / Double(iso), preferredTimescale: 1_000_000_000), f.minExposureDuration)
                    }
                }
                guard f.supportsExposureModeCustom(lensAperture: ap, duration: time, iso: iso)
                else { throw CameraError.unsupportedCombination }
                d.setExposureModeCustom(lensAperture: ap, duration: time, iso: iso, completionHandler: { _ in done.hit() })
            } else { throw CameraError.unsupportedCombination }

            if d.isLockingWhiteBalanceWithCustomDeviceGainsSupported {
                expected += 1
                d.setWhiteBalanceModeLocked(with: clamp(gains: r, for: d), completionHandler: { _ in done.hit() })
            }
            if let p = r.lensPosition, d.isLockingFocusWithCustomLensPositionSupported {
                expected += 1
                d.setFocusModeLocked(lensPosition: min(max(Float(p), 0), 1), completionHandler: { _ in done.hit() })
            } else if d.isFocusModeSupported(.continuousAutoFocus) {
                d.focusMode = .continuousAutoFocus
            }
        }

        let start = ContinuousClock.now
        while ContinuousClock.now - start < .seconds(3) {
            let apertureOK = !apertureFixed || abs(log2(Double(d.lensAperture) / Double(aperture))) < 0.05
            if done.count >= expected, apertureOK, d.exposureMode == .custom,
               abs(log2(Double(d.iso) / Double(iso))) < 0.05,
               abs(log2(d.exposureDuration.seconds / time.seconds)) < 0.1 {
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
        // Der Autofokus läuft verzögert an und schaltet danach selbst von .autoFocus auf .locked.
        // Ohne die Mindestwartezeit würde eine zufällige Stellung für die ganze Serie eingefroren.
        let start = ContinuousClock.now
        while d.focusMode == .autoFocus || d.isAdjustingFocus || ContinuousClock.now - start < .milliseconds(400) {
            guard ContinuousClock.now - start < .seconds(4) else { throw CameraError.noFocus }
            try await Task.sleep(for: .milliseconds(20))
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
        let rgb = balance(on: d, temperature: temperature, tint: tint)
        return (LockRecord(time: plan.time, iso: plan.iso, aperture: fNumber,
                           redGain: rgb.0, greenGain: rgb.1, blueGain: rgb.2,
                           temperature: temperature, tint: tint, generation: (previous?.generation ?? 0) + 1), plan.notes)
    }

    private static func balance(on d: AVCaptureDevice, temperature: Double, tint: Double) -> (Double, Double, Double) {
        let g = d.deviceWhiteBalanceGains(for: .init(temperature: Float(temperature), tint: Float(tint)))
        let m = Double(d.maxWhiteBalanceGain)
        // Nur das Verhältnis der Kanäle zählt: gemeinsam anheben, nicht einzeln abschneiden.
        let low = Double(min(g.redGain, g.greenGain, g.blueGain))
        func c(_ v: Float) -> Double { min(max(low > 0 ? Double(v) / low : Double(v), 1), m) }
        return (c(g.redGain), c(g.greenGain), c(g.blueGain))
    }

    /// Die Werte des aktuell verfügbaren Formats sind die erste Grenze.
    /// Beim Auslösen wird die konkrete Kombination nochmals am Gerät geprüft.
    static func manualLimits(_ lens: Lens) -> ManualLimits? {
        #if targetEnvironment(simulator)
        return ManualLimits(iso: 32...2000, time: 0.000125...1, aperture: 1.8...1.8, canFocus: true, canBalance: true)
        #else
        guard let d = lens.device else { return nil }
        let f = d.activeFormat
        let minTime = f.minExposureDuration.seconds, maxTime = f.maxExposureDuration.seconds
        guard f.minISO > 0, f.maxISO >= f.minISO, f.maxISO.isFinite,
              minTime > 0, maxTime >= minTime, maxTime.isFinite else { return nil }
        let a = Self.aperture(range: f)
        let fixed = Double(d.lensAperture)
        let range = a.lowerBound > 0 ? a : max(0, fixed)...max(0, fixed)
        return ManualLimits(iso: Double(f.minISO)...Double(f.maxISO), time: minTime...maxTime, aperture: range,
                            canFocus: d.isLockingFocusWithCustomLensPositionSupported,
                            canBalance: d.isLockingWhiteBalanceWithCustomDeviceGainsSupported)
        #endif
    }

    static func adjusted(_ base: LockRecord, for lens: Lens, with edits: ManualAdjustments) throws -> LockRecord {
        if edits.isEmpty { return base }
        guard let limits = manualLimits(lens), let device = lens.device else { throw CameraError.noDevice(lens) }
        var result = edits.applying(to: base, limits: limits)
        if result.temperature != base.temperature || result.tint != base.tint {
            let rgb = balance(on: device, temperature: result.temperature, tint: result.tint)
            result.redGain = rgb.0
            result.greenGain = rgb.1
            result.blueGain = rgb.2
        }
        return result
    }
}
