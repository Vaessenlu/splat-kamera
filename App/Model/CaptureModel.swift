@preconcurrency import ARKit
@preconcurrency import AVFoundation
import Observation
import RealityKit
import ScanCore
import SwiftUI

/// Steuert eine Aufnahmesitzung. Die Kamera gehört immer genau einem: ARKit (Rundgang, Orientierung)
/// oder der eigenen Kamerasitzung (Einmessen, RAW-Foto). Den Wechsel macht nur diese Klasse.
@MainActor @Observable final class CaptureModel {
    enum Phase: Equatable {
        case starting              // ARKit läuft an
        case metering              // eigene Kamera, Einmessen
        case live                  // ARKit läuft, bereit
        case handover              // Wechsel ARKit -> RAW-Kamera
        case station               // RAW-Kamera bereit
        case resuming              // ARKit sucht die Position wieder
        case failed(String)
    }

    // Zustand für die Oberfläche
    private(set) var phase = Phase.starting {
        didSet { if phase != .live { clearOverlay() } }
    }
    private(set) var session: ScanSession
    private(set) var busy = false
    private(set) var captureStep: String?
    private(set) var captureResult: Hint?
    private var captureLog: [String] = []
    var isTakingPhoto: Bool { captureStep != nil }
    var canPressShutter: Bool {
        (autoShoot && canUseShutter) || canShoot
    }

    private var canUseShutter: Bool {
        inForeground && !closed && editor == nil && !viewingMap && !viewingGallery && !viewingOptions && !confirmingDeletion
    }

    private var canShoot: Bool {
        guard canUseShutter && !busy else { return false }
        if phase == .station { return true }
        return phase == .live && (tracking == .normal || session.mode == .raw)
    }
    private(set) var advice = StepAdvice(hint: Hint("Kamera startet …", .info), step: 0.3, progress: 0, shouldShoot: false)
    private(set) var framing: FramingAdvice
    private(set) var depth: DepthSummary?
    private(set) var tracking = Tracking.unavailable
    private(set) var pose = Pose.identity
    private(set) var turns = 0
    private(set) var coverage = SurfaceCoverage()
    private(set) var surfaceArea = SurfaceArea()
    private(set) var mapSurface: [SurfaceCoverage.Patch] = []
    private(set) var editor: SettingsPreview?
    var viewingGallery = false { didSet { if viewingGallery { automatic.pause() } } }
    var viewingOptions = false { didSet { if viewingOptions { automatic.pause() } } }
    var confirmingDeletion = false
    var viewingMap = false {
        didSet {
            if viewingMap { automatic.pause() }
            mapSurface = viewingMap ? coverage.mapPoints(in: session.ring) : []
        }
    }
    private(set) var toast: Hint?
    private(set) var meterProgress: Double?
    private(set) var meterNotes: [ExposureNote] = []
    private(set) var resumeIsSlow = false
    private(set) var resumeImage: URL?
    private(set) var applied: AppliedExposure?
    private(set) var meteringGrey = false
    /// Warnung, wenn das Motiv länger außerhalb des festen Schärfebereichs liegt.
    private(set) var focusWarning = false

    /// Mehrere RAW-Fotos an einer Stelle, ohne nach jedem Foto zu ARKit zurückzukehren.
    var series = false {
        didSet { if series { automaticMode = false } }
    }
    // Auto ist vorgewählt. Erst der bewusste Druck auf Start gibt Fotos frei.
    var automaticMode = true {
        didSet {
            if automaticMode != oldValue { automatic.reset() }
            if automaticMode && series { series = false }
        }
    }
    private var automatic = AutomaticCapture()
    private var inForeground = true
    var autoShoot: Bool { automatic.running }
    var autoPaused: Bool { automatic.paused }

    var overlayMode = OverlayMode.all {
        didSet { updateOverlay() }
    }
    private(set) var hasVisibleSurface = false
    var showImages = false { didSet { redrawMarkers() } }

    let folder: URL
    let arView: ARView
    #if targetEnvironment(simulator)
    @ObservationIgnored private let arSession = ARSession() // ARView hat im Simulator keine Sitzung
    #else
    private var arSession: ARSession { arView.session }
    #endif
    let raw = RawCamera()
    @ObservationIgnored private let motion = MotionTracker()
    @ObservationIgnored private let markers: SceneMarkers
    @ObservationIgnored private var bridge: ARBridge?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    @ObservationIgnored private var lastInfo: FrameInfo?
    @ObservationIgnored private var lastGrid: DepthGrid?
    @ObservationIgnored private var lastGridPose = Pose.identity
    @ObservationIgnored private var lastGridTime: TimeInterval = 0
    @ObservationIgnored private var speed = 0.0
    @ObservationIgnored private var lastUI: TimeInterval = 0
    @ObservationIgnored private var lastMesh: TimeInterval = 0
    @ObservationIgnored private var meshBusy = false

    // Wiederaufnahme von ARKit nach einem RAW-Foto
    @ObservationIgnored private var stationMap: ARWorldMap?
    @ObservationIgnored private var resumeStart: TimeInterval = 0
    @ObservationIgnored private var resumeExpected: Pose?
    @ObservationIgnored private var stableFrames = 0
    @ObservationIgnored private var unanchored: [PhotoRecord] = []
    @ObservationIgnored private var stationShots = 0
    @ObservationIgnored private var stationTime = 0.0
    @ObservationIgnored private var stationSpeed = 0.0
    @ObservationIgnored private var stationTracked = false
    @ObservationIgnored private var pendingGrid: (DepthGrid, Pose)?
    @ObservationIgnored private var closed = false
    @ObservationIgnored private var coverageReady = false
    @ObservationIgnored private let localFeatures = LocalFeatures()
    @ObservationIgnored private var comparisonTask: Task<Void, Never>?
    @ObservationIgnored private var waitingForImage: [UUID: Set<SurfaceCoverage.Key>] = [:]
    @ObservationIgnored private var waitingForPosition: [UUID: PhotoComparison] = [:]
    @ObservationIgnored private var lastDepthTime: TimeInterval = 0
    @ObservationIgnored private var framingCandidate: (FramingAdvice, TimeInterval)?
    @ObservationIgnored private var focusSince: TimeInterval?
    @ObservationIgnored private var redraw: Task<Void, Never>?

    init(_ project: Project) {
        folder = project.folder
        var initial = project.session
        // Auch beim Fortsetzen älterer Projekte gilt die neue Vorgabe für kommende Fotos.
        if initial.only48 != false { initial.prefer48(available: RawCapability.fullSizeLenses) }
        session = initial
        coverage = SurfaceCoverage(preset: project.session.preset)
        framing = Advisor.framing(preset: initial.preset, depth: nil, fullSizeLens: initial.requires48 ? initial.activeLens : nil)
        #if targetEnvironment(simulator)
        arView = ARView(frame: .zero)
        #else
        arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        arView.renderOptions = [.disableMotionBlur, .disableDepthOfField, .disableHDR, .disableGroundingShadows, .disablePersonOcclusion]
        #endif
        markers = SceneMarkers(arView)
        bridge = ARBridge(onFrame: { [weak self] in self?.handle($0) },
                          onAnchors: { [weak self] in self?.handleAnchors($0) },
                          onFailure: { [weak self] in
                              self?.automatic.pause()
                              self?.phase = .failed($0)
                          })
        arSession.delegate = bridge
    }

