import Foundation
import Testing
@testable import ScanCore

@Suite struct ExportTests {
    /// Bleibt eine Aufnahme bei 12 MP, müssen Auflösung und Brennweite
    /// stimmen, auch wenn sie im selben Ordner wie zwei 48-MP-Bilder liegt.
    @Test func mixedResolutions() throws {
        var session = ScanSession(name: "Größen", preset: .object, light: .lamps, device: "Test", system: "Test")
        var small = record(2, .identity)
        small.intrinsics = small.intrinsics.scaled(toWidth: 4032, height: 3024)
        session.photos = [record(1, .identity), small, record(3, .identity)]
        let files = Exporter.files(for: session, segment: 1, points: [])
        let cameras = try #require(files["colmap/sparse/0/cameras.txt"])
        let images = try #require(files["colmap/sparse/0/images.txt"])
        let models = cameras.split(separator: "\n").filter { !$0.hasPrefix("#") }
        let ids = images.split(separator: "\n").filter { !$0.hasPrefix("#") }.map { $0.split(separator: " ")[8] }
        try #require(models.count == 2 && ids.count == 3)
        #expect(ids[0] == ids[2] && ids[0] != ids[1])
        let camera = try #require(models.first { $0.hasPrefix("\(ids[1]) OPENCV 4032 3024 ") })
        let fx = try #require(Double(camera.split(separator: " ")[4]))
        #expect(close(fx, small.intrinsics.fx, 0.001))
    }

    /// Vier Seiten eines Objekts, vier Haltungen. Unterschiedliche Brennweiten pro
    /// Achse und eine versetzte Bildmitte machen Drehfehler sichtbar.
    @Test func fourViews() throws {
        var session = ScanSession(name: "Vier Seiten", preset: .object, light: .lamps, device: "Test", system: "Test")
        let eyes = [Vec3(0, 1, 3), Vec3(3, 1, 0), Vec3(0, 1, -3), Vec3(-3, 1, 0)]
        let points = [Vec3(0, 1, 0), Vec3(0.25, 1.25, -0.5), Vec3(-0.5, 0.75, 0.25)]
        for (i, eye) in eyes.enumerated() {
            var pose = look(from: eye, at: points[0])
            pose.rotation = pose.rotation * Quat(axis: Vec3(0, 0, 1), radians: -Double(i) * .pi / 2)
            let group = i.isMultiple(of: 2) ? "raw48_1x_quer" : "raw48_1x_hoch"
            var photo = record(i + 1, pose, turns: i, group: group)
            photo.intrinsics = Intrinsics(width: 640, height: 480, fx: 520, fy: 500, cx: 315.5, cy: 242.5)
            photo.file = "raw/\(group)/000\(i + 1).dng"
            session.photos.append(photo)
        }
        session.nextNumber = 5
        let files = Exporter.files(for: session, segment: 1, points: points)
        if let folder = ProcessInfo.processInfo.environment["SPLAT_TEST_EXPORT"], !folder.isEmpty {
            let root = URL(fileURLWithPath: folder, isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let contents = try FileManager.default.contentsOfDirectory(atPath: root.path)
            try #require(contents.isEmpty, "Bitte einen leeren Ordner für die Testszene wählen.")
            for (name, text) in files {
                let url = root.appendingPathComponent("export/abschnitt-1/\(name)")
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try text.write(to: url, atomically: true, encoding: .utf8)
            }
            try SessionCoding.encode(session).write(to: root.appendingPathComponent("session.json"))
        }

        func rows(_ file: String, separator: Character = " ") throws -> [[Substring]] {
            let text = try #require(files[file])
            return text.split(separator: "\n").filter { !$0.hasPrefix("#") }.map { $0.split(separator: separator) }
        }
        let cameras = try rows("colmap/sparse/0/cameras.txt")
        let images = try rows("colmap/sparse/0/images.txt")
        let csv = try rows("realityscan.csv", separator: ",")
        let json = try #require(files["transforms.json"])
        let object = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        // Beide Exporte beziehen sich schon auf dieselbe Welt mit Z nach oben.
        let applied = try #require(object["applied_transform"] as? [[Double]])
        #expect(applied == [[1, 0, 0, 0], [0, 1, 0, 0], [0, 0, 1, 0]])
        #expect(object["camera_model"] as? String == "OPENCV")
        let frames = try #require(object["frames"] as? [[String: Any]])
        try #require(images.count == 4 && csv.count == 4 && frames.count == 4)

        // Unabhängig von der Umrechnung in ScanCore: Welt mit Z nach oben.
        let centres = [Vec3(0, -3, 1), Vec3(3, 0, 1), Vec3(0, 3, 1), Vec3(-3, 0, 1)]
        let right = [Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(-1, 0, 0), Vec3(0, -1, 0)]
        let expected: [[Double]] = [[640, 480, 520, 500, 315.5, 242.5], [480, 640, 500, 520, 237.5, 315.5],
                                    [640, 480, 520, 500, 324.5, 237.5], [480, 640, 500, 520, 242.5, 324.5]]
        for i in eyes.indices {
            let image = images[i], frame = frames[i], name = session.photos[i].developedName
            try #require(image.count == 10)
            #expect(image[9] == name)
            let camera = try #require(cameras.first { $0.first == image[8] })
            try #require(camera.count == 12)
            #expect(camera[1] == "OPENCV")
            #expect(camera.dropFirst(2).prefix(6).compactMap { Double($0) } == expected[i])
            let values = image[1...7].compactMap { Double($0) }
            try #require(values.count == 7)
            let q = Quat(x: values[1], y: values[2], z: values[3], w: values[0])
            let t = Vec3(values[4], values[5], values[6])
            let c = centres[i], x = right[i], z = Vec3(x.y, -x.x, 0)
            #expect(close(-q.inverse.rotate(t), c))
            #expect(close(q.rotate(x), Vec3(1, 0, 0)))
            #expect(close(q.rotate(Vec3(0, 0, 1)), Vec3(0, -1, 0)))
            #expect(close(q.rotate(-z), Vec3(0, 0, 1)))

            #expect(frame["file_path"] as? String == "../../bilder/\(name)")
            #expect(["w", "h", "fl_x", "fl_y", "cx", "cy"].compactMap { frame[$0] as? Double } == expected[i])
            let matrix = try #require(frame["transform_matrix"] as? [[Double]])
            #expect(matrix == [[x.x, 0, z.x, c.x], [x.y, 0, z.y, c.y], [0, 1, 0, c.z], [0, 0, 0, 1]])
            #expect(csv[i].first == "000\(i + 1).jpg")
            #expect(csv[i].dropFirst().compactMap { Double($0) } == [c.x, c.y, c.z, 0.1, 0.1, 0.1])
        }
    }
}
