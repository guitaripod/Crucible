import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln

/// What the live chat panel and its rows say, so the header, the status line and a screen reader agree.
private enum WebLiveChatCopy {
    static let title = String(localized: "Live chat", comment: "Panel beside a live broadcast: what viewers are saying now")
    static let live = String(localized: "LIVE", comment: "Live chat header: the badge that says the broadcast is on air now")
    static let connecting = String(localized: "Connecting to live chat…", comment: "Live chat panel while the broadcast's chat is opened")
    static let off = String(localized: "Live chat is off for this stream.", comment: "Live chat panel of a broadcast whose publisher turned chat off")
    static let ended = String(localized: "This live chat has ended.", comment: "Live chat panel of a broadcast whose chat is over")
    static let close = String(localized: "Close Live Chat", comment: "Button that closes the live chat panel")
    static let resize = String(localized: "Drag to Resize Live Chat", comment: "Tooltip of the grip between a live broadcast's picture and its chat")
    static let latest = String(localized: "Latest", comment: "Live chat button that jumps to the newest messages")
    static let jumpToLatest = String(localized: "Jump to the latest messages", comment: "What a screen reader says for the live chat's Latest button")
    static let superChat = String(localized: "Super Chat", comment: "Live chat: a message the viewer paid to highlight")
    static let member = String(localized: "Member", comment: "Live chat: a viewer who is a member of the channel")
    static let unreadable = String(localized: "Live chat couldn’t be read. Trying again…", comment: "Live chat panel when an answer from the chat could not be read")
    static let busy = String(localized: "Live chat is busy. Trying again…", comment: "Live chat panel when the site is limiting how often the chat is read")
    static let unanswered = String(localized: "Live chat didn’t answer.", comment: "Live chat panel when the site gave no answer at all")

    /// The header's line of viewers, as in "1,234 watching".
    static func watching(_ count: Int?) -> String? {
        guard let count, count > 0 else { return nil }
        let number = count.formatted(.number.locale(Formatters.interfaceLocale))
        return String(localized: "\(number) watching", comment: "Live chat header: how many people watch the broadcast now, as in \"1,234 watching\"")
    }
}

/// A broadcast's live chat as a dock: a dark frosted panel with its name, how many watch, how the chat is doing, and the
/// messages themselves newest at the bottom. It reads the chat on its own and calls `onUpdate` whenever a read or a state
/// changed, so the player can lay the picture and the chat out again.
@MainActor
final class WebLiveChatPanel: View {
    /// A side of the panel the grip can take, following where the chat is docked.
    enum Edge {
        case left, right, top, bottom
    }

    /// The broadcast whose chat this panel reads, so the player can keep one panel per video.
    let videoID: String
    var onClose: (() -> Void)?
    var onUpdate: (() -> Void)?
    /// The side of the panel that carries the resize grip: nil takes the grip away, any other side shows it there.
    var edge: Edge? {
        didSet {
            guard edge != oldValue else { return }
            grip.edge = edge
            grip.isHidden = edge == nil
            setNeedsLayout()
        }
    }
    /// A drag on the grip, given the pointer's point in window points, so the player can resize the chat's dock.
    var onResize: ((Point) -> Void)?
    /// The grip was let go, so the player can settle the chat's dock after a resize.
    var onResizeEnd: (() -> Void)?
    /// Whether a drag is resizing the chat: while it is, the chat's page measures only the rows near the viewport, and
    /// letting go measures every row again.
    var isResizing = false {
        didSet {
            page.measuresVisibleSectionsOnly = isResizing
            if !isResizing { page.setNeedsLayout() }
        }
    }
    private(set) var isAvailable: Bool

    private let stream: WebLiveChatStream
    private let liveBadge = LiveChatBadge()
    private let titleLabel = Label("", font: Theme.current.type.headline, color: Theme.current.palette.label, maxLines: 1)
    private let viewerLabel = Label("", font: Theme.current.type.footnote, color: Theme.current.palette.labelSecondary, maxLines: 1)
    private let closeButton = ButtonView(style: .plain, title: nil, symbol: "xmark")
    private let status = StatusLineView()
    private let page = PageView()
    private let latestButton = WebWatchLinkButton(title: WebLiveChatCopy.latest, symbol: "arrow.down")
    private let grip = WebLiveChatGrip()
    private var rows: [WebLiveChatRow] = []
    private var shown: [WebLiveChatMessage] = []
    private var followsBottom = true
    private var lastOffset: Float = 0
    private var lastContentLength: Float = 0

