import CoreImage
import CrucibleCore
@preconcurrency import UIKit

/// What a clip can have written on it: the viewer's own words above, the subtitle below, and what it is from in the corner.
package struct ClipWords: Equatable, Sendable {
    package var cues: [ClipCue] = []
    /// The name of the film or show, and the episode.
    package let title: String
    package let detail: String?

    package init(title: String, detail: String?) {
        self.title = title
        self.detail = detail
    }

    /// Draws every line `recipe` asks for, sized for `layout` and inside what the apps a tall clip is made for leave clear
    /// (`ClipClearing`).
    func overlays(recipe: ClipRecipe, layout: ClipLayout, range: ClosedRange<Double>) -> [ClipOverlay] {
        let canvas = CGSize(width: layout.width, height: layout.height)
        let unit = min(canvas.width, canvas.height)
        let clear = ClipClearing(for: recipe.shape)
        let side = canvas.width * clear.left
        let width = canvas.width * (1 - 2 * max(clear.left, clear.right))
        var bottom = canvas.height * clear.bottom
        var overlays: [ClipOverlay] = []
        if recipe.showsTitle, let image = Self.stamp(title, detail: detail, unit: unit, width: canvas.width * (1 - clear.left - clear.right)) {
            overlays.append(ClipOverlay(start: -.infinity, end: .infinity, image: image.moved(x: side, y: bottom)))
            bottom += image.extent.height + unit * 0.02
        }
        let words = recipe.words.trimmingCharacters(in: .whitespacesAndNewlines)
        if !words.isEmpty, let image = Self.drawn(Self.caption(words, size: unit * 0.078), width: width, blur: unit * 0.014) {
            let top = canvas.height * clear.top
            overlays.append(ClipOverlay(start: -.infinity, end: .infinity, image: image.moved(x: (canvas.width - image.extent.width) / 2, y: canvas.height - top - image.extent.height)))
        }
        guard recipe.showsSubtitles else { return overlays }
        for cue in cues where cue.end > range.lowerBound && cue.start < range.upperBound {
            guard let image = Self.drawn(Self.subtitle(cue.text, size: unit * 0.052), width: width, blur: unit * 0.01) else { continue }
            overlays.append(ClipOverlay(start: cue.start, end: cue.end, image: image.moved(x: (canvas.width - image.extent.width) / 2, y: bottom)))
        }
        return overlays
    }

    private static func caption(_ text: String, size: CGFloat) -> NSAttributedString {
        let plain = UIFont.systemFont(ofSize: size, weight: .heavy)
        let font = plain.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? plain
        return NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor.white, .paragraphStyle: paragraph(.center)])
    }

    private static func subtitle(_ text: String, size: CGFloat) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: UIColor.white, .paragraphStyle: paragraph(.center),
        ])
    }

    private static func stamp(_ title: String, detail: String?, unit: CGFloat, width: CGFloat) -> CIImage? {
        let text = NSMutableAttributedString(string: title, attributes: [
            .font: UIFont.systemFont(ofSize: unit * 0.036, weight: .bold), .foregroundColor: UIColor.white, .paragraphStyle: paragraph(.natural),
        ])
        if let detail, !detail.isEmpty {
            text.append(NSAttributedString(string: "\n\(detail)", attributes: [
                .font: UIFont.systemFont(ofSize: unit * 0.028, weight: .medium), .foregroundColor: UIColor(white: 1, alpha: 0.82), .paragraphStyle: paragraph(.natural),
            ]))
        }
        return drawn(text, width: width, blur: unit * 0.01)
    }

    private static func paragraph(_ alignment: NSTextAlignment) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = .byWordWrapping
        return style
    }

    /// `text` with a soft shadow all round, which keeps it readable over snow and over night alike.
    private static func drawn(_ text: NSAttributedString, width: CGFloat, blur: CGFloat) -> CIImage? {
        let margin = ceil(blur * 2)
        let bounds = text.boundingRect(with: CGSize(width: width - margin * 2, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        let box = CGRect(x: margin, y: margin, width: ceil(bounds.width), height: ceil(bounds.height))
        guard box.width > 0, box.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: CGSize(width: box.maxX + margin, height: box.maxY + margin), format: format).image { context in
            context.cgContext.setShadow(offset: CGSize(width: 0, height: blur * 0.15), blur: blur, color: UIColor.black.withAlphaComponent(0.95).cgColor)
            context.cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
            text.draw(with: box, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            context.cgContext.endTransparencyLayer()
        }
        return image.cgImage.map { CIImage(cgImage: $0) }
    }
}

private extension CIImage {
    func moved(x: CGFloat, y: CGFloat) -> CIImage { transformed(by: CGAffineTransform(translationX: x.rounded(), y: y.rounded())) }
}

extension ClipOverlay {
    /// The same words on a smaller drawing of the same clip.
    func scaled(by scale: CGFloat) -> ClipOverlay {
        ClipOverlay(start: start, end: end, image: image.transformed(by: CGAffineTransform(scaleX: scale, y: scale)))
    }
}
