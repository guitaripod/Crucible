import CrucibleCore
@preconcurrency import UIKit

/// A title's logo cut to its ink, ready for a dark page or a light one.
package final class TitleLogoImage: Sendable {
    private let picture: UIImage
    private let ink: TitleLogo.Ink

    package var aspect: CGFloat { CGFloat(ink.width) / CGFloat(ink.height) }

    package init?(_ image: UIImage) {
        guard let source = image.cgImage,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: source.width, height: source.height, bitsPerComponent: 8, bytesPerRow: source.width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
        guard let data = context.data,
              let ink = TitleLogo.Ink(
                pixels: UnsafeRawBufferPointer(start: data, count: context.bytesPerRow * context.height),
                width: context.width, height: context.height, bytesPerRow: context.bytesPerRow
              ),
              let cut = context.makeImage()?.cropping(to: CGRect(x: ink.x, y: ink.y, width: ink.width, height: ink.height)) else { return nil }
        self.ink = ink
        picture = UIImage(cgImage: cut)
    }

    package func image(onDark: Bool) -> UIImage {
        switch ink.tint(onDark: onDark) {
        case .light: picture.withTintColor(.white, renderingMode: .alwaysOriginal)
        case .dark: picture.withTintColor(UIColor(hex: 0x1A1816), renderingMode: .alwaysOriginal)
        case nil: picture
        }
    }

    package func size(in box: CGSize) -> CGSize {
        let size = TitleLogo.size(aspect: aspect, boxWidth: box.width, boxHeight: box.height)
        return CGSize(width: size.width.rounded(), height: size.height.rounded())
    }

    package var cost: Int { ink.width * ink.height * 4 }
}