    init(video: WebVideo) {
        videoID = video.id
        stream = WebLiveChatStream(video: video)
        isAvailable = true
        super.init()
        titleLabel.text = WebLiveChatCopy.title
        titleLabel.isHeading = true
        viewerLabel.text = WebLiveChatCopy.watching(video.concurrentViewCount) ?? ""
        closeButton.spokenTitle = WebLiveChatCopy.close
        closeButton.onPress = { [weak self] in self?.onClose?() }
        latestButton.spokenTitle = WebLiveChatCopy.jumpToLatest
        latestButton.onPress = { [weak self] in self?.jumpToLatest() }
        latestButton.isHidden = true
        page.topInset = 0
        page.bottomInset = 16
        page.showsIndicator = true
        page.onScroll = { [weak self] offset in self?.scrollChanged(offset) }
        stream.onChange = { [weak self] in self?.refresh() }
        grip.onDrag = { [weak self] point in self?.onResize?(point) }
        grip.onRelease = { [weak self] in self?.onResizeEnd?() }
        grip.isHidden = true
        [liveBadge, titleLabel, viewerLabel, closeButton, status, page, latestButton, grip].forEach(addSubview)
        refresh()
    }

    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .default }
    override var accessibilityRole: AccessibilityRole { .group }
    override var accessibilityLabel: String? { WebLiveChatCopy.title }
    override var accessibilityValue: String? { status.text.isEmpty ? nil : status.text }

    /// Begins reading the broadcast's chat.
    func start() {
        stream.start()
    }

    /// Stops reading the chat and lets its connection go.
    func stop() {
        stream.stop()
    }

    /// A click on the dock's own surface does nothing rather than reaching the picture behind it.
    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool { true }

    /// The wheel over the dock never seeks the picture, whether it lands on the chat or beside it.
    override func scrolled(_ event: ScrollEvent) -> Bool { true }

    private func refresh() {
        isAvailable = stream.isAvailable
        switch stream.state {
        case .connecting:
            status.show(WebLiveChatCopy.connecting, busy: true)
        case .live:
            status.show(nil)
        case .off:
            status.show(WebLiveChatCopy.off)
        case .ended:
            status.show(WebLiveChatCopy.ended)
        case .failed(let message):
            status.show(message, tone: .error)
        }
        syncRows()
        page.setNeedsLayout()
        setNeedsLayout()
        onUpdate?()
    }

    private func syncRows() {
        let messages = stream.messages
        guard messages != shown else { return }
        shown = messages
        var reusable: [String: WebLiveChatRow] = [:]
        for row in rows { reusable[row.message.id] = row }
        var next: [WebLiveChatRow] = []
        next.reserveCapacity(messages.count)
        for message in messages {
            if let row = reusable.removeValue(forKey: message.id) {
                row.update(message)
                next.append(row)
            } else {
                next.append(WebLiveChatRow(message))
            }
        }
        for row in reusable.values { row.removeFromSuperview() }
        rows = next
        page.setSections(next)
        page.setNeedsLayout()
        page.layoutIfNeeded()
        if followsBottom {
            page.setOffset(page.maximumOffset, animated: true)
        }
        latestButton.isHidden = followsBottom
    }

    private func scrollChanged(_ offset: Float) {
        if offset >= page.maximumOffset - 120 {
            followsBottom = true
        } else if offset < lastOffset, page.contentLength >= lastContentLength - 0.5 {
            followsBottom = false
        }
        lastOffset = offset
        lastContentLength = page.contentLength
        latestButton.isHidden = followsBottom
    }

    private func jumpToLatest() {
        followsBottom = true
        latestButton.isHidden = true
        page.setOffset(page.maximumOffset, animated: true)
    }

    private var inset: Float { Theme.current.metrics.tv(24) }
    private var closeSide: Float { Theme.current.metrics.plainControlHeight }
    private var badgeGap: Float { Theme.current.metrics.tv(12) }
    private var headerTextX: Float { inset + liveBadge.pillSize.width + badgeGap }

    private func headerTextWidth(_ width: Float) -> Float {
        max(width - inset * 2 - closeSide - Theme.current.metrics.tv(8) - liveBadge.pillSize.width - badgeGap, 1)
    }

    private func headerHeight(_ width: Float) -> Float {
        let metrics = Theme.current.metrics
        let textWidth = headerTextWidth(width)
        let titleHeight = titleLabel.sizeThatFits(Size(width: textWidth, height: 0)).height
        let viewerHeight = viewerLabel.text.isEmpty ? 0 : viewerLabel.sizeThatFits(Size(width: textWidth, height: 0)).height
        let lines = titleHeight + (viewerHeight > 0 ? metrics.tv(2) + viewerHeight : 0)
        return max(lines + metrics.tv(16), closeSide + metrics.tv(6))
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        let header = headerHeight(bounds.width)
        let textX = headerTextX
        let textWidth = headerTextWidth(bounds.width)
        let titleHeight = titleLabel.sizeThatFits(Size(width: textWidth, height: 0)).height
        let viewerHeight = viewerLabel.text.isEmpty ? 0 : viewerLabel.sizeThatFits(Size(width: textWidth, height: 0)).height
        let lines = titleHeight + (viewerHeight > 0 ? metrics.tv(2) + viewerHeight : 0)
        let top = ((header - lines) / 2).rounded()
        let badge = liveBadge.pillSize
        liveBadge.frame = Rect(x: inset, y: (top + (titleHeight - badge.height) / 2).rounded(), width: badge.width,
                               height: badge.height)
        titleLabel.frame = Rect(x: textX, y: top, width: textWidth, height: titleHeight)
        viewerLabel.isHidden = viewerHeight == 0
        viewerLabel.frame = Rect(x: textX, y: top + titleHeight + metrics.tv(2), width: textWidth, height: viewerHeight)
        closeButton.frame = Rect(x: bounds.width - inset - closeSide + metrics.tv(10), y: (header - closeSide) / 2,
                                 width: closeSide, height: closeSide)
        let statusWidth = max(bounds.width - inset * 2, 1)
        let statusHeight = status.sizeThatFits(Size(width: statusWidth, height: 0)).height
        status.frame = Rect(x: inset, y: header, width: statusWidth, height: statusHeight)
        let pageTop = min(header + statusHeight + (statusHeight > 0 ? metrics.tv(8) : 0), bounds.height)
        page.frame = Rect(x: 0, y: pageTop, width: bounds.width, height: max(bounds.height - pageTop, 1))
        let latestSize = latestButton.sizeThatFits(Size(width: bounds.width, height: 0))
        latestButton.frame = Rect(x: max(bounds.width - inset - latestSize.width + metrics.tv(10), 0),
                                  y: max(bounds.height - metrics.tv(6) - latestSize.height, 0),
                                  width: min(latestSize.width, bounds.width), height: latestSize.height)
        layoutGrip()
        if followsBottom {
            page.layoutIfNeeded()
            if page.offset != page.maximumOffset {
                page.setOffset(page.maximumOffset, animated: false)
            }
        }
    }

    /// Places the grip along the panel's edge it was given, or out of the way when it has none.
    private func layoutGrip() {
        guard let edge else {
            grip.frame = .zero
            return
        }
        let side = Theme.current.metrics.tv(16)
        switch edge {
        case .left:
            grip.frame = Rect(x: 0, y: 0, width: side, height: bounds.height)
        case .right:
            grip.frame = Rect(x: max(bounds.width - side, 0), y: 0, width: side, height: bounds.height)
        case .top:
            grip.frame = Rect(x: 0, y: 0, width: bounds.width, height: side)
        case .bottom:
            grip.frame = Rect(x: 0, y: max(bounds.height - side, 0), width: bounds.width, height: side)
        }
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let theme = Theme.current
        GlassStyle.frostedSheet(in: bounds, radius: 0, scale: scale, dark: true, veil: 0.88, context: &context)
        context.stroke(bounds.insetBy(0.5, 0.5), radius: 0, width: 1, color: Color.white.withAlpha(0.12))
        let header = headerHeight(bounds.width)
        context.fill(Rect(x: inset, y: header - 1 / scale, width: max(bounds.width - inset * 2, 0), height: 1 / scale),
                     color: theme.palette.separator)
    }
}

