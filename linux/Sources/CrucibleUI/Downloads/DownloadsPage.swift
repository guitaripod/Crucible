import Foundation
import Kiln

/// What the Downloads page shows: the page's own title and summary, the videos still arriving, the ones already saved to
/// this computer, and the words of the state it shows while it has neither.
public struct DownloadsPageModel: Hashable, Sendable {
    /// A video being saved now, as one of the page's arriving rows: its picture, name, the step it is on, how much of it
    /// is done and the quiet line about speed or time left.
    public struct Active: Hashable, Sendable {
        public var id: String
        public var artwork: ArtworkSource?
        public var title: String
        public var subtitle: String?
        public var phase: CardItem.Download.Phase
        public var fraction: Double?
        public var detail: String?

        public init(id: String, artwork: ArtworkSource? = nil, title: String, subtitle: String? = nil,
                    phase: CardItem.Download.Phase, fraction: Double? = nil, detail: String? = nil) {
            self.id = id
            self.artwork = artwork
            self.title = title
            self.subtitle = subtitle
            self.phase = phase
            self.fraction = fraction
            self.detail = detail
        }
    }

    public var title: String
    public var summary: String?
    public var activeTitle: String
    public var active: [Active]
    public var completedTitle: String
    public var completed: [CardItem]
    public var emptyTitle: String
    public var emptyMessage: String

    public init(title: String, summary: String? = nil, activeTitle: String, active: [Active] = [],
                completedTitle: String, completed: [CardItem] = [], emptyTitle: String, emptyMessage: String) {
        self.title = title
        self.summary = summary
        self.activeTitle = activeTitle
        self.active = active
        self.completedTitle = completedTitle
        self.completed = completed
        self.emptyTitle = emptyTitle
        self.emptyMessage = emptyMessage
    }
}

/// The Downloads screen: a pushed page's title over the videos still arriving, each a row with its picture, its progress
/// and a way to stop it, then the ones already saved as a grid of landscape cards. Acting on a row or a card opens its
/// video, a right click offers its menu, and with nothing on either list the page shows its empty state instead.
@MainActor
public final class DownloadsPage: View {
    /// What the page shows; a new model lays the page out again and redraws it.
    public var model: DownloadsPageModel { didSet { if model != oldValue { applyModel() } } }
    /// An arriving row or a saved card was activated, with its id.
    public var onActivate: ((String) -> Void)?
    /// The stop control of the arriving row with this id.
    public var onCancel: ((String) -> Void)?
    /// The menu of an arriving row, anchored at a rect in window points.
    public var onMenu: ((String, Rect) -> Void)?
    /// The menu of a saved card, anchored at a rect in window points.
    public var onCardMenu: ((CardItem, Rect) -> Void)?
    /// The page scrolled to this offset, for the window's chrome.
    public var onScroll: ((Float) -> Void)?

    private let page = PageView()
    private let heading = ScreenTitleView(title: "")
    private let activeHeader = SectionTitleView(title: "")
    private let activeList = DownloadsActiveList()
    private let completedHeader = SectionTitleView(title: "")
    private let grid = CardGridView()
    private let state = StateView()
    private var shownEmpty: (title: String, message: String)?

    public init(model: DownloadsPageModel) {
        self.model = model
        super.init()
        [page, state].forEach(addSubview)
        page.setSections([heading, activeHeader, activeList, completedHeader, grid])
        grid.aspect = 9.0 / 16.0
        grid.titleLines = 2
        grid.onActivate = { [weak self] card in self?.onActivate?(card.id) }
        grid.onContextMenu = { [weak self] card, point in self?.showCardMenu(card, at: point) }
        activeList.onActivate = { [weak self] id in self?.onActivate?(id) }
        activeList.onCancel = { [weak self] id in self?.onCancel?(id) }
        activeList.onMenu = { [weak self] id, rect in self?.onMenu?(id, rect) }
        page.onScroll = { [weak self] offset in self?.onScroll?(offset) }
        applyModel()
    }

    /// The height the page's content needs across `width`: the pushed screen's clearance, the heading, the arriving rows
    /// and the saved cards, stacked as the page stacks them. An empty page fills the height it is offered, so its state
    /// stays centred in the window the way `WebListScreen`'s does; a full page that another page scrolls is as tall as its
    /// content.
    public override func sizeThatFits(_ size: Size) -> Size {
        let content = contentHeight(width: size.width)
        let empty = model.active.isEmpty && model.completed.isEmpty
        return Size(width: size.width, height: empty ? max(content, size.height) : content)
    }

