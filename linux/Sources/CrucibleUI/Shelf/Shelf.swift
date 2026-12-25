import Foundation
import Kiln

/// The header above a shelf (`TVSectionHeaderView`): a headline title, quiet secondary text and an optional See All.
public struct SectionHeader: Hashable, Sendable {
    public var title: String
    public var secondaryText: String?
    public var hasSeeAll: Bool

    public init(title: String, secondaryText: String? = nil, hasSeeAll: Bool = false) {
        self.title = title
        self.secondaryText = secondaryText
        self.hasSeeAll = hasSeeAll
    }
}

/// A horizontal row of cards under a header (`TVShelf`): it scrolls sideways under a horizontal swipe, Shift with the
/// wheel, or the edge arrows that appear on hover for mice without a horizontal axis, and keeps the focused card in view.
/// Focus returns to the card it left when it comes back to the shelf. A shelf that `wraps` is a grid of as many cards per
/// line as fit instead, with nothing to scroll sideways: it shows `collapsedLines` lines (all of them when that is nil), and
/// Show All in the header opens the rest.
@MainActor
public final class ShelfView: View, NaturalWidthProviding {
    public var header: SectionHeader? { didSet { if header != oldValue { rebuildHeader() } } }
    public private(set) var items: [CardItem] = []
    public var style: CardStyle { didSet { if style != oldValue { setNeedsLayout() } } }
    /// Lays the cards out in lines that wrap at the width, for a list a mouse should see whole rather than scroll.
    public var wraps = false { didSet { if wraps != oldValue { relayoutPage() } } }
    /// The lines a wrapping shelf shows until it is opened; nil shows every line.
    public var collapsedLines: Int? = 2 { didSet { if collapsedLines != oldValue { relayoutPage() } } }
    public private(set) var isExpanded = false

    public var onActivate: ((CardItem) -> Void)?
    public var onFocus: ((CardItem) -> Void)?
    public var onPlay: ((CardItem) -> Bool)?
    public var onContextMenu: ((CardItem, Point?) -> Void)?
    public var onSeeAll: (() -> Void)?
    /// The hover watched toggle of a card; without it the cards offer none.
    public var onToggleWatched: ((CardItem) -> Void)?
    /// The pointer rested on a card.
    public var onHover: ((CardItem) -> Void)?
    /// The See All button's colour for a feature with its own identity; nil keeps the app's accent.
    public var seeAllTint: Color? {
        didSet { seeAll.tint = seeAllTint }
    }
    /// A small button that follows See All in the header (Home's YouTube row refreshes its feed from here); nil shows none.
    public var headerButton: ButtonView? {
        didSet {
            guard headerButton !== oldValue else { return }
            oldValue?.removeFromSuperview()
            if let headerButton { addSubview(headerButton) }
            setNeedsLayout()
        }
    }

    /// Holding the header down (its title with the pointer, or See All with Enter or a gamepad's A), or right-clicking it.
    public var onHoldHeader: (() -> Void)? {
        didSet { seeAll.onHold = onHoldHeader }
    }
    private var holding: Task<Void, Never>?
    private static let holdDelay = Duration.milliseconds(420)

    public let scroller = ScrollView(axis: .horizontal)
    private var cards: [String: CardView] = [:]
    private var order: [String] = []
    private let headerLabel = Label(font: Theme.current.type.headline, color: Theme.current.palette.label)
    private let secondaryLabel = Label(font: Theme.current.type.callout, color: Theme.current.palette.labelSecondary)
    private lazy var seeAll = ButtonView(style: .plain, title: Strings.text("See All"), symbol: "chevron.right", symbolTrailing: true)
    private let leadingArrow = ShelfArrow(direction: .left)
    private let trailingArrow = ShelfArrow(direction: .right)

    public init(header: SectionHeader?, style: CardStyle) {
        self.header = header
        self.style = style
        super.init()
        scroller.showsIndicator = false
        addSubview(scroller)
        headerLabel.isHeading = true
        addSubview(headerLabel)
        addSubview(secondaryLabel)
        leadingArrow.onPress = { [weak self] in self?.page(-1) }
        trailingArrow.onPress = { [weak self] in self?.page(1) }
        addSubview(leadingArrow)
        addSubview(trailingArrow)
        scroller.onScroll = { [weak self] _ in self?.updateArrows() }
        rebuildHeader()
    }

