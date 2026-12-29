import Foundation
import Testing
@testable import ScanCore

@Suite struct SharpnessTests {
    /// Dieselben kontrastreichen Kanten mit und ohne unscharfen Übergang.
    private func testChart(width: Int = 480, height: Int = 360, radius: Int, contrast: Int = 160,
                           horizontal: Bool = false, noise: Int = 0, sharpBorder: Bool = false) -> [UInt8] {
        var pixels = [UInt8]()
        for y in 0..<height {
            for x in 0..<width {
                let t = (horizontal ? y : x) % 52
                let d = min(t, 52 - t) - 13
                let border = sharpBorder && (x < width / 8 || y < height / 8 || x >= 7 * width / 8 || y >= 7 * height / 8)
                let amount = radius == 0 || border ? (d < 0 ? 0 : contrast)
                    : min(contrast, max(0, (d + radius) * contrast / (2 * radius)))
                let jitter = ((x * 47 + y * 97 + x * y * 11) % (2 * noise + 1)) - noise
                pixels.append(UInt8(clamping: 128 - contrast / 2 + amount + jitter))
            }
        }
        return pixels
    }

    @Test(arguments: [true, false])
    func checkBothDirections(horizontal: Bool) throws {
        for contrast in [80, 160] {
            let sharp = testChart(radius: 0, contrast: contrast, horizontal: horizontal, noise: 5)
            let soft = testChart(radius: 5, contrast: contrast, horizontal: horizontal, noise: 3)
            #expect(SharpnessCheck.measure(sharp, width: 480, height: 360).verdict == .clear)
            let result = SharpnessCheck.measure(soft, width: 480, height: 360, previewOnly: true)
            #expect(result.isBlurry)
            #expect(result.title.contains("Vorschau"))
            #expect(try JSONDecoder().decode(SharpnessCheck.self, from: JSONEncoder().encode(result)) == result)
        }
    }

    @Test func sharpBackgroundOutsideTheSubject() {
        let photo = testChart(width: 360, height: 480, radius: 5, sharpBorder: true)
        #expect(SharpnessCheck.measure(photo, width: 360, height: 480).isBlurry)
    }

    @Test func mixedDetailDoesNotExcludeThePhoto() {
        let sharp = testChart(radius: 0)
        var mixed = testChart(radius: 5)
        let half = mixed.count / 2
        mixed.replaceSubrange(0..<half, with: sharp.prefix(half))
        #expect(SharpnessCheck.measure(mixed, width: 480, height: 360).verdict == .uncertain)
    }

    @Test func blurredPreviewStaysInProjectButDoesNotCount() throws {
        var photo = record(1, .identity)
        photo.flags.insert(.exposureUnknown)
        let oldData = try JSONEncoder().encode(photo)
        #expect(try JSONDecoder().decode(PhotoRecord.self, from: oldData).sharpness == nil)
        #expect(photo.countsForCoverage)
        photo.checkSharpness(.measure(testChart(radius: 5), width: 480, height: 360, previewOnly: true))
        let saved = try JSONDecoder().decode(PhotoRecord.self, from: JSONEncoder().encode(photo))
        #expect(saved.flags.contains(.imageBlurry) && saved.sharpness?.previewOnly == true)
        #expect(!saved.countsForCoverage)
        photo.checkSharpness(.measure(testChart(radius: 0), width: 480, height: 360, previewOnly: true))
        #expect(photo.countsForCoverage && photo.flags == [.exposureUnknown])
    }

    @Test func noFalseWarningWithoutReliableEdges() {
        let noisyFlat = testChart(radius: 0, contrast: 0, noise: 14)
        let gradient = (0..<(480 * 360)).map { UInt8(($0 % 480) / 2) }
        let empty = [UInt8](repeating: 0, count: 480 * 360)
        for image in [noisyFlat, gradient, empty, []] {
            let check = SharpnessCheck.measure(image, width: 480, height: 360)
            #expect(check.verdict == .uncertain && !check.isBlurry)
        }
        #expect(SharpnessCheck.measure([], width: Int.max, height: Int.max).verdict == .uncertain)
    }
}
