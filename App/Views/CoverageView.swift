import ScanCore
import SwiftUI

/// Gleiche Anzeige beim Fotografieren und in der Auswertung.
struct CoverageView: View {
    let area: SurfaceArea
    let ring: RingCoverage?
    let current: Pose?

    static let heights = ["Unten", "Mitte", "Oben"]

    static func direction(_ ring: RingCoverage, from pose: Pose) -> String {
        guard let here = ring.cell(for: pose) else { return "Zur Mitte zielen" }
        guard let gap = ring.nextGap(from: pose) else { return "Alle Ringe voll" }
        let name = heights[gap.band]
        if gap.band != here.band { return gap.band > here.band ? "Höher gehen" : "Tiefer gehen" }
        if gap.steps == 0 { return "\(name) · hier fehlt ein Bild" }
        return "\(name) · \(gap.steps > 0 ? "links" : "rechts") zur Lücke"
    }

    var body: some View {
        Section {
            if area.total > 0 {
                LabeledContent("Auf Fotos", value: AreaLabel.fraction(area))
                    .font(.headline.monospacedDigit())
                AreaBar(area: area).frame(height: 10)
                row("Noch kein Foto", .red, area.missing)
                row("Weitere Fotos nötig", .yellow, area.weak)
                row("Durch Fotos bestätigt", .green, area.good)
                if area.atLimit {
                    Label("Karte voll. Für weitere Flächen eine neue Aufnahme starten.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.yellow)
                }
            } else {
                Label("Noch keine Flächen gemessen", systemImage: "viewfinder")
            }
        } header: {
            Text(ring == nil ? "Erkannte Oberfläche" : "Oberfläche am Motiv")
        } footer: {
            Text("LiDAR schätzt die Oberfläche im aktuellen Abschnitt. Verdeckte oder noch nicht gesehene Stellen fehlen. Gelb und Grün zählen als fotografiert. Unsichere Fotos zählen nicht.")
            Text("Grün braucht fünf Fotos aus mindestens drei Richtungen und gemeinsame Bilddetails an dieser Stelle. Glatte Flächen können gelb bleiben. RAW-Standorte sind geschätzt.")
            if ring != nil { Text("Die Auswahl am Motiv kann Teile des Hintergrunds enthalten.") }
        }
        if let ring {
            Section {
                HStack(spacing: 20) {
                    RingView(ring: ring, current: current)
                        .frame(width: 108, height: 108)
                    VStack(spacing: 10) {
                        ForEach(0..<3, id: \.self) { i in
                            let count = ring.counts[i].count { $0 > 0 }
                            LabeledContent(Self.heights[i], value: "\(count) / \(RingCoverage.sectors)")
                                .monospacedDigit()
                        }
                    }
                }
                if let current { Text(Self.direction(ring, from: current)).foregroundStyle(.yellow) }
            } header: { Text("Blickrichtungen") } footer: {
                Text("Außen ist unten, innen ist oben. Türkis zeigt belegte Richtungen." +
                     (current == nil ? "" : " Weiß zeigt deinen Standort, Gelb die nächste Lücke."))
            }
        }
    }

    private func row(_ title: String, _ color: Color, _ value: Double) -> some View {
        LabeledContent {
            Text(AreaLabel.format(value)).monospacedDigit()
        } label: {
            HStack { Circle().fill(color).frame(width: 10, height: 10); Text(title) }
        }
    }
}

enum AreaLabel {
    private static func number(_ value: Double) -> String {
        if value == 0 { return "0" }
        if value < 0.005 { return "< 0,01" }
        return value.formatted(.number.precision(.fractionLength(value < 1 ? 2 : 1)))
    }
    static func format(_ value: Double) -> String { number(value) + " m²" }
    static func fraction(_ area: SurfaceArea) -> String {
        "≈ " + number(area.photographed) + " von " + format(area.total)
    }
}

struct AreaBar: View {
    let area: SurfaceArea

    var body: some View {
        GeometryReader { g in
            if area.total > 0 {
                HStack(spacing: 0) {
                    Color.green.frame(width: g.size.width * area.good / area.total)
                    Color.yellow.frame(width: g.size.width * area.weak / area.total)
                    Color.red
                }
            }
        }
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }
}

struct LiveMapView: View {
    let model: CaptureModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    SceneMapView(photos: model.session.activePhotos, current: model.pose, currentLens: model.lens,
                                 ring: model.session.ring, surface: model.mapSurface, interactive: true)
                        .frame(height: 270)
                        .listRowInsets(EdgeInsets())
                } footer: {
                    Text("Weiß zeigt deine Kamera. Ziehen zum Drehen, mit zwei Fingern vergrößern. Die automatische Aufnahme pausiert.")
                }
                CoverageView(area: model.surfaceArea, ring: model.session.ring, current: model.pose)
            }
            .navigationTitle("Abdeckung")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
    }
}