    public override var remembersFocus: Bool { true }
    public override var preferredFocusView: View? { order.first.flatMap { cards[$0] } }

    /// Focus coming down from the row above lands on the card below it, not on the header's buttons — See All or a row's
    /// own — which sit closer in the header and are reached by going up from the cards.
    public override func redirectedFocus(_ target: View, from origin: View, moving direction: Direction) -> View? {
        guard direction == .down, target === seeAll || target === headerButton else { return nil }
        return FocusEngine.nearest(from: origin, direction: .down, among: order.compactMap { cards[$0] })
    }

    /// Replaces the cards, keeping the views (and focus) of items that stay.
    public func setItems(_ newItems: [CardItem]) {
        items = newItems
        var next: [String: CardView] = [:]
        for item in newItems {
            if let card = cards[item.id] {
                card.item = item
                card.style = style
                next[item.id] = card
            } else {
                let card = CardView(item: item, style: style)
                card.onActivate = { [weak self] item in self?.onActivate?(item) }
                card.onFocus = { [weak self] item in self?.onFocus?(item) }
                card.onPlay = { [weak self] item in self?.onPlay?(item) ?? false }
                card.onContextMenu = { [weak self] item, point in self?.onContextMenu?(item, point) }
                card.onToggleWatched = { [weak self] item in self?.onToggleWatched?(item) }
                card.onHover = { [weak self] item in self?.onHover?(item) }
                card.hoverActions = { [weak self] in self?.hoverActions ?? [] }
                scroller.addSubview(card)
                next[item.id] = card
            }
        }
        for (id, card) in cards where next[id] == nil { card.removeFromSuperview() }
        cards = next
        order = newItems.map(\.id)
        setNeedsLayout()
        if wraps { superview?.setNeedsLayout() }
    }

    public func card(for id: String) -> CardView? { cards[id] }

    /// What its cards offer on hover, from the callbacks the screen set.
    private var hoverActions: CardHoverActions {
        var actions: CardHoverActions = []
        if onPlay != nil { actions.insert(.play) }
        if onToggleWatched != nil { actions.insert(.watched) }
        if onContextMenu != nil { actions.insert(.menu) }
        return actions
    }

    /// The header's See All, when the shelf has one.
    public var seeAllButton: View? { seeAll.superview == nil ? nil : seeAll }

    private func rebuildHeader() {
        headerLabel.text = header?.title ?? ""
        secondaryLabel.text = header?.secondaryText ?? ""
        updateSeeAll()
        setNeedsLayout()
    }

    /// The header's trailing button: Show All or Show Less on a wrapping shelf with more cards than its first lines hold,
    /// otherwise See All when the header asks for one.
    private func updateSeeAll() {
        seeAll.tint = seeAllTint
        if isCollapsible {
            seeAll.title = isExpanded ? Strings.text("Show Less") : Strings.text("Show All")
            seeAll.symbol = isExpanded ? "chevron.up" : "chevron.down"
            seeAll.onPress = { [weak self] in self?.toggleExpanded() }
        } else if header?.hasSeeAll == true {
            seeAll.title = Strings.text("See All")
            seeAll.symbol = "chevron.right"
            seeAll.onPress = { [weak self] in self?.onSeeAll?() }
        } else {
            seeAll.removeFromSuperview()
            return
        }
        if seeAll.superview == nil { addSubview(seeAll) }
    }

    private func toggleExpanded() {
        isExpanded.toggle()
        relayoutPage()
    }

    /// The shelf's height changed with its lines, so the page that stacks it lays out again.
    private func relayoutPage() {
        updateSeeAll()
        setNeedsLayout()
        superview?.setNeedsLayout()
    }

    private var lastWidth: Float = 0

    /// Whether this shelf wraps and holds more cards than its collapsed lines show.
    private var isCollapsible: Bool {
        guard wraps, let collapsedLines else { return false }
        return order.count > columns(width: lastWidth) * collapsedLines
    }

