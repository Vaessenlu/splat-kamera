import ScanCore
import SwiftUI

/// Die Kamera steht fest, nur das Formular daneben oder darunter scrollt.
struct LiveCameraLayout<Controls: View>: View {
    private let camera: RawCamera
    private let status: String?
    private let warning: Bool
    private let controls: Controls
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    init(camera: RawCamera, status: String?, warning: Bool, @ViewBuilder controls: () -> Controls) {
        self.camera = camera
        self.status = status
        self.warning = warning
        self.controls = controls()
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            // Die Tastatur verkleinert die Höhe auch im Hochformat.
            let sideBySide = size.width >= 500 && (verticalSizeClass == .compact || size.width > size.height)
            let previewWidth = sideBySide ? min(size.width * 0.52, size.width - 320) : size.width
            let previewHeight = sideBySide ? size.height : min(size.height * 0.42, 360)
            // Beim Drehen wechselt nur die Anordnung. Bild und Formular bleiben dieselben Ansichten.
            let layout = sideBySide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                Color.black
                    .frame(width: previewWidth, height: previewHeight)
                    .overlay { RawPreview(camera: camera).accessibilityHidden(true) }
                    .overlay(alignment: .bottom) { statusLabel }
                    .clipped()
                controls
                    .scrollDismissesKeyboard(.interactively)
                    .frame(width: sideBySide ? size.width - previewWidth : size.width,
                           height: sideBySide ? size.height : size.height - previewHeight)
            }
        }
    }

    @ViewBuilder private var statusLabel: some View {
        if let status, !status.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if warning { Image(systemName: "exclamationmark.triangle.fill").accessibilityLabel("Hinweis") }
                Text(status)
                    .multilineTextAlignment(.leading)
                    .minimumScaleFactor(0.85)
            }
            .font(.footnote.weight(.medium).monospacedDigit())
            .foregroundStyle(warning ? Color.yellow : .white)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.black.opacity(0.75), in: .rect(cornerRadius: 12))
            .padding(8)
            .accessibilityElement(children: .combine)
            .allowsHitTesting(false)
        }
    }
}


struct SettingsPane<Controls: View>: View {
    let preview: CaptureModel.SettingsPreview
    let settings: PreviewSettings
    @ViewBuilder let controls: () -> Controls
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        LiveCameraLayout(camera: preview.camera, status: preview.status, warning: preview.warning) {
            controls()
        }
        .onChange(of: settings, initial: true) {
            if scenePhase == .active { preview.show(settings) }
        }
        .onChange(of: scenePhase) {
            if scenePhase == .active { preview.show(settings, restart: true) }
        }
        .toolbar {
            if settings.reference == nil || preview.warning {
                ToolbarItem(placement: .primaryAction) {
                    Button(settings.reference == nil ? "Vorschau neu messen" : "Profil erneut anwenden", systemImage: "arrow.clockwise") {
                        preview.show(settings, restart: true)
                    }
                }
            }
        }
    }
}
