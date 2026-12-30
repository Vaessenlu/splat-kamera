import AVKit
import ScanCore
import SwiftUI

struct CaptureView: View {
    @State private var model: CaptureModel
    @Environment(ProjectStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var closing = false

    init(project: Project) { _model = State(initialValue: CaptureModel(project)) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ARContainer(view: model.arView).ignoresSafeArea().opacity(showsAR ? 1 : 0)
            // Bleibt immer eingehängt: Erst beim Foto angehängt, würde sie die laufende Kamera noch einmal umbauen.
            RawPreview(camera: model.raw).ignoresSafeArea().opacity(showsAR ? 0 : 1).allowsHitTesting(false)
            if model.phase == .metering {
                MeterView(model: model, close: close)
            } else {
                CaptureHUD(model: model, close: close)
            }
            if closing { ProgressView("Wird gesichert …").padding(24).background(.regularMaterial, in: .rect(cornerRadius: 16)) }
        }
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .onCameraCaptureEvent(isEnabled: ready, defaultSoundDisabled: true) { e in
            if e.phase == .ended { model.shutter() } // Lautstärke-Tasten, Kamerasteuerung, Fernauslöser
        }
        .task {
            UIApplication.shared.isIdleTimerDisabled = true
            await model.open()
        }
        .onChange(of: scenePhase) { old, p in
            if p == .active { model.becameActive() } else if old == .active { model.resignActive() }
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var ready: Bool { model.canPressShutter && !closing }

    private var showsAR: Bool {
        switch model.phase {
        case .metering, .station: false
        default: true
        }
    }

    private func close() {
        guard !closing, !model.isTakingPhoto else { return }
        closing = true
        Task {
            await model.close()
            store.update(model.project)
            dismiss()
        }
    }
}

struct CaptureHUD: View {
    @Bindable var model: CaptureModel
    var close: () -> Void

    var body: some View {
        GeometryReader { g in
            let wide = g.size.width > g.size.height
            ZStack {
                VStack(spacing: 8) {
                    topBar
                    hintArea
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.trailing, wide ? 104 : 0)
                .padding(.top, 8)

                if model.phase == .live, model.session.mode == .raw, model.lens == .tele { teleFrame }
                if model.session.preset.usesRing, model.phase == .live { crosshair }
                if model.phase == .resuming { resumeCard.padding(.top, model.captureResult == nil ? 0 : 44) }

                if wide {
                    HStack(spacing: 12) {
                        if model.phase == .resuming && model.resumeIsSlow {
                            Spacer()
                        } else {
                            HStack(alignment: .bottom, spacing: 12) {
                                map
                                Spacer(minLength: 0)
                                controls
                            }
                            .frame(maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, 14)
                        }
                        VStack(spacing: 20) { gallery; shutter; more }
                    }
                    .padding(.horizontal, 14)
                } else {
                    VStack(spacing: 10) {
                        Spacer()
                        map.frame(maxWidth: .infinity, alignment: .leading)
                        controls
                        HStack { gallery.frame(maxWidth: .infinity); shutter; more.frame(maxWidth: .infinity) }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
                }
                if case .failed(let text) = model.phase { failure(text) }
            }
        }
        .sheet(isPresented: $model.viewingOptions) { CaptureOptions(model: model).presentationDetents([.medium, .large]) }
        .sheet(isPresented: $model.viewingGallery) {
            PhotoGallery(session: model.session, folder: model.folder, coverage: model.coverage)
        }
        .sheet(isPresented: $model.viewingMap) { LiveMapView(model: model) }
    }

    // MARK: Oben

    private var topBar: some View {
        HStack(alignment: .top, spacing: 8) {
            Button("Schließen", systemImage: "xmark", action: close)
                .labelStyle(.iconOnly).font(.headline).foregroundStyle(.white)
                .frame(width: 44, height: 44).background(.black.opacity(0.55), in: .circle)
                .disabled(model.isTakingPhoto)
            if model.phase == .live { overlayPicker }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 6) {
                if let r = model.lock { exposure(r) }
                fovPill
            }
        }
    }

    private var overlayPicker: some View {
        Menu {
            Picker("Flächen im Sucher", selection: $model.overlayMode) {
                ForEach(OverlayMode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
            }
        } label: {
            HStack(spacing: 5) {
                if model.overlayMode == .off {
                    Image(systemName: "eye.slash")
                } else {
                    HStack(spacing: 2) {
                        Circle().fill(.red)
                        Circle().fill(.yellow)
                        if model.overlayMode == .all { Circle().fill(.green) }
                    }.frame(width: model.overlayMode == .all ? 25 : 16, height: 7)
                }
                Text(model.overlayMode.rawValue).font(.caption.bold()).lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10).frame(height: 34)
            .background(.black.opacity(0.65), in: .capsule)
            .frame(minHeight: 44)
        }
        .accessibilityLabel("Flächen im Sucher")
        .accessibilityValue(model.overlayMode.rawValue)
        .accessibilityHint("Lücken, alle Flächen oder keine Markierung zeigen")
    }

    private func exposure(_ r: LockRecord) -> some View {
        let last = model.session.photos.last
        let broken = last?.lens == model.lens && last?.flags.isDisjoint(with: [.exposureDiffers, .exposureUnknown]) == false
        let kelvin = Int((r.temperature / 50).rounded() * 50)
        return Pill(text: "\(Theme.shutter(r.time)) · ISO \(Int(r.iso.rounded())) · \(Theme.aperture(r.aperture)) · \(kelvin) K",
                    symbol: broken ? "lock.open.fill" : "slider.horizontal.3", color: broken ? .orange : .white)
            .accessibilityLabel("Zielwerte für Zeit \(Theme.shutter(r.time)), ISO \(Int(r.iso.rounded())), Blende \(Theme.aperture(r.aperture)), \(kelvin) Kelvin")
    }

    /// Haltung und Objektiv im Vergleich zur Empfehlung.
    private var fovPill: some View {
        let f = model.framing
        let holding: ImageOrientation = model.landscape ? .landscape : .portrait
        let ok = (f.orientation == nil || f.orientation == holding) && f.lens == model.lens
        let view = model.phase == .live && model.lens != .wide ? " · Sucher 1x" : ""
        return Pill(text: "\(model.lens.deviceTitle) \(holding.tag)\(view) · \(Int(model.horizontalFOV.rounded()))°",
                    symbol: ok ? "checkmark" : (model.landscape ? "rectangle" : "rectangle.portrait"), color: ok ? Theme.accent : .yellow)
    }

    // MARK: Hinweise

    @ViewBuilder private var hintArea: some View {
        if let step = model.captureStep {
            if model.automaticMode && model.session.mode == .raw {
                banner("Ruhig halten, bis der Sucher zurück ist", .info, detail: step)
            } else {
                banner(model.autoShoot ? "Auto · \(step)" : step, .info)
            }
        } else {
            if let result = model.captureResult { banner(result.text, result.level) }
            if let t = model.toast { banner(t.text, t.level) }
            guidance
        }
    }

    @ViewBuilder private var guidance: some View {
        switch model.phase {
        case .live:
            if model.autoShoot {
                banner("Auto · \(model.advice.hint.text)", model.advice.hint.level, progress: model.advice.progress)
            } else if model.automaticMode {
                banner(model.autoPaused ? "Automatik pausiert" : "Auf „Start“ tippen und langsam gehen", .info)
            } else if model.captureResult?.level != .problem {
                banner(model.advice.hint.text, model.advice.hint.level, progress: model.advice.progress)
            }
            if model.focusWarning {
                banner("Motiv außerhalb des festen Schärfebereichs – unter „Mehr“ neu scharfstellen", .warning)
            } else if model.toast == nil, !model.autoShoot, let t = framingHint {
                banner(t, .warning)
            }
        case .starting: banner("Umgebung wird erfasst – Telefon langsam bewegen", .info)
        case .handover: banner("Ruhig halten – RAW-Kamera startet", .info)
        case .station: banner(model.series ? "Weitere Fotos auslösen, dann „Weiter“" : "Noch kurz ruhig halten", .good)
        default: EmptyView()
        }
    }

    private var framingHint: String? {
        let f = model.framing
        if let o = f.orientation, (o == .landscape) != model.landscape { return "\(o == .landscape ? "Quer" : "Hochkant") halten – \(f.reason)" }
        guard f.lens != model.lens else { return nil }
        if model.session.mode == .walk { return "\(f.lens.deviceTitle) wäre hier besser – geht nur mit RAW" }
        return "\(f.lens.deviceTitle) empfohlen – \(f.reason)"
    }

    private func banner(_ text: String, _ level: HintLevel, progress: Double? = nil, detail: String? = nil) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: Theme.symbol(level))
                Text(text).multilineTextAlignment(.leading)
            }
            .font(.subheadline.weight(.semibold))
            if let detail { Text(detail).font(.caption).multilineTextAlignment(.center) }
            if let progress { ProgressView(value: min(max(progress, 0), 1)).tint(Theme.color(level)) }
        }
        .foregroundStyle(Theme.color(level))
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.black.opacity(0.6), in: .rect(cornerRadius: 14))
        .frame(maxWidth: 420)
    }

    // MARK: Karte

    private var map: some View {
        Button { model.viewingMap = true } label: {
            VStack(spacing: 5) {
                let area = model.surfaceArea
                HStack {
                    Label("Fläche", systemImage: "square.dashed")
                    Spacer()
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.caption2)
                }
                .font(.caption.weight(.medium))
                if area.total > 0 {
                    Text(AreaLabel.fraction(area))
                        .font(.subheadline.bold().monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.7)
                    AreaBar(area: area).frame(height: 6)
                    if area.atLimit {
                        Text("Karte voll").foregroundStyle(.yellow)
                    } else if area.missing > 0 {
                        Text(AreaLabel.format(area.missing) + " ohne Foto")
                    } else if area.weak > 0 {
                        Text("Weitere Fotos nötig").foregroundStyle(.yellow)
                    } else {
                        Text("Flächen bestätigt").foregroundStyle(Theme.accent)
                    }
                } else {
                    Text("Warte auf LiDAR …")
                }
                if let last = model.session.photos.last, last.segment == model.session.segment,
                   let result = last.overlap, result != .first {
                    Divider().overlay(Color.white.opacity(0.35))
                    Label(result.connected ? "Details erkannt" :
                          (result == .noMatch ? "Mehr Überlappung" : "Details unklar"),
                          systemImage: result.connected ? "photo.on.rectangle" : "exclamationmark.triangle")
                        .foregroundStyle(result.connected ? Color.white : .yellow)
                        .accessibilityLabel(result.title)
                }
            }
            .font(.caption.monospacedDigit())
            .frame(width: 158)
            .padding(8)
            .background(.black.opacity(0.65), in: .rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .disabled(model.phase != .live || model.busy)
        .accessibilityHint("Abdeckung und Fotopositionen vergrößern")
    }

    /// Das Live-Bild kommt von der Hauptkamera. Der Rahmen zeigt ungefähr, was das Teleobjektiv aufnimmt.
    private var teleFrame: some View {
        GeometryReader { g in
            let tall = g.size.height > g.size.width
            let long = max(max(g.size.width, g.size.height), min(g.size.width, g.size.height) * 4 / 3)
                * LensFOV.teleFrameScale
            RoundedRectangle(cornerRadius: 4).stroke(.white, lineWidth: 2)
                .frame(width: tall ? long * 0.75 : long, height: tall ? long : long * 0.75)
                .position(x: g.size.width / 2, y: g.size.height / 2)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var crosshair: some View {
        Image(systemName: "plus").font(.title2.weight(.light)).foregroundStyle(.white.opacity(0.8))
            .accessibilityHidden(true)

    }

    // MARK: Bedienung

    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { lenses; triggerPicker }
            VStack(spacing: 6) { lenses; triggerPicker }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .disabled(model.busy)
    }

    private var triggerPicker: some View {
        HStack(spacing: 2) {
            chip("Auto", on: model.automaticMode) { model.automaticMode = true }
            chip("Einzelbild", on: !model.automaticMode) { model.automaticMode = false }
        }
        .padding(3)
        .background(.black.opacity(0.7), in: .capsule)
        .overlay { Capsule().strokeBorder(.white.opacity(0.45)) }
        .disabled(model.phase != .live)
    }

    private var lenses: some View {
        HStack(spacing: 6) {
            if model.phase == .station && model.series {
                Button("Weiter", systemImage: "arrow.right") { model.leaveStation() }
                    .buttonStyle(.borderedProminent).foregroundStyle(.black).disabled(model.busy)
            } else if model.session.requires48, model.selectableLenses.count == 1 {
                Text("RAW 48 MP · \(model.lens.deviceTitle)")
                    .font(.subheadline.bold()).padding(.horizontal, 14).frame(minHeight: 38)
                    .background(.black.opacity(0.65), in: .capsule)
            } else {
                if !model.session.requires48 {
                    chip("Rundgang", on: model.session.mode == .walk) { model.setMode(.walk) }
                }
                ForEach(model.selectableLenses) { l in
                    chip(model.session.requires48 ? "48 MP \(l.deviceTitle)" : "RAW \(l.deviceTitle)",
                         on: model.session.mode == .raw && model.lens == l) { model.setRaw(l) }
                }
            }
        }
        .disabled(model.autoShoot || (model.phase != .live && model.phase != .station))
    }

    private func chip(_ text: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(.footnote.weight(.semibold)).lineLimit(1).fixedSize()
                .padding(.horizontal, 10).frame(minHeight: 38)
                .foregroundStyle(on ? .black : .white)
                .background(on ? Theme.accent : .black.opacity(0.55), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var shutter: some View {
        let ready = model.canPressShutter
        let running = model.autoShoot
        let title = running ? "Pause" : (model.autoPaused ? "Weiter" : "Start")
        let automatic = model.automaticMode
        let fill = running ? Color.orange : (automatic || model.advice.shouldShoot ? Theme.accent : .white)
        return Button { model.shutter() } label: {
            ZStack {
                Circle().stroke(.white, lineWidth: 4).frame(width: 76, height: 76)
                Circle().fill(fill).frame(width: 62, height: 62)
                // Auch beim Speichern bleibt die Pausentaste sichtbar und erreichbar.
                if model.busy && !running {
                    ProgressView().tint(.black)
                } else {
                    VStack(spacing: 2) {
                        Image(systemName: automatic ? (running ? "pause.fill" : "play.fill") : "camera.fill")
                            .font(.system(size: 17, weight: .bold))
                        Text(automatic ? title : "Foto").font(.caption.bold())
                            .lineLimit(1).minimumScaleFactor(0.65).frame(width: 50)
                    }
                    .foregroundStyle(.black)
                }
            }
            .contentShape(Circle())
            .opacity(ready || model.isTakingPhoto ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!ready)
        .accessibilityLabel(automatic ? "Automatische Aufnahme · \(title)" : "Foto aufnehmen")
    }

    private var gallery: some View {
        Button { model.viewingGallery = true } label: {
            GalleryButtonLabel(session: model.session, folder: model.folder)
        }
        .buttonStyle(.plain)
        .disabled(model.isTakingPhoto || model.session.photos.isEmpty)
    }

    private var more: some View {
        Button("Mehr", systemImage: "slider.horizontal.3") { model.viewingOptions = true }
            .labelStyle(.iconOnly).font(.title3).foregroundStyle(.white)
            .frame(width: 50, height: 50).background(.black.opacity(0.55), in: .circle)
            .disabled(model.isTakingPhoto)
    }

    // MARK: Zustände

    private var resumeCard: some View {
        VStack(spacing: 12) {
            if model.resumeIsSlow {
                if let u = model.resumeImage { Thumb(url: u).frame(width: 150, height: 150).clipShape(.rect(cornerRadius: 12)) }
                Text("Auf diese Stelle zielen").font(.headline)
                Text("Dann findet das Telefon seine Position wieder.").font(.subheadline).foregroundStyle(.secondary)
                Button("Neuen Abschnitt beginnen") { model.newSegment() }.buttonStyle(.bordered)
            } else {
                ProgressView()
                Text("Position wird gesucht").font(.headline)
                Text("Noch kurz ruhig halten").font(.subheadline)
            }
        }
        .multilineTextAlignment(.center)
        .padding(18)
        .background(.regularMaterial, in: .rect(cornerRadius: 18))
        .frame(maxWidth: 300)
    }

    private func failure(_ text: String) -> some View {
        ContentUnavailableView {
            Label("Kamera nicht bereit", systemImage: "exclamationmark.triangle")
        } description: { Text(text) } actions: { Button("Schließen", action: close).buttonStyle(.bordered) }
            .background(.black.opacity(0.85))
    }
}

struct CaptureOptions: View {
    @Bindable var model: CaptureModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Auslösen", selection: $model.automaticMode) {
                        Text("Auto").tag(true)
                        Text("Einzelbild").tag(false)
                    }
                    .pickerStyle(.segmented)
                    if model.session.mode == .raw {
                        Toggle("Serie am selben Standort", isOn: $model.series)
                    }
                } header: { Text("Auslösen") } footer: {
                    if model.automaticMode {
                        Text("Im Sucher auf „Start“ oder „Weiter“ tippen. Langsam gehen und beim Foto ruhig halten. Mit „Pause“ anhalten.")
                    } else if model.session.mode == .raw && model.series {
                        Text("Jedes Foto selbst auslösen. Nach der Serie auf „Weiter“ tippen.")
                    } else {
                        Text("Einmal tippen für ein Foto.")
                    }
                }
                .disabled(model.phase != .live || model.busy)
                Section {
                    Picker("Flächen im Sucher", selection: $model.overlayMode) {
                        ForEach(OverlayMode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
                    }.pickerStyle(.segmented)
                    Toggle("Fotos an ihrer Position zeigen", isOn: $model.showImages)
                    if model.session.preset.usesRing {
                        Button(model.session.ring == nil ? "Nur das Motiv markieren" : "Mitte neu setzen", systemImage: "scope") {
                            model.setCentre()
                            dismiss()
                        }
                        .disabled(model.phase != .live || model.busy)
                        if model.session.ring != nil {
                            Button("Alle Flächen anzeigen", systemImage: "square.dashed") {
                                model.showAllSurfaces()
                                dismiss()
                            }
                            .disabled(model.phase != .live || model.busy)
                        }
                    }
                } header: { Text("Anzeige im Raum") } footer: {
                    Text("Rot braucht ein erstes brauchbares Foto. Gelb braucht weitere Blickwinkel oder gemeinsame Bilddetails. Grün bestätigt beides. Die Farben bleiben im Sucher.")
                }
                Section {
                    if let r = model.lock {
                        LabeledContent("Belichtung", value: "\(Theme.shutter(r.time)) · ISO \(Int(r.iso.rounded())) · \(Theme.aperture(r.aperture))")
                        LabeledContent("Weißabgleich", value: "\(Int(r.temperature.rounded())) K")
                        LabeledContent("Fokus", value: focusText(r))
                    }
                    if model.session.mode == .raw { LabeledContent("Format", value: model.rawFormat.title) }
                    CurrentCameraButton(model: model)
                    SaveProfileButton(session: model.session)
                    Button("Neu scharfstellen", systemImage: "scope") { model.refocus(); dismiss() }
                    Button("Neu einmessen", systemImage: "sun.max") { model.remeter(); dismiss() }
                } header: { Text("Feste Einstellungen") } footer: {
                    Text("Änderungen gelten für das gewählte Objektiv. Frühere Fotos behalten ihre Werte. Neue Einstellungen bekommen einen eigenen Bilderordner.")
                    if let toast = model.toast { Text(toast.text).foregroundStyle(Theme.color(toast.level)) }
                }
                .disabled(model.phase != .live || model.busy)
                if let photo = model.session.activePhotos.last {
                    Section {
                        Button("Letztes Foto löschen", systemImage: "trash", role: .destructive) {
                            model.confirmingDeletion = true
                        }
                        .disabled(model.busy || model.phase != .live)
                        .confirmationDialog("Foto \(photo.number) endgültig löschen?",
                                            isPresented: $model.confirmingDeletion, titleVisibility: .visible) {
                            Button("Foto \(photo.number) löschen", role: .destructive) { model.undoLast() }
                            Button("Abbrechen", role: .cancel) {}
                        }
                    }
                }
                Section("Tipp für \(model.session.preset.title)") { Text(model.session.preset.guide).font(.callout) }
            }
            .cameraEditor(model, light: model.session.light)
            .navigationTitle("Mehr")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }.disabled(model.busy || model.editor != nil)
                }
            }
            .interactiveDismissDisabled(model.busy || model.editor != nil)
        }
    }

    private func focusText(_ r: LockRecord) -> String {
        guard r.lensPosition != nil else { return "beim nächsten Foto" }
        guard let f = r.focusDistance else { return "fest" }
        return "fest auf \(f.formatted(.number.precision(.fractionLength(1)))) m"
    }
}
