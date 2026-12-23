import Foundation
import Kiln

/// How something the viewer has covered says so: a small capsule with a closed eye over the middle of what is out of focus, or
/// the eye alone where the words do not fit.
@MainActor
public enum CoverStyle {
    /// Draws the capsule with `text` centred in `rect`.
    public static func drawBadge(_ text: String, in rect: Rect, scale: Float, opacity: Float = 1, context: inout DrawContext) {
        guard opacity > 0.01 else { return }
        let metrics = Theme.current.metrics
        let palette = Theme.current.palette
        let font = Theme.current.type.cardSubtitle
        let glyph = font.size * 1.15
        let padding = metrics.tv(22)
        let gap = metrics.tv(12)
        let layout = TextLayout(text, font: font, scale: scale)
        let height = layout.size.height + metrics.tv(18)
        let words = padding * 2 + glyph + gap + layout.size.width
        let fits = words <= rect.width
        let size = Size(width: fits ? words : height, height: height)
        let capsule = Rect(x: ((rect.midX - size.width / 2) * scale).rounded() / scale, y: ((rect.midY - size.height / 2) * scale).rounded() / scale,
                           width: size.width, height: size.height)
        context.faded(opacity) { faded in
            faded.fill(capsule, radius: capsule.height / 2, color: palette.surfaceHigh.withAlpha(0.88))
            faded.stroke(capsule, radius: capsule.height / 2, width: 1 / max(scale, 1), color: palette.separator)
            faded.symbol("eye.slash", in: Rect(x: fits ? capsule.x + padding : capsule.midX - glyph / 2, y: capsule.midY - glyph / 2, width: glyph, height: glyph),
                         color: palette.labelSecondary)
            guard fits else { return }
            faded.text(layout, at: Point(x: capsule.x + padding + glyph + gap, y: capsule.midY - layout.size.height / 2), color: palette.label)
        }
    }
}