/// The LIVE mark in a live chat's header: a red pill with white bold letters that only says the broadcast is on air.
/// It is decorative, so a screen reader passes it by and reads the panel's own name instead.
@MainActor
private final class LiveChatBadge: View {
    /// The pill for the theme's badge type and the window's scale: as wide as the word needs with its insets, held
    /// between 44 and 50 points and 18 points tall at the desk density, and scaled up with the rest of the type.
    var pillSize: Size {
        let metrics = Theme.current.metrics
        let text = layout(scale: window?.scale ?? 1)
        let width = min(max(text.size.width + metrics.tv(16), metrics.tv(74)), metrics.tv(84))
        return Size(width: width, height: max(text.size.height, metrics.tv(30)))
    }

    override var isPointerInteractive: Bool { false }
    override var accessibilityRole: AccessibilityRole { .none }

    private func layout(scale: Float) -> TextLayout {
        TextLayout(WebLiveChatCopy.live, font: Font(size: Theme.current.type.badge.size, weight: .bold), maxLines: 1,
                   scale: scale)
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let text = layout(scale: scale)
        context.fill(bounds, radius: bounds.height / 2, color: Theme.current.palette.live)
        context.text(text, at: Point(x: ((bounds.width - text.size.width) / 2).rounded(),
                                     y: ((bounds.height - text.size.height) / 2).rounded()), color: .white)
    }
}

