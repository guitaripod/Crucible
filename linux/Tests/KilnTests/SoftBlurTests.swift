import Foundation
@testable import Kiln
import Testing

/// What is drawn out of focus keeps its place and its weight, and nothing of its detail.
struct SoftBlurTests {
    private static func picture(width: Int, height: Int, _ pixel: (Int, Int) -> (UInt8, UInt8, UInt8)) -> DecodedImage {
        var bytes = [UInt8]()
        for y in 0..<height {
            for x in 0..<width {
                let (red, green, blue) = pixel(x, y)
                bytes += [red, green, blue, 255]
            }
        }
        return DecodedImage(width: width, height: height, pixels: bytes)
    }

    private static func mean(_ image: DecodedImage) -> Double {
        image.pixels.enumerated().reduce(0) { $0 + ($1.offset % 4 == 3 ? 0 : Double($1.element)) } / Double(image.width * image.height * 3)
    }

    @Test func aPictureOutOfFocusIsSmallAndKeepsItsColours() {
        let stripes = Self.picture(width: 640, height: 360) { x, _ in x / 8 % 2 == 0 ? (230, 120, 40) : (20, 40, 90) }
        let blurred = stripes.outOfFocus()
        #expect(blurred.width < 192 && abs(Double(blurred.width) / Double(blurred.height) - 640.0 / 360) < 0.05)
        #expect(abs(Self.mean(blurred) - Self.mean(stripes)) < 6)
    }

    @Test func nothingFineIsLeftInAPictureOutOfFocus() {
        let stripes = Self.picture(width: 640, height: 360) { x, _ in x / 8 % 2 == 0 ? (255, 255, 255) : (0, 0, 0) }
        let blurred = stripes.outOfFocus()
        let row = (0..<blurred.width).map { Double(blurred.pixels[(blurred.height / 2 * blurred.width + $0) * 4]) }
        let inner = row.dropFirst(24).dropLast(24)
        #expect((inner.max() ?? 0) - (inner.min() ?? 0) < 12)
    }

    @Test func aBlurredBarRunsOutInItsMarginAndLosesNoWeight() {
        let bar = [UInt8](repeating: 255, count: 12 * 40)
        let margin = SoftBlur.margin(sigma: 4)
        let (soft, size) = SoftBlur.coverage(bar, size: (12, 40, 12), sigma: 4)
        #expect(size.width >= 12 + margin * 2 && size.height == 40 + margin * 2 && soft.count == size.stride * size.height)
        #expect(soft.prefix(size.stride).allSatisfy { $0 < 4 })
        let weight = soft.reduce(0) { $0 + Int($1) }
        #expect(abs(Double(weight) / Double(255 * 12 * 40) - 1) < 0.02)
        let centre = soft[size.height / 2 * size.stride + margin + 6]
        #expect(centre < 250 && centre == soft.max())
    }

    @Test @MainActor func blurredTextTakesTheSameRoom() {
        let font = Font(size: 20, weight: .bold)
        let sharp = TextLayout("Scores are blurred", font: font, maxWidth: 200, scale: 2)
        #expect(sharp.blurred().size == sharp.size && sharp.blurred(false).size == sharp.size)
        #expect(sharp.blurred().lineCount == sharp.lineCount)
    }
}
