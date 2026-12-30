import Foundation

/// Ein vermessener Oberflächenpunkt aus dem LiDAR-Tiefenbild.
public struct SurfaceSample: Sendable, Hashable {
    public var point: Vec3
    public var normal: Vec3
    public init(point: Vec3, normal: Vec3) { self.point = point; self.normal = normal }
}

/// Grob gerastertes Tiefenbild (zeilenweise, Meter; 0 oder NaN = kein Wert).
public struct DepthGrid: Sendable {
    public let columns: Int
    public let rows: Int
    public let depths: [Float]
    public let intrinsics: Intrinsics // bezogen auf das Raster: width = columns, height = rows

    public init(columns: Int, rows: Int, depths: [Float], intrinsics: Intrinsics) {
        precondition(depths.count == columns * rows)
        self.columns = columns; self.rows = rows
        self.depths = depths; self.intrinsics = intrinsics
    }

    private func valid(_ d: Float) -> Bool { d.isFinite && d > 0.05 && d < 12 }

    /// Für das Fadenkreuz zählt nur das kleine Feld in der Mitte. Der Median
    /// des ganzen Motivs würde kleine Gegenstände auf die Wand dahinter setzen.
    public var aimPoint: Vec3? {
        guard columns >= 2, rows >= 2 else { return nil }
        let x = columns / 2, y = rows / 2
        let values = [depths[(y - 1) * columns + x - 1], depths[(y - 1) * columns + x],
                      depths[y * columns + x - 1], depths[y * columns + x]].filter(valid).sorted()
        guard values.count >= 3 else { return nil }
        let z = Double(values[values.count / 2])
        guard values.count(where: { abs(Double($0) - z) < max(0.04, 0.08 * z) }) >= 3 else { return nil }
        return Vec3((Double(columns) / 2 - intrinsics.cx) * z / intrinsics.fx,
                    (intrinsics.cy - Double(rows) / 2) * z / intrinsics.fy, -z)
    }

    /// Nur ein frisches, zum Standort passendes Tiefenbild als Ersatz verwenden.
    public static func isAligned(from source: Pose, to camera: Pose, age: Double) -> Bool {
        (0...0.6).contains(age) && (source.position - camera.position).scanLength <= 0.08
            && source.rotation.degrees(to: camera.rotation) <= 8
    }

    func cameraPoint(_ c: Int, _ r: Int) -> Vec3? {
        let d = depths[r * columns + c]
        guard valid(d) else { return nil }
        let z = Double(d)
        return Vec3((Double(c) + 0.5 - intrinsics.cx) / intrinsics.fx * z,
                    -(Double(r) + 0.5 - intrinsics.cy) / intrinsics.fy * z, -z)
    }

    /// Weltpunkte mit Flächenrichtung. Kanten (Tiefensprünge) werden ausgelassen.
    public func samples(pose: Pose) -> [SurfaceSample] {
        var out: [SurfaceSample] = []
        out.reserveCapacity(columns * rows)
        guard columns > 1, rows > 1 else { return out }
        for r in 0..<(rows - 1) {
            for c in 0..<(columns - 1) {
                guard let p = cameraPoint(c, r), let px = cameraPoint(c + 1, r), let py = cameraPoint(c, r + 1) else { continue }
                let jump = max(abs(px.z - p.z), abs(py.z - p.z))
                guard jump < max(0.05, -p.z * 0.15) else { continue }
                var n = (px - p).scanCross(py - p).scanUnit
                guard n.scanLength > 0.5 else { continue }
                if n.scanDot(p) > 0 { n = -n } // zur Kamera zeigen lassen
                out.append(SurfaceSample(point: pose.toWorld(p), normal: pose.rotation.rotate(n)))
            }
        }
        return out
    }

