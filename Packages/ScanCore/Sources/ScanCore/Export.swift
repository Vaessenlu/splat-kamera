import Foundation

/// Erzeugt Textdateien mit den bekannten Posen. Alle beziehen sich auf aufrechte Bilder unter `bilder/<Gruppe>/`.
/// Exportiert wird je Kartenabschnitt, weil Abschnitte kein gemeinsames Koordinatensystem haben.
public enum Exporter {
    /// ARKit-Welt (y oben) -> z oben: (x, y, z) -> (x, -z, y).
    static let zUp = Quat(axis: Vec3(1, 0, 0), radians: .pi / 2)
    /// ARKit-Kamera (y oben, z nach hinten) -> Bildkamera (y unten, z nach vorn).
    static let flip = Quat(axis: Vec3(1, 0, 0), radians: .pi)

    public struct ColmapPose: Sendable { public var q: Quat; public var t: Vec3 }

    static func world(_ p: PhotoRecord) -> Pose {
        let u = p.uprightPose
        return Pose(position: zUp.rotate(u.position), rotation: (zUp * u.rotation).normalized)
    }

    /// Welt -> Kamera, wie COLMAP sie in images.txt erwartet.
    public static func colmapPose(_ p: PhotoRecord) -> ColmapPose {
        let w = world(p)
        var q = (w.rotation * flip).inverse.normalized
        if q.w < 0 { q = Quat(x: -q.x, y: -q.y, z: -q.z, w: -q.w) }
        return ColmapPose(q: q, t: -q.rotate(w.position))
    }

    static func n(_ v: Double, _ digits: Int = 6) -> String {
        String(format: "%.\(digits)f", locale: Locale(identifier: "en_US_POSIX"), v)
    }

