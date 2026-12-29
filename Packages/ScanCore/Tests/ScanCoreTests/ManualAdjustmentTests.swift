import Foundation
import Testing
@testable import ScanCore

@Suite struct ManualAdjustmentTests {
    private let base = LockRecord(time: 0.01, iso: 200, aperture: 2.8, redGain: 2, greenGain: 1, blueGain: 1.6,
                                  temperature: 4000, tint: 9, lensPosition: 0.35, focusDistance: 1.7)
    private let variable = ManualLimits(iso: 32...6400, time: 0.00002...0.05, aperture: 1.5...4,
                                        canFocus: true, canBalance: true)
    private let fixed = ManualLimits(iso: 64...1200, time: 0.0001...0.02, aperture: 1.8...1.8,
                                     canFocus: false, canBalance: false)

    @Test func onlyExplicitChangesAreApplied() throws {
        var edits = ManualAdjustments()
        #expect(edits.isEmpty)
        #expect(edits.applying(to: base, limits: fixed) == base)
        edits.iso = 100
        var expected = base
        expected.iso = 100
        #expect(!edits.isEmpty)
        #expect(edits.applying(to: base, limits: variable) == expected)
        let saved = try JSONEncoder().encode(edits)
        #expect(try JSONDecoder().decode(ManualAdjustments.self, from: saved) == edits)
        edits.iso = nil
        edits.refocus = true
        #expect(!edits.isEmpty)
    }

    @Test func deviceRangesAndUnsupportedSettings() {
        var edits = ManualAdjustments()
        edits.iso = 2000
        edits.time = 0.04
        edits.aperture = 3.5
        edits.temperature = 10000
        edits.tint = -150
        edits.lensPosition = 2

        let a = edits.applying(to: base, limits: variable)
        #expect(a.iso == 2000 && a.time == 0.04 && a.aperture == 3.5)
        #expect(a.temperature == 9000 && a.tint == -100)
        #expect(a.lensPosition == 1 && a.focusDistance == nil)
        #expect(a.redGain == base.redGain && a.greenGain == base.greenGain && a.blueGain == base.blueGain)
        let b = edits.applying(to: base, limits: fixed)
        #expect(b.iso == 1200 && b.time == 0.02 && b.aperture == 1.8)
        #expect(b.temperature == base.temperature && b.tint == base.tint)
        #expect(b.lensPosition == base.lensPosition && b.focusDistance == base.focusDistance)
        edits.iso = -10
        edits.time = 0
        edits.aperture = -1
        edits.temperature = 1500
        edits.tint = 200
        edits.lensPosition = -0.5
        let c = edits.applying(to: base, limits: variable)
        #expect(c.iso == 32 && c.time == 0.00002 && c.aperture == 1.5)
        #expect(c.temperature == 2500 && c.tint == 100 && c.lensPosition == 0)
    }

    @Test func invalidInputAndFocusDistance() {
        var edits = ManualAdjustments()
        edits.time = .nan
        edits.iso = .infinity
        edits.aperture = -.infinity
        edits.temperature = .nan
        edits.tint = .infinity
        edits.lensPosition = .nan
        #expect(edits.applying(to: base, limits: variable) == base)
        edits.lensPosition = base.lensPosition
        #expect(edits.applying(to: base, limits: variable) == base)
        edits.refocus = true
        let auto = edits.applying(to: base, limits: variable)
        #expect(auto.focusDistance == nil && auto.lensPosition == nil)
        #expect(edits.applying(to: base, limits: fixed) == base)
    }

    @Test func shutterTimesStayWithinTheLensLimits() {
        let times = variable.shutterTimes
        #expect(times.first == variable.time.lowerBound && times.last == variable.time.upperBound)
        #expect(times == times.sorted() && Set(times).count == times.count)
        #expect(times.contains(1.0 / 500) && times.contains(1.0 / 320))
        #expect(times.contains(1.0 / 100) && times.contains(1.0 / 50))
        #expect(fixed.shutterTimes.allSatisfy { fixed.time.contains($0) })
        let one = ManualLimits(iso: 80...80, time: 0.013...0.013, aperture: 2...2, canFocus: false, canBalance: true)
        #expect(one.shutterTimes == [0.013])
    }

    @Test func onlyCurrentGenerationOfThisLensStartsANewGroup() throws {
        var s = ScanSession(name: "Test", preset: .object, light: .lamps, device: "Test", system: "27")
        s.setAdjustedLock(base, for: .wide)
        s.photos = [record(1, .identity)]
        var other = base
        other.generation = 17
        other.focusDistance = 1.65
        other.iso += 0.000001
        s.setAdjustedLock(other, for: .wide)
        #expect(s.lock(.wide)?.generation == 1)
        other.iso = 400
        s.setAdjustedLock(other, for: .wide)
        #expect(s.lock(.wide)?.generation == 2)
        other.temperature = 5500
        s.setAdjustedLock(other, for: .wide)
        #expect(s.lock(.wide)?.generation == 2)
        s.setLock(base, for: .tele)
        s.setAdjustedLock(other, for: .tele)
        #expect(s.lock(.tele)?.generation == 1)
        s.photos.append(record(2, .identity, turns: 1, group: "raw48_1x_hoch_v2"))
        other.lensPosition = nil
        s.setAdjustedLock(other, for: .wide)
        #expect(s.lock(.wide)?.generation == 3)
        #expect(s.lock(.tele)?.generation == 1 && s.photos.count == 2)
        let oldPhotos = s.photos
        s.setAdjustedLock(other, for: .wide)
        #expect(s.lock(.wide)?.generation == 3 && s.photos == oldPhotos)
    }
}
