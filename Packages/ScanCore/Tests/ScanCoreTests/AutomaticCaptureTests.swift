import Foundation
import Testing
@testable import ScanCore

extension AdvisorTests {
    private func sample(_ t: Double, x: Double = 0, z: Double = 0, angle: Double = 0,
                        speed: Double = 0.04, blur: Double = 0.6, distance: Double = 1,
                        ready: Bool = true, mapped: Bool = true, age: Double = 0.01,
                        focused: Bool = true, raw: Bool = true) -> AutomaticCapture.Sample {
        let pose = Pose(position: Vec3(x, 0, z), rotation: Quat(axis: Vec3(0, 1, 0), radians: angle * .pi / 180))
        return .init(time: t, age: age, pose: pose, tracking: ready, mapReady: mapped,
                     speed: speed, blur: blur, focused: focused, raw: raw,
                     distance: distance, near: distance,
                     sensor: Intrinsics(width: 8064, height: 6048, focal35mm: 24), preset: .object)
    }

    @Test func automaticRawFollowsWalkAndWaitsForNextStep() {
        var auto = AutomaticCapture()
        #expect(!auto.next(sample(0)).shouldShoot)
        auto.start(from: nil)
        var shots: [Double] = []
        // 10 cm/s vor einer Wand, dann stehen bleiben.
        for n in 0...100 {
            let frame = sample(Double(n) / 10, x: min(0.72, Double(n) / 100), speed: 0.1)
            if auto.next(frame).shouldShoot {
                shots.append(frame.pose.position.x)
                auto.saved(at: frame.pose)
            }
        }
        #expect(shots.count == 4)
        #expect(zip(shots, shots.dropFirst()).allSatisfy { $1 - $0 >= 0.19 })
        #expect(!auto.next(sample(11, x: 0.72, angle: 90)).shouldShoot)
        auto.pause()
        #expect(auto.paused && !auto.running)
        for i in 0...6 { #expect(!auto.next(sample(12 + Double(i) / 10, x: 1.1)).shouldShoot) }
    }

    @Test func automaticNoRepeatWhileBusyOrWhenReturningToSameSpot() {
        var auto = AutomaticCapture()
        auto.start(from: nil)
        let triggers = (0...20).filter { auto.next(sample(Double($0) / 10)).shouldShoot }
        #expect(triggers.count == 1)
        auto.saved(at: .identity)
        auto.pause()
        auto.start(from: .identity)
        for i in 30...60 {
            let frame = sample(Double(i) / 10, x: 0.01, angle: Double(i), distance: 0.35)
            #expect(!auto.next(frame).shouldShoot)
        }
        auto.reset()
        #expect(!auto.paused && !auto.running)
    }

    @Test func automaticRejectsMotionBlurTrackingLossAndStaleFrames() {
        var auto = AutomaticCapture()
        auto.start(from: nil)
        for i in 0...10 {
            let t = Double(i)
            for frame in [sample(t, speed: 0.55), sample(t + 0.1, blur: 5), sample(t + 0.2, ready: false),
                          sample(t + 0.3, age: 1), sample(t + 0.4, focused: false),
                          sample(t + 0.5, speed: .nan), sample(t + 0.6, blur: .infinity)] {
                #expect(!auto.next(frame).shouldShoot)
            }
            #expect(!auto.next(sample(t + 0.8)).shouldShoot)
        }
        #expect(!auto.next(sample(11.5)).shouldShoot)
        #expect(!auto.next(sample(11.6)).shouldShoot)
        #expect(auto.next(sample(11.71)).shouldShoot)
        #expect(auto.allowsHandover(sample(11.75)))
        #expect(!auto.allowsHandover(sample(11.8, x: 0.25)))
        #expect(!auto.allowsHandover(sample(11.8, angle: 15)))
        #expect(!auto.allowsHandover(sample(11.8, ready: false)))
        auto.pause()
        #expect(!auto.allowsHandover(sample(11.9)))
    }

    @Test func automaticAdjustsToDistanceAndAxisAndSurvivesMissingMap() {
        var auto = AutomaticCapture()
        auto.start(from: .identity)
        let close = auto.next(sample(1, x: 0.1, distance: 1))
        let far = auto.next(sample(2, x: 0.1, distance: 2))
        let forward = auto.next(sample(3, z: -0.1, distance: 2))
        #expect(abs(far.step - 2 * close.step) < 0.001)
        #expect(forward.step < far.step)
        auto.start(from: nil)
        let triggers = (0...30).filter { auto.next(sample(Double($0) / 10, mapped: false)).shouldShoot }
        #expect(triggers.count == 1 && (triggers.first ?? 0) >= 10)
        auto.saved(at: .identity)
        for i in 31...60 { #expect(!auto.next(sample(Double(i) / 10, mapped: false)).shouldShoot) }
        auto.start(from: nil)
        let walk = (0...6).filter { auto.next(sample(Double($0) / 10, mapped: false, raw: false)).shouldShoot }
        #expect(walk.count == 1)
    }
}

extension AdvisorTests {
    @Test func automaticRechecksTheStepAfterInterruptedHandover() {
        var auto = AutomaticCapture()
        auto.start(from: .identity)
        for t in [1.0, 1.1, 1.2, 1.3] { _ = auto.next(sample(t, x: 0.3)) }
        #expect(auto.allowsHandover(sample(1.34, x: 0.3)))
        #expect(!auto.allowsHandover(sample(1.36, x: 0.3, blur: 4)))
        auto.waitForNewSample()
        #expect(!auto.allowsHandover(sample(1.39, x: 0.3)))
        for n in 14...35 {
            #expect(!auto.next(sample(Double(n) / 10, x: 0.04)).shouldShoot)
        }
        let attempts = (36...70).filter { auto.next(sample(Double($0) / 10, x: 0.26)).shouldShoot }
        #expect(attempts.count == 1)
        auto.pause()
        auto.saved(at: .identity)
        #expect(auto.paused && !auto.running)
    }

    @Test func automaticWalkAroundObjectUsesRealExposureAndHoldsStillAtTheEnd() {
        var auto = AutomaticCapture()
        auto.start(from: nil)
        let sensor = Intrinsics(width: 8064, height: 6048, focal35mm: 24)
        let blur = Blur.pixels(rate: Vec3(0, 0.06, 0), speed: 0.06, nearDepth: 1, time: 0.001, intrinsics: sensor)
        var shots = 0
        for n in 0...250 {
            let t = Double(n) / 10
            let a = min(1.2, t * 0.06)
            let pose = Pose(position: Vec3(sin(a), 0, cos(a)), rotation: Quat(axis: Vec3(0, 1, 0), radians: a))
            let frame = AutomaticCapture.Sample(time: t, age: 0.01, pose: pose, tracking: true,
                                            mapReady: true, speed: 0.06, blur: blur, focused: true, raw: true,
                                            distance: 1, near: 1, sensor: sensor, preset: .object)
            if auto.next(frame).shouldShoot {
                #expect(n <= 201)
                shots += 1
                auto.saved(at: pose)
            }
        }
        #expect((5...7).contains(shots))
    }
}