    /// Relativer Pfad -> Inhalt.
    public static func files(for session: ScanSession, segment: Int, points: [Vec3]) -> [String: String] {
        let photos = session.photos.filter { $0.segment == segment }.sorted { $0.number < $1.number }
        guard !photos.isEmpty else { return [:] }
        // Auch innerhalb einer Gruppe können sich die Bildmitte nach einer
        // halben Drehung oder die tatsächlich gelieferte Auflösung unterscheiden.
        // Nur im Export identische Kalibrierungen teilen sich eine Kamera.
        struct Camera: Hashable {
            let group: String
            let parameters: String
        }
        let calibration = photos.map { p in
            let k = p.uprightIntrinsics
            let params = "\(k.width) \(k.height) \(n(k.fx, 3)) \(n(k.fy, 3)) \(n(k.cx, 3)) \(n(k.cy, 3))"
            return Camera(group: p.group, parameters: params)
        }
        let models = Set(calibration).sorted { ($0.group, $0.parameters) < ($1.group, $1.parameters) }
        let ids = Dictionary(uniqueKeysWithValues: zip(models, 1...))
        var out: [String: String] = [:]

        // COLMAP
        var cameras = "# CAMERA_ID, MODEL, WIDTH, HEIGHT, PARAMS[] (fx, fy, cx, cy, k1, k2, p1, p2) - Startwerte, in COLMAP verfeinern\n"
        for (i, model) in models.enumerated() {
            cameras += "\(i + 1) OPENCV \(model.parameters) 0 0 0 0\n"
        }
        var images = "# IMAGE_ID, QW, QX, QY, QZ, TX, TY, TZ, CAMERA_ID, NAME\n"
        var centres = "", scale = "#name,x,y,alt,xacc,yacc,altacc\n"
        for (p, model) in zip(photos, calibration) {
            let c = colmapPose(p), pos = world(p).position
            let cam = ids[model]!
            images += "\(p.number) \(n(c.q.w, 9)) \(n(c.q.x, 9)) \(n(c.q.y, 9)) \(n(c.q.z, 9)) \(n(c.t.x)) \(n(c.t.y)) \(n(c.t.z)) \(cam) \(p.developedName)\n\n"
            centres += "\(p.developedName) \(n(pos.x)) \(n(pos.y)) \(n(pos.z))\n"
            let s = n(p.positionSigma, 3)
            scale += "\((p.developedName as NSString).lastPathComponent),\(n(pos.x)),\(n(pos.y)),\(n(pos.z)),\(s),\(s),\(s)\n"
        }
        var cloud = "# POINT3D_ID, X, Y, Z, R, G, B, ERROR, TRACK[]\n"
        for (i, p) in points.enumerated() {
            let w = zUp.rotate(p)
            cloud += "\(i + 1) \(n(w.x, 4)) \(n(w.y, 4)) \(n(w.z, 4)) 128 128 128 0\n"
        }
        out["colmap/sparse/0/cameras.txt"] = cameras
        out["colmap/sparse/0/images.txt"] = images
        out["colmap/sparse/0/points3D.txt"] = cloud
        out["colmap/kamerazentren.txt"] = centres
        out["colmap/paare.txt"] = pairs(photos).map { "\($0.0) \($0.1)" }.joined(separator: "\n") + "\n"
        out["realityscan.csv"] = scale

        // nerfstudio: Pfade gelten relativ zur Datei, die unter export/abschnitt-N/ liegt.
        var frames: [String] = []
        for p in photos {
            let w = world(p), k = p.uprightIntrinsics
            let x = w.right, y = w.up, z = -w.forward, t = w.position
            func row(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> String { "[\(n(a, 9)), \(n(b, 9)), \(n(c, 9)), \(n(d))]" }
            let m = [row(x.x, y.x, z.x, t.x), row(x.y, y.y, z.y, t.y), row(x.z, y.z, z.z, t.z), "[0, 0, 0, 1]"].joined(separator: ", ")
            frames.append("""
                {"file_path": "../../bilder/\(p.developedName)", "w": \(k.width), "h": \(k.height), \
            "fl_x": \(n(k.fx, 3)), "fl_y": \(n(k.fy, 3)), "cx": \(n(k.cx, 3)), "cy": \(n(k.cy, 3)), \
            "transform_matrix": [\(m)]}
            """)
        }
        // Die COLMAP-Punkte und die Kameras sind bereits im selben Raum.
        // Ohne Angabe dreht nerfstudio bei vorhandenem COLMAP-Ordner erneut.
        out["transforms.json"] = """
        {
          "camera_model": "OPENCV",
          "applied_transform": [[1,0,0,0],[0,1,0,0],[0,0,1,0]],
          "frames": [
        \(frames.joined(separator: ",\n"))
          ]
        }

        """
        return out
    }

    /// Bildpaare mit brauchbarer Überlappung, damit der Abgleich nicht alle gegen alle rechnen muss.
    static func pairs(_ photos: [PhotoRecord]) -> [(String, String)] {
        var out: [(String, String)] = []
        for i in photos.indices {
            for j in photos.indices where j > i {
                let a = photos[i], b = photos[j]
                if a.number + 3 >= b.number || overlap(a, b) > 0.2 || overlap(b, a) > 0.2 { out.append((a.developedName, b.developedName)) }
            }
        }
        return out
    }

    /// Anteil eines Punktrasters aus Bild a (in dessen mittlerem Abstand), der in Bild b sichtbar ist.
    static func overlap(_ a: PhotoRecord, _ b: PhotoRecord) -> Double {
        guard a.pose.forward.scanAngle(to: b.pose.forward) < 75 else { return 0 }
        let z = a.depth?.median ?? 2.5
        let k = a.intrinsics
        var hit = 0
        for r in 0..<5 {
            for c in 0..<5 {
                let u = (Double(c) + 0.5) / 5 * Double(k.width), v = (Double(r) + 0.5) / 5 * Double(k.height)
                let p = Vec3((u - k.cx) / k.fx * z, -(v - k.cy) / k.fy * z, -z)
                if b.intrinsics.contains(b.pose.toCamera(a.pose.toWorld(p))) { hit += 1 }
            }
        }
        return Double(hit) / 25
    }
}