    /// Mittlerer Abstand in der Bildmitte und naher Abstand (10 %) im ganzen Bild.
    public var summary: DepthSummary? {
        var centre: [Float] = [], all: [Float] = []
        for r in 0..<rows {
            for c in 0..<columns {
                let d = depths[r * columns + c]
                guard valid(d) else { continue }
                all.append(d)
                if c * 4 >= columns, c * 4 < columns * 3, r * 4 >= rows, r * 4 < rows * 3 { centre.append(d) }
            }
        }
        guard all.count >= 8 else { return nil }
        all.sort(); centre.sort()
        let mid = centre.isEmpty ? all[all.count / 2] : centre[centre.count / 2]
        return DepthSummary(median: Double(mid), near: Double(all[all.count / 10]), far: Double(all[all.count * 9 / 10]))
    }
}

public struct DepthSummary: Sendable, Codable, Hashable {
    public var median, near, far: Double
    public init(median: Double, near: Double, far: Double) {
        self.median = median; self.near = near; self.far = far
    }
}

public enum CoverageLevel: Int, Sendable, Comparable, CaseIterable {
    case none = 0   // gesehen, aber noch auf keinem Foto
    case weak = 1   // zu wenige Fotos oder alle aus derselben Richtung
    case good = 2
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// Merkt sich je Oberflächenstück (Kantenlänge `size`), von wie vielen Fotos und aus welchen Richtungen es gesehen wurde.
public struct SurfaceCoverage: Sendable, Codable {
    public struct Key: Hashable, Sendable, Codable { public let x, y, z: Int32 }

    public struct Patch: Sendable, Codable {
        var pointSum = Vec3.zero
        var normalSum = Vec3.zero
        var samples = 0
        public internal(set) var photos = 0
        var directions: [Vec3] = [] // Ältere Karten enthalten nur die ersten 16 Blickrichtungen.
        public internal(set) var spread = 0.0
        // Neue Karten speichern nur Verweise auf die Aufnahmeorte der gesamten Karte.
        // Ein fester Bezugspunkt verhindert Winkeländerungen durch LiDAR-Rauschen.
        private var origin: Vec3?
        private var observations: [Int]?
        private var threeViews: Bool?
        // nil nur bei alten Karten und reinen Geometrietests. Ein leeres
        // Paar wartet noch auf übereinstimmende Details an dieser Stelle.
        fileprivate var proof: [Int]?

        fileprivate func observed(_ index: Int) -> Bool { observations?.contains(index) == true }

        public var point: Vec3 { samples > 0 ? pointSum / Double(samples) : .zero }
        public var normal: Vec3 { normalSum.scanUnit }
        public var level: CoverageLevel {
            if photos == 0 { return .none }
            if proof?.isEmpty == true { return .weak }
            guard photos >= SurfaceCoverage.goodPhotos, spread + 1e-9 >= SurfaceCoverage.goodSpread else { return .weak }
            if let threeViews { return threeViews ? .good : .weak }
            // Bei alten Karten nur das anerkennen, was die gespeicherten
            // Richtungen belegen. Ein einzelner großer Winkel reicht nicht.
            let evidence = Self.evaluate(directions)
            return evidence.three && evidence.spread + 1e-9 >= SurfaceCoverage.goodSpread ? .good : .weak
        }

        private static let minimum = cos(SurfaceCoverage.minimumDirection * .pi / 180) + 1e-12
        private static let halfMinimum = cos(SurfaceCoverage.minimumDirection * .pi / 360) + 1e-12

        /// Aus den bisherigen Richtungen zwei suchen, die sowohl voneinander
        /// als auch vom neuen Strahl mindestens fünf Grad entfernt sind.
        private static func addsThird(_ ray: Vec3, to previous: [Vec3]) -> Bool {
            guard previous.count >= 2 else { return false }
            let candidates = previous.filter { ray.scanDot($0) <= minimum }
            guard candidates.count >= 2, let first = candidates.first else { return false }
            // Enges Messrauschen um einen einzigen Standort benötigt keinen Paarvergleich.
            guard candidates.contains(where: { first.scanDot($0) <= halfMinimum }) else { return false }
            for (i, a) in candidates.enumerated() {
                if candidates[(i + 1)...].contains(where: { a.scanDot($0) <= minimum }) { return true }
            }
            return false
        }

