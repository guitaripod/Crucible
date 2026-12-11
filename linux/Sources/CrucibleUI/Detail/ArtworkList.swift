import Foundation
import Kiln

/// One season in `SeasonListView`.
public struct SeasonRowItem: Equatable, Sendable {
    public var id: String
    public var title: String
    /// What is watched of it, or that the server lacks it.
    public var detail: String?
    public var progress: Float?
    public var artwork: ArtworkSource?
    public var isSelected: Bool
    /// A season that has aired and that the server has none of, drawn faint with a dashed poster.
    public var isMissing: Bool

    public init(id: String, title: String, detail: String?, progress: Float?, artwork: ArtworkSource?, isSelected: Bool, isMissing: Bool) {
        self.id = id
        self.title = title
        self.detail = detail
        self.progress = progress
        self.artwork = artwork
        self.isSelected = isSelected
        self.isMissing = isMissing
    }
}

/// A show's seasons as a column of its own on a wide title page (the board's stand-in for the season menu): each with its
/// poster, what is watched of it and a progress line, the open one lit in the accent. A click or Enter opens one; Up and
/// Down move.
@MainActor
public final class SeasonListView: View {
    public var header: String = "" { didSet { if header != oldValue { setNeedsDisplay() } } }
    public private(set) var items: [SeasonRowItem] = []
    public var onSelect: ((SeasonRowItem) -> Void)?

    private var rows: [String: SeasonRowView] = [:]
    private var order: [String] = []

    public override var remembersFocus: Bool { true }
    public override var accessibilityRole: AccessibilityRole { .list }
    public override var accessibilityLabel: String? { header }
    public override var preferredFocusView: View? {
        order.lazy.compactMap { self.rows[$0] }.first { $0.item.isSelected } ?? order.first.flatMap { rows[$0] }
    }

    /// Focus coming in from outside, as Down from the actions, lands on the open season rather than the row nearest it.
    public override func redirectedFocus(_ target: View, from origin: View, moving direction: Direction) -> View? {
        preferredFocusView
    }

    public func setItems(_ newItems: [SeasonRowItem]) {
        items = newItems
        var next: [String: SeasonRowView] = [:]
        for item in newItems {
            let row = rows[item.id] ?? SeasonRowView(item: item)
            row.item = item
            row.list = self
            if row.superview == nil { addSubview(row) }
            next[item.id] = row
        }
        for (id, row) in rows where next[id] == nil { row.removeFromSuperview() }
        rows = next
        order = newItems.map(\.id)
        superview?.setNeedsLayout()
        setNeedsLayout()
    }

    public func row(for id: String) -> View? { rows[id] }

    private var headerHeight: Float { Theme.current.metrics.shelfHeaderHeight }
    static var rowHeight: Float { Theme.current.metrics.tv(150) }
    private static var spacing: Float { Theme.current.metrics.tv(8) }

    public override func sizeThatFits(_ size: Size) -> Size {
        let count = Float(order.count)
        let height = headerHeight + count * Self.rowHeight + max(count - 1, 0) * Self.spacing + Theme.current.metrics.tv(40)
        return Size(width: size.width, height: height.rounded(.up))
    }

    public override func layoutSubviews() {
        let x = pageSideMargin - Theme.current.metrics.tv(16)
        var y = headerHeight
        for id in order {
            rows[id]?.frame = Rect(x: x, y: y, width: frame.width - x * 2, height: Self.rowHeight)
            y += Self.rowHeight + Self.spacing
        }
    }

    public override func draw(_ context: inout DrawContext) {
        guard !header.isEmpty, let scale = window?.scale else { return }
        let theme = Theme.current
        let title = TextLayout(header, font: theme.type.headline, maxWidth: bounds.width - pageSideMargin * 2, maxLines: 1, scale: scale)
        context.text(title, at: Point(x: pageSideMargin, y: ((headerHeight - title.size.height) / 2).rounded()), color: theme.palette.label)
    }

    fileprivate func move(from row: SeasonRowView, by step: Int) -> Bool {
        guard let index = order.firstIndex(of: row.item.id) else { return false }
        let next = index + step
        guard order.indices.contains(next), let target = rows[order[next]] else { return false }
        window?.focus.focus(target, animated: true)
        return true
    }
}

/// One season of `SeasonListView`.
@MainActor
final class SeasonRowView: View {
    var item: SeasonRowItem { didSet { if item != oldValue { setNeedsDisplay() } } }
    weak var list: SeasonListView?

    private lazy var artwork = ArtworkSlot(owner: self)
    private var hover = Animated(0)
    private var pressed = false

    init(item: SeasonRowItem) {
        self.item = item
        super.init()
    }

    override var canBecomeFocused: Bool { true }
    override var accessibilityRole: AccessibilityRole { .listItem }
    override var accessibilityLabel: String? { [item.title, item.detail].compactMap { $0 }.joined(separator: ", ") }
    override var accessibilityValue: String? { item.isSelected ? Strings.lookup("Selected") : nil }
    override func cursor(at point: Point) -> Cursor { .pointer }

    private var poster: Rect {
        let metrics = Theme.current.metrics
        let height = bounds.height - metrics.tv(24)
        return Rect(x: metrics.tv(14), y: metrics.tv(12), width: (height * 2 / 3).rounded(), height: height)
    }

