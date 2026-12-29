import Observation
import ScanCore
import SwiftUI

extension CaptureModel {
    /// Eine Vorschau für die Einrichtung vor dem Start oder während einer
    /// Aufnahmepause. Schreibt weder Fotos noch Einstellungen ins Projekt.
    @MainActor @Observable final class SettingsPreview: Identifiable {
        let camera = RawCamera()
        private(set) var status = "Kamera startet …"
        private(set) var warning = false
        private(set) var basis: LockRecord?
        private(set) var ready = false
        @ObservationIgnored private var previous: PreviewSettings?
        @ObservationIgnored private var requested: PreviewSettings?
        @ObservationIgnored private var task: Task<Void, Never>?
        @ObservationIgnored private var stopped = false
        @ObservationIgnored private var restartPending = false

        /// Ein laufender Kamerabefehl darf fertig werden. Danach zählt nur
        /// der letzte Reglerstand, auch wenn zwischendurch 30 Werte ankamen.
        func show(_ settings: PreviewSettings, restart: Bool = false) {
            guard !stopped else { return }
            if restart { restartPending = true }
            requested = settings
            if restart || settings.needsMeasurement(after: previous) || settings.lens != previous?.lens {
                basis = nil
            }
            ready = false
            guard task == nil else { return }
            task = Task {
                defer { task = nil }
                #if targetEnvironment(simulator)
                status = "Livebild nur auf dem iPhone"
                ready = true
                #else
                guard await RawCamera.requestAccess() else {
                    fail(CameraError.noPermission)
                    return
                }
                while let next = requested, !Task.isCancelled {
                    requested = nil
                    if restartPending {
                        previous = nil
                        basis = nil
                        restartPending = false
                    }
                    do {
                        try await update(next)
                    } catch is CancellationError {
                        return
                    } catch {
                        guard !Task.isCancelled else { return }
                        if requested == nil { fail(error) }
                    }
                }
                #endif
            }
        }

        private func fail(_ error: Error) {
            warning = true
            ready = false
            status = "Vorschau nicht übernommen. " + error.localizedDescription
        }

        private func update(_ settings: PreviewSettings) async throws {
            let lens = settings.lens
            if previous?.lens != lens {
                // Schlägt die neue Messung fehl, darf die Rückwahl des alten
                // Objektivs nicht versehentlich das neue weiterverwenden.
                previous = nil
                basis = nil
                warning = false
                status = "Kamera \(lens.deviceTitle) startet …"
                await camera.stop()
                try Task.checkCancellation()
                try await camera.start(lens)
            }
            try Task.checkCancellation()
            let reference: LockRecord
            if let profile = settings.reference {
                reference = profile
            } else if let basis, !settings.needsMeasurement(after: previous) {
                reference = basis
            } else {
                warning = false
                status = "Licht wird für die Vorschau gemessen …"
                reference = try await measure(settings)
            }
            try Task.checkCancellation()
            previous = settings
            basis = reference
            if requested != nil { return }
            let target = try CameraLock.adjusted(reference, for: lens, with: settings.edits)
            let actual = try await camera.apply(target)
            guard !Task.isCancelled, requested == nil else { return }
            warning = settings.exposureDiffers(time: actual.time, iso: actual.iso, aperture: actual.aperture, target: target)
            ready = true
            let label = warning ? "Werte abweichend" : (settings.reference == nil ? "Probemessung" : "Vorschau")
            status = "\(lens.deviceTitle) · \(label) · \(Theme.shutter(actual.time)) · ISO \(Int(actual.iso.rounded()))"
        }

        /// Die kurze Probe ist kein Ersatz für das spätere Einmessen beim Schwenken.
        private func measure(_ settings: PreviewSettings) async throws -> LockRecord {
            try await camera.startMetering()
            var meter = ExposureMeter()
            for tick in 1...15 {
                try await Task.sleep(for: .milliseconds(90))
                guard let s = await camera.meter(greyCard: false), tick >= 3, s.steady || tick >= 10,
                      s.temperature.isFinite, s.tint.isFinite, s.offsetEV.isFinite else { continue }
                meter.add(time: s.time, iso: s.iso, aperture: s.aperture, offsetEV: s.offsetEV)
                guard meter.values.count >= 3, let product = meter.chosen else { continue }
                return try CameraLock.plan(lens: settings.lens, product: product, light: settings.light,
                                           spreadEV: meter.spreadEV, temperature: s.temperature,
                                           tint: s.tint, previous: nil).0
            }
            throw CameraError.notSettled
        }

        /// Erst nach dieser Rückmeldung darf die nächste Sitzung die Kamera nehmen.
        func stop() async {
            stopped = true
            requested = nil
            task?.cancel()
            await task?.value
            await camera.stop()
        }
    }
}
