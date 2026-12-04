import CoreText
import UIKit

/// A place on a Top 10 drawn as a tall outlined numeral standing on the view's bottom edge, at its leading side. The poster
/// beside it covers the numeral's trailing part, so the numeral reads as standing behind the artwork. Every single digit is
/// drawn at the same height; a two-digit rank is drawn a little narrower, and only if it must a little shorter, so that both
/// of its digits show with only the last one tucked under the poster.
package final class RankNumeralView: UIView {
    /// The proportions a Top 10 card keeps on every platform, measured in widths of its poster.
    package enum Geometry {
        /// The numeral's room in front of the poster.
        package static let room: CGFloat = 0.55
        /// How far a numeral may run on behind the poster: the view's own reach past the room.
        package static let behind: CGFloat = 0.6
        /// How far a two-digit rank may run on behind the poster, so its second digit still shows.
        package static let tuck: CGFloat = 0.1
        /// The numeral's height as a share of the artwork's.
        package static let height: CGFloat = 0.82
        /// The narrowest a two-digit rank is drawn, as a share of its natural width, before it is drawn shorter instead.
        package static let narrowest: CGFloat = 0.6

        /// The width of a card whose poster is `poster` wide.
        package static func cardWidth(poster: CGFloat) -> CGFloat {
            (poster * (1 + room)).rounded()
        }

        /// The width of the poster on a card `card` wide.
        package static func posterWidth(card: CGFloat) -> CGFloat {
            (card / (1 + room)).rounded(.down)
        }
    }

    package var rank = 1 {
        didSet { if rank != oldValue { setNeedsDisplay() } }
    }

    /// Drawn in the brighter colour, for a focused card.
    package var isHighlighted = false {
        didSet { if isHighlighted != oldValue { setNeedsDisplay() } }
    }

    package var outlineColor = Theme.Color.labelSecondary {
        didSet { setNeedsDisplay() }
    }

    package var highlightColor = Theme.Color.label {
        didSet { setNeedsDisplay() }
    }

    private static let outlineShare: CGFloat = 0.022
    private static let twoDigitKern: CGFloat = -0.04
    private static let referenceSize: CGFloat = 100

    package override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitLayoutDirection.self]) { (view: RankNumeralView, _: UITraitCollection) in
            view.setNeedsDisplay()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    package override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let numeral = String(rank)
        let lineWidth = max(1.5, (bounds.height * Self.outlineShare).rounded())
        let room = bounds.insetBy(dx: lineWidth, dy: lineWidth)
        let glyphs = Self.path(of: numeral)
        let shape = glyphs.boundingBoxOfPath
        guard room.width > 0, room.height > 0, shape.width > 0, shape.height > 0 else { return }
        let fit = Self.fit(shape.size, into: room, isTwoDigit: numeral.count > 1)
        let width = shape.width * fit.scale * fit.squeeze
        let left = effectiveUserInterfaceLayoutDirection == .rightToLeft ? room.maxX - width : room.minX
        var placement = CGAffineTransform(translationX: left, y: room.maxY)
            .scaledBy(x: fit.scale * fit.squeeze, y: fit.scale)
            .translatedBy(x: -shape.minX, y: -shape.maxY)
        guard let placed = glyphs.copy(using: &placement) else { return }
        let color = (isHighlighted ? highlightColor : outlineColor).resolvedColor(with: traitCollection)
        Self.drawOutline(of: placed, lineWidth: lineWidth, color: color, in: context)
    }

    /// The scale that stands a numeral of `size` (at the reference size) at the full height of `room`, and the horizontal
    /// squeeze a two-digit rank takes to show both digits. A rank still too wide after the narrowest squeeze is drawn shorter.
    private static func fit(_ size: CGSize, into room: CGRect, isTwoDigit: Bool) -> (scale: CGFloat, squeeze: CGFloat) {
        var scale = room.height * Geometry.height / size.height
        let reach = isTwoDigit ? Geometry.room + Geometry.tuck : Geometry.room + Geometry.behind
        let budget = room.width * reach / (Geometry.room + Geometry.behind)
        let natural = size.width * scale
        guard natural > budget else { return (scale, 1) }
        let squeeze = isTwoDigit ? max(Geometry.narrowest, budget / natural) : 1
        if natural * squeeze > budget { scale *= budget / (natural * squeeze) }
        return (scale, squeeze)
    }

    /// The numeral's glyph outlines at the reference size, y running down from the baseline.
    private static func path(of numeral: String) -> CGPath {
        let font = UIFont.systemFont(ofSize: referenceSize, weight: .black, width: .compressed) as CTFont
        let kern = numeral.count > 1 ? referenceSize * twoDigitKern : 0
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: numeral, attributes: [.font: font, .kern: kern]))
        let path = CGMutablePath()
        for case let run as CTRun in CTLineGetGlyphRuns(line) as NSArray {
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
            for (glyph, position) in zip(glyphs, positions) {
                var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: position.x, ty: -position.y)
                if let outline = CTFontCreatePathForGlyph(font, glyph, &flip) { path.addPath(outline) }
            }
        }
        return path
    }

    /// Draws only the band around the outside of the numeral's shape. Stroking a glyph also strokes the contours a display
    /// font overlaps inside it, which shows as stray marks, so the shape is drawn fat and its own fill is then cut out of it.
    private static func drawOutline(of shape: CGPath, lineWidth: CGFloat, color: UIColor, in context: CGContext) {
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.addPath(shape)
        context.setLineWidth(lineWidth * 2)
        context.setLineJoin(.round)
        context.setStrokeColor(color.cgColor)
        context.setFillColor(color.cgColor)
        context.drawPath(using: .fillStroke)
        context.setBlendMode(.clear)
        context.addPath(shape)
        context.fillPath()
        context.endTransparencyLayer()
    }
}
