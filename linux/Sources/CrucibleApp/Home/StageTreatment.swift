import CrucibleCore
import Foundation
import Kiln

/// What Home does to its pictures before they are textures, as `StagePicture` and `TitleLogoImage` do on Apple's screens.
enum StageTreatment {
    /// A title's picture cut to its room, dissolving towards its leading and bottom edges into the dark stage behind it, its
    /// top shaded for the bar. Its reading is its own light (`light(from:)`).
    static let picture = ImageTreatment(name: "stage") { image, request in
        guard image.width > 0, image.height > 0, request.pixelWidth > 0, request.pixelHeight > 0 else { return nil }
        return ImageTreatment.Outcome(
            image: dissolved(cut(image, aspect: Double(request.pixelWidth) / Double(request.pixelHeight))),
            reading: corners(of: image)
        )
    }

    /// A logo cut to its ink, white where its own colour would be lost on the stage.
    static let logo = ImageTreatment(name: "logo") { image, _ in
        let ink = image.pixels.withUnsafeBytes {
            TitleLogo.Ink(pixels: $0, width: image.width, height: image.height, bytesPerRow: image.width * 4, premultiplied: false)
        }
        guard let ink else { return nil }
        var pixels = window(of: image, x: ink.x, y: ink.y, width: ink.width, height: ink.height)
        if ink.tint(onDark: true) != nil {
            for at in stride(from: 0, to: pixels.count, by: 4) { (pixels[at], pixels[at + 1], pixels[at + 2]) = (255, 255, 255) }
        }
        return ImageTreatment.Outcome(image: DecodedImage(width: ink.width, height: ink.height, pixels: pixels))
    }

    /// The light a treated picture read off itself.
    static func light(from reading: [Double]) -> TitleLight? {
        guard reading.count == 12 else { return nil }
        let shades = stride(from: 0, to: 12, by: 3).map { TitleLight.Shade(red: reading[$0], green: reading[$0 + 1], blue: reading[$0 + 2]) }
        return TitleLight(topLeft: shades[0], topRight: shades[1], bottomRight: shades[3], bottomLeft: shades[2])
    }

    /// How far across the picture its leading edge has dissolved, and where down it the bottom starts to.
    private static let leadingFade = 0.5
    private static let bottomFade = 0.44
    /// How dark the side under the words is, gone at `leadingShadeShare` of the width: a bright picture is still there under them.
    private static let leadingShade = 0.55
    private static let leadingShadeShare = 0.7
    private static let topShade = 0.45
    private static let topShadeShare = 0.2
    /// Which part of a picture taller than its room stays: 0 its top, 1 its bottom.
    private static let focus = 0.3

    private static func cut(_ image: DecodedImage, aspect: Double) -> DecodedImage {
        let width = min(image.width, max(Int((Double(image.height) * aspect).rounded()), 1))
        let height = min(image.height, max(Int((Double(image.width) / aspect).rounded()), 1))
        guard width < image.width || height < image.height else { return image }
        let x = (image.width - width) / 2
        let y = Int(Double(image.height - height) * focus)
        return DecodedImage(width: width, height: height, pixels: window(of: image, x: x, y: y, width: width, height: height))
    }

    private static func window(of image: DecodedImage, x: Int, y: Int, width: Int, height: Int) -> [UInt8] {
        var pixels: [UInt8] = []
        pixels.reserveCapacity(width * height * 4)
        for row in y..<(y + height) {
            let start = (row * image.width + x) * 4
            pixels.append(contentsOf: image.pixels[start..<(start + width * 4)])
        }
        return pixels
    }

    private static func dissolved(_ image: DecodedImage) -> DecodedImage {
        let across = (0..<image.width).map { Float(ease(Double($0) / (Double(image.width) * leadingFade))) }
        let side = (0..<image.width).map { Float(1 - leadingShade * (1 - ease(Double($0) / (Double(image.width) * leadingShadeShare)))) }
        var pixels = image.pixels
        pixels.withUnsafeMutableBufferPointer { bytes in
            for row in 0..<image.height {
                let down = Double(row) / Double(image.height)
                let kept = Float(1 - ease((down - bottomFade) / (1 - bottomFade)))
                let top = Float(1 - topShade * (1 - ease(down / topShadeShare)))
                for column in 0..<image.width {
                    let at = (row * image.width + column) * 4
                    bytes[at + 3] = UInt8((blended(across[column] * kept) * 255).rounded())
                    let shade = top * side[column]
                    guard shade < 1 else { continue }
                    bytes[at] = UInt8(Float(bytes[at]) * shade)
                    bytes[at + 1] = UInt8(Float(bytes[at + 1]) * shade)
                    bytes[at + 2] = UInt8(Float(bytes[at + 2]) * shade)
                }
            }
        }
        return DecodedImage(width: image.width, height: image.height, pixels: pixels)
    }

    private static func ease(_ place: Double) -> Double {
        let x = min(max(place, 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// Kiln blends in linear light, where a bright picture over a dark page would keep too much of itself.
    private static func blended(_ opacity: Float) -> Float { opacity * opacity }

    /// The average colour of each quarter: top left, top right, bottom left, bottom right.
    private static func corners(of image: DecodedImage) -> [Double] {
        var sums = [Double](repeating: 0, count: 12)
        var counts = [Double](repeating: 0, count: 4)
        let step = max(min(image.width, image.height) / 90, 1)
        for row in stride(from: 0, to: image.height, by: step) {
            for column in stride(from: 0, to: image.width, by: step) {
                let quarter = (row * 2 >= image.height ? 2 : 0) + (column * 2 >= image.width ? 1 : 0)
                let at = (row * image.width + column) * 4
                for channel in 0..<3 { sums[quarter * 3 + channel] += Double(image.pixels[at + channel]) / 255 }
                counts[quarter] += 1
            }
        }
        return sums.enumerated().map { $0.element / max(counts[$0.offset / 3], 1) }
    }
}