        private static func evaluate(_ rays: [Vec3]) -> (spread: Double, three: Bool) {
            var smallest = 1.0, three = false
            var previous: [Vec3] = []
            for ray in rays {
                for d in previous { smallest = min(smallest, d.scanDot(ray)) }
                if !three { three = addsThird(ray, to: previous) }
                previous.append(ray)
            }
            return (acos(max(-1, smallest)) * 180 / .pi, three)
        }

        private func rays(_ cameras: [Vec3]) -> [Vec3] {
            var result = directions
            let reference = origin ?? point
            for index in observations ?? [] where cameras.indices.contains(index) {
                let ray = (cameras[index] - reference).scanUnit
                if ray.scanLength > 0.5 && result.last != ray { result.append(ray) }
            }
            return result
        }

        fileprivate mutating func record(_ index: Int, cameras: [Vec3]) {
            if origin == nil { origin = point }
            if observations == nil {
                observations = []
                (spread, threeViews) = Self.evaluate(directions)
            }
            photos += 1
            if observations?.last != index {
                let ray = (cameras[index] - (origin ?? point)).scanUnit
                if ray.scanLength > 0.5 {
                    let previous = rays(cameras)
                    var smallest = 1.0
                    for d in previous { smallest = min(smallest, d.scanDot(ray)) }
                    spread = max(spread, acos(max(-1, smallest)) * 180 / .pi)
                    if threeViews != true { threeViews = Self.addsThird(ray, to: previous) }
                }
            }
            observations?.append(index)
        }

        fileprivate mutating func remove(_ index: Int?, camera: Vec3, cameras: [Vec3]) {
            guard photos > 0 else { return }
            if let index, let i = observations?.lastIndex(of: index) {
                observations?.remove(at: i)
                if proof?.contains(index) == true { proof = [] }
            } else {
                // Alte Karten kennen keine Verweise. Bei unvollständiger
                // Historie nur passende gespeicherte Richtungen entfernen.
                guard photos > (observations?.count ?? 0) else { return }
                let ray = (camera - (origin ?? point)).scanUnit
                if let i = directions.indices.max(by: { directions[$0].scanDot(ray) < directions[$1].scanDot(ray) }),
                   directions.count == photos - (observations?.count ?? 0) || directions[i].scanDot(ray) > Self.minimum {
                    directions.remove(at: i)
                }
            }
            photos -= 1
            (spread, threeViews) = Self.evaluate(rays(cameras))
            if photos == 0 { origin = nil }
        }
    }

    public static let goodPhotos = 5
    public static let goodSpread = 15.0
    public static let minimumDirection = 5.0
    static let maxIncidence = 65.0
    static let maxPatches = 40_000

    public let size: Double
    public private(set) var patches: [Key: Patch] = [:]
    private var target: TargetSelection?
    private var cameras: [Vec3]?
    private var photoIndices: [UUID: Int]?

    public init(size: Double = 0.2) { self.size = size }

    public init(preset: Preset) {
        switch preset {
        case .object, .detail: self.init(size: 0.05)
        case .vehicle, .person: self.init(size: 0.1)
        default: self.init()
        }
    }

    func key(_ p: Vec3) -> Key? {
        let q = (p / size).rounded(.down)
        guard q.x.isFinite, q.y.isFinite, q.z.isFinite, abs(q.x) < 1e6, abs(q.y) < 1e6, abs(q.z) < 1e6 else { return nil }
        return Key(x: Int32(q.x), y: Int32(q.y), z: Int32(q.z))
    }

