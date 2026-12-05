import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln

/// The copy the watch room adds, so every panel, menu and sheet says the same thing.
enum WebWatchCopy {
    static let title = String(localized: "Panels", comment: "The rail of panels beside a web video: comments, what plays next, the description")
    static let customize = String(localized: "Watch Panels", comment: "Title of the sheet that arranges the panels beside a web video")
    static let customizeRow = String(localized: "Customize Panels…", comment: "Menu row: arrange the panels beside a web video")
    static let show = String(localized: "Show Panels", comment: "Menu row and setting: draw the panels beside a web video")
    static let hide = String(localized: "Hide Panels", comment: "Menu row and setting: leave the panels out while a web video plays")
    static let side = String(localized: "Side", comment: "Setting: which side of the picture the panels stand on")
    static let left = String(localized: "Left", comment: "Side of the picture the panels stand on")
    static let right = String(localized: "Right", comment: "Side of the picture the panels stand on")
    static let width = String(localized: "Width", comment: "Setting: how wide the rail of panels is")
    static let narrow = String(localized: "Narrow", comment: "Panel width: the narrowest rail")
    static let regular = String(localized: "Regular", comment: "Panel width: the rail's usual width")
    static let wide = String(localized: "Wide", comment: "Panel width: the widest rail")
    static let hidePanel = String(localized: "Hide Panel", comment: "Menu row: take one panel out of the rail")
    static let showPanel = String(localized: "Show Panel", comment: "Menu row: put one panel back in the rail")
    static let showMore = String(localized: "Show More", comment: "A comment or a description longer than its panel shows: the rest of it")
    static let pinned = String(localized: "Pinned", comment: "A comment the video's publisher pinned to the top")
    static let links = String(localized: "Links", comment: "Heading of the addresses a video's description names")
    static let transcript = String(localized: "Transcript", comment: "Panel: the video's captions as text")
    static let followPlayback = String(localized: "Follow Playback", comment: "Transcript panel: keep the line being spoken in view")
    static let loadingTranscript = String(localized: "Loading transcript…", comment: "Transcript panel while its captions are read")
    static let noTranscript = String(localized: "No transcript.", comment: "Transcript panel of a video without captions")
    static let nothingNext = String(localized: "Nothing next.", comment: "Up Next panel of a video with nothing queued after it")
    static let inTheQueue = String(localized: "In the Queue", comment: "Up Next panel: the videos a playlist plays after this one")
    static let commentsOff = String(localized: "Comments are turned off.", comment: "Comments panel of a video whose publisher turned them off")
    static let loadingComments = String(localized: "Loading comments…", comment: "Comments panel while they are read")
    static let customizeHint = String(localized: "Which panels stand beside a video, in what order, on which side and how wide.",
                                      comment: "Settings row: what the Watch Panels sheet arranges")

    static let like = String(localized: "Like", comment: "Button that likes a web video on the signed-in account")
    static let dislike = String(localized: "Dislike", comment: "Button that dislikes a web video on the signed-in account")
    static let dislikesSource = String(localized: "Dislikes estimated by Return YouTube Dislike",
                                       comment: "Tooltip of a web video's dislike count, which YouTube hides and an outside archive estimates")
    static let signInToRate = String(localized: "Sign in with your browser’s cookies in Settings › Web Video to like videos.",
                                     comment: "Player message: liking a web video needs the signed-in account")
    static let ratingLoading = String(localized: "Still reading your rating…", comment: "Player message: the account's rating of the video is not read yet")
    static let ratingFailed = String(localized: "YouTube didn’t take the rating. Try again.", comment: "Player message: liking or disliking a web video failed")
    static let openPanel = String(localized: "Open Panel", comment: "Menu row: open one panel beside a web video, next to any already open")
    static let openAlone = String(localized: "Open Only This Panel", comment: "Menu row: open one panel beside a web video and close the others")
    static let closePanel = String(localized: "Close Panel", comment: "Button that closes one of the panels open beside a web video")

