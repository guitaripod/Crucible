import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln

/// The watch bar over a web video: what is playing, the panels as tabs that open and close them in the sheet (several
/// at once), Like and Dislike with their counts, and Follow, Watch Later and the rest of the menu. It floats over a picture that keeps the whole window.
@MainActor
final class WebWatchToolbar: View {
    private(set) var layout: WebWatchLayout
    private(set) var entry: WebEntry?
    private(set) var video: WebVideo?
    var openPanels: Set<WebWatchLayout.Panel> = [] { didSet { if openPanels != oldValue { refreshTabs() } } }
    var isFollowing = false { didSet { refreshActions() } }
    var isSaved = false { didSet { refreshActions() } }

    var onSelectPanel: ((WebWatchLayout.Panel) -> Void)?
    var onPanelMenu: ((WebWatchLayout.Panel, Rect) -> Void)?
    var onFollow: (() -> Void)?
    var onSave: (() -> Void)?
    var onMore: ((Rect) -> Void)?
    var onRate: ((WebRating) -> Void)?
    var onEscape: (() -> Void)?

    private let titleLabel = Label("", font: Theme.current.type.headline, color: Theme.current.palette.label, maxLines: 1)
    private let bylineLabel = Label("", font: Theme.current.type.footnote, color: Theme.current.palette.labelSecondary, maxLines: 1)
    private let followButton = WebWatchBarButton(symbol: "person.badge.plus", name: String(localized: "Follow", comment: "Button that follows a channel"))
    private let saveButton = WebWatchBarButton(symbol: "clock", name: WebCopy.watchLater)
    private let moreButton = WebWatchBarButton(symbol: "ellipsis", name: String(localized: "More", comment: "Button that opens the rest of a web video's actions"))
    private let ratingView = WebWatchRatingView()
    private var tabs: [WebWatchLayout.Panel: WebWatchTab] = [:]