    private func columns(width: Float) -> Int {
        let metrics = Theme.current.metrics
        return max(1, Int(((width - pageSideMargin * 2 + metrics.gutter) / (style.itemWidth + metrics.gutter)).rounded(.down)))
    }

    /// The lines the cards fill across `width`, as many as show now.
    private func lines(width: Float) -> Int {
        let columns = columns(width: width)
        return (visibleCount(columns: columns) + columns - 1) / columns
    }

    /// How many cards show with `columns` to a line: all of them when open or when no lines are held back.
    private func visibleCount(columns: Int) -> Int {
        guard !isExpanded, let collapsedLines else { return order.count }
        return min(order.count, columns * collapsedLines)
    }

    private var headerHeight: Float { header == nil ? 0 : Theme.current.metrics.shelfHeaderHeight }

    /// The height this shelf takes: header, top room, cards, bottom room.
    public var preferredHeight: Float { height(for: lastWidth) }

    /// The height this shelf takes across `width`: one row of cards, or the lines of a wrapping shelf.
    public func height(for width: Float) -> Float {
        let metrics = Theme.current.metrics
        guard wraps else { return headerHeight + metrics.shelfTopInset + style.itemSize.height + metrics.shelfBottomInset }
        let count = max(lines(width: width), 1)
        return headerHeight + metrics.shelfTopInset + Float(count) * style.itemSize.height + Float(count - 1) * lineSpacing + metrics.shelfBottomInset
    }

    private var lineSpacing: Float { Theme.current.metrics.tv(32) }

    /// The width that shows every card of a shelf on one line with nothing to scroll, its header included, between the
    /// margins of `margin`: what a short shelf needs to stand beside another on a wide page. Nil for a shelf that wraps.
    public func naturalWidth(margin: Float) -> Float? {
        guard !wraps else { return nil }
        let metrics = Theme.current.metrics
        let count = Float(max(order.count, 1))
        let cards = count * style.itemWidth + (count - 1) * metrics.gutter
        var header: Float = 0
        if let title = self.header {
            let scale = window?.scale ?? 2
            header = TextLayout(title.title, font: Theme.current.type.headline, scale: scale).size.width
            if let secondary = title.secondaryText {
                header += metrics.tv(32) + TextLayout(secondary, font: Theme.current.type.callout, scale: scale).size.width
            }
            if title.hasSeeAll { header += metrics.tv(32) + seeAll.sizeThatFits(Size(width: 400, height: 100)).width }
            if let headerButton { header += metrics.tv(32) + headerButton.sizeThatFits(Size(width: 400, height: 100)).width }
        }
        return (max(cards, header) + margin * 2).rounded(.up)
    }

    public override func sizeThatFits(_ size: Size) -> Size {
        lastWidth = size.width
        return Size(width: size.width, height: height(for: size.width))
    }