    static func replies(_ count: Int) -> String {
        String(localized: "\(count) replies", comment: "A comment's answers, as in \"12 replies\"")
    }

    static func moreFrom(_ channel: String) -> String {
        String(localized: "More from \(channel)", comment: "Up Next panel: the channel's newest videos, as in \"More from Kurzgesagt\"")
    }

    static func title(of panel: WebWatchLayout.Panel) -> String {
        switch panel {
        case .comments: String(localized: "Comments", comment: "Panel: what people said under a web video")
        case .upNext: String(localized: "Up Next", comment: "Panel: what plays after a web video")
        case .description: String(localized: "Description", comment: "Panel: what the publisher wrote under a web video")
        case .transcript: transcript
        case .channel: String(localized: "Channel", comment: "Panel: the channel that published a web video")
        }
    }

    static func symbol(of panel: WebWatchLayout.Panel) -> Symbol {
        switch panel {
        case .comments: "bubble.left.and.bubble.right.fill"
        case .upNext: "list.and.film"
        case .description: "text.quote"
        case .transcript: "captions.bubble"
        case .channel: "person.crop.circle"
        }
    }
}

/// A line of the rail that does something: a moment a comment names, "Show More", "3 replies". Small, in the accent,
/// with a plate under the pointer and a ring under the keyboard.
@MainActor
final class WebWatchLinkButton: View {
    var title: String {
        didSet {
            guard title != oldValue else { return }
            cached = nil
            superview?.setNeedsLayout()
            setNeedsDisplay()
        }
    }
    var symbol: Symbol?
    var isSelected = false { didSet { if isSelected != oldValue { setNeedsDisplay() } } }
    var onPress: (() -> Void)?

    private var hover = Animated(0)
    private var focus = Animated(0)

    init(title: String, symbol: Symbol? = nil) {
        self.title = title
        self.symbol = symbol
        super.init()
    }

    override var canBecomeFocused: Bool { true }
    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .pointer }
    override var accessibilityRole: AccessibilityRole { .button }
    override var accessibilityLabel: String? { title }

    override func sizeThatFits(_ size: Size) -> Size {
        let metrics = Theme.current.metrics
        let layout = TextLayout(title, font: Theme.current.type.caption1, maxLines: 1, scale: window?.scale ?? 1)
        let symbolWidth = symbol == nil ? 0 : metrics.tv(28) + metrics.tv(8)
        return Size(width: layout.size.width + symbolWidth + metrics.tv(20), height: max(metrics.tv(40), layout.size.height + metrics.tv(12)))
    }

    private var cached: (scale: Float, layout: TextLayout)?

    private func layout(scale: Float) -> TextLayout {
        if let cached, cached.scale == scale { return cached.layout }
        let made = TextLayout(title, font: Theme.current.type.caption1, maxLines: 1, scale: scale)
        cached = (scale, made)
        return made
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let theme = Theme.current
        let metrics = theme.metrics
        let layout = layout(scale: scale)
        let radius = metrics.tv(10)
        if isSelected { context.fill(bounds, radius: radius, color: theme.palette.accent.withAlpha(0.16)) }
        if hover.value > 0.01 { context.fill(bounds, radius: radius, color: theme.palette.label.withAlpha(0.08 * hover.value)) }
        if focus.value > 0.01 { context.stroke(bounds.insetBy(-1, -1), radius: radius, width: max(1.5, 2 / scale), color: theme.palette.accent.withAlpha(focus.value)) }
        var x = metrics.tv(10)
        if let symbol {
            let side = metrics.tv(22)
            context.symbol(symbol, in: Rect(x: x, y: (bounds.height - side) / 2, width: side, height: side), color: theme.palette.accentText)
            x += side + metrics.tv(6)
        }
        context.text(layout, at: Point(x: x, y: (bounds.height - layout.size.height) / 2), color: theme.palette.accentText)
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
        guard button == .primary else { return false }
        onPress?()
        return true
    }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        guard event.key == .return || event.key == .keypadEnter || event.key == .space else { return false }
        onPress?()
        return true
    }
}

