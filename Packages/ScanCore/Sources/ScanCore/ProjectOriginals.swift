import Foundation

/// Reiner Dateiabgleich. Die Serie, ihre Standorte und der Export bleiben unverändert.
public struct ProjectOriginals: Sendable, Equatable {
    public let deviations: [String]
    public let unassigned: [String]
    public var count: Int { deviations.count + unassigned.count }

    public init(in folder: URL, photos: [PhotoRecord]) throws {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        var candidates = Set<String>()
        func collect(_ directory: URL, prefix: String) throws {
            let entries = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
            for url in entries {
                let info = try url.resourceValues(forKeys: keys)
                guard info.isSymbolicLink != true else { continue }
                let path = prefix + "/" + url.lastPathComponent
                if info.isDirectory == true {
                    if url.lastPathComponent.lowercased() != "vorschau" { try collect(url, prefix: path) }
                } else if info.isRegularFile == true {
                    candidates.insert(path)
                }
            }
        }
        for root in ["raw", "bilder", "Abweichungen"] {
            let url = folder.appendingPathComponent(root, isDirectory: true)
            guard fm.fileExists(atPath: url.path) else { continue }
            let info = try url.resourceValues(forKeys: keys)
            if info.isDirectory == true, info.isSymbolicLink != true { try collect(url, prefix: root) }
        }

        // Vollständige Pfade vergleichen. Auch gleichnamige Fotos in verschiedenen
        // Gruppen sind eigenständig. Entwickelte DNGs tragen denselben Gruppenpfad.
        let known = Set(photos.flatMap { [$0.file.lowercased(), $0.thumbnail.lowercased()] })
        let dngs = candidates.filter { $0.hasPrefix("raw/") && $0.lowercased().hasSuffix(".dng") }
        var developed = Set(photos.filter { $0.mode == .raw }.map { $0.developedName.dropLast(4).lowercased() })
        for raw in dngs { developed.insert(raw.dropFirst(4).dropLast(4).lowercased()) }
        let other = candidates.filter { !known.contains($0.lowercased()) }
        deviations = other.filter { $0.hasPrefix("Abweichungen/") && $0.lowercased().hasSuffix(".dng") }.sorted()
        unassigned = other.filter { path in
            if dngs.contains(path) { return true }
            guard path.hasPrefix("bilder/") else { return false }
            let relative = String(path.dropFirst("bilder/".count)).lowercased()
            guard relative.hasSuffix(".jpg") || relative.hasSuffix(".jpeg") else { return false }
            // Auch nach Entfernen der DNGs am PC sind diese Gruppen reine Ausgaben.
            guard !relative.hasPrefix("raw48_"), !relative.hasPrefix("raw12_") else { return false }
            return !developed.contains((relative as NSString).deletingPathExtension)
        }.sorted()
    }

    /// Die Originaldatei erst unter ihrem endgültigen Namen zeigen, wenn sie
    /// vollständig ist. moveItem verweigert ein schon vorhandenes Ziel.
    public static func write(_ data: Data, to url: URL) throws {
        guard !data.isEmpty else { throw CocoaError(.fileWriteUnknown) }
        let fm = FileManager.default
        let directory = url.deletingLastPathComponent()
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = directory.appendingPathComponent(".\(UUID().uuidString).part")
        try data.write(to: temporary, options: .withoutOverwriting)
        defer { try? fm.removeItem(at: temporary) }
        guard try temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize == data.count else {
            throw CocoaError(.fileWriteUnknown)
        }
        try fm.moveItem(at: temporary, to: url)
    }
}
