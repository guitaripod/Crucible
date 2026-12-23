import Accelerate
@preconcurrency import UIKit

/// Draws out of focus: a Gaussian blur of whatever a closure draws, made at the scale the blur can still show, with room around
/// it for the blur to run out in.
package enum SoftFocus {
    /// How far out of focus text of `font` is drawn, the same on every platform: large text needs less for its size, or it would be a
    /// cloud rather than words.
    package static func sigma(for font: UIFont) -> CGFloat { min(font.pointSize * 0.3, 3 + font.pointSize * 0.12) }

    /// How far a blur of `sigma` reaches past what it blurs.
    static func reach(_ sigma: CGFloat) -> CGFloat { ceil(sigma * 2.6) }

    /// What `draw` draws in `size`, blurred by `sigma` points, with `reach` points more on every side.
    static func picture(of size: CGSize, sigma: CGFloat, reach: CGFloat, scale: CGFloat = 1, draw: () -> Void) -> CGImage? {
        let width = Int(ceil((size.width + 2 * reach) * scale)), height = Int(ceil((size.height + 2 * reach) * scale))
        guard size.width > 0, size.height > 0, width < 8192, height < 8192, let context = canvas(width: width, height: height) else { return nil }
        context.translateBy(x: reach * scale, y: CGFloat(height) - reach * scale)
        context.scaleBy(x: scale, y: -scale)
        UIGraphicsPushContext(context)
        draw()
        UIGraphicsPopContext()
        blur(context, sigma: sigma * scale)
        return context.makeImage()
    }

    /// `image` past recognition: its colours and light where they were and nothing else, small, since nothing sharp is left to lose
    /// when it is drawn large.
    package static func outOfFocus(_ image: UIImage) -> UIImage {
        let side: CGFloat = 96
        guard image.size.width > 0, image.size.height > 0 else { return image }
        let factor = side / max(image.size.width, image.size.height)
        let size = CGSize(width: max((image.size.width * factor).rounded(), 1), height: max((image.size.height * factor).rounded(), 1))
        guard let context = canvas(width: Int(size.width), height: Int(size.height)) else { return image }
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        UIGraphicsPushContext(context)
        image.draw(in: CGRect(origin: .zero, size: size))
        UIGraphicsPopContext()
        blur(context, sigma: size.width / 14)
        return context.makeImage().map { UIImage(cgImage: $0) } ?? image
    }

    /// `text` out of focus as a picture that takes its tint from what draws it, for a button that has room for nothing but a title
    /// and an image.
    package static func words(_ text: String, font: UIFont) -> UIImage? {
        let words = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor.white])
        let size = words.size()
        let sigma = sigma(for: font)
        return picture(of: CGSize(width: ceil(size.width), height: ceil(size.height)), sigma: sigma, reach: ceil(sigma)) { words.draw(at: .zero) }
            .map { UIImage(cgImage: $0).withRenderingMode(.alwaysTemplate) }
    }

    private static func canvas(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }

    /// Three box passes over the canvas's own pixels, which together come within a few percent of a Gaussian of `sigma`.
    private static func blur(_ context: CGContext, sigma: CGFloat) {
        guard sigma > 0.3, let pixels = context.data else { return }
        let box = UInt32((sigma * 3 * (2 * CGFloat.pi).squareRoot() / 4 + 0.5).rounded(.down)) | 1
        let rowBytes = context.bytesPerRow, height = context.height
        let spare = UnsafeMutableRawPointer.allocate(byteCount: rowBytes * height, alignment: 64)
        defer { spare.deallocate() }
        var source = vImage_Buffer(data: pixels, height: vImagePixelCount(height), width: vImagePixelCount(context.width), rowBytes: rowBytes)
        var target = vImage_Buffer(data: spare, height: vImagePixelCount(height), width: vImagePixelCount(context.width), rowBytes: rowBytes)
        for _ in 0..<3 {
            guard vImageBoxConvolve_ARGB8888(&source, &target, nil, 0, 0, box, box, nil, vImage_Flags(kvImageEdgeExtend)) == kvImageNoError else { break }
            swap(&source, &target)
        }
        if source.data != pixels { memcpy(pixels, source.data, rowBytes * height) }
    }
}