/// The comments under a web video, each with the answers it holds: who wrote it, when and how many liked it, what it
/// says, the moments it names as buttons that jump there, and its answers behind one. A comment longer than its panel
/// shows its first lines behind Show More.
@MainActor
final class WebWatchCommentsView: View {
    var threads: [WebCommentThread] {
        didSet { rebuild() }
    }
    /// How many comments the panel shows before Show More.
    var limit = 10 { didSet { if limit != oldValue { rebuild() } } }
    var onSeek: ((Double) -> Void)?
    var onShowMore: (() -> Void)?
    var onSizeChange: (() -> Void)?

    private var rows: [WebWatchCommentView] = []
    private var more: WebWatchLinkButton?
    private let status = StatusLineView()

    init(threads: [WebCommentThread] = []) {
        self.threads = threads
        super.init()
        addSubview(status)
        rebuild()
    }

    func show(_ message: String?, busy: Bool = false, tone: StatusLineView.Tone = .neutral) {
        status.show(message, busy: busy, tone: tone)
        onSizeChange?()
    }

    private func rebuild() {
        for row in rows { row.removeFromSuperview() }
        more?.removeFromSuperview()
        more = nil
        let shown = Array(threads.prefix(max(limit, 0)))
        rows = shown.map { thread in
            let row = WebWatchCommentView(thread)
            row.onSeek = { [weak self] seconds in self?.onSeek?(seconds) }
            row.onSizeChange = { [weak self] in self?.onSizeChange?() }
            addSubview(row)
            return row
        }
        if threads.count > shown.count {
            let button = WebWatchLinkButton(title: WebWatchCopy.showMore, symbol: "chevron.down")
            button.onPress = { [weak self] in self?.onShowMore?() }
            addSubview(button)
            more = button
        }
        onSizeChange?()
    }

    private var inset: Float { Theme.current.metrics.tv(36) }

    override func sizeThatFits(_ size: Size) -> Size {
        var height: Float = 0
        height += status.sizeThatFits(Size(width: max(size.width - inset * 2, 1), height: size.height)).height
        for row in rows {
            height += row.sizeThatFits(Size(width: size.width, height: size.height)).height
        }
        if let more { height += more.sizeThatFits(Size(width: size.width, height: size.height)).height }
        return Size(width: size.width, height: height)
    }

    override func layoutSubviews() {
        let width = max(bounds.width - inset * 2, 1)
        let statusHeight = status.sizeThatFits(Size(width: width, height: bounds.height)).height
        status.frame = Rect(x: inset, y: 0, width: width, height: statusHeight)
        var y = statusHeight
        for row in rows {
            let height = row.sizeThatFits(Size(width: bounds.width, height: bounds.height)).height
            row.frame = Rect(x: 0, y: y, width: bounds.width, height: height)
            y += height
        }
        if let more {
            let size = more.sizeThatFits(Size(width: bounds.width, height: bounds.height))
            more.frame = Rect(x: inset - Theme.current.metrics.tv(10), y: y, width: min(size.width, bounds.width - inset), height: size.height)
        }
    }
}

/// One comment and its answers.
@MainActor
final class WebWatchCommentView: View {
    let thread: WebCommentThread
    var onSeek: ((Double) -> Void)?
    var onSizeChange: (() -> Void)?

    private let picture = ArtworkView()
    private var showsAll = false
    private var showsReplies = false
    private var needsMore = false
    private var replyViews: [WebWatchCommentView] = []
    private var stamps: [WebWatchLinkButton] = []
    private var more: WebWatchLinkButton?
    private var repliesButton: WebWatchLinkButton?
    private var isReply = false

    init(_ thread: WebCommentThread, isReply: Bool = false) {
        self.thread = thread
        self.isReply = isReply
        super.init()
        picture.source = WebArtwork.source(thread.comment.authorThumbnail)
        addSubview(picture)
        rebuild()
    }

