import Foundation
import Kiln

/// One row of `ArtworkListView`: a season or a person.
public struct ArtworkRowItem: Equatable, Sendable {
    public var id: String
    public var title: String
    /// What is watched of a season, that the server lacks it, or the part a person plays.
    public var detail: String?
    public var progress: Float?
    public var artwork: ArtworkSource?
    /// The initials on their gradient that a person without a photo shows.
    public var monogram: CardItem.Monogram?
    public var isSelected: Bool
    /// A season that has aired and that the server has none of, drawn faint with a dashed poster.
    public var isMissing: Bool

    public init(id: String, title: String, detail: String?, progress: Float? = nil, artwork: ArtworkSource?, monogram: CardItem.Monogram? = nil,
                isSelected: Bool = false, isMissing: Bool = false) {
        self.id = id
        self.title = title
        self.detail = detail
        self.progress = progress
        self.artwork = artwork
        self.monogram = monogram
        self.isSelected = isSelected
        self.isMissing = isMissing
    }
}

/// A column of artwork beside a title and a line under it, for a wide title page's board: a show's seasons (the stand-in
/// for the season menu), each with its poster, what is watched of it and a progress line and the open one lit in the
/// accent; or a title's cast and crew, each in a round portrait over the part they play. A click or Enter opens one, a
/// right click or the Menu key opens its menu; Up and Down move.
@MainActor
public final class ArtworkListView: View {
    public enum Shape: Sendable {
        case poster, portrait
    }

    public var header: String = "" { didSet { if header != oldValue { setNeedsDisplay() } } }
    public var secondaryHeader: String? { didSet { if secondaryHeader != oldValue { setNeedsDisplay() } } }
    public private(set) var items: [ArtworkRowItem] = []
    public var onSelect: ((ArtworkRowItem) -> Void)?
    public var onContextMenu: ((ArtworkRowItem, Point?) -> Void)?
    public let shape: Shape

    private var rows: [String: ArtworkRowView] = [:]
    private var order: [String] = []

    public init(shape: Shape = .poster) {
        self.shape = shape
        super.init()
    }

    public override var remembersFocus: Bool { true }
    public override var accessibilityRole: AccessibilityRole { .list }
    public override var accessibilityLabel: String? { header }
    public override var preferredFocusView: View? {
        order.lazy.compactMap { self.rows[$0] }.first { $0.item.isSelected } ?? order.first.flatMap { rows[$0] }
    }

    /// Focus coming in from outside, as Down from the actions, lands on the open season rather than the row nearest it; a
    /// list with nothing open takes it on the row nearest.
    public override func redirectedFocus(_ target: View, from origin: View, moving direction: Direction) -> View? {
        items.contains(where: \.isSelected) ? preferredFocusView : nil
    }