    public override var preferredFocusView: View? {
        if let first = model.active.first, let row = activeList.row(for: first.id) { return row }
        if !model.completed.isEmpty { return grid }
        return state
    }

    public override func layoutSubviews() {
        page.topInset = Theme.current.metrics.tabBarClearance
        page.frame = bounds
        state.frame = bounds
    }

    /// The height the page stacks to across `width`, section by section, as its own page lays them out: the same heights
    /// that page will measure, so an outer page scrolls this one and it never scrolls twice.
    private func contentHeight(width: Float) -> Float {
        let metrics = Theme.current.metrics
        var height = metrics.tabBarClearance
        height += heading.sizeThatFits(Size(width: width, height: 0)).height
        if !model.active.isEmpty {
            height += activeHeader.sizeThatFits(Size(width: width, height: 0)).height
            height += DownloadsActiveList.height(for: width, count: model.active.count)
        }
        if !model.completed.isEmpty {
            height += completedHeader.sizeThatFits(Size(width: width, height: 0)).height
            height += grid.height(for: width)
        }
        return height
    }

    public override func draw(_ context: inout DrawContext) {
        context.fill(bounds, color: Theme.current.palette.canvas)
    }

    /// Rebuilds the page from the model: the heading, both sections and whether either has anything in it. The finished
    /// cards are ready before the last arriving row goes, so focus leaving that row lands on them, and the empty state is
    /// replaced only when its words change so a progress update never takes the focus back while it shows.
    private func applyModel() {
        let empty = model.active.isEmpty && model.completed.isEmpty
        if heading.title != model.title { heading.title = model.title }
        let summary = empty ? nil : model.summary
        if heading.summary != summary { heading.summary = summary }
        if activeHeader.title != model.activeTitle { activeHeader.title = model.activeTitle }
        if completedHeader.title != model.completedTitle { completedHeader.title = model.completedTitle }
        if grid.items != model.completed { grid.setItems(model.completed) }
        completedHeader.isHidden = model.completed.isEmpty
        grid.isHidden = model.completed.isEmpty
        activeList.setItems(model.active)
        activeHeader.isHidden = model.active.isEmpty
        activeList.isHidden = model.active.isEmpty
        if empty {
            if shownEmpty?.title != model.emptyTitle || shownEmpty?.message != model.emptyMessage {
                state.show(.empty(title: model.emptyTitle, message: model.emptyMessage.isEmpty ? nil : model.emptyMessage,
                                  symbol: "arrow.down.circle", action: nil))
                shownEmpty = (model.emptyTitle, model.emptyMessage)
            }
            state.isHidden = false
        } else {
            state.isHidden = true
            shownEmpty = nil
        }
        page.setNeedsLayout()
        superview?.setNeedsLayout()
        setNeedsLayout()
        setNeedsDisplay()
    }

    /// Anchors a saved card's menu at the pointer, or under the card from the keyboard.
    private func showCardMenu(_ card: CardItem, at point: Point?) {
        let anchor: Rect
        if let point {
            anchor = Rect(x: point.x, y: point.y, width: 1, height: 1)
        } else if let index = grid.index(of: card.id), let view = grid.card(at: index) {
            let frame = view.frameInWindow
            anchor = Rect(x: frame.minX, y: frame.maxY, width: 1, height: 1)
        } else {
            anchor = Rect(x: frameInWindow.midX, y: frameInWindow.midY, width: 1, height: 1)
        }
        onCardMenu?(card, anchor)
    }
}

/// The arriving rows stacked under their heading, inset to the page's margins, at the height of the videos' pictures.
@MainActor
private final class DownloadsActiveList: View {
    private var items: [DownloadsPageModel.Active] = []
    private var rows: [String: DownloadsActiveRow] = [:]

    var onActivate: ((String) -> Void)?
    var onCancel: ((String) -> Void)?
    var onMenu: ((String, Rect) -> Void)?

    override var remembersFocus: Bool { true }
    override var preferredFocusView: View? { items.first.flatMap { rows[$0.id] } }