    public override func layoutSubviews() {
        let metrics = Theme.current.metrics
        let margin = pageSideMargin
        lastWidth = frame.width
        updateSeeAll()
        headerLabel.font = Theme.current.type.headline
        headerLabel.color = Theme.current.palette.label
        secondaryLabel.font = Theme.current.type.callout
        secondaryLabel.color = Theme.current.palette.labelSecondary
        let headerBottom = headerHeight - metrics.sectionSpacing
        let titleSize = headerLabel.sizeThatFits(Size(width: frame.width - margin * 2, height: 100))
        headerLabel.frame = Rect(x: margin, y: headerBottom - titleSize.height, width: titleSize.width, height: titleSize.height)
        var x = headerLabel.frame.maxX + metrics.tv(32)
        if !secondaryLabel.text.isEmpty {
            let size = secondaryLabel.sizeThatFits(Size(width: frame.width - x - margin, height: 100))
            secondaryLabel.frame = Rect(x: x, y: headerLabel.frame.midY - size.height / 2, width: size.width, height: size.height)
            x = secondaryLabel.frame.maxX + metrics.tv(32)
        }
        var actionX = x - min(metrics.plainControlInset, metrics.tv(16))
        if seeAll.superview != nil {
            let size = seeAll.sizeThatFits(Size(width: 400, height: 100))
            seeAll.frame = Rect(x: actionX, y: headerLabel.frame.midY - size.height / 2, width: size.width, height: size.height)
            actionX = seeAll.frame.maxX + metrics.tv(16)
        }
        if let headerButton, headerButton.superview != nil {
            let size = headerButton.sizeThatFits(Size(width: 400, height: 100))
            headerButton.frame = Rect(x: actionX, y: headerLabel.frame.midY - size.height / 2, width: size.width, height: size.height)
        }
        let cardsTop = headerHeight
        let rowHeight = height(for: frame.width) - headerHeight
        scroller.frame = Rect(x: 0, y: cardsTop, width: frame.width, height: rowHeight)
        scroller.revealInsets = EdgeInsets(leading: margin, trailing: margin)
        if wraps {
            layoutWrapped(width: frame.width)
        } else {
            var cardX = margin
            for id in order {
                guard let card = cards[id] else { continue }
                card.style = style
                card.isHidden = false
                card.frame = Rect(x: cardX, y: metrics.shelfTopInset, width: style.itemWidth, height: style.itemSize.height)
                cardX += style.itemWidth + metrics.gutter
            }
            scroller.contentLength = cardX - metrics.gutter + margin
        }
        scroller.snapInterval = style.itemWidth + metrics.gutter
        scroller.wheelStep = style.itemWidth + metrics.gutter
        let arrowSize = metrics.tv(72)
        let arrowY = metrics.shelfTopInset + style.artworkSize.height / 2 - arrowSize / 2 + cardsTop
        leadingArrow.frame = Rect(x: margin * 0.25, y: arrowY, width: arrowSize, height: arrowSize)
        trailingArrow.frame = Rect(x: frame.width - margin * 0.25 - arrowSize, y: arrowY, width: arrowSize, height: arrowSize)
        updateArrows()
    }

    /// Places the cards in lines across `width`, hiding those past the lines a collapsed shelf shows, with nothing to scroll.
    private func layoutWrapped(width: Float) {
        let metrics = Theme.current.metrics
        lastWidth = width
        let columns = columns(width: width)
        let visible = visibleCount(columns: columns)
        for (index, id) in order.enumerated() {
            guard let card = cards[id] else { continue }
            card.style = style
            card.isHidden = index >= visible
            card.frame = Rect(x: pageSideMargin + Float(index % columns) * (style.itemWidth + metrics.gutter),
                              y: metrics.shelfTopInset + Float(index / columns) * (style.itemSize.height + lineSpacing),
                              width: style.itemWidth, height: style.itemSize.height)
        }
        scroller.contentLength = width
    }

    /// Scrolls a page of cards sideways (the edge arrows).
    private func page(_ direction: Float) {
        let metrics = Theme.current.metrics
        let stride = style.itemWidth + metrics.gutter
        let visible = max(1, ((frame.width - pageSideMargin * 2) / stride).rounded(.down))
        let target = (scroller.offset / stride).rounded() * stride + direction * visible * stride
        scroller.setOffset(target, animated: true)
    }

    private var hovering = false

    private func updateArrows() {
        let showLeading = hovering && !wraps && scroller.offset > 1
        let showTrailing = hovering && !wraps && scroller.offset < scroller.maximumOffset - 1
        leadingArrow.setShown(showLeading)
        trailingArrow.setShown(showTrailing)
    }

    public override var isPointerInteractive: Bool { true }
    public override var cursor: Cursor { .default }

    public override func hitTest(_ point: Point) -> View? {
        let hit = super.hitTest(point)
        let inside = bounds.contains(point)
        if inside != hovering {
            hovering = inside
            updateArrows()
        }
        return hit
    }

    public override func pointerExited() {
        hovering = false
        updateArrows()
    }