    private var comment: WebComment { thread.comment }

    private func rebuild() {
        stamps.forEach { $0.removeFromSuperview() }
        more?.removeFromSuperview()
        repliesButton?.removeFromSuperview()
        replyViews.forEach { $0.removeFromSuperview() }
        stamps = []
        replyViews = []
        more = nil
        repliesButton = nil

        if !comment.text.isEmpty {
            for stamp in WebCommentStamp.stamps(in: comment.text, duration: nil) {
                let button = WebWatchLinkButton(title: stamp.text)
                button.onPress = { [weak self] in self?.onSeek?(stamp.seconds) }
                addSubview(button)
                stamps.append(button)
            }
        }
        if !thread.replies.isEmpty, !isReply {
            let button = WebWatchLinkButton(title: showsReplies ? String(localized: "Show Less", comment: "A list longer than it shows: the rest of it")
                                                               : WebWatchCopy.replies(thread.replies.count), symbol: showsReplies ? "chevron.up" : "bubble.left")
            button.onPress = { [weak self] in
                guard let self else { return }
                self.showsReplies.toggle()
                self.rebuild()
                self.onSizeChange?()
            }
            addSubview(button)
            repliesButton = button
        }
        if showsReplies {
            replyViews = thread.replies.map { reply in
                let view = WebWatchCommentView(WebCommentThread(comment: reply, replies: []), isReply: true)
                view.onSeek = { [weak self] seconds in self?.onSeek?(seconds) }
                view.onSizeChange = { [weak self] in self?.onSizeChange?() }
                addSubview(view)
                return view
            }
        }
        onSizeChange?()
    }

    private var inset: Float { Theme.current.metrics.tv(36) }
    private var avatar: Float { isReply ? Theme.current.metrics.tv(28) : Theme.current.metrics.tv(38) }
    private var textX: Float { inset + avatar + Theme.current.metrics.tv(14) }
    private var gap: Float { Theme.current.metrics.tv(10) }

    private var cachedLayouts: (width: Float, scale: Float, showsAll: Bool, byline: TextLayout, text: TextLayout)?

    private func layouts(width: Float, scale: Float) -> (byline: TextLayout, text: TextLayout) {
        if let cachedLayouts, cachedLayouts.width == width, cachedLayouts.scale == scale, cachedLayouts.showsAll == showsAll {
            return (cachedLayouts.byline, cachedLayouts.text)
        }
        let type = Theme.current.type
        let column = max(width - textX - inset, 1)
        let limit = isReply ? 6 : 10
        let byline = TextLayout(byline, font: type.footnote, maxWidth: column, maxLines: 1, scale: scale)
        let text = TextLayout(comment.text, font: isReply ? type.footnote : type.body, maxWidth: column, maxLines: showsAll ? 0 : limit, scale: scale)
        cachedLayouts = (width, scale, showsAll, byline, text)
        return (byline, text)
    }

    private var byline: String {
        var parts = [comment.author].filter { !$0.isEmpty }
        if comment.isPinned { parts.append(WebWatchCopy.pinned) }
        if let published = comment.published, let age = Formatters.unixRelativeDate(Int(published.timeIntervalSince1970)) { parts.append(age) }
        if let likes = comment.likeCount, likes > 0 { parts.append("♥ " + Formatters.compactCount(likes)) }
        return parts.joined(separator: " · ")
    }

    override func sizeThatFits(_ size: Size) -> Size {
        let metrics = Theme.current.metrics
        let scale = window?.scale ?? 1
        let laidOut = layouts(width: size.width, scale: scale)
        needsMore = laidOut.text.isTruncated && !showsAll
        var height = metrics.tv(18) + laidOut.byline.size.height + metrics.tv(6) + laidOut.text.size.height
        if needsMore { height += metrics.tv(44) }
        if !stamps.isEmpty { height += metrics.tv(8) + stampFrames(width: size.width).height }
        if let repliesButton { height += repliesButton.sizeThatFits(Size(width: size.width, height: size.height)).height }
        for reply in replyViews {
            height += reply.sizeThatFits(Size(width: size.width - metrics.tv(24), height: size.height)).height
        }
        return Size(width: size.width, height: height + metrics.tv(14))
    }