    /// Nur für Bildschirmfotos im Simulator.
    func demo() {
        phase = .live
        tracking = .normal
        pose = Pose(position: Vec3(1.6, 1.4, -1.3), rotation: session.photos[27].pose.rotation)
        depth = DepthSummary(median: 2, near: 1.4, far: 4)
        framing = Advisor.framing(preset: session.preset, depth: depth, current: .wide, fullSizeLens: session.requires48 ? lens : nil)
        advice = Advisor.next(preset: session.preset, pose: pose, shots: session.photos.map(\.pose), depth: depth, sensor: sensor)
    }

    var project: Project { Project(folder: folder, session: session) }
    var lens: Lens { session.activeLens }
    var selectableLenses: [Lens] {
        guard session.requires48 else { return Lens.available }
        if session.preset == .scanSupplement, !session.photos.isEmpty { return [lens] }
        return RawCapability.fullSizeLenses
    }

    private var nextFormat: [Lens: RawFormat] = [:]
    var rawFormat: RawFormat {
        let desired = RawCapability.format(lens, only48: session.requires48)
        let verified = nextFormat[lens] ?? RawCapability.tested48(lens) ?? RawCapability.tested(lens)
        return RawCapturePlan(device: DeviceInfo.model, preferred: desired, verified: verified,
                              only48: session.requires48).first
    }
    var lock: LockRecord? { session.lock(lens) }
    var landscape: Bool { turns % 2 == 0 }

    /// Bildwinkel des aktiven Objektivs waagerecht in der aktuellen Haltung.
    var horizontalFOV: Double {
        let k = sensor
        return landscape ? k.fovWidth : k.fovHeight
    }

    private var sensor: Intrinsics {
        if session.mode == .walk, let s = lastInfo?.sensor { return s.scaled(toWidth: 4032, height: 3024) }
        let big = rawFormat.is48
        return LensFOV.intrinsics(lens, width: big ? 8064 : 4032, height: big ? 6048 : 3024)
    }

    // MARK: Ablauf

    func open() async {
        guard await RawCamera.requestAccess() else { phase = .failed(CameraError.noPermission.localizedDescription); return }
        guard ARWorldTrackingConfiguration.isSupported else { phase = .failed("ARKit wird auf diesem Gerät nicht unterstützt."); return }
        if session.requires48, !RawCapability.fullSizeLenses.contains(lens) {
            phase = .failed("Keine Kamera mit 48 MP verfügbar. Bitte den Kamerazugriff prüfen.")
            return
        }
        let stored = await DiskWriter.shared.loadCoverage(in: folder)
        guard !closed else { return }
        motion.start()
        if let stored, !session.activePhotos.isEmpty { coverage = stored }
        recountRing()
        coverage.reserveSpace(for: session.ring)
        surfaceArea = coverage.area(in: session.ring)
        coverageReady = true
        redrawMarkers()
        if session.lock(lens) == nil {
            busy = true
            await beginMetering()
            busy = false
        } else { startAR() }
    }

    /// Beim Verlassen: Karte sichern, damit die Positionen beim nächsten Öffnen wieder stimmen.
    func close() async {
        guard !closed else { return }
        closed = true
        automatic.pause()
        redraw?.cancel()
        // Ein bereits angenommener Auslöser muss bis zur Dateisicherung laufen.
        if !isTakingPhoto { work?.cancel() }
        await work?.value
        await comparisonTask?.value
        await editor?.stop()
        editor = nil
        await persist()
        arSession.pause()
        await raw.stop()
        motion.stop()
    }

    /// Karte, Abdeckung und Fotoliste sichern. Ohne Karte ließe sich das Projekt später nicht im selben Raum fortsetzen.
    private func persist() async {
        let part = session.segment
        var map = stationMap // gesetzt, solange ARKit für ein RAW-Foto pausiert
        if phase == .live, lastInfo?.tracking == .normal { map = (try? await arSession.currentWorldMap()) ?? map }
        if let map, part == session.segment, !session.activePhotos.isEmpty { try? await DiskWriter.shared.save(map, in: folder) }
        if coverageReady { try? await DiskWriter.shared.save(coverage, in: folder) }
        await save()
    }

    /// App geht in den Hintergrund: iOS kann sie dort jederzeit beenden.
    func resignActive() {
        inForeground = false
        automatic.pause()
        guard !closed else { return }
        let app = UIApplication.shared
        var id = UIBackgroundTaskIdentifier.invalid
        func end() {
            guard id != .invalid else { return }
            app.endBackgroundTask(id)
            id = .invalid
        }
        id = app.beginBackgroundTask { MainActor.assumeIsolated { end() } }
        let photo = isTakingPhoto ? work : nil
        Task {
            await photo?.value
            await comparisonTask?.value
            await persist()
            end()
        }
    }

    @discardableResult private func save() async -> Bool {
        do { try await DiskWriter.shared.save(session, in: folder); return true }
        catch {
            say("Projekt ließ sich nicht speichern. \(error.localizedDescription)", .problem)
            return false
        }
    }

    private func step(_ text: String) {
        captureStep = text
        captureLog.append(text)
    }

    private func finishCapture(_ text: String, _ level: HintLevel) {
        captureResult = Hint(text, level)
        captureLog.append(text)
    }

