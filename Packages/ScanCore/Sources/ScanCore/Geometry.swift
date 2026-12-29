import Foundation

// Eigene kleine Mathematik statt `simd`, damit das Paket auch unter Linux läuft und getestet werden kann.
// Die Namen weichen bewusst von simd ab (`scanLength` statt `length`), sonst gäbe es in App-Dateien,
// die beides importieren, mehrdeutige Aufrufe.

public typealias Vec3 = SIMD3<Double>

extension SIMD3 where Scalar == Double {
    public var scanLength: Double { (self * self).sum().squareRoot() }

    public var scanUnit: SIMD3<Double> {
        let l = scanLength
        return l > 1e-12 ? self / l : .zero
    }

    public func scanDot(_ o: SIMD3<Double>) -> Double { (self * o).sum() }

    public func scanCross(_ o: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x)
    }

    /// Winkel zwischen zwei Richtungen in Grad.
    public func scanAngle(to o: SIMD3<Double>) -> Double {
        let a = scanUnit, b = o.scanUnit
        return atan2(a.scanCross(b).scanLength, a.scanDot(b)) * 180 / .pi
    }
}

/// Einheitsquaternion (x, y, z, w).
public struct Quat: Sendable, Codable, Hashable {
    public var x, y, z, w: Double

    public init(x: Double, y: Double, z: Double, w: Double) {
        self.x = x; self.y = y; self.z = z; self.w = w
    }

    public static let identity = Quat(x: 0, y: 0, z: 0, w: 1)

    public init(axis: Vec3, radians: Double) {
        let a = axis.scanUnit, s = sin(radians / 2)
        self.init(x: a.x * s, y: a.y * s, z: a.z * s, w: cos(radians / 2))
    }

    /// Aus den drei Spalten einer Drehmatrix.
    public init(columns c0: Vec3, _ c1: Vec3, _ c2: Vec3) {
        let m00 = c0.x, m10 = c0.y, m20 = c0.z
        let m01 = c1.x, m11 = c1.y, m21 = c1.z
        let m02 = c2.x, m12 = c2.y, m22 = c2.z
        let trace = m00 + m11 + m22
        let q: Quat
        if trace > 0 {
            let s = (trace + 1).squareRoot() * 2
            q = Quat(x: (m21 - m12) / s, y: (m02 - m20) / s, z: (m10 - m01) / s, w: s / 4)
        } else if m00 > m11 && m00 > m22 {
            let s = (1 + m00 - m11 - m22).squareRoot() * 2
            q = Quat(x: s / 4, y: (m01 + m10) / s, z: (m02 + m20) / s, w: (m21 - m12) / s)
        } else if m11 > m22 {
            let s = (1 + m11 - m00 - m22).squareRoot() * 2
            q = Quat(x: (m01 + m10) / s, y: s / 4, z: (m12 + m21) / s, w: (m02 - m20) / s)
        } else {
            let s = (1 + m22 - m00 - m11).squareRoot() * 2
            q = Quat(x: (m02 + m20) / s, y: (m12 + m21) / s, z: s / 4, w: (m10 - m01) / s)
        }
        self = q.normalized
    }

    public var normalized: Quat {
        let n = (x * x + y * y + z * z + w * w).squareRoot()
        guard n > 1e-12 else { return .identity }
        return Quat(x: x / n, y: y / n, z: z / n, w: w / n)
    }

    public var inverse: Quat { Quat(x: -x, y: -y, z: -z, w: w) }

    public static func * (a: Quat, b: Quat) -> Quat {
        Quat(
            x: a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
            y: a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
            z: a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
            w: a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z
        )
    }

    public func rotate(_ v: Vec3) -> Vec3 {
        let u = Vec3(x, y, z)
        let t = 2 * u.scanCross(v)
        return v + w * t + u.scanCross(t)
    }

    /// Drehwinkel zwischen zwei Ausrichtungen in Grad.
    public func degrees(to o: Quat) -> Double {
        let d = (inverse * o).normalized
        let v = Vec3(d.x, d.y, d.z).scanLength
        return 2 * atan2(v, abs(d.w)) * 180 / .pi
    }
}

/// Kamerapose in ARKit-Schreibweise: Kamera -> Welt, Welt mit y nach oben, Meter.
/// Kameraachsen: x zur rechten Bildkante (lange Sensorseite), y zur oberen, z zum Fotografen hin.
/// Die Kamera blickt also entlang -z.
public struct Pose: Sendable, Codable, Hashable {
    public var position: Vec3
    public var rotation: Quat

