import Foundation
import Testing
@testable import ScanCore

@Suite struct CameraProfileTests {
    private func source() -> ScanSession {
        var s = ScanSession(name: "Quellprojekt", preset: .room, light: .mixed, device: "Test", system: "27.1")
        s.sceneExposure = 0.4
        s.contrastEV = 3
        s.segment = 3
        s.ring = RingCoverage(centre: Vec3(1, 2, 3))
        s.photos = [record(1, .identity)]
        s.nextNumber = 2
        for (index, lens) in Lens.allCases.enumerated() {
            var r = s.photos[0].lockForTest
            r.generation = 4
            r.iso += Double(index * 50)
            r.redGain += Double(index) * 0.1
            r.lensPosition = 0.6
            r.focusDistance = 1.5
            s.setLock(r, for: lens)
        }
        return s
    }

    @Test func settingsOnly() throws {
        let s = source()
        let profile = try #require(CameraProfile(name: "  Innen  ", session: s))
        let data = try JSONEncoder().encode(profile)
        let stored = try JSONDecoder().decode(CameraProfile.self, from: data)
        #expect(stored.name == "Innen")
        #expect(!String(decoding: data, as: UTF8.self).contains(s.name))
        let fresh = try #require(stored.newSession(name: "Neu", preset: .object, device: "Test", system: "27.2"))
        #expect(fresh.id != s.id && fresh.name == "Neu" && fresh.system == "27.2")
        #expect(fresh.preset == .object && fresh.mode == .raw && fresh.activeLens == .ultraWide)
        #expect(fresh.sceneExposure == s.sceneExposure && fresh.light == s.light && fresh.contrastEV == s.contrastEV)
        #expect(fresh.photos.isEmpty && fresh.ring == nil && fresh.segment == 1 && fresh.nextNumber == 1)
        for lens in Lens.allCases {
            var expected = try #require(s.lock(lens))
            expected.generation = 1
            expected.lensPosition = nil
            expected.focusDistance = nil
            #expect(fresh.lock(lens) == expected)
        }
    }

    @Test func sameDistance() throws {
        var s = source()
        s.mode = .walk
        let profile = try #require(CameraProfile(name: "Studio", session: s))
        #expect(profile.activeLens == .wide)
        let fresh = try #require(profile.newSession(name: "Neu", preset: .room, device: "Test", system: "27", keepFocus: true))
        #expect(fresh.mode == .walk && fresh.activeLens == .wide)
        #expect(fresh.lock(.wide)?.lensPosition == 0.6 && fresh.lock(.wide)?.focusDistance == 1.5)
        #expect(fresh.lock(.wide)?.generation == 1)
    }

    @Test func rejectsInvalidProfiles() throws {
        var s = source()
        #expect(CameraProfile(name: "  ", session: s) == nil)
        let profile = try #require(CameraProfile(name: "Studio", session: s))
        #expect(profile.newSession(name: "Neu", preset: .room, device: "Anderes Modell", system: "27") == nil)
        s.setLock(nil, for: s.activeLens)
        #expect(CameraProfile(name: "Studio", session: s) == nil)
    }
}
