import CrucibleCore
import UIKit

/// Scores drawn inline in a line of text, as on a detail page's meta line: each source's official mark at the height of the
/// text (Plex's star where the source is not named), then the score the way that source writes it.
@MainActor
package enum RatingLine {
    /// One attributed segment per score, in `font` and `color`, ready to be joined with the line's separators.
    package static func segments(_ ratings: [DetailRating], font: UIFont, color: UIColor, traits: UITraitCollection = .current) -> [NSAttributedString] {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        return ratings.map { rating in
            if rating.isCovered { return covered(rating, font: font, color: color, traits: traits) }
            let segment = NSMutableAttributedString()
            if let mark = markImage(rating.mark, font: font, traits: traits) {
                let attachment = NSTextAttachment(image: mark)
                let height = mark.size.height
                attachment.bounds = CGRect(x: 0, y: ((font.capHeight - height) / 2).rounded(), width: mark.size.width, height: height)
                segment.append(NSAttributedString(attachment: attachment))
                segment.append(NSAttributedString(string: "\u{00A0}", attributes: attributes))
            }
            segment.append(NSAttributedString(string: rating.text, attributes: attributes))
            return segment
        }
    }

    /// A score the viewer has blurred: its source's mark beside a number out of focus, or both out of focus where the mark tells
    /// the score by itself, as Rotten Tomatoes' fresh and rotten ones do.
    private static func covered(_ rating: DetailRating, font: UIFont, color: UIColor, traits: UITraitCollection) -> NSAttributedString {
        let mark = markImage(rating.mark, font: font, traits: traits)
        let coversMark = rating.scoreSource == .rottenTomatoes
        let segment = NSMutableAttributedString()
        if let mark, !coversMark {
            segment.append(NSAttributedString(attachment: centred(mark, height: mark.size.height, font: font)))
        }
        let words = NSAttributedString(string: rating.text, attributes: [.font: font, .foregroundColor: color.resolvedColor(with: traits)])
        let gap = coversMark ? (mark?.size.width ?? 0) + 4 : 0
        let textSize = words.size()
        let height = font.lineHeight
        let size = CGSize(width: ceil(textSize.width + gap), height: ceil(font.capHeight))
        let reach = max((height - size.height) / 2, 1)
        let picture = SoftFocus.picture(of: size, sigma: SoftFocus.sigma(for: font) * 0.8, reach: reach) {
            if coversMark, let mark { mark.draw(at: CGPoint(x: 0, y: (size.height - mark.size.height) / 2)) }
            words.draw(at: CGPoint(x: gap, y: size.height - font.ascender))
        }
        guard let picture else { return segment }
        segment.append(NSAttributedString(attachment: centred(UIImage(cgImage: picture), height: size.height + 2 * reach, font: font)))
        return segment
    }

    private static func centred(_ image: UIImage, height: CGFloat, font: UIFont) -> NSTextAttachment {
        let attachment = NSTextAttachment(image: image)
        attachment.bounds = CGRect(x: 0, y: ((font.capHeight - height) / 2).rounded(), width: image.size.width * height / max(image.size.height, 1), height: height)
        return attachment
    }

    private static func markImage(_ mark: DetailRating.Mark, font: UIFont, traits: UITraitCollection) -> UIImage? {
        switch mark {
        case .none:
            return nil
        case .star:
            return UIImage(systemName: "star.fill", withConfiguration: UIImage.SymbolConfiguration(font: font, scale: .small))?
                .withTintColor(Theme.Color.accent, renderingMode: .alwaysOriginal)
        case .score(let score):
            let brand = BrandMark(score: score)
            guard let image = brand.image else { return nil }
            let resolved = image.imageAsset?.image(with: traits) ?? image
            return fitted(resolved, height: (font.capHeight * (brand.isWordmark ? 1.35 : 1.5)).rounded())
        }
    }

    /// The mark redrawn at `height`, so the line keeps its own height and the attachment needs no scaling of its own.
    private static func fitted(_ image: UIImage, height: CGFloat) -> UIImage {
        guard image.size.height > 0 else { return image }
        let size = CGSize(width: (height * image.size.width / image.size.height).rounded(), height: height)
        let format = UIGraphicsImageRendererFormat.preferred()
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.withRenderingMode(.alwaysOriginal)
    }
}
