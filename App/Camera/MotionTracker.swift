import CoreMotion
import Foundation
import ScanCore
import Synchronization

/// Drehrate und Lage des Telefons. Überbrückt außerdem die Ausrichtung, solange ARKit pausiert.
final class MotionTracker: Sendable {
    private struct State {
        var rate = Vec3.zero
        var gravity = Vec3(0, -1, 0) // Geräteachsen
        var bridge: GyroBridge?
        var lastSample: Double?
    }

    private let state = Mutex(State())
    nonisolated(unsafe) private let manager = CMMotionManager()
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInteractive
        return q
    }()

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 100
        manager.startDeviceMotionUpdates(to: queue) { [weak self] m, _ in
            guard let self, let m else { return }
            let rate = Vec3(m.rotationRate.x, m.rotationRate.y, m.rotationRate.z)
            let g = Vec3(m.gravity.x, m.gravity.y, m.gravity.z)
            let t = m.timestamp
            self.state.withLock {
                $0.lastSample = t
                $0.rate = rate
                $0.gravity = g
                $0.bridge?.add(rate: rate, time: t)
            }
        }
    }

    func stop() { manager.stopDeviceMotionUpdates() }

    var rate: Vec3 { state.withLock { $0.rate } }

    /// Vierteldrehungen, bis das Bild aufrecht steht; nil bei Blick senkrecht nach oben oder unten.
    var uprightTurns: Int? {
        let g = state.withLock { $0.gravity }
        guard abs(g.z) < 0.9 else { return nil }
        // Kamera-x = Gerät -y, Kamera-y = Gerät x (siehe GyroBridge).
        let x = -g.y, y = g.x
        if abs(y) >= abs(x) { return y < 0 ? 0 : 2 }
        return x > 0 ? 1 : 3
    }

    func beginBridge(at pose: Pose) {
        state.withLock {
            $0.lastSample = nil
            $0.bridge = GyroBridge(start: pose)
        }
    }
    func endBridge() { state.withLock { $0.bridge = nil } }
    var recentBridge: GyroBridge? {
        state.withLock { state in
            guard let t = state.lastSample, (0...0.25).contains(ProcessInfo.processInfo.systemUptime - t) else { return nil }
            return state.bridge
        }
    }
}
