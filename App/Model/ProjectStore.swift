@preconcurrency import ARKit
import Foundation
@preconcurrency import AVFoundation
import Observation
import ScanCore

struct Project: Identifiable, Hashable, Sendable {
    let folder: URL
    var session: ScanSession
    var id: UUID { session.id }

    static func == (a: Self, b: Self) -> Bool { a.session == b.session && a.folder == b.folder }
    func hash(into h: inout Hasher) { h.combine(session.id) }

    var separateFileCount: Int {
        (try? ProjectOriginals(in: folder, photos: session.photos).count) ?? 0
    }

    static let sessionFile = "session.json"
    static let mapFile = "karte.arworldmap"
    static let coverageFile = "abdeckung.plist"
}

/// Schreibt Dateien nacheinander und außerhalb des Hauptthreads.
actor DiskWriter {
    static let shared = DiskWriter()

    func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    func writeOriginal(_ data: Data, to url: URL) throws {
        try ProjectOriginals.write(data, to: url)
    }

    func inspectOriginals(in folder: URL, photos: [PhotoRecord]) throws -> ProjectOriginals {
        try ProjectOriginals(in: folder, photos: photos)
    }

    func save(_ s: ScanSession, in folder: URL) throws {
        try write(SessionCoding.encode(s), to: folder.appending(path: Project.sessionFile))
    }

    func save(_ c: SurfaceCoverage, in folder: URL) throws {
        let e = PropertyListEncoder()
        e.outputFormat = .binary
        try write(e.encode(c), to: folder.appending(path: Project.coverageFile))
    }

    func save(_ map: ARWorldMap, in folder: URL) throws {
        try write(NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true), to: folder.appending(path: Project.mapFile))
    }

    /// Läuft in derselben Reihenfolge wie das Schreiben, damit eine alte Karte nicht wieder auftaucht.
    func removeMap(in folder: URL) { try? FileManager.default.removeItem(at: folder.appending(path: Project.mapFile)) }

    func loadCoverage(in folder: URL) -> SurfaceCoverage? {
        guard let d = try? Data(contentsOf: folder.appending(path: Project.coverageFile)) else { return nil }
        var coverage = try? PropertyListDecoder().decode(SurfaceCoverage.self, from: d)
        coverage?.requireImageMatches()
        return coverage
    }

    /// Schreibt die Posen-Dateien aller Abschnitte nach `export/`.
    func export(_ s: ScanSession, coverage: SurfaceCoverage?, in folder: URL) throws {
        let root = folder.appending(path: "export")
        try? FileManager.default.removeItem(at: root)
        for segment in Set(s.photos.map(\.segment)).sorted() {
            // Die Oberflächenpunkte gehören immer zum aktuellen Abschnitt.
            let points = segment == s.segment ? (coverage?.exportPoints(in: s.ring) ?? []) : []
            for (path, text) in Exporter.files(for: s, segment: segment, points: points) {
                try write(Data(text.utf8), to: root.appending(path: "abschnitt-\(segment)/\(path)"))
            }
        }
    }
}

@MainActor @Observable final class ProjectStore {
    private(set) var projects: [Project] = []
    private(set) var foldersWithoutSession: [URL] = []
    private(set) var profiles: [CameraProfile] = []
    private var profileReadError: (any Error)?
    var message: String?

    static var root: URL { URL.documentsDirectory }

    // Außerhalb der Projektordner, damit ein ZIP keine anderen Profile enthält.
    private static var profileFile: URL {
        URL.applicationSupportDirectory.appending(path: "Umgebungsprofile-\(DeviceInfo.model).json")
    }

    private func writeProfiles(_ updated: [CameraProfile]) throws {
        // Eine unlesbare Profildatei nie durch eine leere Liste überschreiben.
        if let profileReadError { throw profileReadError }
        let file = Self.profileFile
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(updated).write(to: file, options: .atomic)
        profiles = updated
    }

    func saveProfile(_ profile: CameraProfile) throws {
        try writeProfiles([profile] + profiles.filter { $0.name.localizedCaseInsensitiveCompare(profile.name) != .orderedSame })
    }

    func deleteProfile(_ id: UUID) throws {
        try writeProfiles(profiles.filter { $0.id != id })
    }

