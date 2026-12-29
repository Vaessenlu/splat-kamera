@preconcurrency import ARKit
@preconcurrency import AVFoundation
import ScanCore
import simd

extension Pose {
    init(_ m: simd_float4x4) {
        let c = m.columns
        self.init(position: Vec3(Double(c.3.x), Double(c.3.y), Double(c.3.z)),
                  rotation: Quat(columns: Vec3(Double(c.0.x), Double(c.0.y), Double(c.0.z)),
                                 Vec3(Double(c.1.x), Double(c.1.y), Double(c.1.z)),
                                 Vec3(Double(c.2.x), Double(c.2.y), Double(c.2.z))))
    }

    var matrix: simd_float4x4 {
        var m = simd_float4x4(simd_quatf(ix: Float(rotation.x), iy: Float(rotation.y), iz: Float(rotation.z), r: Float(rotation.w)))
        m.columns.3 = SIMD4(Float(position.x), Float(position.y), Float(position.z), 1)
        return m
    }
}

extension Intrinsics {
    init(_ camera: ARCamera) {
        let k = camera.intrinsics, r = camera.imageResolution
        self.init(width: Int(r.width), height: Int(r.height), fx: Double(k.columns.0.x), fy: Double(k.columns.1.y),
                  cx: Double(k.columns.2.x) + 0.5, cy: Double(k.columns.2.y) + 0.5)
    }
}

enum Tracking: Sendable, Equatable {
    case normal
    case limited(String)
    case relocalizing
    case unavailable
}

/// Auszug aus einem ARFrame. Die Frames selbst werden nie aufbewahrt, sonst gehen ARKit die Bildpuffer aus.
struct FrameInfo: Sendable {
    var time: TimeInterval
    var pose: Pose
    var tracking: Tracking
    var mapReady: Bool
    var sensor: Intrinsics
    var depth: DepthGrid?
}

final class ARBridge: NSObject, ARSessionDelegate {
    static let anchorPrefix = "foto:"

    nonisolated(unsafe) private var lastDepth: TimeInterval = 0 // nur aus dem Delegate, also vom Hauptthread
    private let onFrame: @MainActor (FrameInfo) -> Void
    private let onAnchors: @MainActor ([(UUID, Pose)]) -> Void
    private let onFailure: @MainActor (String) -> Void

    init(onFrame: @escaping @MainActor (FrameInfo) -> Void,
         onAnchors: @escaping @MainActor ([(UUID, Pose)]) -> Void,
         onFailure: @escaping @MainActor (String) -> Void) {
        self.onFrame = onFrame
        self.onAnchors = onAnchors
        self.onFailure = onFailure
    }

    /// Einzige Stelle, an der die AR-Konfiguration entsteht, damit nach jeder Pause dasselbe Format läuft.
    static func configuration() -> ARWorldTrackingConfiguration {
        let c = ARWorldTrackingConfiguration()
        let formats = ARWorldTrackingConfiguration.supportedVideoFormats.filter {
            $0.isRecommendedForHighResolutionFrameCapturing && abs($0.imageResolution.width / $0.imageResolution.height - 4.0 / 3) < 0.01
        }
        // Kleinster Videostrom reicht: Das Foto kommt immer in voller Auflösung, und das Telefon bleibt kühler.
        if let f = formats.min(by: { $0.imageResolution.width < $1.imageResolution.width }) { c.videoFormat = f }
        else if let f = ARWorldTrackingConfiguration.recommendedVideoFormatForHighResolutionFrameCapturing { c.videoFormat = f }
        c.isAutoFocusEnabled = false
        c.planeDetection = []
        c.environmentTexturing = .none
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) { c.frameSemantics.insert(.sceneDepth) }
        return c
    }

    static func depthGrid(_ frame: ARFrame, stride step: Int) -> DepthGrid? {
        guard let scene = frame.sceneDepth else { return nil }
        let map = scene.depthMap
        guard CVPixelBufferGetPixelFormatType(map) == kCVPixelFormatType_DepthFloat32 else { return nil }
        CVPixelBufferLockBaseAddress(map, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        let confidence = scene.confidenceMap
        if let confidence { CVPixelBufferLockBaseAddress(confidence, .readOnly) }
        defer { if let confidence { CVPixelBufferUnlockBaseAddress(confidence, .readOnly) } }
        guard let base = CVPixelBufferGetBaseAddress(map) else { return nil }
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map), row = CVPixelBufferGetBytesPerRow(map)
        let cBase = confidence.flatMap { CVPixelBufferGetBaseAddress($0) }
        let cRow = confidence.map { CVPixelBufferGetBytesPerRow($0) } ?? 0
        let columns = w / step, rows = h / step
        var values = [Float](repeating: 0, count: columns * rows)
        for r in 0..<rows {
            let y = r * step + step / 2
            let line = base.advanced(by: y * row).assumingMemoryBound(to: Float32.self)
            for c in 0..<columns {
                let x = c * step + step / 2
                if let cBase, cBase.advanced(by: y * cRow).assumingMemoryBound(to: UInt8.self)[x] == 0 { continue } // unsicher
                values[r * columns + c] = line[x]
            }
        }
        return DepthGrid(columns: columns, rows: rows, depths: values,
                         intrinsics: Intrinsics(frame.camera).scaled(toWidth: columns, height: rows))
    }

    private func info(_ frame: ARFrame) -> FrameInfo {
        let tracking: Tracking = switch frame.camera.trackingState {
        case .normal: .normal
        case .notAvailable: .unavailable
        case .limited(let r):
            switch r {
            case .relocalizing: .relocalizing
            case .excessiveMotion: .limited("Langsamer bewegen")
            case .insufficientFeatures: .limited("Zu wenig Struktur oder zu dunkel")
            case .initializing: .limited("Umgebung wird erfasst – Telefon leicht bewegen")
            @unknown default: .limited("Position unsicher")
            }
        }
        var depth: DepthGrid?
        if frame.timestamp - lastDepth > 0.3 {
            depth = Self.depthGrid(frame, stride: 8)
            lastDepth = frame.timestamp
        }
        return FrameInfo(time: frame.timestamp, pose: Pose(frame.camera.transform), tracking: tracking,
                         mapReady: frame.worldMappingStatus == .mapped || frame.worldMappingStatus == .extending,
                         sensor: Intrinsics(frame.camera), depth: depth)
    }

    // `delegateQueue` ist nicht gesetzt: Alle Aufrufe kommen auf dem Hauptthread.
    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let i = info(frame), call = onFrame
        MainActor.assumeIsolated { call(i) }
    }

    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) { report(anchors) }
    func session(_ session: ARSession, didAdd anchors: [ARAnchor]) { report(anchors) }

    private func report(_ anchors: [ARAnchor]) {
        let list: [(UUID, Pose)] = anchors.compactMap { a in
            guard let n = a.name, n.hasPrefix(Self.anchorPrefix), let id = UUID(uuidString: String(n.dropFirst(Self.anchorPrefix.count))) else { return nil }
            return (id, Pose(a.transform))
        }
        guard !list.isEmpty else { return }
        let call = onAnchors
        MainActor.assumeIsolated { call(list) }
    }

    func session(_ session: ARSession, didFailWithError error: any Error) {
        let text = error.localizedDescription, call = onFailure
        MainActor.assumeIsolated { call(text) }
    }

    func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { true }
}
