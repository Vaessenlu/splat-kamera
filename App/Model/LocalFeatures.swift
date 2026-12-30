import CoreGraphics
import Foundation
import ImageIO
import ScanCore

/// Die Bildprüfung läuft abseits der Oberfläche. Sie behält nur die Merkmale
/// der letzten Vergleiche, keine Bilder oder Kameradaten.
actor LocalFeatures {
    private struct FileStamp: Equatable {
        let url: URL
        let size: Int
        let modified: Date

        init?(_ url: URL) {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey,
                                                                 .fileSizeKey, .contentModificationDateKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = values.fileSize, size > 0, let modified = values.contentModificationDate else { return nil }
            self.url = url
            self.size = size
            self.modified = modified
        }
    }

    private struct Key: Equatable {
        let id: UUID
        let original: FileStamp
        let preview: FileStamp?
        let turns: Int
    }

    private var cache: [(key: Key, features: ImageFeatures)] = []

    func features(for photo: PhotoRecord, folder: URL) -> ImageFeatures? {
        // Auch vor einem Cachetreffer prüfen. Eine verwaiste Vorschau allein
        // darf keine Übereinstimmung mit einem anderen Foto bestätigen.
        guard !Task.isCancelled, let original = FileStamp(folder.appending(path: photo.file)) else { return nil }
        let key = Key(id: photo.id, original: original, preview: FileStamp(folder.appending(path: photo.thumbnail)),
                      turns: photo.pixelsUpright ? 0 : photo.clockwiseTurns)
        if let index = cache.firstIndex(where: { $0.key == key }) {
            let hit = cache.remove(at: index)
            cache.append(hit)
            return hit.features
        }
        let result: ImageFeatures? = autoreleasepool {
            guard let image = Self.image(for: photo, folder: folder, maxSize: 480, preferOriginal: false),
                  !Task.isCancelled else { return nil }
            // Für die gleiche Größe der Suchfenster auch kleine eingebettete
            // Vorschauen auf das gemeinsame Raster abbilden. Nur im Speicher.
            guard min(image.width, image.height) >= 48 else { return nil }
            let scale = 480.0 / Double(max(image.width, image.height))
            let w = Int((Double(image.width) * scale).rounded())
            let h = Int((Double(image.height) * scale).rounded())
            var gray = [UInt8](repeating: 0, count: w * h)
            let rendered = gray.withUnsafeMutableBytes { bytes in
                guard let context = CGContext(data: bytes.baseAddress, width: w, height: h,
                                              bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            return rendered ? ImageFeatures(gray: gray, width: w, height: h) : nil
        }
        if let result {
            cache.append((key, result))
            if cache.count > 16 { cache.removeFirst() }
        }
        return result
    }

    /// Galerie und Vergleich verwenden denselben Bildausschnitt. Vorschauen
    /// und Rundgang-JPGs sind schon aufrecht. Beim DNG zählt die Drehung aus
    /// der Fotoliste, unabhängig vom EXIF-Vermerk.
    nonisolated static func image(for photo: PhotoRecord, folder: URL, maxSize: Int, preferOriginal: Bool,
                                  allowRAWDecode: Bool = false) -> CGImage? {
        func load(original: Bool) -> CGImage? {
            let url = folder.appending(path: original ? photo.file : photo.thumbnail)
            guard !Task.isCancelled, maxSize > 0, FileStamp(url) != nil,
                  let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
            else { return nil }
            let raw = original && photo.mode == .raw
            let options: [CFString: Any] = [
                kCGImageSourceThumbnailMaxPixelSize: maxSize,
                kCGImageSourceCreateThumbnailWithTransform: false,
                kCGImageSourceCreateThumbnailFromImageAlways: !raw,
                kCGImageSourceCreateThumbnailFromImageIfAbsent: raw && allowRAWDecode,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                  max(image.width, image.height) <= maxSize else { return nil }
            guard original, !photo.pixelsUpright else { return image }
            return rotate(image, turns: photo.clockwiseTurns)
        }
        return load(original: preferOriginal) ?? load(original: !preferOriginal)
    }

    private nonisolated static func rotate(_ image: CGImage, turns: Int) -> CGImage? {
        let turn = ((turns % 4) + 4) % 4
        guard turn != 0 else { return image }
        let w = turn == 2 ? image.width : image.height
        let h = turn == 2 ? image.height : image.width
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
        context.rotate(by: -CGFloat(turn) * .pi / 2)
        context.draw(image, in: CGRect(x: -CGFloat(image.width) / 2, y: -CGFloat(image.height) / 2,
                                       width: CGFloat(image.width), height: CGFloat(image.height)))
        return context.makeImage()
    }
}
