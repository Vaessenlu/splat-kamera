import Foundation

/// Automatik für einen Rundgang. Eine Aufnahme wird erst wieder freigegeben,
/// wenn die vorige gespeichert ist und die Kamera einen neuen Ort erreicht.
public struct AutomaticCapture: Sendable {
    public struct Sample: Sendable {
        public let time, age: Double
        public let pose: Pose
        public let tracking, mapReady: Bool
        public let speed, blur: Double
        public let focused, raw: Bool
        public let distance, near: Double?
        public let sensor: Intrinsics
        public let preset: Preset

        public init(time: Double, age: Double, pose: Pose, tracking: Bool, mapReady: Bool,
                    speed: Double, blur: Double, focused: Bool, raw: Bool, distance: Double?,
                    near: Double?, sensor: Intrinsics, preset: Preset) {
            self.time = time; self.age = age; self.pose = pose
            self.tracking = tracking; self.mapReady = mapReady
            self.speed = speed; self.blur = blur; self.focused = focused; self.raw = raw
            self.distance = distance; self.near = near; self.sensor = sensor; self.preset = preset
        }

        fileprivate var located: Bool {
            tracking && time.isFinite && (-0.02...0.45).contains(age) && pose.position.scanLength.isFinite
        }

        fileprivate var steady: Bool {
            (0...(raw ? 0.18 : 0.45)).contains(speed) && (0...Blur.allowed(for: sensor)).contains(blur)
        }

        /// Die schmale Bildseite erlaubt kleinere Schritte. Beim Zugehen auf
        /// eine Fläche zählt der verbleibende Flächenanteil im alten Ausschnitt.
        fileprivate func step(from previous: Pose?) -> Double {
            let z = min(max(distance.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 1.5, 0.2), 8)
            let front = min(z, near.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? z)
            func lateral(_ angle: Double) -> Double {
                Advisor.step(z: z, fov: angle, overlap: preset.overlap, maxAngle: preset.maxAngle)
            }
            let direction = pose.rotation.inverse.rotate(pose.position - (previous?.position ?? pose.position)).scanUnit
            let limits = Vec3(lateral(sensor.fovWidth), lateral(sensor.fovHeight), front * (1 - sqrt(preset.overlap)))
            let units = (direction / limits).scanLength
            let metres = units.isFinite && units > 0 ? 1 / units : min(limits.x, limits.y)
            return min(0.65, max(0.04, metres))
        }
    }

    public private(set) var running = false
    public private(set) var paused = false
    private var previous, pending: Pose?
    private var steadySince, lastFrame, lastTrigger: Double?

    public init() {}

    public mutating func start(from last: Pose?) {
        self = Self()
        previous = last
        running = true
    }

    public mutating func pause() {
        guard running else { return }
        self = Self()
        paused = true
    }

    public mutating func reset() { self = Self() }

    /// Die Aufnahme zählt als Standort auch dann, wenn sie wegen fehlender
    /// Raumkarte oder Schärfe nicht zur farbigen Fläche beitragen darf.
    public mutating func saved(at pose: Pose) {
        guard running else { return }
        previous = pose
        waitForNewSample()
    }

    public mutating func waitForNewSample() {
        pending = nil
        steadySince = nil
        lastFrame = nil
    }

    /// Während die Raumkarte gesichert wurde, kann der Nutzer schon weiter
    /// gegangen sein. Vor Abgabe der Kamera die letzte Messung erneut prüfen.
    public func allowsHandover(_ s: Sample) -> Bool {
        guard running, let pending, s.located, s.steady, s.focused else { return false }
        return (pending.position - s.pose.position).scanLength < min(0.06, s.step(from: previous) * 0.4)
            && pending.rotation.degrees(to: s.pose.rotation) <= 5
    }

    public mutating func next(_ s: Sample) -> StepAdvice {
        let step = s.step(from: previous)
        let distance = previous.map { (s.pose.position - $0.position).scanLength } ?? step
        let progress = min(1, distance / step)
        func advice(_ text: String, _ level: HintLevel = .info, shoot: Bool = false) -> StepAdvice {
            StepAdvice(hint: Hint(text, level), step: step, progress: progress, shouldShoot: shoot)
        }
        guard running else { return advice("Pausiert") }
        guard pending == nil else { return advice("Foto wird gespeichert") }
        if let lastFrame, s.time <= lastFrame || s.time - lastFrame > 0.35 { steadySince = nil }
        lastFrame = s.time
        guard s.located else {
            steadySince = nil
            return advice("Standort wird gesucht", .warning)
        }
        guard distance >= step else {
            steadySince = nil
            let cm = max(1, Int(ceil((step - distance) * 100)))
            return advice("Noch \(cm) cm weiter")
        }
        guard s.focused else {
            steadySince = nil
            return advice("Abstand zum Motiv anpassen", .warning)
        }
        guard s.steady else {
            steadySince = nil
            return advice("Kurz ruhig halten", .warning)
        }
        if steadySince == nil { steadySince = s.time }
        let duration = s.time - (steadySince ?? s.time)
        if s.raw && !s.mapReady && duration < 1 {
            return advice("Raum wird erkannt · ruhig halten")
        }
        guard duration >= 0.18, lastTrigger.map({ s.time - $0 >= 0.7 }) ?? true else {
            return advice("Kurz ruhig halten")
        }
        pending = s.pose
        lastTrigger = s.time
        return advice("Ruhig halten", .good, shoot: true)
    }
}
