import ScanCore
import SwiftUI

struct CameraAdjustmentsButton: View {
    let lens: Lens
    let base: LockRecord?
    let initial: ManualAdjustments
    let apply: (ManualAdjustments) -> Void
    @State private var showing = false

    var body: some View {
        if let limits = CameraLock.manualLimits(lens) {
            Button {
                showing = true
            } label: {
                Label(initial.isEmpty ? "Kamerawerte anpassen" : "Kamerawerte ändern", systemImage: "slider.horizontal.3")
            }
            .sheet(isPresented: $showing) {
                CameraAdjustmentsView(lens: lens, limits: limits, base: base, initial: initial, apply: apply)
            }
        } else {
            Text("Kamerawerte nach Erlaubnis des Kamerazugriffs einstellen.").font(.footnote).foregroundStyle(.secondary)
        }
    }
}

struct CurrentCameraButton: View {
    var model: CaptureModel

    var body: some View {
        CameraAdjustmentsButton(lens: model.lens, base: model.session.reference(model.lens),
                                initial: model.session.adjustments(model.lens), apply: model.adjust)
            .disabled(model.busy)
    }
}