    init(layout: WebWatchLayout) {
        self.layout = layout
        super.init()
        followButton.onPress = { [weak self] in self?.onFollow?() }
        saveButton.onPress = { [weak self] in self?.onSave?() }
        moreButton.onPress = { [weak self] in
            guard let self else { return }
            self.onMore?(self.moreButton.transformToWindow.apply(self.moreButton.bounds))
        }
        ratingView.onPress = { [weak self] rating in self?.onRate?(rating) }
        ratingView.isHidden = true
        [titleLabel, bylineLabel, ratingView, followButton, saveButton, moreButton].forEach(addSubview)
        refreshTabs()
        refreshActions()
    }

    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .default }
    override var accessibilityRole: AccessibilityRole { .toolbar }
    override var accessibilityLabel: String? { String(localized: "Watch", comment: "The bar over a web video, with its panels and actions") }

    /// A click on the bar itself does nothing, rather than reaching the picture and pausing.
    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool { true }

    /// The wheel over the bar does nothing rather than seeking the picture under it.
    override func scrolled(_ event: ScrollEvent) -> Bool { true }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        guard event.key == .escape || event.key == .back else { return false }
        onEscape?()
        return true
    }

    func show(_ entry: WebEntry, video: WebVideo?) {
        self.entry = entry
        self.video = video
        refreshTitle()
    }

    func setLayout(_ newLayout: WebWatchLayout) {
        let arrangement = layout.panels != newLayout.panels
        layout = newLayout
        if arrangement { refreshTabs() }
        setNeedsLayout()
        setNeedsDisplay()
    }

    /// Like and Dislike for a YouTube video, or nothing for a video elsewhere.
    func setRating(_ rating: WebRating?, votes: WebVotes, available: Bool) {
        ratingView.isHidden = !available
        ratingView.show(rating: rating, votes: votes)
        setNeedsLayout()
    }

    func setFollowing(_ following: Bool, saved: Bool) {
        isFollowing = following
        isSaved = saved
    }

    // MARK: The title and the actions

    private func refreshTitle() {
        titleLabel.text = entry?.title ?? ""
        var parts: [String] = []
        if let channel = entry?.channel { parts.append(channel) }
        if let facts = entry.flatMap(WebFormatting.facts) { parts.append(facts) }
        if let duration = entry?.duration, duration > 0, entry?.isLive == false { parts.append(Formatters.timestamp(duration)) }
        bylineLabel.text = parts.joined(separator: " · ")
        setNeedsLayout()
    }

    private func refreshActions() {
        followButton.isHidden = entry?.channelID == nil && video?.channelID == nil
        followButton.symbol = isFollowing ? "person.crop.circle.badge.checkmark" : "person.badge.plus"
        followButton.isOn = isFollowing
        followButton.name = isFollowing ? String(localized: "Following", comment: "A channel that is followed")
                                        : String(localized: "Follow", comment: "Button that follows a channel")
        saveButton.symbol = isSaved ? "minus" : "clock"
        saveButton.isOn = isSaved
        saveButton.name = isSaved ? String(localized: "Remove from Watch Later", comment: "Web video menu") : WebCopy.watchLater
        setNeedsLayout()
        setNeedsDisplay()
    }

    private func refreshTabs() {
        var next: [WebWatchLayout.Panel: WebWatchTab] = [:]
        for placement in layout.panels where placement.isShown {
            let tab = tabs[placement.panel] ?? WebWatchTab(panel: placement.panel, title: WebWatchCopy.title(of: placement.panel))
            tab.title = WebWatchCopy.title(of: placement.panel)
            tab.isSelected = openPanels.contains(placement.panel)
            tab.onPress = { [weak self] in self?.onSelectPanel?(placement.panel) }
            tab.onMenu = { [weak self] anchor in self?.onPanelMenu?(placement.panel, anchor) }
            if tab.superview == nil { addSubview(tab) }
            next[placement.panel] = tab
        }
        for (panel, tab) in tabs where next[panel] == nil { tab.removeFromSuperview() }
        tabs = next
        setNeedsLayout()
    }

    // MARK: Layout

    private var inset: Float { Theme.current.metrics.tv(32) }
    private var gap: Float { Theme.current.metrics.tv(14) }
    private var side: Float { Theme.current.metrics.tv(66) }
    private var ratingWidth: Float {
        ratingView.isHidden ? 0 : ratingView.sizeThatFits(Size(width: bounds.width, height: side)).width + gap
    }
    private var actionsWidth: Float { side * 3 + gap * 2 + ratingWidth }
    private var tabHeight: Float { Theme.current.metrics.tv(62) }
    private var tabGap: Float { Theme.current.metrics.tv(8) }

    override func sizeThatFits(_ size: Size) -> Size {
        Size(width: size.width, height: Theme.current.metrics.tv(124))
    }

    private var orderedTabs: [WebWatchTab] {
        layout.panels.compactMap { $0.isShown ? tabs[$0.panel] : nil }
    }

    override func layoutSubviews() {
        let labelledSizes = orderedTabs.map { $0.sizeThatFits(Size(width: bounds.width, height: tabHeight), showsLabel: true) }
        var labelledWidth: Float = 0
        for size in labelledSizes { labelledWidth += size.width }
        labelledWidth += tabGap * Float(max(labelledSizes.count - 1, 0))
        let titleRoom = bounds.width - inset * 2 - actionsWidth - gap * 3 - labelledWidth
        let labels = titleRoom >= Theme.current.metrics.tv(360)
        for tab in tabs.values { tab.showsLabel = labels }
        let tabSizes = orderedTabs.map { $0.sizeThatFits(Size(width: bounds.width, height: tabHeight)) }
        var tabsWidth: Float = 0
        for size in tabSizes { tabsWidth += size.width }
        tabsWidth += tabGap * Float(max(tabSizes.count - 1, 0))
        var x = bounds.maxX - inset - side
        for button in [moreButton, saveButton, followButton] {
            button.frame = Rect(x: x, y: (bounds.height - side) / 2, width: side, height: side)
            x -= side + gap
        }
        if !ratingView.isHidden {
            let width = ratingView.sizeThatFits(Size(width: bounds.width, height: side)).width
            ratingView.frame = Rect(x: x + side - width, y: (bounds.height - side) / 2, width: width, height: side)
        }
        let tabsStart = bounds.maxX - inset - actionsWidth - gap - tabsWidth
        var tabX = tabsStart
        for (index, tab) in orderedTabs.enumerated() {
            let width = tabSizes[index].width
            tab.frame = Rect(x: tabX, y: (bounds.height - tabHeight) / 2, width: width, height: tabHeight)
            tabX += width + tabGap
        }
        let column = max(tabsStart - gap - inset, 0)
        let showsTitle = column >= Theme.current.metrics.tv(120)
        titleLabel.isHidden = !showsTitle
        titleLabel.frame = Rect(x: inset, y: Theme.current.metrics.tv(20), width: max(column, 1), height: Theme.current.metrics.tv(56))
        bylineLabel.isHidden = bylineLabel.text.isEmpty || !showsTitle
        bylineLabel.frame = Rect(x: inset, y: Theme.current.metrics.tv(80), width: max(column, 1), height: Theme.current.metrics.tv(34))
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let theme = Theme.current
        GlassStyle.frostedSheet(in: bounds, radius: theme.metrics.radiusM, scale: scale, dark: true, veil: 0.72, context: &context)
    }
}

