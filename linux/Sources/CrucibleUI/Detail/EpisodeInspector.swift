import Foundation
import Kiln

/// The episode a wide show page reads beside its list (the board's inspector, as Tailscode's model picker reads the row under
/// the pointer): its still large with the progress on it, what it is, Play or Resume, the watched toggle and its own page,
/// the whole summary and its facts. It follows the keyboard at once and a pointer that rests on a row, and keeps the last
/// episode when the pointer leaves the list, so it never changes under a viewer reading it.
@MainActor
public final class EpisodeInspectorView: View {
    public private(set) var item: CardItem?
    public private(set) var facts: [(key: String, value: String)] = []
    public var onPlay: ((CardItem) -> Void)?
    public var onToggleWatched: ((CardItem) -> Void)?
    public var onDetails: ((CardItem) -> Void)?
    public var onContextMenu: ((CardItem, Point?) -> Void)?
    /// The viewer clicked the episode's covered synopsis, to see it.
    public var onRevealSummary: ((CardItem) -> Void)?
    /// Where the synopsis was drawn last while it is covered.
    private var coveredSummary: Rect?

    private lazy var artwork = ArtworkSlot(owner: self)
    private let play = ButtonView(style: .primary, title: nil)
    private let watched = ButtonView(style: .glass, title: nil)
    private let details = ButtonView(style: .glass, title: Strings.lookup("Episode Details"), symbol: "info.circle")
    private var stillHover = Animated(0)
    private var pressedStill = false

    public override init(frame: Rect = .zero) {
        super.init(frame: frame)
        for button in [play, watched, details] { addSubview(button) }
        play.onPress = { [weak self] in self?.item.map { self?.onPlay?($0) } }
        watched.onPress = { [weak self] in self?.item.map { self?.onToggleWatched?($0) } }
        details.onPress = { [weak self] in self?.item.map { self?.onDetails?($0) } }
    }

    public override var remembersFocus: Bool { true }
    public override var preferredFocusView: View? { play }
    public override var accessibilityRole: AccessibilityRole { item == nil ? .none : .group }
    public override var accessibilityLabel: String? { item?.spokenLabel }

    /// Shows `newItem` with `newFacts`; the same episode again only refreshes what changed about it.
    public func show(_ newItem: CardItem?, facts newFacts: [(key: String, value: String)]) {
        let sameFacts = newFacts.count == facts.count && zip(newFacts, facts).allSatisfy { $0.key == $1.key && $0.value == $1.value }
        guard newItem != item || !sameFacts else { return }
        item = newItem
        facts = newFacts
        isHidden = newItem == nil
        updateButtons()
        superview?.setNeedsLayout()
        setNeedsLayout()
        setNeedsDisplay()
    }

    private func updateButtons() {
        guard let item else { return }
        play.title = item.primaryName ?? (item.hasProgress ? Strings.lookup("Resume") : Strings.lookup("Play"))
        play.symbol = item.primarySymbol
        watched.isHidden = !item.canToggleWatched || onToggleWatched == nil
        watched.title = item.isWatched ? Strings.lookup("Mark as Unwatched") : Strings.lookup("Mark as Watched")
        watched.symbol = item.isWatched ? "eye.slash" : "checkmark.circle"
        details.isHidden = onDetails == nil || !item.isPlayButton
    }

    // MARK: Geometry

    private var inset: Float { Theme.current.metrics.tv(28) }
    private var panel: Rect { Rect(x: pageSideMargin, y: Theme.current.metrics.tv(24), width: max(bounds.width - pageSideMargin * 2, 1), height: panelHeight(width: bounds.width)) }

    private func still(in panel: Rect) -> Rect {
        let width = panel.width - inset * 2
        return Rect(x: panel.x + inset, y: panel.y + inset, width: width, height: (width * 9 / 16).rounded())
    }

    private struct Text {
        var eyebrow: TextLayout?
        var title: TextLayout
        var meta: TextLayout?
        var summary: TextLayout?
        var facts: [(key: TextLayout, value: TextLayout)]
    }

    private func text(width: Float, scale: Float) -> Text? {
        guard let item else { return nil }
        let type = Theme.current.type
        return Text(
            eyebrow: item.eyebrow.flatMap { $0.isEmpty ? nil : TextLayout($0.uppercased(), font: type.eyebrow, maxWidth: width, maxLines: 1, scale: scale) },
            title: TextLayout(item.title, font: type.title3, maxWidth: width, maxLines: 2, scale: scale),
            meta: item.subtitle.flatMap { $0.isEmpty ? nil : TextLayout($0, font: type.callout, maxWidth: width, maxLines: 2, scale: scale) },
            summary: item.summary.flatMap {
                $0.isEmpty ? nil : TextLayout($0, font: type.body, maxWidth: width, maxLines: 14, scale: scale).blurred(item.coversSummary)
            },
            facts: facts.map {
                (TextLayout($0.key.uppercased(), font: type.caption1, maxWidth: factWidth(width), maxLines: 1, scale: scale),
                 TextLayout($0.value, font: type.callout, maxWidth: factWidth(width), maxLines: 3, scale: scale))
            }
        )
    }

