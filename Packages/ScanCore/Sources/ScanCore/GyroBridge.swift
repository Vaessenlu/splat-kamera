import Foundation

/// Überbrückt die Zeit, in der ARKit für ein RAW-Foto angehalten ist.
/// Integriert die Drehrate des Geräts und schätzt daraus die Kamera-Ausrichtung weiter.
/// Die Position bleibt die letzte bekannte: Der Mensch steht für das Foto still.
public struct GyroBridge: Sendable {
    public let start: Pose
    private var delta = Quat.identity // Gerät jetzt -> Gerät beim Start
    private var lastTime: Double?

    public init(start: Pose) { self.start = start }

    /// `rate` in rad/s in Geräteachsen (x nach rechts, y nach oben, z aus dem Display heraus; Hochformat).
    public mutating func add(rate: Vec3, time: Double) {
        defer { lastTime = time }
        guard let last = lastTime else { return }
        let dt = time - last
        guard dt > 0, dt < 0.5 else { return }
        let w = rate.scanLength
        guard w > 1e-9 else { return }
        delta = (delta * Quat(axis: rate, radians: w * dt)).normalized
    }

    /// Kameraachsen in Geräteachsen: Kamera-x = Gerät -y, Kamera-y = Gerät x, Kamera-z = Gerät z.
    static let cameraToDevice = Quat(columns: Vec3(0, -1, 0), Vec3(1, 0, 0), Vec3(0, 0, 1))

    public var pose: Pose {
        let c = Self.cameraToDevice
        return Pose(position: start.position,
                    rotation: (start.rotation * (c.inverse * delta * c)).normalized)
    }

    public var turnedDegrees: Double { Quat.identity.degrees(to: delta) }
}