    /// Auf einer Rastergrenze können schon Millimeter dieselbe Wand auf
    /// zwei Felder aufteilen. Nur in Tiefenrichtung nachsehen. Die Seiten
    /// nebeneinander und Flächen mit anderer Ausrichtung bleiben getrennt.
    private func surfaceKey(_ sample: SurfaceSample) -> Key? {
        guard let k = key(sample.point) else { return nil }
        if patches[k] != nil { return k }
        let n = sample.normal
        var axis = abs(n.y) > abs(n.x) ? 1 : 0
        if abs(n.z) > abs(n[axis]) { axis = 2 }
        let limit = min(0.02, size * 0.25)
        var nearest = k, best = limit
        for offset: Int32 in [-1, 1] {
            let other = Key(x: k.x + (axis == 0 ? offset : 0),
                            y: k.y + (axis == 1 ? offset : 0),
                            z: k.z + (axis == 2 ? offset : 0))
            guard let patch = patches[other] else { continue }
            let normal = patch.normal
            guard normal.scanDot(n) > 0.94 else { continue }
            let delta = sample.point - patch.point
            let distance = max(abs(delta.scanDot(normal)), abs(delta.scanDot(n)))
            if distance < best {
                best = distance
                nearest = other
            }
        }
        return nearest
    }

    private mutating func note(_ s: SurfaceSample) -> Key? {
        guard let k = surfaceKey(s) else { return nil }
        if patches[k] == nil && patches.count >= Self.maxPatches { return nil }
        patches[k, default: Patch()].pointSum += s.point
        patches[k]!.normalSum += s.normal
        patches[k]!.samples += 1
        return k
    }

    /// Laufend gesehene Flächen: legt Stücke an, zählt aber kein Foto.
    public mutating func addSeen(_ samples: [SurfaceSample], in ring: RingCoverage? = nil) {
        for s in samples where ring?.includes(s.point) != false { _ = note(s) }
    }

    /// Erst bei einer eindeutigen Messung die vorherige Auswahl ablösen.
    /// Die bisherigen Fototreffer bleiben beim erneuten Anpeilen erhalten.
    public mutating func selectTarget(grid: DepthGrid, pose: Pose, ring: RingCoverage) -> Bool {
        guard let aim = grid.aimPoint else { return false }
        let next = TargetSelection(centre: ring.centre, eye: pose.position, surface: pose.toWorld(aim))
        let samples = grid.connectedSurface(pose: pose, ring: ring, target: next) { _ in false }
        guard samples.count >= 3 else { return false }
        target = next
        reserveSpace(for: ring)
        for s in samples {
            if let k = note(s) { target?.keys.insert(k) }
        }
        return true
    }

    private func selection(in ring: RingCoverage?) -> TargetSelection? {
        guard let target, let ring, (ring.centre - target.centre).scanLength < 0.0001 else { return nil }
        return target
    }

    private func measurements(grid: DepthGrid, pose: Pose, in ring: RingCoverage?) -> [SurfaceSample] {
        guard let ring else { return grid.samples(pose: pose) }
        guard let target = selection(in: ring) else {
            return grid.samples(pose: pose).filter { ring.includes($0.point) }
        }
        return grid.connectedSurface(pose: pose, ring: ring, target: target) { sample in
            guard let k = surfaceKey(sample) else { return false }
            return target.keys.contains(k)
        }
    }

    public mutating func addSeen(grid: DepthGrid, pose: Pose, in ring: RingCoverage?) {
        let samples = measurements(grid: grid, pose: pose, in: ring)
        let selecting = selection(in: ring) != nil
        for sample in samples {
            if let k = note(sample), selecting { target?.keys.insert(k) }
        }
        if selecting { target?.follow(samples, from: pose.position) }
    }

    /// Für die Anzeige auf dem Motiv nur jetzt gemessene Stücke verwenden.
    /// Die Rückseite kann damit nicht durch die Vorderseite durchscheinen.
    public func visiblePatches(grid: DepthGrid, pose: Pose, in ring: RingCoverage?) -> [Patch] {
        let target = selection(in: ring)
        var seen = Set<Key>()
        var result: [Patch] = []
        for s in measurements(grid: grid, pose: pose, in: ring) {
            guard let k = surfaceKey(s), target?.keys.contains(k) != false, seen.insert(k).inserted,
                  let patch = patches[k], patch.normal.scanDot(s.normal) > 0 else { continue }
            result.append(patch)
        }
        return result
    }

