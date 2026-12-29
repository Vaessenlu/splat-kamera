import ScanCore
import SwiftUI

enum Theme {
    static let accent = Color(red: 0.18, green: 0.85, blue: 0.65)

    static func color(_ l: HintLevel) -> Color {
        switch l {
        case .info: .white
        case .good: accent
        case .warning: .yellow
        case .problem: .orange
        }
    }

    static func symbol(_ l: HintLevel) -> String {
        switch l {
        case .info: "arrow.left.and.right"
        case .good: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .problem: "xmark.octagon.fill"
        }
    }

    /// 1/125 statt 0,008.
    static func shutter(_ t: Double) -> String { t >= 0.3 ? "\(t.formatted(.number.precision(.fractionLength(1)))) s" : "1/\(Int((1 / t).rounded()))" }

    static func aperture(_ n: Double) -> String { "f/" + n.formatted(.number.precision(.fractionLength(1...2))) }

    static func note(_ n: ExposureNote) -> String {
        switch n {
        case .noisy: "Wenig Licht: Das Bild rauscht. Wenn möglich mehr Licht machen."
        case .tooDark: "Zu dunkel: Die Fotos werden unterbelichtet. Bitte mehr Licht."
        case .tooBright: "Zu hell für diese Einstellung."
        case .flickerRisk: "Kürzer als 1/100 s unter Lampen: Streifen möglich. Testfoto prüfen."
        case .holdStill: "Lange Verschlusszeit: beim Auslösen ganz ruhig halten oder abstützen."
        case .highContrast: "Sehr hoher Kontrast (z. B. Fenster). Besser den hellen und den dunklen Bereich als zwei Projekte aufnehmen."
        }
    }
}

struct Pill: View {
    var text: String
    var symbol: String?
    var color: Color = .white

    var body: some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol) }
            Text(text).lineLimit(1)
        }
        .font(.footnote.weight(.semibold).monospacedDigit())
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.black.opacity(0.55), in: .capsule)
    }
}