/// The grip on a live chat panel's edge: a thin line along the edge and a short handle that fades in under the pointer.
/// A press starts the drag, and every move hands the player the pointer's point in window points so the chat's dock can
/// follow it.
@MainActor
private final class WebLiveChatGrip: View {
    /// The side of the panel the grip sits on, which turns the handle along that edge.
    var edge: WebLiveChatPanel.Edge? {
        didSet {
            guard edge != oldValue else { return }
            setNeedsDisplay()
        }
    }
    var onDrag: ((Point) -> Void)?
    var onRelease: (() -> Void)?
    private var dragging = false
    private var hover = Animated(0)

    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .default }
    override var accessibilityRole: AccessibilityRole { .none }

    override func tooltip(at point: Point) -> String? { WebLiveChatCopy.resize }

    override func pointerEntered() {
        hover.set(1, animation: .fade)
        startAnimating()
    }

    override func pointerExited() {
        guard !dragging else { return }
        hover.set(0, animation: .fade)
        startAnimating()
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        guard button == .primary else { return false }
        dragging = true
        return true
    }

    override func pointerDragged(to point: Point) {
        guard dragging else { return }
        onDrag?(transformToWindow.apply(point))
    }

    override func pointerReleased(_ button: MouseButton, at point: Point, inside: Bool) {
        guard dragging else { return }
        dragging = false
        if !inside {
            hover.set(0, animation: .fade)
            startAnimating()
        }
        onRelease?()
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = hover.advance(dt)
        setNeedsDisplay()
        return moving
    }

    override func draw(_ context: inout DrawContext) {
        guard let edge, let scale = window?.scale else { return }
        let theme = Theme.current
        let metrics = theme.metrics
        let hairline = 1 / scale
        let barThickness = metrics.tv(5)
        let barLength = metrics.tv(24)
        let gap = metrics.tv(15)
        let backingLength = metrics.tv(94)
        let backingDepth = metrics.tv(34)
        let along = edge == .left || edge == .right
        let separator: Rect
        switch edge {
        case .left: separator = Rect(x: 0, y: 0, width: hairline, height: bounds.height)
        case .right: separator = Rect(x: bounds.width - hairline, y: 0, width: hairline, height: bounds.height)
        case .top: separator = Rect(x: 0, y: 0, width: bounds.width, height: hairline)
        case .bottom: separator = Rect(x: 0, y: bounds.height - hairline, width: bounds.width, height: hairline)
        }
        context.fill(separator, color: theme.palette.label.withAlpha(0.2))
        let middle = Point(x: bounds.width / 2, y: bounds.height / 2)
        let backing = along
            ? Rect(x: middle.x - backingDepth / 2, y: middle.y - backingLength / 2, width: backingDepth, height: backingLength)
            : Rect(x: middle.x - backingLength / 2, y: middle.y - backingDepth / 2, width: backingLength, height: backingDepth)
        context.fill(backing, radius: backingDepth / 2, color: Color.black.withAlpha(0.32))
        for offset in [-gap, 0, gap] {
            let bar = along
                ? Rect(x: middle.x - barLength / 2, y: middle.y + offset - barThickness / 2, width: barLength, height: barThickness)
                : Rect(x: middle.x + offset - barThickness / 2, y: middle.y - barLength / 2, width: barThickness, height: barLength)
            context.fill(bar, radius: barThickness / 2, color: theme.palette.label.withAlpha(0.45 + 0.4 * hover.value))
        }
    }
}