    /// Vor dem Setzen der Mitte kann der Hintergrund das feine Raster füllen.
    /// Bei Platzmangel nur Messpunkte außerhalb des Zielbereichs freigeben.
    public mutating func reserveSpace(for ring: RingCoverage?) {
        guard let ring, ring.radius != nil, patches.count >= Self.maxPatches * 3 / 4 else { return }
        patches = patches.filter { ring.includes($0.value.point) }
    }

    /// Ein gültiges Foto von `camera` aus.
    /// Liefert die getroffenen Stücke, damit sich das Foto wieder abziehen lässt.
    @discardableResult
    public mutating func addPhoto(from camera: Vec3, samples: [SurfaceSample]) -> Set<Key> {
        let hit = touched(from: camera, samples: samples)
        count(hit, from: camera)
        return hit
    }

    /// Nur die Schnittmenge aus Foto und aktuellem Tiefenbild zählt.
    /// Auch bei 0,5x bleiben ungemessene Ränder ohne neuen Treffer.
    @discardableResult
    public mutating func addPhoto(pose: Pose, intrinsics k: Intrinsics, grid: DepthGrid, gridPose: Pose,
                                  in ring: RingCoverage? = nil, photoID: UUID? = nil) -> Set<Key> {
        let samples = measurements(grid: grid, pose: gridPose, in: ring).filter { k.contains(pose.toCamera($0.point)) }
        let hit = touched(from: pose.position, samples: samples)
        if selection(in: ring) != nil {
            // Bei einem Objekt außerhalb des LiDAR-Bildes lassen sich Motiv
            // und Hintergrund nicht verlässlich unterscheiden.
            target?.keys.formUnion(hit)
            target?.follow(samples, from: gridPose.position)
        }
        count(hit, from: pose.position, photoID: photoID)
        return hit
    }

    /// Die Originalposition identifiziert das Foto auch nach weiteren LiDAR-Messungen.
    public mutating func removePhoto(from camera: Vec3, keys: Set<Key>) {
        let positions = cameras ?? []
        let index = positions.lastIndex(of: camera)
        for k in keys { patches[k]?.remove(index, camera: camera, cameras: positions) }
    }

    private mutating func touched(from camera: Vec3, samples: [SurfaceSample]) -> Set<Key> {
        var hit: Set<Key> = []
        for s in samples {
            let dir = (camera - s.point).scanUnit
            guard dir.scanAngle(to: s.normal) <= Self.maxIncidence, let k = note(s) else { continue }
            hit.insert(k)
        }
        return hit
    }

    private mutating func count(_ hit: Set<Key>, from camera: Vec3, photoID: UUID? = nil) {
        guard !hit.isEmpty else { return }
        if cameras == nil { cameras = [] }
        let index: Int
        if let photoID {
            if photoIndices == nil { photoIndices = [:] }
            guard photoIndices?[photoID] == nil else { return }
            index = cameras?.count ?? 0
            cameras?.append(camera)
            photoIndices?[photoID] = index
        } else if let existing = cameras?.lastIndex(of: camera) {
            index = existing
        } else {
            index = cameras?.count ?? 0
            cameras?.append(camera)
        }
        let positions = cameras ?? []
        for k in hit {
            if photoID != nil && patches[k]?.proof == nil { patches[k]?.proof = [] }
            patches[k]?.record(index, cameras: positions)
        }
    }

    /// Alte Karten enthalten noch keinen Bildnachweis. Ihre Flächen bleiben
    /// erhalten, bis sie sich mit neuen Bildern bestätigen lassen.
    public mutating func requireImageMatches() {
        for key in patches.keys where patches[key]?.proof == nil && patches[key]?.photos != 0 {
            patches[key]?.proof = []
        }
    }

