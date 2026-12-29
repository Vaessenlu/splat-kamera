import Foundation
import Testing
@testable import ScanCore

extension AdvisorTests {
    @Test func rawPositionAtShutter() {
        func check(map: Bool = true, tracking: Bool = true, speed: Double = 0.03, age: Double = 2,
                   turn: Double = 3, series: Bool = false, motion: Bool = true) -> RawPositionIssue? {
            RawPositionIssue.atCapture(hasMap: map, trackingOK: tracking, speed: speed, elapsed: age,
                                       turnedDegrees: turn, inSeries: series, motionOK: motion)
        }
        #expect(check() == nil)
        #expect(check(age: 5, turn: 8) == nil) // Einmessen und Kamerawechsel brauchen Zeit.
        #expect(check(tracking: false) == .weakStart)
        #expect(check(map: false) == .noMap)
        #expect(check(motion: false) == .noMotion)
        #expect(check(speed: 0.6) == .moving)
        #expect(check(turn: 18) == .turned)
        #expect(check(series: true) == .series)
        #expect(check(age: 12) == .stale)
        #expect(check(age: -1) != nil)
        #expect(check(speed: .nan) != nil)
        #expect(check(turn: .nan) != nil)
    }

    @Test func rawPositionComparedToContinuingGyro() {
        // Erst nach dem Foto das Telefon drehen. Am Ende müssen beide Sensoren
        // die gleiche neue Richtung liefern, sonst würde jeder Schwenk warnen.
        var bridge = GyroBridge(start: .identity)
        for i in 0...100 { bridge.add(rate: Vec3(0, 0, .pi / 2), time: Double(i) / 100) }
        let quarter = Quat(axis: Vec3(0, 0, 1), radians: .pi / 2)
        var resumed = Pose(position: Vec3(0.01, 0.01, 0), rotation: quarter)
        func check(_ age: Double = 1) -> RawPositionIssue? {
            RawPositionIssue.afterResume(predicted: bridge.pose, actual: resumed, elapsed: age)
        }
        #expect(check() == nil)
        #expect(check(7) == nil)
        #expect(check(15) == .slowRecovery)
        #expect(check(.nan) != nil)
        resumed.position = Vec3(0.3, 0, 0)
        #expect(check() == .shifted)
        resumed.position = .zero
        resumed.rotation = .identity
        #expect(check() == .orientationMismatch)
        resumed.rotation = Quat(x: 0, y: 0, z: 0, w: 0)
        #expect(check() != nil)
        #expect(RawPositionIssue.afterResume(predicted: nil, actual: .identity, elapsed: 1) == .noMotion)
        #expect(RawPositionIssue.afterResume(predicted: .identity, actual: nil, elapsed: 1) == .notRecovered)
    }

    @Test func rawReturnWithoutDepthUsesNearLimit() {
        let shifted = Pose(position: Vec3(0.03, 0, 0), rotation: .identity)
        #expect(RawPositionIssue.afterResume(predicted: .identity, actual: shifted, elapsed: 1) == .shifted)
        let slight = Pose(position: .zero, rotation: Quat(axis: Vec3(0, 1, 0), radians: 2 * .pi / 180))
        #expect(RawPositionIssue.afterResume(predicted: .identity, actual: slight, elapsed: 1) == nil)
        let mismatch = Pose(position: .zero, rotation: Quat(axis: Vec3(0, 1, 0), radians: 4 * .pi / 180))
        #expect(RawPositionIssue.afterResume(predicted: .identity, actual: mismatch, elapsed: 1) == .orientationMismatch)
    }

    @Test func rawReturnDependsOnSubjectDistance() {
        func check(_ metres: Double, shift: Double) -> RawPositionIssue? {
            let actual = Pose(position: Vec3(0, shift, 0), rotation: .identity)
            return RawPositionIssue.afterResume(predicted: .identity, actual: actual, elapsed: 1, distance: metres)
        }
        #expect(check(0.2, shift: 0.019) == nil)
        #expect(check(0.2, shift: 0.021) == .shifted)
        #expect(check(0.5, shift: 0.024) == nil)
        #expect(check(0.5, shift: 0.026) == .shifted)
        #expect(check(1, shift: 0.049) == nil)
        #expect(check(1, shift: 0.051) == .shifted)
        #expect(check(4, shift: 0.099) == nil)
        #expect(check(4, shift: 0.101) == .shifted)
        for invalid in [0.0, -1, .nan, .infinity] {
            #expect(check(invalid, shift: 0.024) == nil)
            #expect(check(invalid, shift: 0.026) == .shifted)
        }
    }

    @Test func rawWarningPreservesPhotoAndReopensGap() throws {
        var photo = record(1, .identity)
        photo.flags.insert(.exposureDiffers)
        let original = photo
        var ring = RingCoverage(centre: Vec3(0, 0, -2))
        photo.markPositionIssue(nil)
        #expect(photo == original)
        ring.add(photo)
        #expect(ring.share(band: 0) > 0)
        photo.markPositionIssue(.shifted)
        ring.recount([photo])
        #expect(ring.share(band: 0) == 0)
        #expect(!photo.countsForCoverage && !photo.poseIsExact)
        #expect(photo.flags == [.exposureDiffers, .trackingLimited])
        #expect(photo.pose == original.pose && photo.id == original.id && photo.file == original.file)
        #expect(photo.positionSigma > original.positionSigma)
        let previous = photo.positionSigma
        photo.markPositionIssue(.series)
        #expect(photo.positionSigma >= previous)
        var walk = original
        walk.mode = .walk
        walk.markPositionIssue(.notRecovered)
        #expect(walk.flags == original.flags)
        #expect(walk.positionSigma == original.positionSigma)
    }
}