    public func setItems(_ newItems: [ArtworkRowItem]) {
        items = newItems
        var next: [String: ArtworkRowView] = [:]
        for item in newItems {
            let row = rows[item.id] ?? ArtworkRowView(item: item)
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
    var rowHeight: Float { Theme.current.metrics.tv(shape == .poster ? 150 : 132) }
    private static var spacing: Float { Theme.current.metrics.tv(8) }

    public override func sizeThatFits(_ size: Size) -> Size {
        let count = Float(order.count)
        let height = headerHeight + count * rowHeight + max(count - 1, 0) * Self.spacing + Theme.current.metrics.tv(40)
        return Size(width: size.width, height: height.rounded(.up))
    }

    public override func layoutSubviews() {
        let x = pageSideMargin - Theme.current.metrics.tv(16)
        var y = headerHeight
        for id in order {
            rows[id]?.frame = Rect(x: x, y: y, width: frame.width - x * 2, height: rowHeight)
            y += rowHeight + Self.spacing
        }
    }

    public override func draw(_ context: inout DrawContext) {
        guard !header.isEmpty, let scale = window?.scale else { return }
        let theme = Theme.current
        let width = bounds.width - pageSideMargin * 2
        let title = TextLayout(header, font: theme.type.headline, maxWidth: width, maxLines: 1, scale: scale)
        let top = ((headerHeight - title.size.height) / 2).rounded()
        context.text(title, at: Point(x: pageSideMargin, y: top), color: theme.palette.label)
        let gap = theme.metrics.tv(24)
        guard let secondaryHeader, !secondaryHeader.isEmpty, title.size.width + gap < width else { return }
        let layout = TextLayout(secondaryHeader, font: theme.type.callout, maxWidth: width - title.size.width - gap, maxLines: 1, scale: scale)
        context.text(layout, at: Point(x: pageSideMargin + title.size.width + gap, y: top + title.size.height - layout.size.height),
                     color: theme.palette.labelSecondary)
    }

    fileprivate func move(from row: ArtworkRowView, by step: Int) -> Bool {
        guard let index = order.firstIndex(of: row.item.id) else { return false }
        let next = index + step
        guard order.indices.contains(next), let target = rows[order[next]] else { return false }
        window?.focus.focus(target, animated: true)
        return true
    }
}

/// One row of `ArtworkListView`.
@MainActor
final class ArtworkRowView: View {
    var item: ArtworkRowItem { didSet { if item != oldValue { setNeedsDisplay() } } }
    weak var list: ArtworkListView?

    private lazy var artwork = ArtworkSlot(owner: self)
    private var hover = Animated(0)
    private var pressed = false

    init(item: ArtworkRowItem) {
        self.item = item
        super.init()
    }

    override var canBecomeFocused: Bool { true }
    override var accessibilityRole: AccessibilityRole { .listItem }
    override var accessibilityLabel: String? { [item.title, item.detail].compactMap { $0 }.joined(separator: ", ") }
    override var accessibilityValue: String? { item.isSelected ? Strings.lookup("Selected") : nil }
    override func cursor(at point: Point) -> Cursor { .pointer }

    private var isPortrait: Bool { list?.shape == .portrait }

    private var poster: Rect {
        let metrics = Theme.current.metrics
        let height = bounds.height - metrics.tv(24)
        return Rect(x: metrics.tv(14), y: metrics.tv(12), width: isPortrait ? height : (height * 2 / 3).rounded(), height: height)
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
        switch button {
        case .primary:
            pressed = true
            setNeedsDisplay()
            return true
        case .secondary:
            guard let onContextMenu = list?.onContextMenu else { return false }
            onContextMenu(item, transformToWindow.apply(point))
            return true
        default:
            return false
        }
    }

    override func showContextMenu(at point: Point?) -> Bool {
        guard let onContextMenu = list?.onContextMenu else { return false }
        let frame = frameInWindow
        onContextMenu(item, point ?? Point(x: frame.minX + poster.maxX, y: frame.maxY))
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
            let height = isPortrait ? width : Int((Float(width) * 3 / 2).rounded(.up))
            artwork.show(item.artwork, pixelWidth: width, pixelHeight: height, redraw: false)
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
        if isPortrait {
            drawPortrait(in: art, context: &context)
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

    /// A person's photo in a circle, or their initials on their own gradient while there is none.
    private func drawPortrait(in art: Rect, context: inout DrawContext) {
        let palette = Theme.current.palette
        let radius = art.width / 2
        let opacity = artwork.texture == nil ? 0 : artwork.opacity
        if opacity < 1 {
            context.faded(1 - opacity) { faded in
                if let monogram = item.monogram {
                    faded.gradient(art, axis: .diagonal, stops: [(0, monogram.top), (1, monogram.bottom)], radius: radius)
                    let layout = TextLayout(monogram.initials.isEmpty ? "?" : monogram.initials,
                                            font: Font(size: (art.height * 0.34).rounded(), weight: .semibold), scale: window?.scale ?? 1)
                    faded.text(layout, at: Point(x: (art.midX - layout.size.width / 2).rounded(), y: (art.midY - layout.size.height / 2).rounded()),
                               color: palette.onArt)
                } else {
                    faded.fill(art, radius: radius, color: palette.surfaceRaised)
                    let glyph = art.width * 0.4
                    faded.symbol("person", in: Rect(x: art.midX - glyph / 2, y: art.midY - glyph / 2, width: glyph, height: glyph), color: palette.labelTertiary)
                }
            }
        }
        if let texture = artwork.texture, opacity > 0 {
            context.image(texture, in: art, radius: radius, opacity: opacity, circle: true)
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
