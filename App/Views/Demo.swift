import ScanCore
import SwiftUI

/// Beispieldaten für Bildschirmfotos im Simulator, der keine Kamera hat.
/// Start mit `-demo liste|neu|auswertung|aufnahme|einstellungen`, dazu `-quer YES` für Querformat.
enum Demo {
    static var screen: String? { UserDefaults.standard.string(forKey: "demo") }

    static func project() -> Project {
        var s = ScanSession(name: "Beispielfahrzeug", preset: .vehicle, light: .lamps, device: "Demo", system: "27")
        let lock = LockRecord(time: 0.01, iso: 320, aperture: 2.8, redGain: 2, greenGain: 1, blueGain: 2,
                              temperature: 4200, tint: 4, lensPosition: 0.7, focusDistance: 2)
        for l in Lens.allCases { s.setLock(lock, for: l) }
        s.sceneExposure = 1
        s.ring = RingCoverage(centre: .zero)
        for i in 0..<44 {
            let a = Double(i) * 12 * .pi / 180, h = i < 26 ? 0.3 : 1.4
            let eye = Vec3(2 * cos(a), h, 2 * sin(a))
            let z = eye.scanUnit, x = Vec3(0, 1, 0).scanCross(z).scanUnit
            let pose = Pose(position: eye, rotation: Quat(columns: x, z.scanCross(x), z))
            s.photos.append(PhotoRecord(
                number: i + 1, file: "", thumbnail: "", date: Date(), mode: .raw, rawFormat: .pro48Speed, lens: .wide, group: "raw48_1x_quer",
                pose: pose, poseIsExact: i % 5 == 0, positionSigma: 0.05, segment: 1,
                intrinsics: Intrinsics(width: 8064, height: 6048, focal35mm: 24), clockwiseTurns: 0, pixelsUpright: false, lock: lock,
                time: 0.01, iso: 320, aperture: 2.8, depth: nil, blurPixels: 0.4, flags: i == 17 ? [.blurRisk] : []))
            s.ring?.add(pose)
        }
        s.nextNumber = 45
        return Project(folder: FileManager.default.temporaryDirectory.appending(path: "demo"), session: s)
    }
}

struct DemoView: View {
    var screen: String
    @State private var model = CaptureModel(Demo.project())

    var body: some View {
        switch screen {
        case "neu": NewProjectView { _ in }
        case "einstellungen": NavigationStack { SettingsView() }
        case "auswertung": NavigationStack { ReviewView(project: Demo.project()) {} }
        case "aufnahme":
            ZStack {
                LinearGradient(colors: [Color(white: 0.35), Color(white: 0.15)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
                CaptureHUD(model: model) {}
            }
            .onAppear {
                model.demo()
                guard UserDefaults.standard.bool(forKey: "quer") else { return }
                for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                    scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
                }
            }
        default: ProjectListView()
        }
    }
}