/// One message in the live chat: the author's picture, their name in the colour of their role, and what they said. A paid
/// message sits on a plate in its own colour with its amount, a membership on a green plate with a Member chip, and a note
/// from the site runs centred and dim across the row. Laid-out text is kept for the row's width until the message changes.
@MainActor
final class WebLiveChatRow: View {
    private(set) var message: WebLiveChatMessage

    private let picture = ArtworkView()
    private var cached: RowLayouts?

    private static let avatarSide: Float = 32
    private static let verticalPadding: Float = 12
    private static let memberGreen = Color(hex: 0x2ECC71)

    private struct RowLayouts {
        var width: Float
        var scale: Float
        var author: TextLayout?
        var body: TextLayout
        var meta: TextLayout?
        var amount: TextLayout?
        var chip: TextLayout?
        var height: Float
    }

    init(_ message: WebLiveChatMessage) {
        self.message = message
        super.init()
        picture.cornerRadius = Self.avatarSide / 2
        picture.source = WebArtwork.source(message.avatar)
        picture.isHidden = message.avatar == nil || message.kind == .system
        addSubview(picture)
    }

    override var accessibilityLabel: String? {
        guard message.kind != .system else { return message.text }
        var parts: [String] = []
        if let author = message.author, !author.isEmpty { parts.append(author) }
        if message.kind == .superchat, let amount = message.amount, !amount.isEmpty { parts.append(amount) }
        if message.isMember { parts.append(WebLiveChatCopy.member) }
        if !message.text.isEmpty { parts.append(message.text) }
        return parts.joined(separator: ", ")
    }

    /// Takes a replacement of the same message: an edit, a badge that arrived late, a new amount.
    func update(_ message: WebLiveChatMessage) {
        guard message != self.message else { return }
        self.message = message
        cached = nil
        picture.source = WebArtwork.source(message.avatar)
        picture.isHidden = message.avatar == nil || message.kind == .system
        setNeedsLayout()
        setNeedsDisplay()
    }

    private var inset: Float { Theme.current.metrics.tv(20) }
    private var gap: Float { Theme.current.metrics.tv(12) }
    private var textX: Float { inset + Self.avatarSide + gap }
    private var top: Float { Self.verticalPadding / 2 }

    private var authorColor: Color {
        let palette = Theme.current.palette
        if message.isOwner || message.isModerator || message.isVerified { return palette.accentText }
        if message.isMember { return Self.memberGreen }
        return palette.labelSecondary
    }

    private var plateColor: Color {
        guard message.kind == .superchat else { return Self.memberGreen.withAlpha(0.14) }
        return Color(hex: UInt32(truncatingIfNeeded: message.accent ?? 0x1E88E5), alpha: 0.35)
    }

    private func layouts(width: Float, scale: Float) -> RowLayouts {
        if let cached, cached.width == width, cached.scale == scale { return cached }
        let made = makeLayouts(width: width, scale: scale)
        cached = made
        return made
    }