    /// Where the comment's moments stand in rows that wrap at the panel's edge, and how tall they are together.
    private func stampFrames(width: Float) -> (height: Float, frames: [Rect]) {
        guard !stamps.isEmpty else { return (0, []) }
        let metrics = Theme.current.metrics
        let startX = textX - metrics.tv(10)
        let limit = width - inset
        var x = startX
        var y: Float = 0
        var rowHeight: Float = 0
        var frames: [Rect] = []
        for stamp in stamps {
            let size = stamp.sizeThatFits(Size(width: width, height: 0))
            if x > startX, x + size.width > limit {
                y += rowHeight + metrics.tv(4)
                x = startX
                rowHeight = 0
            }
            frames.append(Rect(x: x, y: y, width: size.width, height: size.height))
            x += size.width + metrics.tv(6)
            rowHeight = max(rowHeight, size.height)
        }
        return (y + rowHeight, frames)
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        let scale = window?.scale ?? 1
        let laidOut = layouts(width: bounds.width, scale: scale)
        if needsMore, more == nil {
            let button = WebWatchLinkButton(title: WebWatchCopy.showMore)
            button.onPress = { [weak self] in
                self?.showsAll = true
                self?.rebuild()
                self?.onSizeChange?()
            }
            addSubview(button)
            more = button
        } else if !needsMore, let button = more {
            button.removeFromSuperview()
            more = nil
        }
        let top = metrics.tv(18)
        picture.frame = Rect(x: inset, y: top + metrics.tv(2), width: avatar, height: avatar)
        picture.cornerRadius = avatar / 2
        var y = top + laidOut.byline.size.height + metrics.tv(6) + laidOut.text.size.height
        if let more {
            let size = more.sizeThatFits(Size(width: bounds.width, height: bounds.height))
            more.frame = Rect(x: textX - metrics.tv(10), y: y - metrics.tv(6), width: min(size.width, bounds.width - textX + metrics.tv(10)), height: size.height)
            y += size.height
        }
        if !stamps.isEmpty {
            let rowY = y + metrics.tv(6)
            let laidOutStamps = stampFrames(width: bounds.width)
            for (stamp, frame) in zip(stamps, laidOutStamps.frames) {
                stamp.frame = frame.offsetBy(0, rowY)
            }
            y = rowY + laidOutStamps.height
        }
        if let repliesButton {
            let size = repliesButton.sizeThatFits(Size(width: bounds.width, height: bounds.height))
            repliesButton.frame = Rect(x: textX - metrics.tv(10), y: y, width: min(size.width, bounds.width - textX + metrics.tv(10)), height: size.height)
            y += size.height
        }
        for reply in replyViews {
            let height = reply.sizeThatFits(Size(width: bounds.width - metrics.tv(24), height: bounds.height)).height
            reply.frame = Rect(x: metrics.tv(24), y: y, width: bounds.width - metrics.tv(24), height: height)
            y += height
        }
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let theme = Theme.current
        let metrics = theme.metrics
        let laidOut = layouts(width: bounds.width, scale: scale)
        let top = metrics.tv(18)
        let marked = comment.isPinned || comment.isByUploader
        context.text(laidOut.byline, at: Point(x: textX, y: top), color: marked ? theme.palette.accentText : theme.palette.labelSecondary)
        context.text(laidOut.text, at: Point(x: textX, y: top + laidOut.byline.size.height + metrics.tv(6)), color: theme.palette.label)
        if isReply {
            context.fill(Rect(x: inset, y: 0, width: bounds.width - inset * 2, height: max(1 / scale, 1)), color: theme.palette.separator)
        }
    }
}
