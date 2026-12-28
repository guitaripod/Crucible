import CrucibleCore
import Vision
@preconcurrency import UIKit

/// A title's picture prepared for the top of a page: cut to its room, shaded where text or bars lie over it, and dissolving
/// at its edges into the light the title throws on the page. All of it is drawn once, away from the main thread, so on
/// screen it is one plain picture to move.
package struct StagePicture: Sendable {
    package struct Look: Hashable, Sendable {
        package var size: CGSize
        package var scale: CGFloat
        /// Where the picture starts to dissolve towards its bottom edge, from 0 at its top to 1.
        package var bottomFade: CGFloat
        /// How far from its leading edge the picture dissolves, as a share of its width; 0 keeps the edge.
        package var leadingFade: CGFloat = 0
        /// How dark the leading side is shaded for text that lies over the picture.
        package var leadingShade: CGFloat = 0
        /// How dark the top is shaded for the bars.
        package var topShade: CGFloat = 0.4
        package var topShadeHeight: CGFloat = 140
        /// Which part of a picture taller than its room stays: 0 its top, 1 its bottom.
        package var focus: CGFloat = 0.3

        package init(size: CGSize, scale: CGFloat, bottomFade: CGFloat) {
            self.size = size
            self.scale = scale
            self.bottomFade = bottomFade
        }
    }

    package let image: UIImage
    /// The picture's own light, for a title whose server knows none.
    package let light: TitleLight?

    package static func draw(_ source: UIImage, look: Look) async -> StagePicture {
        await Task.detached(priority: .userInitiated) {
            StagePicture(image: render(source, look: look), light: light(of: source))
        }.value
    }

    private static func render(_ source: UIImage, look: Look) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = look.scale
        format.opaque = false
        format.preferredRange = .standard
        let bounds = CGRect(origin: .zero, size: look.size)
        return UIGraphicsImageRenderer(size: look.size, format: format).image { renderer in
            let context = renderer.cgContext
            let ratio = max(look.size.width / max(source.size.width, 1), look.size.height / max(source.size.height, 1))
            let drawn = CGSize(width: source.size.width * ratio, height: source.size.height * ratio)
            let across = focusAcross(source, shownShare: look.size.width / drawn.width)
            source.draw(in: CGRect(
                x: (look.size.width - drawn.width) * across, y: (look.size.height - drawn.height) * look.focus,
                width: drawn.width, height: drawn.height
            ))
            if look.topShade > 0 {
                fade(context, in: bounds, from: .zero, to: CGPoint(x: 0, y: look.topShadeHeight), strength: look.topShade)
            }
            if look.leadingShade > 0 {
                fade(context, in: bounds, from: .zero, to: CGPoint(x: look.size.width * 0.7, y: 0), strength: look.leadingShade)
            }
            context.setBlendMode(.destinationOut)
            if look.bottomFade < 1 {
                fade(context, in: bounds, from: CGPoint(x: 0, y: look.size.height), to: CGPoint(x: 0, y: look.size.height * look.bottomFade), strength: 1)
            }
            if look.leadingFade > 0 {
                fade(context, in: bounds, from: .zero, to: CGPoint(x: look.size.width * look.leadingFade, y: 0), strength: 1)
            }
        }
    }

    /// Where a room narrower than the picture looks: the part of its width that draws the eye most, from 0 at its leading
    /// edge to 1, so an upright phone keeps the face or the lighthouse and not whatever is in the middle.
    private static func focusAcross(_ source: UIImage, shownShare: CGFloat) -> CGFloat {
        guard shownShare < 0.8, let image = source.cgImage else { return 0.5 }
        let request = VNGenerateAttentionBasedSaliencyImageRequest()
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil, let map = request.results?.first?.pixelBuffer else { return 0.5 }
        CVPixelBufferLockBaseAddress(map, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(map) else { return 0.5 }
        let width = CVPixelBufferGetWidth(map)
        let stride = CVPixelBufferGetBytesPerRow(map)
        var columns = [Double](repeating: 0, count: width)
        for row in 0..<CVPixelBufferGetHeight(map) {
            let line = base.advanced(by: row * stride).assumingMemoryBound(to: Float32.self)
            for column in 0..<width { columns[column] += Double(line[column] * line[column]) }
        }
        return StageFocus.offset(weights: columns, shownShare: shownShare)
    }

    /// Black that is `strength` strong at `start` and gone at `end`, eased at both ends so no line shows where it begins.
    private static func fade(_ context: CGContext, in bounds: CGRect, from start: CGPoint, to end: CGPoint, strength: CGFloat) {
        let steps = 12
        let places = (0...steps).map { CGFloat($0) / CGFloat(steps) }
        let colors = places.map { place -> CGColor in
            let eased = 1 - place * place * (3 - 2 * place)
            return UIColor.black.withAlphaComponent(strength * eased).cgColor
        }
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: places) else { return }
        context.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation])
    }

    /// The average colour of each quarter of the picture.
    private static func light(of source: UIImage) -> TitleLight? {
        guard let image = source.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: 2, height: 2))
        guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let shades = (0..<4).map { index in
            TitleLight.Shade(
                red: Double(bytes[index * 4]) / 255, green: Double(bytes[index * 4 + 1]) / 255, blue: Double(bytes[index * 4 + 2]) / 255
            )
        }
        return TitleLight(topLeft: shades[0], topRight: shades[1], bottomRight: shades[3], bottomLeft: shades[2])
    }
}