    private func makeLayouts(width: Float, scale: Float) -> RowLayouts {
        let type = Theme.current.type
        let metrics = Theme.current.metrics
        let column = max(width - textX - inset, 1)
        let authorText = message.author ?? ""
        switch message.kind {
        case .system:
            let body = TextLayout(message.text, font: type.caption1, maxWidth: max(width - inset * 2, 1), maxLines: 12,
                                  alignment: .center, scale: scale)
            return RowLayouts(width: width, scale: scale, author: nil, body: body, meta: nil, amount: nil, chip: nil,
                              height: body.size.height)
        case .superchat:
            let meta = TextLayout(WebLiveChatCopy.superChat, font: type.caption2, maxWidth: column, maxLines: 1, scale: scale)
            let amount = message.amount.map {
                TextLayout($0, font: Font(size: type.caption1.size, weight: .bold), maxWidth: column, maxLines: 1, scale: scale)
            }
            let author = TextLayout(authorText, font: type.caption1,
                                    maxWidth: max(column - (amount.map { $0.size.width + gap } ?? 0), 1), maxLines: 1, scale: scale)
            let body = TextLayout(message.text, font: type.callout, maxWidth: column, maxLines: 12, scale: scale)
            let head = meta.size.height + metrics.tv(2) + max(author.size.height, amount?.size.height ?? 0)
            return RowLayouts(width: width, scale: scale, author: author, body: body, meta: meta, amount: amount, chip: nil,
                              height: head + bodyRoom(body, metrics: metrics))
        case .membership:
            let chip = TextLayout(WebLiveChatCopy.member, font: type.caption2, maxWidth: column, maxLines: 1, scale: scale)
            let chipWidth = chip.size.width + metrics.tv(16)
            let chipHeight = chip.size.height + metrics.tv(4)
            let author = TextLayout(authorText, font: type.caption1, maxWidth: max(column - chipWidth - gap, 1), maxLines: 1,
                                    scale: scale)
            let body = TextLayout(message.text, font: type.callout, maxWidth: column, maxLines: 12, scale: scale)
            let head = max(author.size.height, chipHeight)
            return RowLayouts(width: width, scale: scale, author: author, body: body, meta: nil, amount: nil, chip: chip,
                              height: head + bodyRoom(body, metrics: metrics))
        case .message:
            let author = TextLayout(authorText, font: type.caption1, maxWidth: column, maxLines: 1, scale: scale)
            let body = TextLayout(message.text, font: type.callout, maxWidth: column, maxLines: 12, scale: scale)
            return RowLayouts(width: width, scale: scale, author: author, body: body, meta: nil, amount: nil, chip: nil,
                              height: author.size.height + bodyRoom(body, metrics: metrics))
        }
    }

    /// The room the body takes under the author line, or nothing when the message has no words.
    private func bodyRoom(_ body: TextLayout, metrics: Metrics) -> Float {
        body.size.height > 0 ? metrics.tv(4) + body.size.height : 0
    }

    override func sizeThatFits(_ size: Size) -> Size {
        let laidOut = layouts(width: size.width, scale: window?.scale ?? 1)
        let content = message.kind == .system ? laidOut.height : max(laidOut.height, Self.avatarSide)
        return Size(width: size.width, height: content + Self.verticalPadding)
    }

