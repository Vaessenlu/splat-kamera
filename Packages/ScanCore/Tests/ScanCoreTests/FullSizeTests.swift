import Foundation
import Testing
@testable import ScanCore

@Suite struct FullSizeTests {
    @Test func pixelCountChecksBothOrientationsAndRejectsInvalidSizes() {
        #expect(RawFormat.isFullSize(width: 8064, height: 6048))
        #expect(RawFormat.isFullSize(width: 6048, height: 8064))
        #expect(RawFormat.isFullSize(width: 8000, height: 6000))
        #expect(!RawFormat.isFullSize(width: 8000, height: 5999))
        #expect(!RawFormat.isFullSize(width: 4032, height: 3024))
        #expect(!RawFormat.isFullSize(width: 8064, height: 3024))
        #expect(!RawFormat.isFullSize(width: 0, height: 6048))
        #expect(!RawFormat.isFullSize(width: -8000, height: -6000))
        #expect(!RawFormat.isFullSize(width: Int.max, height: 2))
    }

    @Test func smallerOrUnknownImagesStayOutsideTheSeries() {
        for strict in [true, false] {
            #expect(!RawFormat.accepts(width: 0, height: 0, only48: strict))
            #expect(RawFormat.accepts(width: 8064, height: 6048, only48: strict))
            #expect(RawFormat.accepts(width: 4032, height: 3024, only48: strict) == !strict)
        }
        var s = ScanSession(name: "Details", preset: .scanSupplement, light: .lamps, device: "Test", system: "27")
        s.photos = [record(1, .identity), record(2, .identity)]
        s.photos[0].intrinsics = Intrinsics(width: 8000, height: 5999, focal35mm: 24)
        s.photos[1].intrinsics = Intrinsics(width: 8064, height: 6048, focal35mm: 24)
        #expect(ProjectReview(s).large == 1)
    }

    @Test func neverSelectsATwelveMegapixelFormat() {
        #expect(RawFormat.preferred48(tested: nil) == .pro48Speed)
        #expect(RawFormat.preferred48(tested: .pro48Speed) == .pro48Speed)
        #expect(RawFormat.preferred48(tested: .pro48Balanced) == .pro48Balanced)
        #expect(RawFormat.preferred48(tested: .pro12Speed) == .pro48Balanced)
        #expect(RawFormat.preferred48(tested: .bayer12) == .pro48Balanced)
    }

    @Test func fullSizeKeepsTheActiveLensOrChoosesAnAvailableOne() {
        var setup = CaptureSetup(preset: .scanSupplement)
        var s = ScanSession(name: "Ergänzung", preset: .scanSupplement, light: .lamps, device: "Test", system: "27")
        for (start, mode, available, expected) in [(Lens.ultraWide, CaptureMode.raw, [Lens.wide, .ultraWide], Lens.ultraWide),
                                                  (.tele, .raw, [.tele, .wide], .tele),
                                                  (.ultraWide, .raw, [.tele, .wide], .wide),
                                                  (.wide, .raw, [.tele, .ultraWide], .tele),
                                                  (.tele, .walk, [.tele, .wide], .wide)] {
            setup.select(start)
            setup.mode = mode
            s.applySetup(setup)
            let draftReady = setup.prefer48(available: available)
            let sessionReady = s.prefer48(available: available)
            #expect(draftReady && sessionReady)
            #expect(setup.activeLens == expected && s.activeLens == expected)
            #expect(setup.mode == .raw && s.mode == .raw && s.requires48)
        }
    }

    @Test func unsupportedLensKeepsItsOwnSettingsAndNeverEnablesTwelveMP() {
        var setup = CaptureSetup(preset: .scanSupplement)
        setup.select(.ultraWide)
        var edits = ManualAdjustments()
        edits.iso = 100
        setup.set(edits)
        setup.prefer48(available: [.wide])
        #expect(setup.activeLens == .wide && setup.current.isEmpty)
        #expect(setup.isEdited(.ultraWide))
        var s = ScanSession(name: "Test", preset: .scanSupplement, light: .mixed, device: "Test", system: "27")
        s.applySetup(setup)
        let draftReady = setup.prefer48(available: [])
        let sessionReady = s.prefer48(available: [])
        #expect(!draftReady && !sessionReady)
        #expect(s.requires48 && s.mode == .raw && setup.mode == .raw)
        #expect(s.adjustments(.ultraWide) == edits && s.adjustments(.wide).isEmpty)
    }

    @Test func oldSessionsRemainReadableAndNewChoiceSurvivesReopening() throws {
        var s = ScanSession(name: "Test", preset: .room, light: .lamps, device: "Test", system: "27")
        s.mode = .walk
        s.photos = [record(1, .identity)]
        let oldData = try SessionCoding.encode(s)
        #expect(!String(decoding: oldData, as: UTF8.self).contains("only48"))
        var old = try SessionCoding.decode(oldData)
        #expect(old.only48 == nil && !old.requires48 && old.mode == .walk)
        old.prefer48(available: [.wide])
        let updated = try SessionCoding.decode(SessionCoding.encode(old))
        #expect(updated.requires48 && updated.mode == .raw && updated.photos == s.photos)
    }
}