    func row(for id: String) -> View? {
        rows[id]
    }

    func setItems(_ newItems: [DownloadsPageModel.Active]) {
        guard newItems != items else { return }
        items = newItems
        var next: [String: DownloadsActiveRow] = [:]
        for item in newItems {
            let row = rows[item.id] ?? DownloadsActiveRow(item: item)
            row.item = item
            row.onActivate = { [weak self] id in self?.onActivate?(id) }
            row.onCancel = { [weak self] id in self?.onCancel?(id) }
            row.onMenu = { [weak self] id, rect in self?.onMenu?(id, rect) }
            if row.superview == nil { addSubview(row) }
            next[item.id] = row
        }
        for (id, row) in rows where next[id] == nil { row.removeFromSuperview() }
        rows = next
        setNeedsLayout()
        setNeedsDisplay()
    }

    private var margin: Float { Theme.current.metrics.sideMargin }

    /// The room between two arriving rows.
    private static var spacing: Float { Theme.current.metrics.tv(20) }

    /// The height the list takes across `width` with `count` rows: the room above the first, each a picture high, the gaps
    /// between them and the room under the last.
    static func height(for width: Float, count: Int) -> Float {
        guard count > 0 else { return 0 }
        let metrics = Theme.current.metrics
        let rowWidth = max(width - metrics.sideMargin * 2, 1)
        let rowHeight = DownloadsActiveRow.height(for: rowWidth)
        return metrics.shelfTopInset + Float(count) * rowHeight + Float(count - 1) * spacing + metrics.tv(32)
    }

    override func sizeThatFits(_ size: Size) -> Size {
        Size(width: size.width, height: Self.height(for: size.width, count: items.count))
    }

    override func layoutSubviews() {
        let width = max(frame.width - margin * 2, 1)
        let height = DownloadsActiveRow.height(for: width)
        var y = Theme.current.metrics.shelfTopInset
        for item in items {
            guard let row = rows[item.id] else { continue }
            row.frame = Rect(x: margin, y: y, width: width, height: height)
            y += height + Self.spacing
        }
    }
}

/// One video arriving: its picture on the left, its name and the line about it in the middle, and on the right the step
/// it is on with how much is done over a thin progress bar, beside a small stop button. The row lifts onto the light
/// focus plate like every other desk row, its stop button comes forward under the pointer, and a right click offers the
/// video's menu.
@MainActor
private final class DownloadsActiveRow: View {
    var item: DownloadsPageModel.Active {
        didSet {
            guard item != oldValue else { return }
            apply(oldValue)
        }
    }
    var onActivate: ((String) -> Void)?
    var onCancel: ((String) -> Void)?
    var onMenu: ((String, Rect) -> Void)?

    private enum Zone: Equatable {
        case cancel
    }

    private struct Texts {
        let title: TextLayout
        let subtitle: TextLayout?
        let detail: TextLayout?
    }

    private struct PhaseLine {
        let phase: TextLayout
        let percent: TextLayout?
    }

    private struct Geometry {
        let art: Rect
        let cancel: Rect
        let bar: Rect
        let textX: Float
        let textWidth: Float
    }

    private lazy var artwork = ArtworkSlot(owner: self)
    private var focus = Animated(0)
    private var hover = Animated(0)
    private var press = Animated(0)
    private var shownFraction = Animated(0)
    private var sweep: Float = 0
    private var hoveredZone: Zone?
    private var pressedZone: Zone?
    private var pressedByPointer = false
    private var art = Rect.zero
    private var loadedArtwork = false
    private var laidOut: (width: Float, scale: Float, signature: String, texts: Texts)?
    private var laidOutPhase: (signature: String, width: Float, scale: Float, line: PhaseLine)?

    init(item: DownloadsPageModel.Active) {
        self.item = item
        super.init()
        if let fraction = item.fraction { shownFraction.reset(Float(min(max(fraction, 0), 1))) }
    }