    override func layoutSubviews() {
        guard message.kind != .system else { return }
        picture.frame = Rect(x: inset, y: top, width: Self.avatarSide, height: Self.avatarSide)
        picture.cornerRadius = Self.avatarSide / 2
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let theme = Theme.current
        let metrics = theme.metrics
        let palette = theme.palette
        let laidOut = layouts(width: bounds.width, scale: scale)
        if message.kind == .superchat || message.kind == .membership {
            let plateInset = metrics.tv(8)
            context.fill(Rect(x: plateInset, y: 1, width: max(bounds.width - plateInset * 2, 0), height: max(bounds.height - 2, 0)),
                         radius: metrics.radiusS, color: plateColor)
        }
        switch message.kind {
        case .system:
            let x = max((bounds.width - laidOut.body.size.width) / 2, inset)
            context.text(laidOut.body, at: Point(x: x, y: top), color: palette.labelSecondary)
        case .superchat:
            var y = top
            if let meta = laidOut.meta {
                context.text(meta, at: Point(x: textX, y: y), color: palette.accentText)
                y += meta.size.height + metrics.tv(2)
            }
            let line = max(laidOut.author?.size.height ?? 0, laidOut.amount?.size.height ?? 0)
            if let author = laidOut.author, !author.text.isEmpty {
                context.text(author, at: Point(x: textX, y: y), color: authorColor)
            }
            if let amount = laidOut.amount {
                context.text(amount, at: Point(x: max(bounds.width - inset - amount.size.width, textX),
                                               y: y + (line - amount.size.height) / 2), color: palette.accentText)
            }
            y += line
            if laidOut.body.size.height > 0 {
                context.text(laidOut.body, at: Point(x: textX, y: y + metrics.tv(4)), color: palette.label)
            }
        case .membership:
            let chipHeight = (laidOut.chip?.size.height ?? 0) + metrics.tv(4)
            let chipWidth = (laidOut.chip?.size.width ?? 0) + metrics.tv(16)
            let head = max(laidOut.author?.size.height ?? 0, chipHeight)
            if let author = laidOut.author, !author.text.isEmpty {
                context.text(author, at: Point(x: textX, y: top + (head - author.size.height) / 2), color: authorColor)
            }
            if let chip = laidOut.chip {
                let rect = Rect(x: max(bounds.width - inset - chipWidth, textX), y: top + (head - chipHeight) / 2,
                                width: chipWidth, height: chipHeight)
                context.fill(rect, radius: chipHeight / 2, color: Self.memberGreen.withAlpha(0.22))
                context.text(chip, at: Point(x: rect.x + metrics.tv(8), y: rect.y + (chipHeight - chip.size.height) / 2),
                             color: Self.memberGreen)
            }
            if laidOut.body.size.height > 0 {
                context.text(laidOut.body, at: Point(x: textX, y: top + head + metrics.tv(4)), color: palette.label)
            }
        case .message:
            if let author = laidOut.author, !author.text.isEmpty {
                context.text(author, at: Point(x: textX, y: top), color: authorColor)
            }
            if laidOut.body.size.height > 0 {
                context.text(laidOut.body, at: Point(x: textX, y: top + (laidOut.author?.size.height ?? 0) + metrics.tv(4)),
                             color: palette.label)
            }
        }
    }
}

/// The polling behind the live chat panel: it opens the broadcast's chat, reads one batch after the wait the site asks
/// for, and keeps the last few hundred messages. Rate limits back off further and further, other failures retry after a
/// few seconds, and a chat that is off or over stops the loop and says so.
@MainActor
private final class WebLiveChatStream {
    enum State: Equatable {
        case connecting
        case live
        case off
        case ended
        case failed(String)
    }

    private(set) var state = State.connecting
    private(set) var messages: [WebLiveChatMessage] = []
    private(set) var isAvailable = true
    var onChange: (() -> Void)?

    private static let limit = 300
    private let reader: YouTubeLiveChat
    private var task: Task<Void, Never>?
    private var rateLimitWaits = 0

    init(video: WebVideo) {
        reader = YouTubeLiveChat(videoID: video.id, liveChatURL: video.chatURL)
    }

    isolated deinit {
        task?.cancel()
    }