    private var gap: Float { Theme.current.metrics.tv(18) }
    private var factGap: Float { Theme.current.metrics.tv(32) }
    private func factWidth(_ width: Float) -> Float { ((width - factGap) / 2).rounded(.down) }

    /// The facts two to a line, as the title page's Information grid has them: each line as tall as its taller fact.
    private func factLines(_ facts: [(key: TextLayout, value: TextLayout)]) -> [Float] {
        let spacing = Theme.current.metrics.tv(4)
        return stride(from: 0, to: facts.count, by: 2).map { start in
            facts[start..<min(start + 2, facts.count)].map { $0.key.size.height + spacing + $0.value.size.height }.max() ?? 0
        }
    }

    private func buttonsHeight(width: Float) -> Float {
        buttonFrames(origin: Point(x: 0, y: 0), width: width).map(\.maxY).max() ?? 0
    }

    private func buttonFrames(origin: Point, width: Float) -> [Rect] {
        let metrics = Theme.current.metrics
        let spacing = metrics.tv(20)
        var frames: [Rect] = []
        var x = origin.x
        var y = origin.y
        var lineHeight: Float = 0
        for button in [play, watched, details] where !button.isHidden {
            let size = button.sizeThatFits(Size(width: width, height: 200))
            if x > origin.x, x + size.width > origin.x + width {
                x = origin.x
                y += lineHeight + spacing
                lineHeight = 0
            }
            frames.append(Rect(x: x, y: y, width: size.width, height: size.height))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return frames
    }

    private func panelHeight(width: Float) -> Float {
        let metrics = Theme.current.metrics
        let panelWidth = max(width - pageSideMargin * 2, 1)
        let inner = panelWidth - inset * 2
        guard let laid = text(width: inner, scale: window?.scale ?? 1) else { return 0 }
        var height = inset + (inner * 9 / 16).rounded() + gap
        if let eyebrow = laid.eyebrow { height += eyebrow.size.height + metrics.tv(6) }
        height += laid.title.size.height
        if let meta = laid.meta { height += metrics.tv(8) + meta.size.height }
        height += gap + buttonsHeight(width: inner)
        if let summary = laid.summary { height += gap + summary.size.height }
        for line in factLines(laid.facts) { height += gap + line }
        return height + inset
    }

    public override func sizeThatFits(_ size: Size) -> Size {
        guard item != nil else { return Size(width: size.width, height: 0) }
        return Size(width: size.width, height: panelHeight(width: size.width) + Theme.current.metrics.tv(24) + Theme.current.metrics.sectionSpacing)
    }

    /// Where the buttons start: under the title and its facts line.
    private func buttonsTop(in panel: Rect, laid: Text) -> Float {
        let metrics = Theme.current.metrics
        var y = still(in: panel).maxY + gap
        if let eyebrow = laid.eyebrow { y += eyebrow.size.height + metrics.tv(6) }
        y += laid.title.size.height
        if let meta = laid.meta { y += metrics.tv(8) + meta.size.height }
        return y + gap
    }

    public override func layoutSubviews() {
        let panel = panel
        let inner = panel.width - inset * 2
        guard let laid = text(width: inner, scale: window?.scale ?? 1) else { return }
        let frames = buttonFrames(origin: Point(x: panel.x + inset, y: buttonsTop(in: panel, laid: laid)), width: inner)
        for (button, frame) in zip([play, watched, details].filter { !$0.isHidden }, frames) { button.frame = frame }
    }

    // MARK: Pointer

    public override func cursor(at point: Point) -> Cursor {
        still(in: panel).contains(point) || isOverCoveredSummary(point) ? .pointer : .default
    }

    private func isOverCoveredSummary(_ point: Point) -> Bool {
        onRevealSummary != nil && coveredSummary?.contains(point) == true
    }

    public override func pointerMoved(to point: Point) {
        let over: Float = still(in: panel).contains(point) ? 1 : 0
        guard stillHover.target != over else { return }
        stillHover.set(over, animation: .timed(duration: 0.12, curve: .easeOut))
        startAnimating()
    }

    public override func pointerExited() {
        pressedStill = false
        stillHover.set(0, animation: .timed(duration: 0.12, curve: .easeOut))
        startAnimating()
    }

    public override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        guard let item else { return false }
        switch button {
        case .primary:
            if isOverCoveredSummary(point) {
                onRevealSummary?(item)
                return true
            }
            guard still(in: panel).contains(point) else { return false }
            pressedStill = true
            setNeedsDisplay()
            return true
        case .secondary:
            guard let onContextMenu else { return false }
            onContextMenu(item, transformToWindow.apply(point))
            return true
        default:
            return false
        }
    }

