import ScanCore
import SwiftUI

struct CurrentCameraButton: View {
    var model: CaptureModel

    var body: some View {
        let changed = !model.session.adjustments(model.lens).isEmpty
        Button(changed ? "Kamerawerte ändern" : "Kamerawerte anpassen", systemImage: "slider.horizontal.3") {
            model.beginPreview()
        }
        .disabled(model.busy || model.editor != nil || CameraLock.manualLimits(model.lens) == nil)
    }
}

/// Die Präsentation gehört zur ganzen Ansicht. Damit bleibt der Entwurf
/// erhalten, wenn beim Drehen ein anderer Teil der Messkarte sichtbar wird.
struct CameraEditor: View {
    let model: CaptureModel
    let preview: CaptureModel.SettingsPreview
    let light: LightKind
    @State private var draft: ManualAdjustments

    init(model: CaptureModel, preview: CaptureModel.SettingsPreview, light: LightKind) {
        self.model = model
        self.preview = preview
        self.light = light
        _draft = State(initialValue: model.session.adjustments(model.lens))
    }

    var body: some View {
        let lens = model.lens
        let reference = model.previewReference
        let settings = PreviewSettings(lens: lens, light: light, reference: reference, edits: draft)
        NavigationStack {
            SettingsPane(preview: preview, settings: settings) {
                if let limits = CameraLock.manualLimits(lens) {
                    CameraAdjustmentsView(lens: lens, limits: limits, base: reference ?? preview.basis, draft: $draft)
                } else {
                    Text("Dieses Objektiv ist nicht verfügbar.")
                }
            }
            .navigationTitle("Kamera \(lens.deviceTitle)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { model.finishPreview(nil) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Übernehmen") { model.finishPreview(draft) }
                        .disabled(!preview.ready)
                }
            }
        }
        .interactiveDismissDisabled()
        .disabled(model.busy)
    }
}

extension View {
    func cameraEditor(_ model: CaptureModel, light: LightKind) -> some View {
        sheet(item: Binding(get: { model.editor }, set: { if $0 == nil { model.finishPreview(nil) } })) { preview in
            CameraEditor(model: model, preview: preview, light: light)
        }
    }
}