    func say(_ text: String, _ level: HintLevel) {
        toast = Hint(text, level)
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(level >= .warning ? 5 : 2.5))
            if !Task.isCancelled { self?.toast = nil }
        }
    }

    /// Führt genau eine Kameraaufgabe zur Zeit aus.
    private func run(_ job: @escaping @MainActor () async throws -> Void) {
        guard !busy, !closed, editor == nil else { return }
        busy = true
        work = Task {
            do { try await job() }
            catch is CancellationError {}
            catch { say(error.localizedDescription, .problem) }
            busy = false
            if phase == .live, session.mode == .walk, !session.photos.isEmpty, session.photos.count % 10 == 0 { await persist() }
        }
    }

    // MARK: ARKit

    private func startAR() {
        phase = .starting
        resumeExpected = nil
        // Ein bestehendes Projekt wird an seiner gespeicherten Karte wiedererkannt.
        if !session.activePhotos.isEmpty,
           let d = try? Data(contentsOf: folder.appending(path: Project.mapFile)),
           let map = try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: d) {
            stationMap = map
            relocalize()
        } else if !session.activePhotos.isEmpty {
            newSegment()
        } else {
            session.ring = nil
            coverage = SurfaceCoverage(preset: session.preset)
            surfaceArea = .init()
            markers.clear()
            runFresh()
        }
    }

    private func runFresh() {
        phase = .starting
        resumeStart = ProcessInfo.processInfo.systemUptime
        stableFrames = 0
        lastGrid = nil
        depth = nil
        arSession.run(ARBridge.configuration(), options: [.resetTracking, .removeExistingAnchors])
    }

    /// ARKit kennt seine Position nicht mehr, z. B. nach einem Anruf: Hinweis und Ausweg anbieten.
    private func lostPosition(_ time: TimeInterval) {
        automatic.pause()
        phase = .resuming
        resumeIsSlow = false
        resumeExpected = nil
        resumeImage = session.activePhotos.last.map { folder.appending(path: $0.thumbnail) }
        stableFrames = 0
        resumeStart = time
    }

    private func relocalize() {
        lastGrid = nil
        depth = nil
        phase = .resuming
        resumeIsSlow = false
        // Nach einer Serie das erste Foto der Stelle zeigen: Nur diese Richtung kennt die gesicherte Karte sicher.
        resumeImage = (unanchored.first ?? session.activePhotos.last).map { folder.appending(path: $0.thumbnail) }
        stableFrames = 0
        resumeStart = ProcessInfo.processInfo.systemUptime
        let c = ARBridge.configuration()
        if let map = stationMap {
            c.initialWorldMap = map
            arSession.run(c, options: [.resetTracking, .removeExistingAnchors])
        } else {
            arSession.run(c, options: [])
        }
    }

    /// Neues Koordinatensystem, wenn die alte Position nicht wiedergefunden wird.
    func newSegment() {
        automatic.reset()
        session.segment += 1
        session.ring = nil
        coverage = SurfaceCoverage(preset: session.preset)
        surfaceArea = .init()
        unanchored = []
        pendingGrid = nil
        motion.endBridge()
        stationMap = nil
        resumeExpected = nil
        waitingForImage = [:]
        waitingForPosition = [:]
        redraw?.cancel()
        markers.clear()
        runFresh()
        say("Neuer Abschnitt: Frühere Fotos bleiben erhalten, werden hier aber nicht mehr angezeigt.", .warning)
        Task {
            await DiskWriter.shared.removeMap(in: folder)
            await save()
        }
    }

    private func handle(_ i: FrameInfo) {
        guard !closed else { return }
        if let last = lastInfo, i.time > last.time {
            let v = (i.pose.position - last.pose.position).scanLength / (i.time - last.time)
            speed = speed * 0.8 + min(v, 5) * 0.2
        }
        lastInfo = i
        if let g = i.depth, i.tracking == .normal, i.time > resumeStart,
           phase == .live || phase == .starting || phase == .resuming {
            lastGrid = g
            lastGridPose = i.pose
            lastGridTime = i.time
            if let s = g.summary {
                depth = s
                lastDepthTime = i.time
            }
        }
        if i.time - lastDepthTime > 1, phase == .live { depth = nil } // Himmel, Glas oder zu weit weg

        switch phase {
        case .starting:
            guard i.time > resumeStart else { break } // Bilder von vor dem Neustart
            if i.tracking == .relocalizing { lostPosition(i.time); break }
            if i.tracking == .normal { stableFrames += 1 } else { stableFrames = 0 }
            if stableFrames >= 10 { becomeLive() }
        case .resuming:
            guard i.time > resumeStart else { break }
            if i.tracking == .normal { stableFrames += 1 } else { stableFrames = 0 }
            if stableFrames >= 10 {
                // Wer inzwischen weitergegangen ist, darf entsprechend weiter weg sein.
                if let e = resumeExpected, (e.position - i.pose.position).scanLength > 1.5 + 1.5 * (i.time - resumeStart) {
                    resumeIsSlow = true // Position unplausibel: Nutzer entscheiden lassen
                } else { becomeLive() }
            } else if i.time - resumeStart > 7 { resumeIsSlow = true }
        case .live:
            if i.tracking == .relocalizing, !busy { lostPosition(i.time) }
            else if let g = i.depth, i.tracking == .normal {
                coverage.addSeen(grid: g, pose: i.pose, in: session.ring)
                updateOverlay()
            }
        default: break
        }

        guard i.time - lastUI > 0.1 else { return }
        lastUI = i.time
        refresh(i)
    }

    private func becomeLive() {
        phase = .live
        resumeIsSlow = false
        resumeExpected = nil
        stationMap = nil
        if !unanchored.isEmpty { confirmRawPositions() }
        motion.endBridge()
        Task { await lockAR() }
    }

    /// Erst nach der Rückkehr zur Raumkarte dürfen RAW-Bilder eine Lücke schließen.
    private func confirmRawPositions() {
        let issue = RawPositionIssue.afterResume(predicted: motion.recentBridge?.pose, actual: lastInfo?.pose,
                                                  elapsed: (lastInfo?.time ?? resumeStart) - resumeStart,
                                                  distance: pendingGrid?.0.aimPoint.map { -$0.z })
        var warning: PhotoRecord?
        for (index, original) in unanchored.enumerated() {
            guard let i = session.photos.lastIndex(where: { $0.id == original.id }) else { continue }
            var photo = original.checkedPosition(issue)
            // Bei einem Ortsversatz erst ab der wiedergefundenen Position
            // weiterzählen. Ein Kartensprung ist kein Schritt des Fotografen.
            if index == 0, photo.rawPositionIssue != nil, let recovered = lastInfo?.pose {
                automatic.saved(at: recovered)
            }
            photo.overlap = session.photos[i].overlap
            session.photos[i] = photo
            if index == 0, let (grid, gridPose) = pendingGrid { countSurface(photo, grid: grid, gridPose: gridPose) }
            waitingForPosition.removeValue(forKey: photo.id)
            markers.show(photo, thumbnail: folder.appending(path: photo.thumbnail))
            addAnchor(photo)
            if warning == nil && (photo.rawPositionIssue != nil || photo.sharpness?.isBlurry == true) { warning = photo }
        }
        pendingGrid = nil
        unanchored = []
        recountRing()
        lastMesh = 0
        if let warning { qualityWarning(warning) }
        Task { await save() }
    }

    private func qualityWarning(_ photo: PhotoRecord) {
        let blurred = photo.sharpness?.isBlurry == true
        if let issue = photo.rawPositionIssue {
            let reason = blurred ? "Unschärfe und unsicherer Standort" : issue.title
            say("Foto \(photo.number) · \(reason). Bitte wiederholen.", .warning)
        } else if let check = photo.sharpness, blurred {
            say("Foto \(photo.number) · \(check.title). Bitte wiederholen.", .warning)
        }
    }

    private func clearOverlay() {
        markers.showCoverage(nil)
        hasVisibleSurface = false
    }

    private func updateOverlay() {
        guard phase == .live, overlayMode != .off, let grid = alignedGrid, let info = lastInfo else { clearOverlay(); return }
        let tiles = coverage.tiles(grid: grid, pose: lastGridPose, camera: info.pose, in: session.ring, mode: overlayMode)
        hasVisibleSurface = !tiles.isEmpty
        markers.showCoverage(tiles.isEmpty ? nil : SceneMarkers.coverageMesh(tiles))
    }

    private func refresh(_ i: FrameInfo) {
        pose = i.pose
        tracking = i.tracking
        if let t = i.pose.uprightClockwiseTurns { turns = t }
        guard phase == .live else { return }
        if hasVisibleSurface && alignedGrid == nil { clearOverlay() }
        updateFraming(i.time)
        markers.updateVisibility(camera: i.pose.position)
        if i.tracking == .unavailable || i.tracking == .relocalizing {
            advice = StepAdvice(hint: Hint("Position wird gesucht", .warning), step: advice.step, progress: 0, shouldShoot: false)
        } else if case .limited(let text) = i.tracking {
            advice = StepAdvice(hint: Hint(text, .warning), step: advice.step, progress: 0, shouldShoot: false)
        } else if !autoShoot {
            advice = Advisor.next(preset: session.preset, pose: i.pose, shots: session.activePhotos.filter(\.countsForCoverage).map(\.pose), depth: depth, sensor: sensor)
        }
        if !meshBusy, i.time - lastMesh > 1 {
            lastMesh = i.time
            meshBusy = true
            let c = coverage
            let ring = session.ring, segment = session.segment, map = viewingMap
            Task {
                defer { meshBusy = false }
                let (summary, points) = await Task.detached(priority: .utility) {
                    (c.area(in: ring), map ? c.mapPoints(in: ring) : nil)
                }.value
                guard !closed, segment == session.segment, ring?.centre == session.ring?.centre else { return }
                surfaceArea = summary
                if viewingMap, let points { mapSurface = points }
            }
        }
        guard autoShoot, !busy, !closed, inForeground else { return }
        guard let sample = automaticSample(i) else {
            automatic.pause()
            say("Automatik pausiert. Bitte Licht neu einmessen.", .warning)
            return
        }
        let next = automatic.next(sample)
        if i.tracking == .normal { advice = next }
        guard next.shouldShoot else { return }
        guard canShoot else { automatic.waitForNewSample(); return }
        let space = DeviceInfo.freeGigabytes
        guard space == 0 || space >= 0.5 else {
            automatic.pause()
            say("Automatik pausiert. Weniger als 500 MB frei.", .warning)
            return
        }
        takePhoto(automatically: true)
    }

    private func automaticSample(_ i: FrameInfo) -> AutomaticCapture.Sample? {
        guard let r = lock else { return nil }
        let centre = session.preset.usesRing ? alignedGrid?.aimPoint.map { -$0.z } : nil
        return AutomaticCapture.Sample(time: i.time, age: ProcessInfo.processInfo.systemUptime - i.time,
                                       pose: i.pose, tracking: i.tracking == .normal, mapReady: i.mapReady,
                                       speed: speed, blur: blurNow(time: r.time), focused: !focusMiss(r),
                                       raw: session.mode == .raw, distance: centre ?? depth?.median,
                                       near: depth?.near, sensor: sensor, preset: session.preset)
    }

    /// Empfehlungen erst wechseln, wenn sie 1,5 Sekunden stabil sind. Sonst springen sie beim Schwenken hin und her.
    private func updateFraming(_ time: TimeInterval) {
        let f = Advisor.framing(preset: session.preset, depth: depth, longFOV: LensFOV.all, current: session.activePhotos.last?.lens,
                                fullSizeLens: session.requires48 ? lens : nil)
        if f == framing { framingCandidate = nil }
        else if framingCandidate?.0 != f { framingCandidate = (f, time) }
        else if let c = framingCandidate, time - c.1 > 1.5 {
            framing = f
            framingCandidate = nil
        }
        let miss = lock.map(focusMiss) ?? false
        if miss == focusWarning { focusSince = nil }
        else if let s = focusSince { if time - s > 1.5 { focusWarning = miss; focusSince = nil } }
        else { focusSince = time }
    }

    /// ARKit verfeinert seine Karte laufend; die Fotopositionen wandern mit.
    private func handleAnchors(_ list: [(UUID, Pose)]) {
        for (id, p) in list {
            guard let i = session.photos.firstIndex(where: { $0.id == id }) else { continue }
            session.photos[i].pose = p
            markers.move(id, to: p)
        }
        recountRing()
    }

    private func addAnchor(_ p: PhotoRecord) {
        arSession.add(anchor: ARAnchor(name: ARBridge.anchorPrefix + p.id.uuidString, transform: p.pose.matrix))
    }

    private func lockAR() async {
        guard phase == .live, let r = session.lock(.wide), let d = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera else { return }
        applied = nil // schlägt es fehl, versucht es das nächste Foto noch einmal
        do {
            let a = try await CameraLock.apply(r, to: d, plainFallback: true)
            if phase == .live { applied = a }
        } catch {
            if phase == .live { say("ARKit-Kamera nicht festgesetzt: \(error.localizedDescription)", .warning) }
        }
    }

    private func redrawMarkers() {
        redraw?.cancel()
        markers.clear()
        markers.showImages = false
        for p in session.activePhotos { markers.show(p, thumbnail: nil) }
        markers.showImages = showImages
        if let c = session.ring?.centre { markers.setCentre(c) }
        guard showImages else { return }
        // Bilder nach und nach laden, sonst steht die App bei vielen Fotos still.
        let ids = session.activePhotos.reversed().map(\.id)
        redraw = Task {
            for id in ids {
                if Task.isCancelled { return }
                if let p = session.activePhotos.first(where: { $0.id == id }) { markers.show(p, thumbnail: folder.appending(path: p.thumbnail)) }
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }

    // MARK: Einmessen

    func beginMetering() async {
        automatic.pause()
        let arWasRunning = phase == .live
        if arWasRunning { stationMap = lastInfo?.mapReady == true ? try? await arSession.currentWorldMap() : nil }
        guard !closed else { return }
        arSession.pause()
        phase = .metering
        meterNotes = []
        applied = nil
        do {
            if arWasRunning { try await Task.sleep(for: .milliseconds(150)) }
            try await raw.start(lens)
            try await raw.startMetering()
        } catch is CancellationError {
        } catch { phase = .failed(error.localizedDescription) }
    }

    func remeter() { run { [self] in await beginMetering() } }

    /// Fünf Sekunden schwenken, dann stehen Zeit, ISO, Blende und Weißabgleich für das ganze Projekt fest.
    func measure(light: LightKind, greyCard: Bool) {
        run { [self] in
            session.light = light
            meteringGrey = greyCard
            var meter = ExposureMeter()
            var kelvin: [Double] = [], tint: [Double] = []
            let ticks = greyCard ? 15 : 50
            for i in 0..<ticks {
                meterProgress = Double(i) / Double(ticks)
                try await Task.sleep(for: .milliseconds(100))
                guard let s = await raw.meter(greyCard: greyCard), s.steady || i > ticks / 2 else { continue }
                meter.add(time: s.time, iso: s.iso, aperture: s.aperture, offsetEV: s.offsetEV)
                kelvin.append(s.temperature)
                tint.append(s.tint)
            }
            meterProgress = nil
            guard kelvin.count >= 3, let measured = meter.chosen else { throw CameraError.notSettled }
            let k = kelvin.sorted()[kelvin.count / 2], t = tint.sorted()[tint.count / 2]
            // Die Graukarte liefert nur die Farbe; die Helligkeit bleibt, wenn sie schon gemessen ist.
            let product = greyCard ? (session.sceneExposure ?? measured) : measured
            let spread = greyCard ? (session.contrastEV ?? 0) : meter.spreadEV
            var prepared = session
            prepared.sceneExposure = product
            prepared.contrastEV = spread
            for l in Lens.available {
                let old = session.reference(l)
                var (r, notes) = try CameraLock.plan(lens: l, product: product, light: light, spreadEV: spread, temperature: k, tint: t, previous: old)
                r.lensPosition = old?.lensPosition
                r.focusDistance = old?.focusDistance
                prepared.setReference(r, for: l)
                let edits = prepared.adjustments(l)
                prepared.setAdjustedLock(try CameraLock.adjusted(r, for: l, with: edits), for: l)
                if l == lens { meterNotes = edits.isEmpty ? notes : [] }
            }
            session = prepared
            await save()
            guard let r = lock else { throw CameraError.setup }
            applied = nil
            applied = try await raw.apply(r)
        }
    }

    func finishMetering() {
        run { [self] in
            await raw.stop()
            try await Task.sleep(for: .milliseconds(150))
            guard !closed else { return }
            if lastInfo != nil, !session.activePhotos.isEmpty { // ARKit lief schon: an derselben Stelle weitermachen
                resumeExpected = nil
                relocalize()
            } else { startAR() }
        }
    }

    // MARK: Einstellungen während der Aufnahme

    /// Beim erneuten Einmessen existieren noch alte Werte. Für die
    /// Vorschau erst wieder verwenden, wenn die Messung abgeschlossen ist.
    var previewReference: LockRecord? {
        phase == .metering && applied == nil ? nil : session.reference(lens)
    }

    /// Die Vorschau verwendet das physische Objektiv, auch für 0,5x und
    /// Tele. Währenddessen dürfen weder ARKit noch die Messkamera laufen.
    func beginPreview() {
        automatic.pause()
        guard phase == .live || phase == .metering else { return }
        run { [self] in
            if phase == .live {
                phase = .handover
                stationMap = try? await arSession.currentWorldMap()
                guard !closed else { return }
                arSession.pause()
            } else {
                await raw.stop()
            }
            try await Task.sleep(for: .milliseconds(150))
            guard !closed else { return }
            if phase == .handover, !viewingOptions {
                resumeExpected = nil
                relocalize()
                return
            }
            editor = SettingsPreview()
        }
    }

    /// Abbrechen lässt die Messung und die gespeicherten Werte unverändert.
    func finishPreview(_ edits: ManualAdjustments?) {
        guard let preview = editor, !busy, !closed else { return }
        editor = nil
        run { [self] in
            await preview.stop()
            try await Task.sleep(for: .milliseconds(150))
            guard !closed else { return }
            if let edits {
                do { try await storeAdjustments(edits) }
                catch { say(error.localizedDescription, .problem) }
            }
            if phase == .metering {
                let restore = applied != nil
                applied = nil
                do {
                    try await raw.start(lens)
                    if restore, let lock { applied = try await raw.apply(lock) }
                    else { try await raw.startMetering() }
                } catch { phase = .failed(error.localizedDescription) }
            } else if phase == .handover {
                viewingOptions = false
                resumeExpected = nil
                applied = nil
                relocalize()
            }
        }
    }

    private func storeAdjustments(_ edits: ManualAdjustments) async throws {
        if let base = previewReference {
            let updated = try CameraLock.adjusted(base, for: lens, with: edits)
            session.remember(edits, for: lens)
            session.setAdjustedLock(updated, for: lens)
            meterNotes = []
        } else {
            session.remember(edits, for: lens)
            say("Deine Werte werden beim Einmessen übernommen.", .info)
        }
        await save()
    }

    func setMode(_ m: CaptureMode) {
        guard phase == .live, !busy else { return }
        guard !session.requires48 || m == .raw else { return }
        session.mode = m
        automatic.reset()
        if m == .walk { series = false }
        Task { await save() }
    }

    func setRaw(_ l: Lens) {
        guard phase == .live, !busy else { return }
        guard selectableLenses.contains(l) else { return }
        session.lens = l
        setMode(.raw)
        if let r = session.lock(l), r.time > l.daylightShutter * 6 { say("\(l.deviceTitle) bei diesem Licht: abstützen oder Stativ benutzen", .warning) }
    }

    /// Beim nächsten Foto neu scharfstellen.
    func refocus() {
        guard lock != nil, !busy else { return }
        var edits = session.adjustments(lens)
        edits.lensPosition = nil
        edits.refocus = true
        run { [self] in
            try await storeAdjustments(edits)
            if lens == .wide { await lockAR() }
        }
    }

    /// Autofokus ist eine einmalige Aktion. Spätere Änderungen, etwa an ISO,
    /// dürfen denselben Fokus nicht unbemerkt erneut auslösen.
    private func adoptFocus(_ r: LockRecord, for lens: Lens) {
        var edits = session.adjustments(lens)
        var base = session.reference(lens) ?? r
        base.lensPosition = r.lensPosition
        base.focusDistance = r.focusDistance
        session.setReference(base, for: lens)
        edits.refocus = false
        session.remember(edits, for: lens)
        session.setLock(r, for: lens)
    }

    private var alignedGrid: DepthGrid? {
        guard let i = lastInfo, i.tracking == .normal,
              DepthGrid.isAligned(from: lastGridPose, to: i.pose, age: i.time - lastGridTime) else { return nil }
        return lastGrid
    }

    func showAllSurfaces() {
        guard phase == .live, !busy else { return }
        session.ring = nil
        markers.setCentre(nil)
        surfaceArea = coverage.area(in: nil)
        lastMesh = 0
        updateOverlay()
        Task { await save() }
    }

    func setCentre() {
        guard phase == .live, !busy, let grid = alignedGrid, let target = grid.aimPoint else {
            say("LiDAR erkennt die Mitte noch nicht. Ruhig auf das Motiv zielen.", .warning)
            return
        }
        var ring = RingCoverage(preset: session.preset, camera: lastGridPose, aimPoint: target)
        guard coverage.selectTarget(grid: grid, pose: lastGridPose, ring: ring) else {
            say("Motiv nicht klar erkennbar. Näher heran und auf die Mitte zielen.", .warning)
            return
        }
        ring.recount(session.activePhotos)
        session.ring = ring
        coverage.reserveSpace(for: ring)
        markers.setCentre(ring.centre)
        updateOverlay()
        surfaceArea = coverage.area(in: ring)
        lastMesh = 0
        say("Mitte gesetzt. Rot braucht Fotos, Gelb weitere Blickwinkel.", .good)
        Task { await save() }
    }

    private func recountRing() {
        guard var ring = session.ring else { return }
        ring.recount(session.activePhotos)
        if ring != session.ring { session.ring = ring }
    }

    // MARK: Auslösen

    /// Nächste Nummer, deren Dateien es noch nicht gibt. Schützt Fotos auch nach einem Absturz vor dem Überschreiben.
    private func freeNumber(_ file: (String) -> String) -> (Int, String) {
        while true {
            let name = String(format: "%04d", session.nextNumber)
            if ![file(name), "vorschau/\(name).jpg"].contains(where: { FileManager.default.fileExists(atPath: folder.appending(path: $0).path) }) {
                return (session.nextNumber, name)
            }
            session.nextNumber += 1
        }
    }

    /// Bildschirm und Hardware schalten dieselbe Automatik. Eine Pause
    /// unterbricht nie das Speichern einer bereits ausgelösten Aufnahme.
    func shutter() {
        guard canPressShutter else { return }
        if autoShoot {
            automatic.pause()
        } else if automaticMode {
            captureResult = nil
            toast = nil
            automatic.start(from: session.activePhotos.last?.pose)
            advice = StepAdvice(hint: Hint("Kurz ruhig halten", .info), step: 0, progress: 0, shouldShoot: false)
        } else {
            takePhoto(automatically: false)
        }
    }

    private enum AutoStop: Error { case paused, moved }

    private func checkAutomatic(_ enabled: Bool) throws {
        if enabled && (!autoShoot || !inForeground || closed || UIApplication.shared.applicationState != .active) {
            throw AutoStop.paused
        }
    }

    private func takePhoto(automatically: Bool) {
        guard canShoot else { return }
        guard !session.requires48 || (session.mode == .raw && rawFormat.is48 && RawCapability.fullSizeLenses.contains(lens)) else {
            automatic.pause()
            captureResult = Hint("Kein Foto. Für diese Aufnahme sind 48 MP erforderlich.", .problem)
            return
        }
        // Eine unvollständige Raumkarte entwertet den Standort, nie den Auslöser.
        captureLog = [Date().ISO8601Format(), session.mode.rawValue, lens.deviceTitle]
        captureLog.append(automatically ? "Auto" : "Einzelbild")
        captureResult = nil
        toast = nil
        step("Foto wird aufgenommen …")
        run { [self] in
            defer { captureStep = nil }
            do {
                try checkAutomatic(automatically)
                if session.mode == .walk { try await shootWalk(automatically: automatically) }
                else { try await shootRaw(automatically: automatically) }
            } catch AutoStop.paused {
                automatic.pause()
                captureLog.append("Vor dem Auslösen pausiert")
            } catch AutoStop.moved {
                automatic.waitForNewSample()
                captureLog.append("Standort oder Bewegung geändert")
                if autoShoot { say("Kurz ruhig halten", .warning) }
            } catch {
                automatic.pause()
                let stage = captureStep ?? "Aufnahme"
                let reason = error as NSError
                captureLog.append("\(reason.domain) \(reason.code)")
                finishCapture("Kein Foto gespeichert. \(stage) \(error.localizedDescription)", .problem)
            }
            await DiskWriter.shared.logCapture(captureLog, in: folder)
        }
    }

    private func blurNow(time: Double) -> Double {
        Blur.pixels(rate: motion.rate, speed: phase == .station ? 0 : speed, nearDepth: depth?.near ?? 1, time: time, intrinsics: sensor)
    }

    /// Wartet auf einen ruhigen Moment und liefert die erwartete Verwacklung in Pixeln.
    private func waitUntilStill(time: Double, limit: Duration) async throws -> Double {
        let allowed = Blur.allowed(for: sensor)
        let start = ContinuousClock.now
        var calm = 0, worst = 0.0
        while ContinuousClock.now - start < limit {
            let b = blurNow(time: time)
            if b <= allowed { calm += 1; worst = max(worst, b) } else { calm = 0; worst = 0 }
            if calm >= 5 { return worst }
            try await Task.sleep(for: .milliseconds(20))
        }
        return blurNow(time: time)
    }

    private func shootWalk(automatically: Bool) async throws {
        guard var r = session.lock(.wide), let d = ARWorldTrackingConfiguration.configurableCaptureDeviceForPrimaryCamera
        else { throw CameraError.setup }
        if r.lensPosition == nil {
            r.lensPosition = try await CameraLock.focusOnce(d)
            r.focusDistance = depth?.median
            adoptFocus(r, for: .wide)
            applied = try await CameraLock.apply(r, to: d, plainFallback: true)
        }
        if applied == nil { applied = try await CameraLock.apply(r, to: d, plainFallback: true) }
        let blur = try await waitUntilStill(time: r.time, limit: .seconds(1.5))
        guard let settings = arSession.configuration?.videoFormat.defaultPhotoSettings else { throw CameraError.setup }
        settings.photoQualityPrioritization = .speed // alles andere darf die feste Belichtung überschreiben
        let before = (grid: alignedGrid, pose: lastGridPose, time: lastGridTime)
        try checkAutomatic(automatically)
        if automatically, !readyAfterPreparation { throw AutoStop.moved }
        let frame = try await arSession.captureHighResolutionFrame(using: settings)
        // Maßgeblich ist die Pose des gelieferten Bildes, nicht die beim Tippen.
        let shotPose = Pose(frame.camera.transform)
        let own = ARBridge.depthGrid(frame, stride: 4)
        let fallback = DepthGrid.isAligned(from: before.pose, to: shotPose, age: frame.timestamp - before.time) ? before.grid : nil
        let shotDepth = (own ?? fallback)?.summary ?? depth
        let t = shotPose.uprightClockwiseTurns ?? turns
        let k = Intrinsics(frame.camera).scaled(toWidth: CVPixelBufferGetWidth(frame.capturedImage), height: CVPixelBufferGetHeight(frame.capturedImage))
        let exif = frame.exifData
        let time = (exif[kCGImagePropertyExifExposureTime as String] as? NSNumber)?.doubleValue
        let iso = (exif[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber])?.first?.doubleValue
        let aperture = (exif[kCGImagePropertyExifFNumber as String] as? NSNumber)?.doubleValue
        let exifData = try? PropertyListSerialization.data(fromPropertyList: exif, format: .binary, options: 0)
        let limited = frame.camera.trackingState != .normal

        let group = PhotoRecord.groupName(mode: .walk, format: nil, lens: .wide, orientation: t % 2 == 0 ? .landscape : .portrait, generation: r.generation, device: DeviceInfo.model)
        let (number, name) = freeNumber { "bilder/\(group)/\($0).jpg" }
        var flags: Set<PhotoFlag> = []
        if let flag = r.exposureFlag(time: time, iso: iso, aperture: aperture, mode: .walk) { flags.insert(flag) }
        if k.width < 4000 { flags.insert(.smallerThanWanted) }
        if blur > Blur.allowed(for: sensor) * 1.5 { flags.insert(.blurRisk) }
        if limited { flags.insert(.trackingLimited) }
        if focusMiss(r) { flags.insert(.outOfFocusRange) }

        var record = PhotoRecord(number: number, file: "bilder/\(group)/\(name).jpg", thumbnail: "vorschau/\(name).jpg", date: Date(), mode: .walk,
                                 rawFormat: nil, lens: .wide, group: group, pose: shotPose, poseIsExact: !limited, positionSigma: limited ? 0.2 : 0.03,
                                 segment: session.segment, intrinsics: k, clockwiseTurns: t, pixelsUpright: true, lock: r,
                                 time: time, iso: iso, aperture: aperture, depth: shotDepth, blurPixels: blur, flags: flags)
        let url = folder.appending(path: record.file)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        step("JPG speichern …")
        let thumb = try await ImageFiles.writeUprightJPEG(PixelBox(buffer: frame.capturedImage), turns: t, exif: exifData, to: url)
        record.checkSharpness(await PhotoSharpness.check(jpeg: url, preview: thumb))
        await commit(record, thumbnail: thumb, grid: own ?? fallback, gridPose: own == nil ? before.pose : shotPose)
        addAnchor(record)
        qualityWarning(record)
        if autoShoot && !record.countsForCoverage {
            automatic.pause()
            say("Automatik pausiert. Foto \(record.number) bitte prüfen und wiederholen.", .warning)
        }
    }

    private func focusMiss(_ r: LockRecord) -> Bool {
        guard let f = r.focusDistance, let z = depth?.median else { return false }
        return !ApertureChoice.sharpRange(focus: f, aperture: r.aperture, lens: lens, circle: session.mode == .walk ? 4 : 3).contains(z)
    }

    private var readyAfterPreparation: Bool {
        guard let i = lastInfo, let current = automaticSample(i) else { return false }
        return automatic.allowsHandover(current)
    }

    private func shootRaw(automatically: Bool) async throws {
        if phase == .live { try await enterStation(automatically: automatically) }
        guard phase == .station else { throw CameraError.setup }
        do {
            try await shootStation(automatically: automatically)
        } catch {
            if !series { leaveStation() }
            throw error
        }
        if !series { leaveStation() }
    }

    /// ARKit anhalten, RAW-Kamera starten, feste Werte setzen.
    private func enterStation(automatically: Bool) async throws {
        guard session.lock(lens) != nil else { throw CameraError.setup }
        phase = .handover
        stationShots = 0
        step("Kamera vorbereiten …")
        // Erst die Karte sichern, dann anhalten: So findet ARKit danach schnell zurück.
        stationMap = lastInfo?.mapReady == true ? try? await arSession.currentWorldMap() : nil
        if automatically {
            do {
                try checkAutomatic(true)
                guard readyAfterPreparation else { throw AutoStop.moved }
            } catch {
                stationMap = nil
                if phase == .handover { phase = .live }
                throw error
            }
        }
        let start = lastInfo?.pose ?? pose
        stationTime = lastInfo?.time ?? 0
        stationTracked = lastInfo?.tracking == .normal
        stationSpeed = speed
        pendingGrid = alignedGrid.map { ($0, lastGridPose) }
        motion.beginBridge(at: start)
        resumeExpected = start
        arSession.pause()
        do {
            try await Task.sleep(for: .milliseconds(150)) // ARKit braucht einen Moment, bis die Kamera frei ist
            try checkAutomatic(automatically)
            try await raw.start(lens)
            guard var r = session.lock(lens) else { throw CameraError.setup }
            applied = nil
            if r.lensPosition == nil {
                step("Scharfstellen …")
                r.lensPosition = try await raw.focusOnce()
                r.focusDistance = depth?.median
                adoptFocus(r, for: lens)
            }
            // Erst den Fokus bestimmen, dann alle Werte zusammen genau einmal setzen.
            step("Kamerawerte einstellen …")
            applied = try await raw.apply(r)
            phase = .station
            if let map = stationMap, session.photos.count % 5 == 0 {
                let folder = folder
                Task { try? await DiskWriter.shared.save(map, in: folder) }
            }
        } catch {
            leaveStation()
            throw error
        }
    }

    private func shootStation(automatically: Bool) async throws {
        guard let r = session.lock(lens), applied != nil else { throw CameraError.setup }
        let desired = rawFormat
        step("Kurz ruhig halten …")
        let blur = try await waitUntilStill(time: r.time, limit: .milliseconds(500))
        try checkAutomatic(automatically)
        if automatically && !(0...Blur.allowed(for: sensor)).contains(blur) { throw AutoStop.moved }
        let t = motion.uprightTurns ?? turns
        turns = t
        let (capture, format) = try await RawCapturePlan.capture(first: desired, retryIf: { error in
            guard !self.closed, !automatically || self.autoShoot, UIApplication.shared.applicationState == .active else { return false }
            if let camera = error as? CameraError {
                switch camera {
                case .noData, .rejected: return true
                default: return false
                }
            }
            return (error as NSError).domain == AVFoundationErrorDomain
        }) { [self] format in
            try checkAutomatic(automatically)
            let retry = format != desired
            step(retry ? "Zweiter Versuch mit 48 MP …" : "Foto aufnehmen …")
            captureLog.append(format.rawValue)
            let sample = motion.recentBridge
            let elapsed = ProcessInfo.processInfo.systemUptime - stationTime
            do {
                let shot = try await raw.shoot(format, clockwiseTurns: t)
                return (shot, sample, elapsed)
            } catch {
                let e = error as NSError
                captureLog.append("\(e.domain) \(e.code) \(error.localizedDescription)")
                throw error
            }
        }
        let (shot, motionSample, elapsed) = capture
        captureLog.append("\(shot.width)×\(shot.height) · \(shot.data.count) Bytes")
        let b = motionSample ?? GyroBridge(start: resumeExpected ?? pose)
        let issue = RawPositionIssue.atCapture(hasMap: stationMap != nil, trackingOK: stationTracked,
                                                speed: stationSpeed, elapsed: elapsed,
                                                turnedDegrees: b.turnedDegrees, inSeries: stationShots > 0, motionOK: motionSample != nil)
        step("DNG speichern …")
        guard RawFormat.accepts(width: shot.width, height: shot.height, only48: session.requires48) else {
            // Das Original bleibt erhalten. Keine Nummer, Position oder Fläche für dieses Foto vergeben.
            let file = "Abweichungen/\(UUID().uuidString).dng"
            try await DiskWriter.shared.writeOriginal(shot.data, to: folder.appending(path: file))
            let size = shot.width > 0 && shot.height > 0 ? "\(shot.width) × \(shot.height)" : "Größe unbekannt"
            if session.requires48 { nextFormat[lens] = RawCapturePlan.alternative(to: format) }
            series = false
            automatic.pause()
            finishCapture("Separat gespeichert · \(size). Keine 48 MP bestätigt. Bitte erneut auslösen.", .warning)
            return
        }
        if session.requires48 { nextFormat[lens] = format }
        stationShots += 1

        let group = PhotoRecord.groupName(mode: .raw, format: shot.is48 ? format : .bayer12, lens: lens,
                                          orientation: t % 2 == 0 ? .landscape : .portrait, generation: r.generation, device: DeviceInfo.model)
        let (number, name) = freeNumber { "raw/\(group)/\($0).dng" }
        try await DiskWriter.shared.writeOriginal(shot.data, to: folder.appending(path: "raw/\(group)/\(name).dng"))
        step("Foto ins Projekt eintragen …")
        var flags: Set<PhotoFlag> = []
        if let flag = r.exposureFlag(time: shot.time, iso: shot.iso, aperture: shot.aperture, mode: .raw) { flags.insert(flag) }
        if format.is48 && !shot.is48 { flags.insert(.smallerThanWanted) }
        if blur > Blur.allowed(for: sensor) * 1.5 { flags.insert(.blurRisk) }
        if stationShots == 1 && focusMiss(r) { flags.insert(.outOfFocusRange) }
        let k = await raw.intrinsics(width: shot.width, height: shot.height, corrected: format != .bayer12)
            ?? Intrinsics(width: shot.width, height: shot.height, focal35mm: lens.nominalFocal35(on: DeviceInfo.model))
        let first = stationShots == 1
        var record = PhotoRecord(number: number, file: "raw/\(group)/\(name).dng", thumbnail: "vorschau/\(name).jpg", date: Date(), mode: .raw,
                                 rawFormat: format, lens: lens, group: group, pose: b.pose, poseIsExact: false,
                                 positionSigma: first ? 0.06 : 0.3, segment: session.segment, intrinsics: k, clockwiseTurns: t, pixelsUpright: false,
                                 lock: r, time: shot.time, iso: shot.iso, aperture: shot.aperture, depth: first ? depth : nil,
                                 blurPixels: blur, flags: flags)
        record.rawPositionIssue = issue
        record.checkSharpness(await PhotoSharpness.check(jpeg: nil, preview: shot.thumbnail))
        // Die Aufnahme ist bereits gesichert, auch wenn iOS jetzt unterbricht.
        await commit(record.checkedPosition(.notRecovered), thumbnail: shot.thumbnail, grid: nil, gridPose: lastGridPose)
        unanchored.append(record)
        if shot.captureWarning, captureResult?.level == .good {
            automatic.pause()
            finishCapture("Foto \(number) gespeichert. Kamera meldet einen Fehler. Bitte prüfen.", .warning)
        }
        if autoShoot && (record.sharpness?.isBlurry == true || !record.flags.isDisjoint(with: [.blurRisk, .outOfFocusRange])) {
            automatic.pause()
            say("Automatik pausiert. Bitte Schärfe prüfen.", .warning)
        }
        if series { qualityWarning(record) }
        if flags.contains(.exposureDiffers) || flags.contains(.smallerThanWanted) {
            say(RawCapability.tested(lens) == nil
                ? "Auflösung oder Belichtung weicht ab. Bitte den Kameratest in den Einstellungen ausführen."
                : "Belichtung oder Auflösung weicht ab – Foto ist markiert.", .warning)
        }
    }

    func leaveStation() {
        guard phase == .station || phase == .handover else { return }
        let camera = raw
        phase = .resuming
        resumeIsSlow = false
        Task {
            await camera.stop()
            try? await Task.sleep(for: .milliseconds(100))
            if !closed { relocalize() }
        }
    }

    private func countSurface(_ p: PhotoRecord, grid: DepthGrid, gridPose: Pose) {
        guard p.countsForCoverage else { return }
        let hits = coverage.addPhoto(pose: p.pose, intrinsics: p.intrinsics, grid: grid, gridPose: gridPose,
                                     in: session.ring, photoID: p.id)
        if let comparison = waitingForPosition.removeValue(forKey: p.id) {
            confirm(comparison, photo: p, hits: hits)
        } else if p.overlap == nil {
            waitingForImage[p.id] = hits
        }
    }

    /// Die Dateisicherung und der Wechsel zurück zum Sucher warten nie auf
    /// den Bildvergleich. Ergebnisse in Aufnahmereihenfolge eintragen.
    private func compareSavedPhoto(_ p: PhotoRecord) {
        let earlier = comparisonTask, references = session.references(for: p)
        comparisonTask = Task { [weak self, localFeatures, folder] in
            await earlier?.value
            let comparison = await localFeatures.compare(p, with: references, folder: folder)
            guard let self, let i = session.photos.lastIndex(where: { $0.id == p.id }) else { return }
            session.photos[i].overlap = comparison.status
            for (id, matches) in comparison.pairs {
                session.connect(p.id, with: id, count: matches.count)
            }
            if let hits = waitingForImage.removeValue(forKey: p.id) {
                confirm(comparison, photo: session.photos[i], hits: hits)
            } else if unanchored.first?.id == p.id, !comparison.pairs.isEmpty {
                waitingForPosition[p.id] = comparison
            }
            await save()
        }
    }

    private func confirm(_ comparison: PhotoComparison, photo: PhotoRecord, hits: Set<SurfaceCoverage.Key>) {
        guard photo.segment == session.segment, !hits.isEmpty else { return }
        for (id, matches) in comparison.pairs {
            guard let other = session.photos.last(where: { $0.id == id }) else { continue }
            coverage.confirm(matches, current: photo, previous: other, hits: hits)
        }
        lastMesh = 0
    }

    private func commit(_ p: PhotoRecord, thumbnail: Data?, grid: DepthGrid?, gridPose: Pose) async {
        if let thumbnail { try? await DiskWriter.shared.write(thumbnail, to: folder.appending(path: p.thumbnail)) }
        session.photos.append(p)
        session.nextNumber += 1
        session.ring?.add(p)
        if let grid { countSurface(p, grid: grid, gridPose: gridPose) }
        markers.show(p, thumbnail: folder.appending(path: p.thumbnail))
        lastMesh = 0
        let saved = await save()
        if saved {
            automatic.saved(at: p.pose)
            let size = RawFormat.isFullSize(width: p.intrinsics.width, height: p.intrinsics.height) ? "48 MP" : "\(p.intrinsics.width) × \(p.intrinsics.height)"
            finishCapture("Foto \(p.number) gespeichert · \(size)", .good)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            compareSavedPhoto(p)
        } else {
            automatic.pause()
            waitingForImage.removeValue(forKey: p.id)
            finishCapture("Original gespeichert. Eintrag im Projekt fehlgeschlagen. Unter „Dateien“ prüfen.", .problem)
        }
        if session.photos.count % 10 == 0, DeviceInfo.freeGigabytes < 10 {
            say("Nur noch \(Int(DeviceInfo.freeGigabytes)) GB frei", .warning)
        }
    }

    func undoLast() {
        guard let p = session.activePhotos.last, !busy, phase == .live else { return }
        captureResult = nil
        session.disconnect(p.id)
        session.photos.removeAll { $0.id == p.id }
        markers.remove(p.id)
        recountRing()
        waitingForImage.removeValue(forKey: p.id)
        coverage.removePhoto(id: p.id)
        lastMesh = 0
        for path in [p.file, p.thumbnail] { try? FileManager.default.removeItem(at: folder.appending(path: path)) }
        say("Foto \(p.number) gelöscht", .info)
        Task { await save() }
    }

    /// Nach einer Unterbrechung misst iOS neu; die festen Werte müssen wieder gesetzt werden.
    func becameActive() {
        inForeground = true
        guard editor == nil else { return }
        switch phase {
        case .live: Task { await lockAR() }
        case .station:
            run { [self] in
                try await raw.start(lens)
                if let r = lock { applied = try await raw.apply(r) }
            }
        case .metering where meterProgress == nil && applied == nil:
            run { [self] in
                try await raw.start(lens)
                try await raw.startMetering()
            }
        default: break
        }
    }
}

extension ARSession {
    func currentWorldMap() async throws -> ARWorldMap {
        try await withCheckedThrowingContinuation { c in
            getCurrentWorldMap { map, error in
                if let map { c.resume(returning: map) } else { c.resume(throwing: error ?? CameraError.setup) }
            }
        }
    }
}

private extension DiskWriter {
    /// Nur die letzten Versuche lokal im Projekt, ohne Bilder, Ortsdaten oder Projektnamen.
    func logCapture(_ steps: [String], in folder: URL) {
        let url = folder.appending(path: "Aufnahmeprotokoll.txt")
        let previous = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let line = steps.joined(separator: " · ").replacingOccurrences(of: "\n", with: " ")
        let recent = (previous.split(separator: "\n").suffix(39).map(String.init) + [line]).joined(separator: "\n")
        try? write(Data(recent.utf8), to: url)
    }
}
