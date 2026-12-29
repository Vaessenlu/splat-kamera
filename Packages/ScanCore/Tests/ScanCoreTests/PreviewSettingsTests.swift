import Testing
@testable import ScanCore

@Suite struct PreviewSettingsTests {
    private let profile = LockRecord(time: 0.01, iso: 200, aperture: 2, redGain: 2, greenGain: 1,
                                     blueGain: 1.6, temperature: 4000, tint: 9)

    private func preview(_ lens: Lens = .wide, light: LightKind = .lamps,
                         reference: LockRecord? = nil, edits: ManualAdjustments = .init()) -> PreviewSettings {
        PreviewSettings(lens: lens, light: light, reference: reference, edits: edits)
    }

    @Test func measureOnlyWhenChangingTheSource() {
        let start = preview()
        let stored = preview(reference: profile)
        #expect(start.needsMeasurement(after: nil))
        #expect(!start.needsMeasurement(after: start))
        #expect(preview(.tele).needsMeasurement(after: start))
        #expect(preview(light: .daylight).needsMeasurement(after: start))
        #expect(start.needsMeasurement(after: stored))
        #expect(!stored.needsMeasurement(after: nil))
        #expect(!stored.needsMeasurement(after: preview(.ultraWide, light: .mixed)))
    }

    @Test func movingAndResettingSlidersKeepsTheOriginalReading() {
        var edits = ManualAdjustments()
        edits.iso = 100
        let first = preview(edits: edits)
        edits.iso = 400
        let next = preview(edits: edits)
        #expect(first != next)
        #expect(!first.needsMeasurement(after: preview()))
        #expect(!next.needsMeasurement(after: first))
        edits.lensPosition = 0.3
        edits.temperature = 5000
        #expect(!preview(edits: edits).needsMeasurement(after: next))
        #expect(!preview().needsMeasurement(after: next))
    }

    @Test func compareEachValueToTheEditedTargetUsingRawTolerance() {
        let p = preview(reference: profile)
        var target = profile
        target.iso = 400
        #expect(!p.exposureDiffers(time: 0.0105, iso: 420, aperture: 2.06, target: target))
        #expect(p.exposureDiffers(time: 0.0108, iso: 400, aperture: 2, target: target))
        #expect(p.exposureDiffers(time: 0.01, iso: 432, aperture: 2, target: target))
        #expect(p.exposureDiffers(time: 0.01, iso: 400, aperture: 2.08, target: target))
        #expect(p.exposureDiffers(time: 0.02, iso: 200, aperture: 2, target: target))
        #expect(p.exposureDiffers(time: 0.01, iso: .nan, aperture: 2, target: target))
    }
}