    public override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        guard let onHoldHeader, header != nil, point.y < headerHeight else { return false }
        if button == .secondary {
            onHoldHeader()
            return true
        }
        guard button == .primary else { return false }
        holding?.cancel()
        holding = Task { [weak self] in
            try? await Task.sleep(for: Self.holdDelay)
            guard !Task.isCancelled else { return }
            self?.onHoldHeader?()
        }
        return true
    }

    public override func pointerReleased(_ button: MouseButton, at point: Point, inside: Bool) {
        holding?.cancel()
    }
}

/// The round glass arrow at a shelf's edge, shown on hover when the shelf can scroll that way.
@MainActor
final class ShelfArrow: View {
    let direction: Direction
    var onPress: (() -> Void)?
    private var shown = Animated(0)
    private var hover = Animated(0)
    private var tone = GlassTone()

    init(direction: Direction) {
        self.direction = direction
        super.init()
    }

    func setShown(_ visible: Bool) {
        shown.set(visible ? 1 : 0, animation: .fade)
        startAnimating()
    }

    override var isPointerInteractive: Bool { shown.target > 0 }
    override var accessibilityLabel: String? { direction == .left ? Strings.text("Previous") : Strings.text("Next") }
    /// Left out for screen readers, which walk a shelf card by card with the focus; the arrows serve a mouse without a
    /// sideways wheel.
    override var accessibilityRole: AccessibilityRole { .none }

    override func pointerEntered() {
        hover.set(1, animation: .focus)
        startAnimating()
    }

    override func pointerExited() {
        hover.set(0, animation: .focus)
        startAnimating()
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        guard button == .primary, shown.target > 0 else { return false }
        onPress?()
        return true
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = [shown.advance(dt), hover.advance(dt), tone.advance(dt)].contains(true)
        setNeedsDisplay()
        return moving
    }

    override func draw(_ context: inout DrawContext) {
        guard shown.value > 0.01 else { return }
        let side = bounds.width
        context.faded(shown.value) { inner in
            inner.transformed(scale: 1 + 0.08 * hover.value, about: bounds.center) { lifted in
                if tone.update(lifted, rect: bounds) { startAnimating() }
                GlassStyle.capsule(in: bounds, light: Point(x: bounds.midX, y: bounds.minY), tone: tone.value, context: &lifted)
                let glyph = side * 0.42
                let symbol: Symbol = direction == .left ? "chevron.left" : "chevron.right"
                lifted.symbol(symbol, in: Rect(x: bounds.midX - glyph / 2, y: bounds.midY - glyph / 2, width: glyph, height: glyph),
                              color: GlassStyle.label(tone: tone.value))
            }
        }
    }
}

/// The translucent box a marquee drag draws over the cards it picks.
@MainActor
final class MarqueeBoxView: View {
    var rect: Rect? { didSet { if rect != oldValue { setNeedsDisplay() } } }

    override var isPointerInteractive: Bool { false }
    override func hitTest(_ point: Point) -> View? { nil }

    override func draw(_ context: inout DrawContext) {
        guard let rect else { return }
        let metrics = Theme.current.metrics
        let radius = metrics.cardCornerRadius
        context.fill(rect, radius: radius, color: Theme.current.palette.accent.withAlpha(0.16))
        context.stroke(rect, radius: radius, width: metrics.tv(2), color: Theme.current.palette.accent)
    }
}

/// A vertical grid of cards (a library, search results): as many columns as fit, rows spaced by the tvOS grid rhythm.
@MainActor
public final class CardGridView: View {
    public private(set) var items: [CardItem] = []
    public var aspect: Float = 1.5 { didSet { if aspect != oldValue { setNeedsLayout() } } }
    /// A fixed number of columns (Search's six posters or four episodes) in place of as many as fit.
    public var columns: Int? { didSet { if columns != oldValue { setNeedsLayout() } } }
    /// How many lines a card's title takes, in place of the grid's own choice (two for web videos, whose titles run long).
    public var titleLines: Int? { didSet { if titleLines != oldValue { setNeedsLayout() } } }
    public var onActivate: ((CardItem) -> Void)?
    public var onFocus: ((CardItem) -> Void)?
    public var onPlay: ((CardItem) -> Bool)?
    public var onContextMenu: ((CardItem, Point?) -> Void)?
    /// The hover watched toggle of a card; without it the cards offer none.
    public var onToggleWatched: ((CardItem) -> Void)?
    /// The pointer rested on a card.
    public var onHover: ((CardItem) -> Void)?
    private var cards: [String: CardView] = [:]
    private var order: [String] = []
    public private(set) var style: CardStyle = .poster
    /// The marquee box let go with these picks and where in window points: the screen offers a bulk action on them.
    public var onMarqueePicks: (([CardItem], Point) -> Void)?
    private var marqueeOrigin: Point?
    private var marqueePicked: Set<String> = []
    private let marqueeBox = MarqueeBoxView()
    private var gridDragStart: Point?
    private var gridDragHandedOff = false

