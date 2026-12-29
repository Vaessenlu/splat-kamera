import CoreImage
import CoreVideo
import Foundation
import ImageIO
import ScanCore
import UniformTypeIdentifiers

/// CVPixelBuffer ist nicht `Sendable`; hier wird er nur einmal weitergereicht und dann nur gelesen.
struct PixelBox: @unchecked Sendable { let buffer: CVPixelBuffer }

enum ImageFiles {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// Speichert ein ARKit-Foto als aufrechtes JPG mit EXIF-Daten. Liefert ein Vorschaubild.
    @concurrent static func writeUprightJPEG(_ box: PixelBox, turns: Int, exif: Data?, to url: URL) async throws -> Data? {
        let image = CIImage(cvPixelBuffer: box.buffer).oriented(orientation(turns))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let cg = context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: space),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw CameraError.noData }
        var props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.97, kCGImagePropertyOrientation: 1]
        if let exif, let d = try? PropertyListSerialization.propertyList(from: exif, format: nil) as? [String: Any] {
            props[kCGImagePropertyExifDictionary] = d
        }
        CGImageDestinationAddImage(dest, cg, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
        return thumbnail(cg, turns: 0)
    }

    static func orientation(_ turns: Int) -> CGImagePropertyOrientation {
        CGImagePropertyOrientation(rawValue: UInt32(exifOrientation(clockwiseTurns: turns))) ?? .up
    }

    /// Kleines, aufrechtes JPG für Listen und die Anzeige im Raum.
    static func thumbnail(_ image: CGImage, turns: Int) -> Data? {
        let ci = CIImage(cgImage: image).oriented(orientation(turns))
        let s = 480 / max(ci.extent.width, ci.extent.height)
        let small = ci.transformed(by: CGAffineTransform(scaleX: s, y: s))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return context.jpegRepresentation(of: small, colorSpace: space, options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.75])
    }
}