    override func pointerEntered() { animateHover() }

    override func pointerExited() {
        pressed = false
        animateHover()
    }

    private func animateHover() {
        hover.set(isHovered ? 1 : 0, animation: .timed(duration: 0.12, curve: .easeOut))
        startAnimating()
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        guard button == .primary else { return false }
        pressed = true
        setNeedsDisplay()
        return true
    }

    override func pointerReleased(_ button: MouseButton, at point: Point, inside: Bool) {
        guard button == .primary else { return }
        defer {
            pressed = false
            setNeedsDisplay()
        }
        guard pressed, inside else { return }
        window?.focus.focus(self, animated: true, reveal: false)
        list?.onSelect?(item)
    }

    override func activate() { list?.onSelect?(item) }
    override func focusDidChange(focused: Bool, animated: Bool) { setNeedsDisplay() }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        guard event.modifiers.isEmpty else { return false }
        switch event.key {
        case .up: return list?.move(from: self, by: -1) ?? false
        case .down: return list?.move(from: self, by: 1) ?? false
        default: return false
        }
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = [hover.advance(dt), artwork.advance(dt)].contains(true)
        setNeedsDisplay()
        return moving
    }

    override func draw(_ context: inout DrawContext) {
        let theme = Theme.current
        let metrics = theme.metrics
        let palette = theme.palette
        guard let window else { return }
        let scale = window.scale
        let art = poster
        if artwork.source != item.artwork || (artwork.texture == nil && item.artwork != nil) {
            let width = metrics.imagePixelWidth(points: art.width, scale: scale)
            artwork.show(item.artwork, pixelWidth: width, pixelHeight: Int((Float(width) * 3 / 2).rounded(.up)), redraw: false)
        }
        let focused = isFocused && window.isFocusVisible
        let lit = max(hover.value, pressed ? 1 : 0)
        if item.isSelected {
            context.fill(bounds, radius: metrics.radiusS, color: palette.accent.withAlpha(0.16 + 0.06 * lit))
        } else if lit > 0.01 || focused {
            context.fill(bounds, radius: metrics.radiusS, color: palette.label.withAlpha(0.06 + 0.04 * lit))
        }
        if focused { context.stroke(bounds, radius: metrics.radiusS, width: max(metrics.tv(3), 1.5), color: palette.accent) }
        context.faded(item.isMissing && !item.isSelected && lit < 0.5 ? metrics.watchedDimming : 1) { faded in
            drawPoster(in: art, context: &faded)
            drawText(beside: art, scale: scale, context: &faded)
        }
    }

    private func drawPoster(in art: Rect, context: inout DrawContext) {
        let metrics = Theme.current.metrics
        let palette = Theme.current.palette
        let radius = metrics.radiusXS
        if item.isMissing {
            context.stroke(art, radius: radius, width: max(metrics.tv(3), 1.5), color: palette.labelTertiary)
            let glyph = art.width * 0.4
            context.symbol("circle.dashed", in: Rect(x: art.midX - glyph / 2, y: art.midY - glyph / 2, width: glyph, height: glyph), color: palette.labelTertiary)
            return
        }
        if let texture = artwork.texture, artwork.opacity > 0 {
            if artwork.opacity < 1 { context.fill(art, radius: radius, color: palette.surfaceRaised) }
            context.image(texture, in: art, radius: radius, opacity: artwork.opacity)
        } else {
            context.fill(art, radius: radius, color: palette.surfaceRaised)
            let glyph = art.width * 0.4
            context.symbol("tv", in: Rect(x: art.midX - glyph / 2, y: art.midY - glyph / 2, width: glyph, height: glyph), color: palette.labelTertiary)
        }
    }

    private func drawText(beside art: Rect, scale: Float, context: inout DrawContext) {
        let theme = Theme.current
        let metrics = theme.metrics
        let palette = theme.palette
        let x = art.maxX + metrics.tv(24)
        let width = max(bounds.width - x - metrics.tv(20), metrics.tv(80))
        let title = TextLayout(item.title, font: theme.type.headline, maxWidth: width, maxLines: 1, scale: scale)
        let detail = item.detail.flatMap { $0.isEmpty ? nil : TextLayout($0, font: theme.type.callout, maxWidth: width, maxLines: 1, scale: scale) }
        let bar = item.progress.map { _ in metrics.progressBarThickness } ?? 0
        let gap = metrics.tv(6)
        let total = title.size.height + (detail.map { gap + $0.size.height } ?? 0) + (bar > 0 ? metrics.tv(14) + bar : 0)
        var y = ((art.midY - total / 2) * scale).rounded() / scale
        context.text(title, at: Point(x: x, y: y), color: item.isSelected ? palette.accentText : palette.label)
        y += title.size.height
        if let detail {
            y += gap
            context.text(detail, at: Point(x: x, y: y), color: palette.labelSecondary)
            y += detail.size.height
        }
        if let progress = item.progress {
            y += metrics.tv(14)
            ProgressBarStyle.draw(progress: progress, in: Rect(x: x, y: y, width: min(width, metrics.tv(260)), height: bar), onArt: false, context: &context)
        }
    }
}