    /// What its cards offer on hover, from the callbacks the screen set.
    private var hoverActions: CardHoverActions {
        var actions: CardHoverActions = []
        if onPlay != nil { actions.insert(.play) }
        if onToggleWatched != nil { actions.insert(.watched) }
        if onContextMenu != nil { actions.insert(.menu) }
        return actions
    }

    public override var remembersFocus: Bool { true }
    public override var preferredFocusView: View? { order.first.flatMap { cards[$0] } }

    public func setItems(_ newItems: [CardItem]) {
        items = newItems
        var next: [String: CardView] = [:]
        for item in newItems {
            if let card = cards[item.id] {
                card.item = item
                wireMarquee(card)
                next[item.id] = card
            } else {
                let card = CardView(item: item, style: style)
                card.onActivate = { [weak self] item in self?.onActivate?(item) }
                card.onFocus = { [weak self] item in self?.onFocus?(item) }
                card.onPlay = { [weak self] item in self?.onPlay?(item) ?? false }
                card.onContextMenu = { [weak self] item, point in self?.onContextMenu?(item, point) }
                card.onToggleWatched = { [weak self] item in self?.onToggleWatched?(item) }
                card.onHover = { [weak self] item in self?.onHover?(item) }
                card.hoverActions = { [weak self] in self?.hoverActions ?? [] }
                wireMarquee(card)
                addSubview(card)
                next[item.id] = card
            }
        }
        for (id, card) in cards where next[id] == nil { card.removeFromSuperview() }
        cards = next
        order = newItems.map(\.id)
        setNeedsLayout()
    }

