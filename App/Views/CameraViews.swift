@preconcurrency import AVFoundation
import RealityKit
import SwiftUI

struct ARContainer: UIViewRepresentable {
    let view: ARView
    func makeUIView(context: Context) -> ARView { view }
    func updateUIView(_ v: ARView, context: Context) {}
}

/// Live-Bild der eigenen Kamerasitzung.
struct RawPreview: UIViewRepresentable {
    let camera: RawCamera

    final class Layer: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

        private var tokens: [any NSObjectProtocol] = []

        /// Die Verbindung zur Kamera entsteht erst beim Start der Sitzung, also dann noch einmal ausrichten.
        func watch(_ s: AVCaptureSession) {
            UIDevice.current.beginGeneratingDeviceOrientationNotifications()
            let c = NotificationCenter.default
            tokens = [
                c.addObserver(forName: AVCaptureSession.didStartRunningNotification, object: s, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.rotate() }
                },
                // Quer links nach quer rechts ändert die Größe nicht, layoutSubviews bleibt dann aus.
                c.addObserver(forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(350))
                        self?.rotate()
                    }
                },
            ]
        }

        func unwatch() {
            tokens.forEach { NotificationCenter.default.removeObserver($0) }
            tokens = []
            UIDevice.current.endGeneratingDeviceOrientationNotifications()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            rotate()
        }

        /// Das Vorschaubild folgt der Oberfläche, nicht der Haltung.
        func rotate() {
            guard let c = preview.connection, let o = window?.windowScene?.effectiveGeometry.interfaceOrientation else { return }
            let angle: CGFloat = switch o {
            case .landscapeRight: 0
            case .landscapeLeft: 180
            case .portraitUpsideDown: 270
            default: 90
            }
            if c.isVideoRotationAngleSupported(angle) { c.videoRotationAngle = angle }
        }
    }

    func makeUIView(context: Context) -> Layer {
        let v = Layer()
        v.backgroundColor = .black
        v.preview.session = camera.session
        v.preview.videoGravity = .resizeAspect // ganzes Foto zeigen, nichts abschneiden
        v.watch(camera.session)
        return v
    }

    func updateUIView(_ v: Layer, context: Context) { v.rotate() }

    static func dismantleUIView(_ v: Layer, coordinator: ()) { v.unwatch() }
}