    /// Ein Bildpaar bestätigt nur Stellen, die auf beiden Tiefenbildern lagen.
    /// Auch ein sehr guter Treffer auf dem Hintergrund bestätigt kein Objekt davor.
    public mutating func confirm(_ matches: [ImageMatch], current: PhotoRecord, previous: PhotoRecord, hits: Set<Key>) {
        guard current.segment == previous.segment, current.number > previous.number,
              current.countsForCoverage, previous.countsForCoverage,
              matches.count >= PhotoOverlap.minimum,
              let a = photoIndices?[current.id], let b = photoIndices?[previous.id], a != b else { return }
        let source = MatchProjection(current), target = MatchProjection(previous)
        for key in hits {
            guard let patch = patches[key], patch.proof?.isEmpty == true,
                  patch.observed(a), patch.observed(b),
                  let u = source.footprint(patch.point, size: size),
                  let v = target.footprint(patch.point, size: size) else { continue }
            if matches.contains(where: { u.contains($0.source) && v.contains($0.target) }) {
                patches[key]?.proof = [a, b]
            }
        }
    }

    /// Auch nach dem erneuten Öffnen können mehrere Fotos vom selben Ort stammen.
    public mutating func removePhoto(id: UUID) {
        guard let i = photoIndices?.removeValue(forKey: id), let positions = cameras,
              positions.indices.contains(i) else { return }
        for key in patches.keys where patches[key]?.observed(i) == true {
            patches[key]?.remove(i, camera: positions[i], cameras: positions)
        }
    }

    /// Anteil gut abgedeckter Fläche (0...1).
    public var goodShare: Double { summary(in: nil).goodShare }

    public struct Summary: Equatable, Sendable {
        public private(set) var unseen = 0, weak = 0, good = 0
        public var total: Int { unseen + weak + good }
        public var goodShare: Double { total == 0 ? 0 : Double(good) / Double(total) }
        public init() {}

        fileprivate mutating func add(_ level: CoverageLevel) {
            switch level {
            case .none: unseen += 1
            case .weak: weak += 1
            case .good: good += 1
            }
        }
    }

    /// Nur vermessene Flächen. Über die unbekannte Rückseite sagen die Ringe mehr.
    public func summary(in ring: RingCoverage?) -> Summary {
        var result = Summary()
        if let target = selection(in: ring) {
            for key in target.keys { if let patch = patches[key] { result.add(patch.level) } }
        } else {
            for patch in patches.values where ring?.includes(patch.point) != false { result.add(patch.level) }
        }
        return result
    }

    func selectedPatches(in ring: RingCoverage?) -> [Patch] {
        if let target = selection(in: ring) { return target.keys.compactMap { patches[$0] } }
        return patches.values.filter { ring?.includes($0.point) != false }
    }

    public func exportPoints(in ring: RingCoverage?) -> [Vec3] {
        selectedPatches(in: ring).compactMap { $0.photos > 0 ? $0.point : nil }
    }

    public func mapPoints(in ring: RingCoverage?) -> [Patch] {
        let all = selectedPatches(in: ring)
        let step = max(1, (all.count + 5999) / 6000)
        return stride(from: 0, to: all.count, by: step).map { all[$0] }
    }

    /// Stücke im Umkreis, die nächsten zuerst; für die Anzeige im Raum.
    public func nearest(to p: Vec3, radius: Double, limit: Int, in ring: RingCoverage? = nil) -> [Patch] {
        var list: [(Double, Patch)] = []
        for patch in selectedPatches(in: ring) {
            let d = (patch.point - p).scanLength
            if d <= radius { list.append((d, patch)) }
        }
        list.sort { $0.0 < $1.0 }
        return list.prefix(limit).map(\.1)
    }
}

/// Rundum-Abdeckung für Objekte, Fahrzeuge und Personen: 30 Sektoren zu 12° in drei Höhenringen.
public struct RingCoverage: Sendable, Codable, Hashable {
    public static let sectors = 30

    public var centre: Vec3
    public private(set) var counts = [[Int]](repeating: [Int](repeating: 0, count: 30), count: 3)

    /// Grenzwinkel zwischen den Ringen in Grad; nil = 12 und 40 (kleine Objekte).
    public var limits: [Double]?
    /// Geschätzter Umkreis für die Flächenanzeige. Alte Projekte behalten alle Flächen.
    public private(set) var radius: Double?