    override var canBecomeFocused: Bool { true }
    override var accessibilityLabel: String? {
        [item.title, item.subtitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
    override var accessibilityValue: String? {
        guard let fraction = item.fraction else { return phaseWord }
        let percent = Int((min(max(fraction, 0), 1) * 100).rounded())
        return String(format: Strings.lookup("%@, %lld percent"), phaseWord, percent)
    }
    override var accessibilityHint: String? {
        onMenu == nil ? nil : Strings.lookup("Press the Menu key for more options")
    }
    override var overdraw: Float { Theme.current.metrics.focusShadowRadius * 2 }

    /// A row is as tall as its picture plus the room above and below it.
    static func height(for width: Float) -> Float {
        let metrics = Theme.current.metrics
        return (thumbnailWidth(for: width) * 9 / 16).rounded() + metrics.tv(44)
    }

    private static func thumbnailWidth(for width: Float) -> Float {
        let metrics = Theme.current.metrics
        return min(metrics.tv(320), max(metrics.tv(280), width * 0.12)).rounded()
    }

    private var rasterScale: Float { window?.scale ?? 1 }

    override func sizeThatFits(_ size: Size) -> Size {
        Size(width: size.width, height: Self.height(for: size.width))
    }

    override func didMoveToWindow() {
        if item.fraction == nil { startAnimating() }
    }

    private func apply(_ old: DownloadsPageModel.Active) {
        if item.artwork != old.artwork { loadedArtwork = false }
        if Self.signature(of: item) != Self.signature(of: old) { laidOut = nil }
        if let fraction = item.fraction {
            let target = Float(min(max(fraction, 0), 1))
            if old.fraction == nil {
                shownFraction.reset(target)
            } else if shownFraction.target != target {
                shownFraction.set(target, animation: .timed(duration: 0.2, curve: .easeOut))
                startAnimating()
            }
        }
        if item.fraction == nil { startAnimating() }
        setNeedsLayout()
        setNeedsDisplay()
    }

    private static func signature(of item: DownloadsPageModel.Active) -> String {
        [item.title, item.subtitle ?? "", item.detail ?? ""].joined(separator: "\u{1}")
    }

    private func placeArtwork() {
        guard bounds.height > 0 else { return }
        let width = Self.thumbnailWidth(for: bounds.width)
        let height = (width * 9 / 16).rounded()
        let placed = Rect(x: Theme.current.metrics.rowInset, y: ((bounds.height - height) / 2).rounded(), width: width, height: height)
        guard placed != art else { return }
        art = placed
        loadedArtwork = false
        setNeedsDisplay()
    }

    private func loadArtwork() {
        guard !loadedArtwork, let window, art.width > 0 else { return }
        loadedArtwork = true
        let pixels = Theme.current.metrics.imagePixelWidth(points: art.width, scale: window.scale)
        let height = Int((Float(pixels) * art.height / art.width).rounded(.up))
        artwork.show(item.artwork, pixelWidth: pixels, pixelHeight: height, redraw: false)
    }

    /// The row's parts for its width: the picture, the stop button at the trailing edge, the progress bar ending before
    /// that button, and the text column between the picture and the bar.
    private func geometry() -> Geometry {
        let metrics = Theme.current.metrics
        let rect = bounds
        let artWidth = Self.thumbnailWidth(for: rect.width)
        let artHeight = (artWidth * 9 / 16).rounded()
        let art = Rect(x: metrics.rowInset, y: ((rect.height - artHeight) / 2).rounded(), width: artWidth, height: artHeight)
        let cancelSide = metrics.tv(52)
        let cancel = Rect(x: rect.width - metrics.rowInset - cancelSide, y: ((rect.height - cancelSide) / 2).rounded(),
                          width: cancelSide, height: cancelSide)
        let barRight = cancel.minX - metrics.tv(32)
        let textX = art.maxX + metrics.tv(32)
        let roomForBar = barRight - textX - metrics.tv(240) - metrics.tv(32)
        let barWidth = min(min(metrics.tv(760), max(metrics.tv(440), rect.width * 0.34)), max(roomForBar, metrics.tv(160)))
        let bar = Rect(x: barRight - barWidth, y: 0, width: barWidth, height: metrics.progressBarThickness)
        return Geometry(art: art, cancel: cancel, bar: bar, textX: textX,
                        textWidth: max(metrics.tv(100), bar.minX - metrics.tv(32) - textX))
    }

    private func texts(width: Float) -> Texts {
        let type = Theme.current.type
        let scale = rasterScale
        let signature = Self.signature(of: item)
        if let laidOut, laidOut.width == width, laidOut.scale == scale, laidOut.signature == signature { return laidOut.texts }
        let title = TextLayout(item.title, font: type.cardTitle, maxWidth: width, maxLines: 1, scale: scale)
        let subtitle = item.subtitle.flatMap {
            $0.isEmpty ? nil : TextLayout($0, font: type.cardSubtitle, maxWidth: width, maxLines: 1, scale: scale)
        }
        let detail = item.detail.flatMap {
            $0.isEmpty ? nil : TextLayout($0, font: type.footnote, maxWidth: width, maxLines: 1, scale: scale)
        }
        let texts = Texts(title: title, subtitle: subtitle, detail: detail)
        laidOut = (width, scale, signature, texts)
        return texts
    }

    private func blockHeight(_ texts: Texts) -> Float {
        let metrics = Theme.current.metrics
        var height = texts.title.size.height
        if let subtitle = texts.subtitle { height += metrics.captionLabelSpacing + subtitle.size.height }
        if let detail = texts.detail { height += metrics.tv(6) + detail.size.height }
        return height
    }

    /// The step's word, in the language the app speaks.
    private var phaseWord: String {
        switch item.phase {
        case .downloading:
            return Strings.lookup("Downloading")
        case .finishing:
            return Strings.lookup("Finishing")
        case .converting:
            return Strings.lookup("Converting")
        }
    }

    /// How much of the download is done, or nil while the step reports nothing.
    private var percentText: String? {
        guard let fraction = item.fraction else { return nil }
        let percent = Int((min(max(fraction, 0), 1) * 100).rounded())
        return String(format: Strings.lookup("%lld%%"), percent)
    }

    /// The step and, when there is one, the percentage, laid out for `width` and kept until either changes.
    private func phaseLine(width: Float) -> PhaseLine {
        let percentText = percentText
        let word = phaseWord
        let signature = word + "\u{1}" + (percentText ?? "")
        let scale = rasterScale
        if let laidOutPhase, laidOutPhase.signature == signature, laidOutPhase.width == width, laidOutPhase.scale == scale {
            return laidOutPhase.line
        }
        let type = Theme.current.type
        let metrics = Theme.current.metrics
        let gap = metrics.tv(14)
        let percent = percentText.map { TextLayout($0, font: type.cardTitle, maxWidth: width, maxLines: 1, scale: scale) }
        let room = width - (percent.map { $0.size.width + gap } ?? 0)
        let text = percent == nil ? String(format: Strings.lookup("%@…"), word) : word
        let phase = TextLayout(text, font: type.cardSubtitle, maxWidth: max(room, metrics.tv(36)), maxLines: 1, scale: scale)
        let line = PhaseLine(phase: phase, percent: percent)
        laidOutPhase = (signature, width, scale, line)
        return line
    }

    override func layoutSubviews() {
        placeArtwork()
    }

    private func update() {
        let focused = isFocused && (window?.isFocusVisible ?? false)
        focus.set(focused ? 1 : 0, animation: .timed(duration: Durations.focus, curve: .easeInOut))
        hover.set(isHovered && !focused ? 1 : 0, animation: .focus)
        startAnimating()
    }

    override func focusDidChange(focused: Bool, animated: Bool) {
        update()
    }

    override func focusVisibilityDidChange(_ visible: Bool) {
        if isFocused { update() }
    }

    override func pointerEntered() {
        update()
    }

    override func pointerExited() {
        pressedByPointer = false
        pressedZone = nil
        hoveredZone = nil
        press.set(0, animation: .press)
        update()
        setNeedsDisplay()
    }

    override func pointerMoved(to point: Point) {
        let zone = cancelRect.contains(point) ? Zone.cancel : nil
        guard zone != hoveredZone else { return }
        hoveredZone = zone
        setNeedsDisplay()
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        if button == .secondary, let onMenu {
            window?.focus.focus(self, animated: true, reveal: false)
            let origin = frameInWindow.origin
            onMenu(item.id, Rect(x: origin.x + point.x, y: origin.y + point.y, width: 1, height: 1))
            return true
        }
        guard button == .primary else { return false }
        if cancelRect.contains(point) {
            pressedZone = .cancel
            setNeedsDisplay()
            return true
        }
        pressedByPointer = true
        press.set(1, animation: .press)
        startAnimating()
        return true
    }

    override func pointerReleased(_ button: MouseButton, at point: Point, inside: Bool) {
        guard button == .primary else { return }
        if pressedZone == .cancel {
            pressedZone = nil
            setNeedsDisplay()
            guard inside, cancelRect.contains(point) else { return }
            onCancel?(item.id)
            return
        }
        press.set(0, animation: .press)
        startAnimating()
        if pressedByPointer && inside {
            window?.focus.focus(self, animated: true, reveal: false)
            onActivate?(item.id)
        }
        pressedByPointer = false
    }

    override func activate() {
        press.reset(1)
        press.set(0, animation: .press)
        startAnimating()
        onActivate?(item.id)
    }

    override func showContextMenu(at point: Point?) -> Bool {
        guard let onMenu else { return false }
        let frame = frameInWindow
        let anchor = point.map { Rect(x: frame.x + $0.x, y: frame.y + $0.y, width: 1, height: 1) }
            ?? Rect(x: frame.maxX - Theme.current.metrics.tv(120), y: frame.maxY, width: 1, height: 1)
        onMenu(item.id, anchor)
        return true
    }

    override func tooltip(at point: Point) -> String? {
        if cancelRect.contains(point) { return cancelName }
        guard Theme.current.density == .desk, let scale = window?.scale else { return nil }
        let title = TextLayout(item.title, font: Theme.current.type.cardTitle, scale: scale)
        let room = geometry().textWidth
        return title.size.width > room ? [item.title, item.subtitle].compactMap { $0 }.joined(separator: " · ") : nil
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        var moving = [focus.advance(dt), hover.advance(dt), press.advance(dt), shownFraction.advance(dt), artwork.advance(dt)]
        if item.fraction == nil, !Animation.reduceMotion {
            sweep = (sweep + dt / 1.8).truncatingRemainder(dividingBy: 1)
            moving.append(true)
        }
        setNeedsDisplay()
        return moving.contains(true)
    }

    /// The stop control's whole target, a little larger than the circle it draws: enough to hold still under the focus
    /// lift, which carries the drawn button outward by a row's growth at each side.
    private var cancelRect: Rect {
        let cushion = Theme.current.metrics.rowFocusGrowth
        return geometry().cancel.insetBy(-cushion, -cushion)
    }

    private var cancelName: String {
        Strings.lookup("Cancel Download")
    }

    override func draw(_ context: inout DrawContext) {
        loadArtwork()
        let theme = Theme.current
        let metrics = theme.metrics
        let palette = theme.palette
        let rect = bounds
        let scale = rasterScale
        let geometry = geometry()
        let texts = texts(width: geometry.textWidth)
        let line = phaseLine(width: geometry.bar.width)
        let ink = palette.label.mixed(with: palette.onFocusFill, amount: focus.value)
        let secondary = palette.labelSecondary.mixed(with: palette.onFocusFillSecondary, amount: focus.value)
        let tertiary = palette.labelTertiary.mixed(with: palette.onFocusFillSecondary, amount: focus.value)
        let lift = 1 + (metrics.rowScale(width: rect.width) - 1) * focus.value
        let dip = 1 - (1 - metrics.pressedScale) * press.value
        context.transformed(scale: lift * dip, about: rect.center) { inner in
            drawPlate(in: &inner)
            drawArtwork(in: &inner, at: geometry.art)
            let top = ((rect.height - blockHeight(texts)) / 2 * scale).rounded() / scale
            var y = top
            inner.text(texts.title, at: Point(x: geometry.textX, y: y), color: ink)
            y += texts.title.size.height
            if let subtitle = texts.subtitle {
                y += metrics.captionLabelSpacing
                inner.text(subtitle, at: Point(x: geometry.textX, y: y), color: secondary)
                y += subtitle.size.height
            }
            if let detail = texts.detail {
                y += metrics.tv(6)
                inner.text(detail, at: Point(x: geometry.textX, y: y), color: tertiary)
            }
            let phaseY = top + (texts.title.size.height - line.phase.size.height) / 2
            drawPhase(line, within: geometry, top: phaseY, ink: ink, secondary: secondary, context: &inner)
            drawCancel(in: geometry.cancel, ink: ink, quiet: secondary, scale: scale, context: &inner)
        }
    }

    private func drawPlate(in context: inout DrawContext) {
        let metrics = Theme.current.metrics
        let palette = Theme.current.palette
        let scale = rasterScale
        let radius = metrics.cardCornerRadius
        if focus.value > 0.01 {
            context.shadow(bounds, radius: radius, blur: metrics.focusShadowRadius, offsetY: metrics.focusShadowOffset,
                           opacity: metrics.focusShadowOpacity * focus.value)
            context.fill(bounds, radius: radius, color: palette.focusFill.withAlpha(focus.value))
        } else {
            context.fill(bounds, radius: radius, color: palette.surface)
            context.stroke(bounds, radius: radius, width: 1 / max(scale, 1), color: palette.separator)
            if hover.value > 0.01 {
                context.fill(bounds, radius: radius, color: palette.label.withAlpha(0.05 * hover.value))
            }
        }
    }

    private func drawArtwork(in context: inout DrawContext, at rect: Rect) {
        let palette = Theme.current.palette
        let radius = Theme.current.metrics.cardCornerRadius
        let opacity = artwork.texture == nil ? 0 : artwork.opacity
        if opacity < 1 {
            context.fill(rect, radius: radius, color: palette.surfaceRaised)
            let glyph = min(rect.width, rect.height) * 0.24
            context.symbol("play.rectangle", in: Rect(x: rect.midX - glyph / 2, y: rect.midY - glyph / 2, width: glyph, height: glyph),
                           color: palette.labelTertiary.multipliedAlpha(1 - opacity))
        }
        if let texture = artwork.texture, opacity > 0 {
            context.image(texture, in: rect, radius: radius, opacity: opacity)
        }
    }

    private func drawPhase(_ line: PhaseLine, within geometry: Geometry, top: Float, ink: Color, secondary: Color,
                           context: inout DrawContext) {
        let metrics = Theme.current.metrics
        let bar = Rect(x: geometry.bar.x, y: top + line.phase.size.height + metrics.artCaptionSpacing, width: geometry.bar.width,
                       height: geometry.bar.height)
        if let percent = line.percent {
            let percentX = bar.maxX - percent.size.width
            context.text(percent, at: Point(x: percentX, y: top + line.phase.baseline - percent.baseline), color: ink)
            let dot = metrics.tv(5)
            let dotX = percentX - metrics.tv(14) - dot
            context.fill(Rect(x: dotX, y: top + (line.phase.size.height - dot) / 2, width: dot, height: dot), radius: dot / 2,
                         color: secondary)
            context.text(line.phase, at: Point(x: dotX - metrics.tv(14) - line.phase.size.width, y: top), color: secondary)
        } else {
            context.text(line.phase, at: Point(x: bar.maxX - line.phase.size.width, y: top), color: secondary)
        }
        drawBar(in: bar, context: &context)
    }

    private func drawBar(in rect: Rect, context: inout DrawContext) {
        let palette = Theme.current.palette
        let radius = rect.height / 2
        if item.fraction != nil {
            ProgressBarStyle.draw(progress: shownFraction.value, in: rect, onArt: false, context: &context)
            return
        }
        context.fill(rect, radius: radius, color: palette.surfaceHigh)
        if Animation.reduceMotion {
            context.fill(rect, radius: radius, color: palette.accent.withAlpha(0.35))
            return
        }
        let segment = rect.width * 0.3
        let x = rect.x + sweep * max(rect.width - segment, 0)
        context.clipped(to: rect) { inner in
            inner.fill(Rect(x: x, y: rect.y, width: segment, height: rect.height), radius: radius, color: palette.accent)
        }
    }

    private func drawCancel(in rect: Rect, ink: Color, quiet: Color, scale: Float, context: inout DrawContext) {
        let lit = hoveredZone == .cancel || pressedZone == .cancel
        let present = lit || hover.value > 0.01
        if present {
            context.fill(rect, radius: rect.width / 2, color: ink.withAlpha(lit ? 0.16 : 0.07))
        }
        context.stroke(rect, radius: rect.width / 2, width: 1 / max(scale, 1), color: quiet.withAlpha(lit ? 0.5 : 0.22))
        let glyph = rect.width * 0.42
        context.symbol("xmark", in: Rect(x: rect.midX - glyph / 2, y: rect.midY - glyph / 2, width: glyph, height: glyph),
                       color: lit ? ink : quiet.multipliedAlpha(0.85))
    }
}