    func reload() {
        let fm = FileManager.default
        profileReadError = nil
        if fm.fileExists(atPath: Self.profileFile.path) {
            do { profiles = try JSONDecoder().decode([CameraProfile].self, from: Data(contentsOf: Self.profileFile)) }
            catch {
                profileReadError = error
                message = "Die Umgebungsprofile konnten nicht geladen werden."
            }
        } else { profiles = [] }
        let folders = (try? fm.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: .skipsHiddenFiles)) ?? []
        var withoutSession: [URL] = []
        projects = folders.compactMap { f in
            guard let info = try? f.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
                  info.isDirectory == true, info.isSymbolicLink != true else { return nil }
            guard let d = try? Data(contentsOf: f.appending(path: Project.sessionFile)),
                  let s = try? SessionCoding.decode(d) else {
                if ["raw", "bilder", "Abweichungen", Project.sessionFile].contains(where: { fm.fileExists(atPath: f.appending(path: $0).path) }) {
                    withoutSession.append(f)
                }
                return nil
            }
            return Project(folder: f, session: s)
        }.sorted { $0.session.created > $1.session.created }
        foldersWithoutSession = withoutSession.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    func create(name: String, preset: Preset, light: LightKind, profile: CameraProfile? = nil, keepFocus: Bool = false, setup: CaptureSetup, only48: Bool) throws -> Project {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? preset.title : trimmed
        let stamp = Date().formatted(.iso8601.year().month().day().dateSeparator(.dash))
        let safe = title.map { $0.isLetter || $0.isNumber || $0 == "-" ? String($0) : "-" }.joined()
        var folder = Self.root.appending(path: "\(stamp)-\(safe)")
        var n = 2
        while FileManager.default.fileExists(atPath: folder.path) {
            folder = Self.root.appending(path: "\(stamp)-\(safe)-\(n)")
            n += 1
        }
        var s: ScanSession
        if let profile {
            guard let fresh = profile.newSession(name: title, preset: preset, device: DeviceInfo.model, system: DeviceInfo.system, keepFocus: keepFocus),
                  Lens.available.contains(fresh.activeLens), Lens.available.allSatisfy({ fresh.lock($0) != nil })
            else { throw CameraError.setup }
            s = fresh
        } else {
            s = ScanSession(name: title, preset: preset, light: light, device: DeviceInfo.model, system: DeviceInfo.system)
        }
        guard Lens.available.contains(setup.activeLens) else { throw CameraError.noDevice(setup.activeLens) }
        s.applySetup(setup)
        s.only48 = only48
        if only48, !s.prefer48(available: RawCapability.fullSizeLenses) {
            throw CameraError.rejected("Kein Objektiv mit 48 MP verfügbar.")
        }
        for l in Lens.available where setup.isEdited(l) {
            guard let base = s.reference(l) else { continue } // ohne Profil erst nach dem Einmessen
            s.setAdjustedLock(try CameraLock.adjusted(base, for: l, with: s.adjustments(l)), for: l)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try SessionCoding.encode(s).write(to: folder.appending(path: Project.sessionFile), options: .atomic)
        let p = Project(folder: folder, session: s)
        projects.insert(p, at: 0)
        return p
    }

    func update(_ p: Project) {
        if let i = projects.firstIndex(where: { $0.id == p.id }) { projects[i] = p }
    }

    func delete(_ p: Project) {
        do {
            try FileManager.default.removeItem(at: p.folder)
            projects.removeAll { $0.id == p.id }
        } catch { message = error.localizedDescription }
    }
}

enum DeviceInfo {
    /// Gerätekennung, z. B. "iPhone19,3".
    static let model: String = {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }()

    static let system: String = {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }()

    static var freeGigabytes: Double {
        let v = try? URL.documentsDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return Double(v?.volumeAvailableCapacityForImportantUsage ?? 0) / 1e9
    }
}

/// Merkt sich je Gerät, iOS-Version und Objektiv, welches RAW-Format der Kameratest für gut befunden hat.
enum RawCapability {
    private static func key(_ l: Lens) -> String { "rawformat.\(DeviceInfo.model).\(DeviceInfo.system).\(l.rawValue)" }

    static func tested(_ l: Lens) -> RawFormat? {
        UserDefaults.standard.string(forKey: key(l)).flatMap(RawFormat.init)
    }

    /// Die Formate sind ein Vorabfilter. Erst die laufende Kamera bestätigt ProRAW.
    static let fullSizeLenses: [Lens] = Lens.available.filter { lens in
        #if targetEnvironment(simulator)
        return true
        #else
        return lens.firstRawFormat(on: DeviceInfo.model).is48 && lens.device?.formats.contains { f in
            f.supportedMaxPhotoDimensions.contains { RawFormat.isFullSize(width: Int($0.width), height: Int($0.height)) }
        } == true
        #endif
    }

    static func tested48(_ l: Lens) -> RawFormat? {
        guard let f = UserDefaults.standard.string(forKey: key(l) + ".48").flatMap(RawFormat.init), f.is48 else { return nil }
        return f
    }

    static func store48(_ f: RawFormat?, for l: Lens) {
        UserDefaults.standard.set(f?.is48 == true ? f?.rawValue : nil, forKey: key(l) + ".48")
    }

    static func format(_ l: Lens, only48: Bool = false) -> RawFormat {
        if only48 { return tested48(l) ?? RawFormat.preferred48(tested: tested(l)) }
        return tested(l) ?? l.firstRawFormat(on: DeviceInfo.model)
    }

    static func title(_ mode: CaptureMode, lens: Lens) -> String {
        mode == .raw && !format(lens).is48 ? "RAW 12 MP" : mode.title
    }

    static func store(_ f: RawFormat, for l: Lens) { UserDefaults.standard.set(f.rawValue, forKey: key(l)) }
}