    public init(position: Vec3, rotation: Quat) {
        self.position = position
        self.rotation = rotation
    }

    public static let identity = Pose(position: .zero, rotation: .identity)

    public var forward: Vec3 { rotation.rotate(Vec3(0, 0, -1)) }
    public var right: Vec3 { rotation.rotate(Vec3(1, 0, 0)) }
    public var up: Vec3 { rotation.rotate(Vec3(0, 1, 0)) }

    public func toWorld(_ p: Vec3) -> Vec3 { rotation.rotate(p) + position }
    public func toCamera(_ p: Vec3) -> Vec3 { rotation.inverse.rotate(p - position) }
}

/// Lochkamera-Kenngrößen in Pixeln der gespeicherten Datei (Bildecke = 0,0; y nach unten).
public struct Intrinsics: Sendable, Codable, Hashable {
    public var width: Int
    public var height: Int
    public var fx, fy, cx, cy: Double

    public init(width: Int, height: Int, fx: Double, fy: Double, cx: Double, cy: Double) {
        self.width = width; self.height = height
        self.fx = fx; self.fy = fy; self.cx = cx; self.cy = cy
    }

    /// Nennwert aus der Kleinbild-Brennweite (über die Diagonale gemessen).
    public init(width: Int, height: Int, focal35mm: Double) {
        let d = Double(width * width + height * height).squareRoot()
        let f = focal35mm * d / 43.2666
        self.init(width: width, height: height, fx: f, fy: f, cx: Double(width) / 2, cy: Double(height) / 2)
    }

    /// Bildwinkel in Grad entlang der Bildbreite bzw. Bildhöhe.
    public var fovWidth: Double { 2 * atan(Double(width) / (2 * fx)) * 180 / .pi }
    public var fovHeight: Double { 2 * atan(Double(height) / (2 * fy)) * 180 / .pi }

    /// Umrechnung auf eine andere Auflösung bei gleichem Bildausschnitt.
    public func scaled(toWidth w: Int, height h: Int) -> Intrinsics {
        let sx = Double(w) / Double(width), sy = Double(h) / Double(height)
        return Intrinsics(width: w, height: h, fx: fx * sx, fy: fy * sy, cx: cx * sx, cy: cy * sy)
    }

    /// Nach dem Drehen der Pixel um `turns` Vierteldrehungen im Uhrzeigersinn.
    public func rotated(clockwiseTurns turns: Int) -> Intrinsics {
        var r = self
        for _ in 0..<normalizedTurns(turns) {
            r = Intrinsics(width: r.height, height: r.width, fx: r.fy, fy: r.fx,
                           cx: Double(r.height) - r.cy, cy: r.cx)
        }
        return r
    }

    /// Projektion eines Punktes in Kamerakoordinaten; `nil`, wenn er hinter der Kamera liegt.
    public func project(_ c: Vec3) -> (u: Double, v: Double)? {
        guard c.z < -1e-6 else { return nil }
        return (cx + fx * c.x / -c.z, cy - fy * c.y / -c.z)
    }

    public func contains(_ c: Vec3) -> Bool {
        guard let p = project(c) else { return false }
        return p.u >= 0 && p.v >= 0 && p.u < Double(width) && p.v < Double(height)
    }
}

func normalizedTurns(_ t: Int) -> Int { ((t % 4) + 4) % 4 }

extension Pose {
    /// Pose passend zu Pixeln, die um `turns` Vierteldrehungen im Uhrzeigersinn gedreht wurden.
    public func rotated(clockwiseTurns turns: Int) -> Pose {
        let q = Quat(axis: Vec3(0, 0, 1), radians: Double(normalizedTurns(turns)) * .pi / 2)
        return Pose(position: position, rotation: (rotation * q).normalized)
    }

    /// Wie viele Vierteldrehungen im Uhrzeigersinn das Sensorbild braucht, um aufrecht zu stehen.
    /// `nil`, wenn die Kamera fast senkrecht nach oben oder unten blickt (dann alten Wert behalten).
    public var uprightClockwiseTurns: Int? {
        let g = rotation.inverse.rotate(Vec3(0, -1, 0)) // Schwerkraft in Kamerakoordinaten
        guard abs(g.z) < 0.9 else { return nil }
        if abs(g.y) >= abs(g.x) { return g.y < 0 ? 0 : 2 }
        return g.x > 0 ? 1 : 3
    }
}

public func exifOrientation(clockwiseTurns turns: Int) -> Int {
    [1, 6, 3, 8][normalizedTurns(turns)]
}
