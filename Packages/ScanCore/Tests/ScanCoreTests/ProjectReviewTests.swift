import Foundation
import Testing
@testable import ScanCore

extension AdvisorTests {
    @Test func reviewCountsActualFilesAndKeepsSectionsSeparate() {
        var s = ScanSession(name: "", preset: .room, light: .lamps, device: "iPhone16,2", system: "")
        s.segment = 2
        var old = record(1, .identity)
        old.flags = [.blurRisk]
        var tele = record(2, .identity)
        tele.lens = .tele
        tele.segment = 2
        tele.intrinsics = Intrinsics(width: 4032, height: 3024, focal35mm: 120)
        tele.flags = [.smallerThanWanted] // 48 MP angefordert, nur 12 MP erhalten
        var walk = record(3, .identity)
        walk.segment = 2
        walk.mode = .walk
        walk.rawFormat = nil
        walk.intrinsics = Intrinsics(width: 4032, height: 3024, focal35mm: 24)
        walk.checkSharpness(.init(verdict: .blurry, previewOnly: false))
        walk.flags.insert(.blurRisk)
        var raw = record(4, .identity, turns: 1)
        raw.segment = 2
        raw.checkSharpness(.init(verdict: .uncertain, previewOnly: true))
        raw = raw.checkedPosition(.shifted)
        s.photos = [old, tele, walk, raw]
        let report = ProjectReview(s)
        #expect(report.raw == 3 && report.jpg == 1 && report.large == 2)
        #expect(report.lenses == [.wide: 3, .tele: 1])
        #expect(report.active.count == 3 && report.eligible == 1)
        #expect(report.retakes.map(\.number) == [3, 4])
        #expect(report.warningCounts[.trackingLimited] == 1)
        #expect(report.warningCounts[.imageBlurry] == 1)
        #expect(report.warningCounts[.blurRisk] == 2)
        #expect(report.sharpnessOpen == 3)
        #expect(report.gap == nil)
    }

    @Test func reviewFindsGapAcrossZeroAndSkipsReplacement() throws {
        var s = ScanSession(name: "", preset: .object, light: .lamps, device: "", system: "")
        s.ring = RingCoverage(centre: .zero)
        for band in 0..<3 {
            for sector in 0..<30 {
                let angle = Double(sector * 12 + 6) * .pi / 180
                let pose = look(from: Vec3(cos(angle), [0, 0.5, 1.5][band], sin(angle)), at: .zero)
                var p = record(1 + 30 * band + sector, pose)
                if band == 1 && [29, 0, 1].contains(sector) { p.flags = [.blurRisk] }
                s.photos.append(p)
            }
        }
        let report = ProjectReview(s)
        let gap = try #require(report.gap)
        #expect(gap.band == 1 && gap.count == 3)
        #expect(gap.before == 59 && gap.after == 33)
        #expect(report.retakes.map(\.number) == [31, 32, 60])
        for p in report.retakes { s.photos.append(record(s.photos.count + 1, p.pose)) }
        let fixed = ProjectReview(s)
        #expect(fixed.gap == nil && fixed.retakes.isEmpty)
        #expect(fixed.eligible == 90 && fixed.active.count == 93)
        #expect(fixed.warningCounts[.blurRisk] == 3)
    }

    @Test func reviewHandlesUnstartedRingAndOldUnflaggedSeries() {
        var s = ScanSession(name: "", preset: .vehicle, light: .lamps, device: "", system: "")
        s.ring = RingCoverage(centre: .zero)
        var p = record(1, look(from: Vec3(1, 0, 0), at: .zero))
        p.positionSigma = 0.3
        s.photos = [p]
        let report = ProjectReview(s)
        #expect(report.gap?.count == RingCoverage.sectors)
        #expect(report.gap?.before == nil && report.gap?.after == nil)
        #expect(report.warningCounts[.trackingLimited] == 1 && report.eligible == 0)
        s.segment = 2
        let empty = ProjectReview(s)
        #expect(empty.active.isEmpty && empty.retakes.isEmpty && empty.raw == 1)
    }
}