    public override func pointerReleased(_ button: MouseButton, at point: Point, inside: Bool) {
        guard button == .primary, pressedStill else { return }
        pressedStill = false
        setNeedsDisplay()
        if still(in: panel).contains(point), let item { onPlay?(item) }
    }

    public override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = [stillHover.advance(dt), artwork.advance(dt)].contains(true)
        setNeedsDisplay()
        return moving
    }

    // MARK: Drawing

    public override func draw(_ context: inout DrawContext) {
        guard let item, let scale = window?.scale else { return }
        let theme = Theme.current
        let metrics = theme.metrics
        let palette = theme.palette
        let panel = panel
        let inner = panel.width - inset * 2
        guard let laid = text(width: inner, scale: scale) else { return }
        context.fill(panel, radius: metrics.radiusM, color: palette.surface)
        let art = still(in: panel)
        drawStill(item, in: art, scale: scale, context: &context)
        var y = art.maxY + gap
        let x = art.x
        if let eyebrow = laid.eyebrow {
            context.text(eyebrow, at: Point(x: x, y: y), color: palette.accentText)
            y += eyebrow.size.height + metrics.tv(6)
        }
        context.text(laid.title, at: Point(x: x, y: y), color: palette.label)
        y += laid.title.size.height
        if let meta = laid.meta {
            y += metrics.tv(8)
            context.text(meta, at: Point(x: x, y: y), color: palette.labelSecondary)
            y += meta.size.height
        }
        y += gap + buttonsHeight(width: inner)
        coveredSummary = nil
        if let summary = laid.summary {
            y += gap
            if item.coversSummary { coveredSummary = Rect(origin: Point(x: x, y: y), size: summary.size) }
            context.text(summary, at: Point(x: x, y: y), color: palette.labelSecondary)
            y += summary.size.height
        }
        for (line, height) in factLines(laid.facts).enumerated() {
            y += gap
            for side in 0..<2 {
                let index = line * 2 + side
                guard index < laid.facts.count else { continue }
                let factX = x + Float(side) * (factWidth(inner) + factGap)
                context.text(laid.facts[index].key, at: Point(x: factX, y: y), color: palette.labelTertiary)
                context.text(laid.facts[index].value, at: Point(x: factX, y: y + laid.facts[index].key.size.height + metrics.tv(4)), color: palette.label)
            }
            y += height
        }
    }

    private func drawStill(_ item: CardItem, in art: Rect, scale: Float, context: inout DrawContext) {
        let metrics = Theme.current.metrics
        let palette = Theme.current.palette
        if artwork.source != item.artwork || (artwork.texture == nil && item.artwork != nil) {
            let width = metrics.imagePixelWidth(points: art.width, scale: scale)
            artwork.show(item.artwork, pixelWidth: width, pixelHeight: Int((Float(width) * 9 / 16).rounded(.up)), redraw: false)
        }
        let radius = metrics.cardCornerRadius
        if let texture = artwork.texture, artwork.opacity > 0 {
            if artwork.opacity < 1 { context.fill(art, radius: radius, color: palette.surfaceRaised) }
            context.image(texture, in: art, radius: radius, opacity: artwork.opacity)
        } else {
            context.fill(art, radius: radius, color: palette.surfaceRaised)
            let glyph = art.height * 0.24
            context.symbol(item.placeholderSymbol, in: Rect(x: art.midX - glyph / 2, y: art.midY - glyph / 2, width: glyph, height: glyph),
                           color: palette.labelTertiary)
        }
        if item.hasProgress, let progress = item.progress {
            let inset = metrics.badgeInset
            let thickness = metrics.progressBarThickness
            ProgressBarStyle.draw(progress: Float(progress), in: Rect(x: art.x + inset, y: art.maxY - inset - thickness, width: art.width - inset * 2,
                                                                      height: thickness), onArt: true, context: &context)
        }
        let shown = max(stillHover.value, pressedStill ? 1 : 0)
        guard shown > 0.01 else { return }
        let side = metrics.tv(120)
        let button = Rect(x: art.midX - side / 2, y: art.midY - side / 2, width: side, height: side)
        context.faded(shown) { faded in
            faded.fill(button, radius: side / 2, color: pressedStill ? palette.accent : Color.shade(0.62))
            let glyph = button.insetBy(side * 0.32, side * 0.32)
            faded.symbol(item.primarySymbol, in: item.primarySymbol == "play.fill" ? glyph.offsetBy(side * 0.03, 0) : glyph, color: palette.onArt)
        }
    }
}
