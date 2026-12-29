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
        return v
    }

    func updateUIView(_ v: Layer, context: Context) { v.rotate() }
}