/// One panel on the watch bar: its symbol and, where the bar has room, its name, lit while its sheet is open.
@MainActor
final class WebWatchTab: View {
    let panel: WebWatchLayout.Panel
    var title: String
    var isSelected = false { didSet { if isSelected != oldValue { setNeedsDisplay() } } }
    var showsLabel = true { didSet { if showsLabel != oldValue { superview?.setNeedsLayout(); setNeedsDisplay() } } }
    var onPress: (() -> Void)?
    var onMenu: ((Rect) -> Void)?

    private var hover = Animated(0)
    private var focus = Animated(0)

    init(panel: WebWatchLayout.Panel, title: String) {
        self.panel = panel
        self.title = title
        super.init()
    }

    override var canBecomeFocused: Bool { true }
    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .pointer }
    override var accessibilityRole: AccessibilityRole { .tab }
    override var accessibilityLabel: String? { title }
    override var accessibilityIsSelected: Bool? { isSelected }
    override func tooltip(at point: Point) -> String? { showsLabel ? nil : title }

    private var inset: Float { Theme.current.metrics.tv(20) }
    private var symbolSide: Float { Theme.current.metrics.tv(30) }

    private var titleLayout: TextLayout {
        TextLayout(title, font: Theme.current.type.control, maxLines: 1, scale: window?.scale ?? 1)
    }

    /// The tab's size with its name or its symbol alone, without changing what it draws now.
    func sizeThatFits(_ size: Size, showsLabel: Bool) -> Size {
        guard showsLabel else { return Size(width: Theme.current.metrics.tv(66), height: Theme.current.metrics.tv(66)) }
        let width = titleLayout.size.width + symbolSide + inset * 2 + Theme.current.metrics.tv(8)
        return Size(width: width.rounded(.up), height: Theme.current.metrics.tv(66))
    }

    override func sizeThatFits(_ size: Size) -> Size {
        sizeThatFits(size, showsLabel: showsLabel)
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let theme = Theme.current
        let metrics = theme.metrics
        let radius = bounds.height / 2
        if isSelected {
            context.fill(bounds, radius: radius, color: theme.palette.accent)
        } else if hover.value > 0.01 {
            context.fill(bounds, radius: radius, color: theme.palette.label.withAlpha(0.10 * hover.value))
        }
        if focus.value > 0.01 {
            context.stroke(bounds.insetBy(-2, -2), radius: radius + 2, width: max(2, 3 / scale), color: theme.palette.focusFill.withAlpha(focus.value))
        }
        let foreground = isSelected ? theme.palette.onAccent : theme.palette.label
        let title = titleLayout
        let contentWidth = (showsLabel ? title.size.width + symbolSide + metrics.tv(8) : symbolSide)
        var x = (bounds.width - contentWidth) / 2
        context.symbol(WebWatchCopy.symbol(of: panel), in: Rect(x: x, y: (bounds.height - symbolSide) / 2, width: symbolSide, height: symbolSide),
                       color: isSelected ? theme.palette.onAccent : theme.palette.accentText)
        x += symbolSide
        if showsLabel {
            x += metrics.tv(8)
            context.text(title, at: Point(x: x, y: (bounds.height - title.size.height) / 2), color: foreground)
        }
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = [hover.advance(dt), focus.advance(dt)].contains(true)
        setNeedsDisplay()
        return moving
    }

    override func pointerEntered() {
        hover.set(1, animation: .fade)
        startAnimating()
    }

    override func pointerExited() {
        hover.set(0, animation: .fade)
        startAnimating()
    }

    override func focusDidChange(focused: Bool, animated: Bool) {
        focus.set(focused ? 1 : 0, animation: .fade)
        startAnimating()
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        if button == .secondary {
            onMenu?(transformToWindow.apply(Rect(x: point.x, y: point.y, width: 1, height: 1)))
            return true
        }
        guard button == .primary else { return false }
        onPress?()
        return true
    }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        switch event.key {
        case .return, .keypadEnter, .space:
            onPress?()
        case .menu:
            onMenu?(transformToWindow.apply(bounds))
        default:
            return false
        }
        return true
    }
}

