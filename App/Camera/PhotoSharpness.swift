import CoreGraphics
import Foundation
import ImageIO
import ScanCore
import UniformTypeIdentifiers

enum PhotoSharpness {
    /// Beim Rundgang ein verkleinertes Bild aus dem fertigen JPG lesen. Bei RAW
    /// nur die mitgelieferte Vorschau prüfen, ohne das DNG zu entwickeln.
    @concurrent static func check(jpeg: URL?, preview: Data?) async -> SharpnessCheck {
        autoreleasepool {
            if let jpeg, let source = CGImageSourceCreateWithURL(jpeg as CFURL, nil),
               let result = measure(source, previewOnly: false) { return result }
            if let preview, let source = CGImageSourceCreateWithData(preview as CFData, nil),
               let result = measure(source, previewOnly: true) { return result }
            return SharpnessCheck.measure([], width: 0, height: 0, previewOnly: jpeg == nil)
        }
    }

    private static func measure(_ source: CGImageSource, previewOnly: Bool) -> SharpnessCheck? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 2048,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let w = image.width, h = image.height
        guard w > 0, h > 0, max(w, h) <= 2048 else { return nil }
        var gray = [UInt8](repeating: 0, count: w * h)
        let rendered = gray.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: w, height: h,
                                          bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard rendered else { return nil }
        return SharpnessCheck.measure(gray, width: w, height: h, previewOnly: previewOnly)
    }
}
