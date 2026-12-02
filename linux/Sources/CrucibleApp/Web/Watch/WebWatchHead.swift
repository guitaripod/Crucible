import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln

/// What the viewer is watching, under the picture as a watch page has it: the title, the channel and the facts, and the
/// things worth doing without leaving the video — follow, save for later, the rest of the menu, and the panels.
@MainActor
final class WebWatchHead: View {
    var entry: WebEntry? { didSet { refresh() } }
    var video: WebVideo? { didSet { refresh() } }
    var isFollowing = false { didSet { refresh() } }
    var isSaved = false { didSet { refresh() } }
    var onFollow: (() -> Void)?
    var onSave: (() -> Void)?
    var onMore: ((Rect) -> Void)?
    var onHidePanels: (() -> Void)?

    private let followButton = WebWatchHeadButton(symbol: "person.badge.plus", name: String(localized: "Follow", comment: "Button that follows a channel"))
    private let saveButton = WebWatchHeadButton(symbol: "clock", name: WebCopy.watchLater)
    private let moreButton = WebWatchHeadButton(symbol: "ellipsis", name: String(localized: "More", comment: "Button that opens the rest of a web video's actions"))
    private let panelsButton = WebWatchHeadButton(symbol: "sidebar.left", name: WebWatchCopy.hide)

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        followButton.onPress = { [weak self] in self?.onFollow?() }
        saveButton.onPress = { [weak self] in self?.onSave?() }
        moreButton.onPress = { [weak self] in
            guard let self else { return }
            self.onMore?(self.moreButton.transformToWindow.apply(self.moreButton.bounds))
        }
        panelsButton.onPress = { [weak self] in self?.onHidePanels?() }
        [followButton, saveButton, moreButton, panelsButton].forEach(addSubview)
    }

    override var canBecomeFocused: Bool { false }
    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .default }

    /// A click on the head itself is a click on the title, which does nothing: it must not reach the picture and pause.
    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool { true }

    /// The wheel over the head does nothing rather than seeking the picture under it.
    override func scrolled(_ event: ScrollEvent) -> Bool { true }

    private func refresh() {
        cachedLayouts = nil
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

    private var inset: Float { Theme.current.metrics.tv(24) }
    private var gap: Float { Theme.current.metrics.tv(16) }
    private var buttonSide: Float { Theme.current.metrics.tv(76) }
    private var buttonsWidth: Float { buttonSide * 4 + gap * 3 }

    private var cachedLayouts: (width: Float, scale: Float, title: TextLayout, byline: TextLayout?)?

    private func layouts(width: Float, scale: Float) -> (title: TextLayout, byline: TextLayout?) {
        if let cachedLayouts, cachedLayouts.width == width, cachedLayouts.scale == scale { return (cachedLayouts.title, cachedLayouts.byline) }
        let type = Theme.current.type
        let column = max(width - buttonsWidth - inset * 2, 1)
        let title = TextLayout(entry?.title ?? "", font: type.title3, maxWidth: column, maxLines: 2, scale: scale)
        let bylineLayout = byline.map { TextLayout($0, font: type.footnote, maxWidth: column, maxLines: 1, scale: scale) }
        cachedLayouts = (width, scale, title, bylineLayout)
        return (title, bylineLayout)
    }

    private var byline: String? {
        guard let entry else { return nil }
        var parts: [String] = []
        if let channel = entry.channel { parts.append(channel) }
        if let facts = WebFormatting.facts(entry) { parts.append(facts) }
        if let duration = entry.duration, duration > 0, !entry.isLive { parts.append(Formatters.timestamp(duration)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    override func sizeThatFits(_ size: Size) -> Size {
        let metrics = Theme.current.metrics
        let laidOut = layouts(width: size.width, scale: window?.scale ?? 1)
        let text = laidOut.title.size.height + (laidOut.byline.map { metrics.tv(6) + $0.size.height } ?? 0)
        return Size(width: size.width, height: max(text, buttonSide) + metrics.tv(24))
    }

    override func layoutSubviews() {
        var x = bounds.maxX - inset - buttonSide
        for button in [panelsButton, moreButton, saveButton, followButton] {
            button.frame = Rect(x: x, y: (bounds.height - buttonSide) / 2, width: buttonSide, height: buttonSide)
            x -= buttonSide + gap
        }
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let theme = Theme.current
        let metrics = theme.metrics
        let laidOut = layouts(width: bounds.width, scale: scale)
        let textHeight = laidOut.title.size.height + (laidOut.byline.map { metrics.tv(6) + $0.size.height } ?? 0)
        var y = max((bounds.height - textHeight) / 2, 0)
        context.text(laidOut.title, at: Point(x: inset, y: y), color: theme.palette.label)
        y += laidOut.title.size.height + metrics.tv(6)
        if let byline = laidOut.byline {
            context.text(byline, at: Point(x: inset, y: y), color: theme.palette.labelSecondary)
        }
    }
}

/// One of the head's round buttons: a dark plate under the picture, lit under the pointer and ringed under the keyboard,
/// its symbol in the accent while what it does is on.
@MainActor
final class WebWatchHeadButton: View {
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