/// One of the bar's round buttons: a dark plate under the picture, lit under the pointer and ringed under the keyboard,
/// its symbol in the accent while what it does is on.
@MainActor
final class WebWatchBarButton: View {
    var symbol: Symbol
    var name: String
    var isOn = false { didSet { if isOn != oldValue { setNeedsDisplay() } } }
    var onPress: (() -> Void)?

    private var hover = Animated(0)
    private var focus = Animated(0)
    private var press = Animated(0)

    init(symbol: Symbol, name: String) {
        self.symbol = symbol
        self.name = name
        super.init()
    }

    override var canBecomeFocused: Bool { true }
    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .pointer }
    override var accessibilityRole: AccessibilityRole { .button }
    override var accessibilityLabel: String? { name }
    override func tooltip(at point: Point) -> String? { name }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let theme = Theme.current
        let metrics = theme.metrics
        let scaleFactor = 1 + 0.05 * hover.value - 0.04 * press.value
        let rect = bounds
        context.transformed(scale: scaleFactor, about: rect.center) { drawn in
            drawn.fill(rect, radius: rect.height / 2, color: isOn ? theme.palette.accent.withAlpha(0.22) : Color.black.withAlpha(0.42 + 0.12 * hover.value))
            drawn.stroke(rect, radius: rect.height / 2, width: max(1, 1.5 / scale),
                         color: isOn ? theme.palette.accent.withAlpha(0.8) : Color.white.withAlpha(0.18 + 0.1 * hover.value))
            if focus.value > 0.01 {
                drawn.stroke(rect.insetBy(-2, -2), radius: rect.height / 2 + 2, width: max(2, 3 / scale),
                             color: theme.palette.focusFill.withAlpha(focus.value))
            }
            let side = metrics.tv(38)
            drawn.symbol(symbol, in: Rect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side),
                         color: isOn ? theme.palette.accentText : Color.white.withAlpha(0.92))
        }
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = [hover.advance(dt), focus.advance(dt), press.advance(dt)].contains(true)
        setNeedsDisplay()
        return moving
    }

    override func pointerEntered() {
        hover.set(1, animation: .fade)
        startAnimating()
    }

    override func pointerExited() {
        hover.set(0, animation: .fade)
        press.set(0, animation: .fade)
        startAnimating()
    }

    override func focusDidChange(focused: Bool, animated: Bool) {
        focus.set(focused ? 1 : 0, animation: .fade)
        startAnimating()
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        guard button == .primary else { return false }
        press.set(1, animation: .press)
        startAnimating()
        return true
    }

    override func pointerReleased(_ button: MouseButton, at point: Point, inside: Bool) {
        guard button == .primary else { return }
        press.set(0, animation: .press)
        startAnimating()
        if inside { onPress?() }
    }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        guard event.key == .return || event.key == .keypadEnter || event.key == .space else { return false }
        onPress?()
        return true
    }
}
