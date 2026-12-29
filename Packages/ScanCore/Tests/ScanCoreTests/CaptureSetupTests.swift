import Foundation
import Testing
@testable import ScanCore

@Suite struct CaptureSetupTests {
    @Test func modeKeepsLastRawLensAndLensChangesNeverMixValues() {
        var setup = CaptureSetup(preset: .room)
        #expect(setup.activeLens == .ultraWide)
        setup.select(.tele)
        var tele = ManualAdjustments()
        tele.iso = 125
        setup.set(tele)
        setup.mode = .walk
        #expect(setup.activeLens == .wide && setup.current.isEmpty)
        var wide = ManualAdjustments()
        wide.temperature = 4600
        setup.set(wide)
        setup.mode = .raw
        #expect(setup.activeLens == .tele && setup.current == tele)
        setup.select(.wide)
        #expect(setup.current == wide)
        setup.mode = .walk
        setup.select(.ultraWide)
        #expect(setup.mode == .raw && setup.current.isEmpty)
    }

    @Test func profileStaysUntouchedAndResetRestoresReference() throws {
        var s = ScanSession(name: "Innen", preset: .room, light: .lamps, device: "Test", system: "27",
                            created: Date(timeIntervalSince1970: 1_798_500_000))
        let base = record(1, .identity).lockForTest
        for lens in Lens.allCases { s.setLock(base, for: lens) }
        let profile = try #require(CameraProfile(name: "Innen", session: s))
        var setup = CaptureSetup(preset: .object, profile: profile)
        #expect(setup.activeLens == .ultraWide)
        setup.select(.tele)
        var change = ManualAdjustments()
        change.iso = 400
        setup.set(change)
        s.applySetup(setup)
        var edited = base
        edited.iso = 400
        s.setAdjustedLock(edited, for: .tele)
        #expect(profile.lock(.tele)?.iso == 200)
        #expect(s.lock(.tele)?.iso == 400 && s.lock(.wide)?.iso == 200)
        let copy = try SessionCoding.decode(SessionCoding.encode(s))
        #expect(copy.reference(.tele) == base && copy.adjustments(.tele) == change)
        #expect(copy.adjustments(.wide).isEmpty)
        s.remember(ManualAdjustments(), for: .tele)
        #expect(s.adjustments(.tele).isEmpty && s.reference(.tele) == base)
    }
}
