import ScanCore
import SwiftUI

/// Gleiche Anzeige beim Fotografieren und in der Auswertung.
struct CoverageView: View {
    let summary: SurfaceCoverage.Summary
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
        Section {
            if summary.total > 0 {
                LabeledContent("Gut fotografiert", value: summary.goodShare.formatted(.percent.precision(.fractionLength(0))))
                    .font(.headline)
                GeometryReader { g in
                    HStack(spacing: 0) {
                        Color.green.frame(width: g.size.width * summary.goodShare)
                        Color.yellow.frame(width: g.size.width * Double(summary.weak) / Double(summary.total))
                        Color.red
                    }
                }
                .frame(height: 10)
                .clipShape(Capsule())
                .accessibilityHidden(true)
                row("Genug Blickwinkel", .green, summary.good)
                row("Weitere Ansichten nötig", .yellow, summary.weak)
                row("Noch kein Foto", .red, summary.unseen)
            } else {
                Label("Noch keine Flächen gemessen", systemImage: "viewfinder")
            }
        } header: {
            Text("LiDAR · gemessene Flächen")
        } footer: {
            if let radius = ring?.radius {
                Text("LiDAR prüft die Flächen im Umkreis von \(radius.formatted(.number.precision(.fractionLength(1...2)))) m. Berührt das Motiv den Hintergrund, kann die Auswahl abweichen.")
            }
            Text("Grün braucht mindestens \(SurfaceCoverage.goodPhotos) Fotos aus unterschiedlichen Richtungen. Noch unsichtbare Seiten fehlen in der Rechnung. RAW-Standorte sind geschätzt.")
        }
    }

    private func row(_ title: String, _ color: Color, _ count: Int) -> some View {
        LabeledContent {
            Text((Double(count) / Double(summary.total)).formatted(.percent.precision(.fractionLength(0))))
                .monospacedDigit()
        } label: {
            HStack { Circle().fill(color).frame(width: 10, height: 10); Text(title) }
        }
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
                CoverageView(summary: model.surfaceSummary, ring: model.session.ring, current: model.pose)
            }
            .navigationTitle("Abdeckung")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
    }
}