    func start() {
        guard task == nil else { return }
        state = .connecting
        rateLimitWaits = 0
        task = Task { [weak self] in await self?.run() }
        onChange?()
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    private func run() async {
        guard let page = await open() else { return }
        await poll(page)
    }

    private func open() async -> WebLiveChatPage? {
        while !Task.isCancelled {
            do {
                let page = try await reader.open()
                guard !Task.isCancelled else { return nil }
                guard page.isAvailable else {
                    isAvailable = false
                    state = .off
                    onChange?()
                    return nil
                }
                isAvailable = true
                rateLimitWaits = 0
                merge(page.messages, removed: [])
                state = .live
                onChange?()
                return page
            } catch let error as WebLiveChatError {
                guard !Task.isCancelled else { return nil }
                if case .unavailable = error {
                    isAvailable = false
                    state = .off
                    onChange?()
                    return nil
                }
                state = .failed(Self.message(for: error))
                onChange?()
                guard await pause(after: error) else { return nil }
            } catch {
                guard !Task.isCancelled else { return nil }
                state = .failed(error.localizedDescription)
                onChange?()
                guard await pause(after: .network(error.localizedDescription)) else { return nil }
            }
        }
        return nil
    }

    private func poll(_ first: WebLiveChatPage) async {
        var page = first
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(min(max(page.timeout, 1), 10)))
            guard !Task.isCancelled else { return }
            do {
                let batch = try await reader.read(page)
                guard !Task.isCancelled else { return }
                rateLimitWaits = 0
                if batch.isEnded {
                    state = .ended
                    onChange?()
                    return
                }
                merge(batch.messages, removed: batch.removed)
                guard let next = Self.page(page, continuing: batch) else {
                    state = .failed(WebLiveChatCopy.unreadable)
                    onChange?()
                    return
                }
                page = next
                state = .live
                onChange?()
            } catch let error as WebLiveChatError {
                guard !Task.isCancelled else { return }
                if case .unavailable = error {
                    isAvailable = false
                    state = .off
                    onChange?()
                    return
                }
                state = .failed(Self.message(for: error))
                onChange?()
                guard await pause(after: error) else { return }
            } catch {
                guard !Task.isCancelled else { return }
                state = .failed(error.localizedDescription)
                onChange?()
                guard await pause(after: .network(error.localizedDescription)) else { return }
            }
        }
    }

    /// The page that carries a batch's continuation and wait into the next read.
    private static func page(_ page: WebLiveChatPage, continuing batch: WebLiveChatBatch) -> WebLiveChatPage? {
        guard let continuation = batch.continuation, !continuation.isEmpty else { return nil }
        return WebLiveChatPage(apiKey: page.apiKey, clientVersion: page.clientVersion, continuation: continuation, messages: [],
                               isAvailable: true, timeout: batch.timeout)
    }

    /// Waits out a failure: five seconds then fifteen for a rate limit, three for anything else.
    private func pause(after error: WebLiveChatError) async -> Bool {
        let seconds: TimeInterval
        switch error {
        case .http(429):
            seconds = rateLimitWaits == 0 ? 5 : 15
            rateLimitWaits += 1
        case .unavailable:
            return false
        case .http, .network, .unreadable:
            seconds = 3
        }
        try? await Task.sleep(for: .seconds(seconds))
        return !Task.isCancelled
    }

    /// Applies one batch: a message with an id already shown takes its new version in place, a new id joins the bottom,
    /// and a removed id goes unless the same batch replaced it. A repeated id is never listed twice, and anything past
    /// the newest three hundred is dropped from the top.
    private func merge(_ added: [WebLiveChatMessage], removed: [String]) {
        var places: [String: Int] = [:]
        places.reserveCapacity(messages.count)
        for (index, message) in messages.enumerated() { places[message.id] = index }
        let addedIDs = Set(added.map(\.id))
        for message in added {
            if let index = places[message.id] {
                messages[index] = message
            } else {
                places[message.id] = messages.count
                messages.append(message)
            }
        }
        if !removed.isEmpty {
            let gone = Set(removed).subtracting(addedIDs)
            if !gone.isEmpty { messages.removeAll { gone.contains($0.id) } }
        }
        if messages.count > Self.limit {
            messages.removeFirst(messages.count - Self.limit)
        }
    }

    private static func message(for error: WebLiveChatError) -> String {
        switch error {
        case .unavailable:
            return WebLiveChatCopy.off
        case .unreadable:
            return WebLiveChatCopy.unreadable
        case .http(429):
            return WebLiveChatCopy.busy
        case .http(let status):
            return String(localized: "Live chat didn’t answer (HTTP \(status)).", comment: "Live chat panel when the site answered with an HTTP error")
        case .network(let reason):
            return reason.isEmpty ? WebLiveChatCopy.unanswered : reason
        }
    }
}
