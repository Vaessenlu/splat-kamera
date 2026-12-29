import Foundation
import Observation
import ScanCore
import UIKit

/// Prüft auf dem echten Gerät, welches RAW-Format die festen Belichtungswerte einhält.
/// Apple dokumentiert das nur für 12 MP; App-Hersteller berichten, dass es ab dem iPhone 18 Pro auch mit 48 MP geht.
@MainActor @Observable final class CameraTest {
    private(set) var running = false
    private(set) var progress = 0.0
    private(set) var lines: [String] = []
    @ObservationIgnored private var work: Task<Void, Never>?

    private struct Row: Codable, Sendable {
        var lens, format: String
        var wantedTime, wantedISO, wantedAperture: Double
        var width, height: Int?
        var time, iso, aperture, baselineExposure: Double?
        var megabytes: Double?
        var seconds: Double?
        var passed = false
        var error: String?
        var permanent = false // das Objektiv kann es grundsätzlich nicht
    }

    /// Beste Wahl zuerst.
    private static let order: [RawFormat] = [.pro48Speed, .pro48Balanced, .pro12Speed, .bayer12]
    /// Klar dunkler und klar heller als die Automatik (Zeit, ISO): Eine zufällige Übereinstimmung scheidet so aus.
    private static let offsets: [(Double, Double)] = [(0.5, 0.67), (0.8, 3.6)]

    func start() {
        guard !running else { return }
        running = true
        lines = []
        progress = 0
        work = Task {
            UIApplication.shared.isIdleTimerDisabled = true // Telefon steht unberührt auf dem Stativ
            await measure()
            UIApplication.shared.isIdleTimerDisabled = false
            running = false
        }
    }

    func cancel() { work?.cancel() }

    private func measure() async {
        guard await RawCamera.requestAccess() else { lines.append(CameraError.noPermission.localizedDescription); return }
        let camera = RawCamera()
        var rows: [Row] = []
        let lenses = Lens.available
        for (i, lens) in lenses.enumerated() {
            do {
                rows += try await test(lens, with: camera, from: Double(i) / Double(lenses.count), share: 1 / Double(lenses.count))
            } catch {
                if Task.isCancelled { break }
                lines.append("\(lens.deviceTitle): \(error.localizedDescription)")
            }
        }
        await camera.stop()
        guard !Task.isCancelled else { return }
        progress = 1
        await write(rows)
    }

    private func test(_ lens: Lens, with camera: RawCamera, from start: Double, share: Double) async throws -> [Row] {
        try await camera.start(lens)
        try await camera.startMetering()
        try await Task.sleep(for: .seconds(1.5))
        guard let m = await camera.meter(greyCard: false) else { throw CameraError.setup }
        let product = ExposureMeter.product(time: m.time, iso: m.iso, aperture: m.aperture, offsetEV: m.offsetEV)
        let base = try CameraLock.plan(lens: lens, product: product, light: .lamps, spreadEV: 0,
                                       temperature: m.temperature, tint: m.tint, previous: nil).0
        var rows: [Row] = []
        var chosen: RawFormat?
        var unclear = false // technischer Fehler, keine Aussage über das Format
        let formats = Self.order.filter { !$0.is48 || lens.firstRawFormat(on: DeviceInfo.model).is48 }
        for (n, format) in formats.enumerated() {
            progress = start + share * Double(n) / Double(formats.count)
            var ok = true
            for (timeFactor, isoFactor) in Self.offsets {
                var r = base
                r.time = base.time * timeFactor
                r.iso = max(base.iso * isoFactor, 60)
                try Task.checkCancellation()
                var row = await shot(lens, format, r, camera)
                if row.error != nil, !row.permanent {
                    try Task.checkCancellation()
                    row = await shot(lens, format, r, camera)
                    if row.error != nil, chosen == nil { unclear = true }
                }
                ok = ok && row.passed
                rows.append(row)
            }
            lines.append("\(lens.deviceTitle) \(format.title): \(ok ? "in Ordnung" : "nicht eingehalten")")
            if ok, chosen == nil { chosen = format }
        }
        try Task.checkCancellation()
        if unclear {
            lines.append("\(lens.deviceTitle): nicht eindeutig, bitte Test wiederholen")
        } else if let chosen {
            RawCapability.store(chosen, for: lens)
            lines.append("\(lens.deviceTitle) → \(chosen.title)")
        } else { lines.append("\(lens.deviceTitle): kein Format hielt die Werte ein") }
        return rows
    }

    private func shot(_ lens: Lens, _ format: RawFormat, _ r: LockRecord, _ camera: RawCamera) async -> Row {
        var row = Row(lens: lens.deviceTitle, format: format.title, wantedTime: r.time, wantedISO: r.iso, wantedAperture: r.aperture)
        do {
            let a = try await camera.apply(r)
            row.wantedTime = a.time; row.wantedISO = a.iso; row.wantedAperture = a.aperture
            let t0 = ContinuousClock.now
            let s = try await camera.shoot(format, clockwiseTurns: 0)
            row.seconds = (ContinuousClock.now - t0) / .seconds(1)
            row.width = s.width; row.height = s.height
            row.time = s.time; row.iso = s.iso; row.aperture = s.aperture
            row.baselineExposure = s.baselineExposure
            row.megabytes = Double(s.data.count) / 1e6
            var target = r
            target.time = a.time; target.iso = a.iso; target.aperture = a.aperture
            row.passed = target.exposureFlag(time: s.time, iso: s.iso, aperture: s.aperture, mode: .raw) == nil
                && (!format.is48 || s.is48)
        } catch {
            row.error = error.localizedDescription
            switch error as? CameraError {
            case .noRaw, .unsupportedCombination, .rejected: row.permanent = true
            default: break
            }
        }
        return row
    }

    private func write(_ rows: [Row]) async {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        let path = "Kameratest/Kameratest-\(DeviceInfo.model)-iOS\(DeviceInfo.system).json"
        do {
            try await DiskWriter.shared.write(e.encode(rows), to: ProjectStore.root.appending(path: path))
            lines.append("Protokoll: \(path)")
        } catch { lines.append("Protokoll nicht gespeichert: \(error.localizedDescription)") }
    }
}