    public init(centre: Vec3, limits: [Double]? = nil) {
        self.centre = centre
        self.limits = limits
    }

    public init(preset: Preset, camera: Pose, aimPoint: Vec3) {
        let z = -aimPoint.z
        let offset = preset.centreOffset(distance: z)
        self.init(centre: camera.toWorld(aimPoint + aimPoint.scanUnit * offset), limits: preset.ringLimits)
        switch preset {
        case .object: radius = max(0.12, z * 0.55)
        case .vehicle: radius = 3
        case .person: radius = 1.2
        default: break
        }
    }

    public func includes(_ point: Vec3) -> Bool {
        guard let radius else { return true }
        return (point - centre).scanLength <= radius
    }

    /// Die Karte kann nachträglich korrigierte Kamerapositionen liefern.
    public mutating func recount(_ photos: [PhotoRecord]) {
        counts = Array(repeating: Array(repeating: 0, count: Self.sectors), count: 3)
        for photo in photos { add(photo) }
    }

    public mutating func add(_ photo: PhotoRecord) {
        guard photo.countsForCoverage, photo.intrinsics.contains(photo.pose.toCamera(centre)) else { return }
        add(photo.pose)
    }

    /// Im aktuellen Ring zuerst die nächste Lücke suchen, auch über die 0°-Grenze.
    /// Positive Schritte führen beim Blick zur Mitte nach links.
    public func nextGap(from pose: Pose) -> (band: Int, sector: Int, steps: Int)? {
        guard let here = cell(for: pose) else { return nil }
        let bands = [here.band, 1, 0, 2]
        for band in bands {
            for distance in 0...(Self.sectors / 2) {
                for step in [distance, -distance] {
                    let sector = (here.sector + step + Self.sectors) % Self.sectors
                    if counts[band][sector] == 0 { return (band, sector, step) }
                }
            }
        }
        return nil
    }

    /// Sektor und Ring eines Standorts. Blickt die Kamera am Objekt vorbei, gibt es keinen.
    public func cell(for pose: Pose) -> (band: Int, sector: Int)? {
        let v = pose.position - centre
        guard v.scanLength > 0.05, pose.forward.scanAngle(to: -v) < 35 else { return nil }
        let azimuth = atan2(v.z, v.x) * 180 / .pi
        let elevation = atan2(v.y, (v.x * v.x + v.z * v.z).squareRoot()) * 180 / .pi
        guard (-30...85).contains(elevation) else { return nil }
        let l = limits ?? [12, 40]
        let band = elevation < l[0] ? 0 : elevation < l[1] ? 1 : 2
        let positive = azimuth < 0 ? azimuth + 360 : azimuth
        return (band, min(Self.sectors - 1, Int(positive / (360 / Double(Self.sectors)))))
    }

    public mutating func add(_ pose: Pose) {
        if let c = cell(for: pose) { counts[c.band][c.sector] += 1 }
    }

    public func share(band: Int) -> Double {
        Double(counts[band].filter { $0 > 0 }.count) / Double(Self.sectors)
    }

    /// Längste Lücke eines Rings in Grad.
    public func largestGap(band: Int) -> Double {
        let filled = counts[band].map { $0 > 0 }
        guard filled.contains(true) else { return 360 }
        var best = 0, run = 0
        for i in 0..<(filled.count * 2) {
            run = filled[i % filled.count] ? 0 : run + 1
            best = max(best, min(run, filled.count))
        }
        return Double(best) * 360 / Double(Self.sectors)
    }
}

extension PhotoRecord {
    /// Unsichere Fotos bleiben im Projekt, füllen aber keine Lücke.
    public var countsForCoverage: Bool {
        flags.isDisjoint(with: [.blurRisk, .trackingLimited, .outOfFocusRange, .imageBlurry])
            && positionSigma <= 0.1 && sharpness?.isBlurry != true && rawPositionIssue == nil
    }
}
