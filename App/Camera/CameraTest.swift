import Foundation
import Observation
import ScanCore

/// Prüft auf dem echten Gerät, welches RAW-Format die festen Belichtungswerte einhält.
/// Apple dokumentiert das nur für 12 MP; App-Hersteller berichten, dass es ab dem iPhone 18 Pro auch mit 48 MP geht.
@MainActor @Observable final class CameraTest {
    private(set) var running = false
    private(set) var progress = 0.0
    private(set) var lines: [String] = []

    private struct Row: Codable, Sendable {
        var lens, format: String
        var wantedTime, wantedISO, wantedAperture: Double
        var width, height: Int?
        var time, iso, aperture, baselineExposure: Double?
        var megabytes: Double?
        var seconds: Double?
        var passed = false
        var error: String?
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
        Task {
            await measure()
            running = false
        }
    }

    private func measure() async {
        guard await RawCamera.requestAccess() else { lines.append(CameraError.noPermission.localizedDescription); return }
        let camera = RawCamera()
        var rows: [Row] = []
        let lenses = Lens.available
        for (i, lens) in lenses.enumerated() {
            do {
                rows += try await test(lens, with: camera, from: Double(i) / Double(lenses.count), share: 1 / Double(lenses.count))
            } catch { lines.append("\(lens.title): \(error.localizedDescription)") }
        }
        await camera.stop()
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
        for (n, format) in Self.order.enumerated() {
            progress = start + share * Double(n) / Double(Self.order.count)
            var ok = true
            for (timeFactor, isoFactor) in Self.offsets {
                var r = base
                r.time = base.time * timeFactor
                r.iso = max(base.iso * isoFactor, 60)
                let row = await shot(lens, format, r, camera)
                ok = ok && row.passed
                rows.append(row)
            }
            lines.append("\(lens.title) \(format.title): \(ok ? "in Ordnung" : "nicht eingehalten")")
            if ok, chosen == nil { chosen = format }
        }
        if let chosen {
            RawCapability.store(chosen, for: lens)
            lines.append("\(lens.title) → \(chosen.title)")
        } else { lines.append("\(lens.title): kein Format hielt die Werte ein") }
        return rows
    }

    private func shot(_ lens: Lens, _ format: RawFormat, _ r: LockRecord, _ camera: RawCamera) async -> Row {
        var row = Row(lens: lens.title, format: format.title, wantedTime: r.time, wantedISO: r.iso, wantedAperture: r.aperture)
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
            row.passed = (s.deviation(from: a) ?? 9) < 0.1 && (!format.is48 || s.is48)
        } catch { row.error = error.localizedDescription }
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