    /// A press on the grid's own room begins a marquee drag like a card's does.
    public override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        guard button == .primary, onMarqueePicks != nil else { return false }
        gridDragStart = point
        gridDragHandedOff = false
        return true
    }

    public override func pointerDragged(to point: Point) {
        guard let start = gridDragStart else { return }
        if !gridDragHandedOff {
            guard abs(point.x - start.x) + abs(point.y - start.y) > CardView.dragThreshold else { return }
            gridDragHandedOff = true
            beginMarquee(at: start)
        }
        updateMarquee(to: point)
    }

    public override func pointerReleased(_ button: MouseButton, at point: Point, inside: Bool) {
        guard button == .primary, gridDragStart != nil else { return }
        gridDragStart = nil
        guard gridDragHandedOff else { return }
        gridDragHandedOff = false
        endMarquee(at: point)
    }

    /// A card's drags, in the card's points, become the grid's: the box begins on a card or on the grid's room alike.
    private func wireMarquee(_ card: CardView) {
        card.onDrag = onMarqueePicks == nil ? nil : { [weak self, weak card] phase in
            guard let self, let card else { return }
            switch phase {
            case .began(let point): self.beginMarquee(at: self.gridPoint(point, from: card))
            case .moved(let point): self.updateMarquee(to: self.gridPoint(point, from: card))
            case .ended(let point): self.endMarquee(at: self.gridPoint(point, from: card))
            }
        }
    }

    private func gridPoint(_ point: Point, from card: CardView) -> Point {
        Point(x: point.x + card.frame.minX, y: point.y + card.frame.minY)
    }

    /// The box begins: every card shows as choosable, none picked yet.
    private func beginMarquee(at point: Point) {
        marqueeOrigin = point
        marqueePicked = []
        for card in cards.values { mark(card, selected: false) }
        marqueeBox.frame = bounds
        addSubview(marqueeBox)
        marqueeBox.rect = nil
    }

    /// The box follows the pointer; the cards it covers are picked and the rest drop.
    private func updateMarquee(to point: Point) {
        guard let origin = marqueeOrigin else { return }
        let rect = Rect(x: min(origin.x, point.x), y: min(origin.y, point.y), width: abs(point.x - origin.x), height: abs(point.y - origin.y))
        marqueeBox.rect = rect
        var next: Set<String> = []
        for (id, card) in cards {
            let frame = card.frame
            let covered = frame.minX < rect.maxX && frame.maxX > rect.minX && frame.minY < rect.maxY && frame.maxY > rect.minY
            if covered { next.insert(id) }
            mark(card, selected: covered)
        }
        marqueePicked = next
    }

    /// The box ends: the picks, in the grid's order, go to the screen with where the pointer let go in window points.
    private func endMarquee(at point: Point) {
        guard marqueeOrigin != nil else { return }
        marqueeOrigin = nil
        let picks = order.compactMap { cards[$0] }.filter { marqueePicked.contains($0.item.id) }.map(\.item)
        marqueeBox.rect = nil
        if picks.isEmpty { clearMarquee() } else { onMarqueePicks?(picks, transformToWindow.apply(point)) }
    }

    /// The picks leave the cards, as the screen's bulk menu closes.
    public func clearMarquee() {
        for card in cards.values { mark(card, selected: nil) }
        marqueePicked = []
        marqueeBox.rect = nil
    }

    private func mark(_ card: CardView, selected: Bool?) {
        guard card.item.selection != selected else { return }
        var item = card.item
        item.selection = selected
        card.item = item
    }

    private var margin: Float { pageSideMargin }

    /// The cards' geometry: as wide as a poster's area allows, or as `columns` share the width.
    private func gridStyle(width: Float) -> CardStyle {
        var style = CardStyle.grid(aspect: aspect, width: width)
        if let titleLines { style.titleLines = titleLines }
        guard let columns else { return style }
        let metrics = Theme.current.metrics
        let itemWidth = ((width - metrics.gutter * Float(columns - 1)) / Float(columns)).rounded(.down)
        style.itemWidth = itemWidth
        style.artworkSize = Size(width: itemWidth, height: (itemWidth * aspect).rounded())
        return style
    }

    private func columnCount(style: CardStyle, width: Float) -> Int {
        columns ?? max(1, Theme.current.metrics.gridColumns(itemWidth: style.itemWidth, width: width))
    }

    /// The card showing the item at `index` in the grid's order.
    public func card(at index: Int) -> CardView? {
        order.indices.contains(index) ? cards[order[index]] : nil
    }

    /// The index of the item a card shows, for the focus to report where in the grid it is.
    public func index(of id: String) -> Int? {
        order.firstIndex(of: id)
    }

    /// The grid's height for `width`.
    public func height(for width: Float) -> Float {
        let metrics = Theme.current.metrics
        let style = gridStyle(width: width - margin * 2)
        let columns = columnCount(style: style, width: width - margin * 2)
        let rows = (order.count + columns - 1) / columns
        guard rows > 0 else { return 0 }
        return metrics.shelfTopInset + Float(rows) * style.itemSize.height + Float(rows - 1) * metrics.gridRowSpacing + metrics.shelfBottomInset
    }

    public override func sizeThatFits(_ size: Size) -> Size { Size(width: size.width, height: height(for: size.width)) }

    public override func layoutSubviews() {
        let metrics = Theme.current.metrics
        let width = frame.width - margin * 2
        style = gridStyle(width: width)
        let columns = columnCount(style: style, width: width)
        for (index, id) in order.enumerated() {
            guard let card = cards[id] else { continue }
            let row = index / columns
            let column = index % columns
            card.style = style
            card.frame = Rect(x: margin + Float(column) * (style.itemWidth + metrics.gutter),
                              y: metrics.shelfTopInset + Float(row) * (style.itemSize.height + metrics.gridRowSpacing),
                              width: style.itemWidth, height: style.itemSize.height)
        }
        if marqueeBox.superview != nil { marqueeBox.frame = bounds }
    }
}
