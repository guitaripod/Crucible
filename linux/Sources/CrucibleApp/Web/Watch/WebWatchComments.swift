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
    static let placement = String(localized: "Picture", comment: "Setting: whether the video moves aside for open panels or the panels cover its side")
    static let besidePicture = String(localized: "Beside Panels", comment: "Picture setting: the video shrinks to stand beside the open panels")
    static let underPanels = String(localized: "Under Panels", comment: "Picture setting: the open panels stand over the side of the video")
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

    static let clearQueue = String(localized: "Clear", comment: "Up Next panel: empty the queue")
    static let autoplayOn = String(localized: "Autoplay On", comment: "Up Next panel: the next video plays on its own when the queue runs out; pressing turns it off")
    static let autoplayOff = String(localized: "Autoplay Off", comment: "Up Next panel: nothing plays on its own after the video; pressing turns Autoplay on")
    static let removeFromQueue = String(localized: "Remove from Queue", comment: "Up Next panel: take a video out of the queue")
    static let playNow = String(localized: "Play Now", comment: "Up Next panel: play this video at once")
    static let moveUp = String(localized: "Move Up", comment: "Button that moves an item up a list")
    static let moveDown = String(localized: "Move Down", comment: "Button that moves an item down a list")
    static let suggestions = String(localized: "Suggestions", comment: "Up Next panel: videos offered after the queue")

    static let reply = String(localized: "Reply", comment: "Button that answers a comment")
    static let edit = String(localized: "Edit", comment: "Button that changes the viewer's own comment")
    static let delete = String(localized: "Delete", comment: "Button that deletes the viewer's own comment")
    static let save = String(localized: "Save", comment: "Button that keeps an edit")
    static let comment = String(localized: "Comment", comment: "Button that posts a comment")
    static let sending = String(localized: "Sending…", comment: "A comment on its way to the site")
    static let edited = String(localized: "edited", comment: "A comment changed after it was posted")
    static let addComment = String(localized: "Add a comment…", comment: "Placeholder of the box that writes a comment on a web video")
    static let addReply = String(localized: "Add a reply…", comment: "Placeholder of the box that answers a comment")
    static let editComment = String(localized: "Edit your comment…", comment: "Placeholder of the box that changes the viewer's comment")
    static let commentPosted = String(localized: "Comment posted", comment: "Player message")
    static let replyPosted = String(localized: "Reply posted", comment: "Player message")
    static let commentDeleted = String(localized: "Comment deleted", comment: "Player message")
    static let deleteCommentTitle = String(localized: "Delete Comment?", comment: "Alert title before deleting the viewer's comment")
    static let deleteCommentMessage = String(localized: "Your comment and its replies are deleted from YouTube for good.", comment: "Alert message before deleting the viewer's comment")
    static let signInToComment = String(localized: "Sign in with your browser’s cookies in Settings › Web Video to comment.",
                                        comment: "Player message: commenting needs the signed-in account")
    static let signInToSubscribe = String(localized: "Sign in with your browser’s cookies in Settings › Web Video to subscribe.",
                                          comment: "Player message: subscribing on YouTube needs the signed-in account")
    static let accountActionFailed = String(localized: "YouTube didn’t take that. Try again.", comment: "Player message: an action on the account failed")
    static let subscribedMessage = String(localized: "Subscribed on YouTube", comment: "Player message")
    static let unsubscribed = String(localized: "Unsubscribed on YouTube", comment: "Player message")
    static let subscribe = String(localized: "Subscribe on YouTube", comment: "Web video menu: subscribe the account to the channel")
    static let unsubscribe = String(localized: "Unsubscribe on YouTube", comment: "Web video menu: unsubscribe the account from the channel")
    static let saveToPlaylist = String(localized: "Save to Playlist", comment: "Web video menu: add the video to one of the account's playlists")
    static let loadingPlaylists = String(localized: "Reading your playlists…", comment: "Save to Playlist submenu while the account's playlists load")
    static let autoplay = String(localized: "Autoplay", comment: "Web video menu: play a suggestion when the queue runs out")
    static let copyLinkAtTime = String(localized: "Copy Link at Current Time", comment: "Web video menu: copy the video's address starting where it is")

    static func savedTo(_ playlist: String) -> String {
        String(localized: "Saved to \(playlist)", comment: "Player message: the video was added to a playlist")
    }

    static func removedFrom(_ playlist: String) -> String {
        String(localized: "Removed from \(playlist)", comment: "Player message: the video was taken out of a playlist")
    }

    static func queueTitle(_ count: Int) -> String {
        String(localized: "Queue · \(count)", comment: "Up Next panel heading: the viewer's queue and how many videos are in it")
    }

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
    /// What a screen reader says for a button that shows only its symbol.
    var spokenTitle: String?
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
    override var accessibilityLabel: String? { title.isEmpty ? spokenTitle : title }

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

/// What the comments panel remembers about its rows while their threads are rebuilt: which show their replies or their
/// whole text, and which the viewer is replying to or editing.
@MainActor
final class WebWatchCommentsState {
    var expanded: Set<String> = []
    var showsAll: Set<String> = []
    var replyingTo: Set<String> = []
    var editing: Set<String> = []
    var drafts: [String: String] = [:]
}

/// The comments under a web video: a box to write one at the top, then each comment with the answers it holds, who wrote
/// it, when, its likes, what it says, the moments it names as buttons that jump there, and Like, Dislike and Reply
/// under it (Edit and Delete on the viewer's own). A comment longer than its panel shows its first lines behind Show More.
@MainActor
final class WebWatchCommentsView: View {
    var threads: [WebCommentThread] {
        didSet { if threads != oldValue { rebuild() } }
    }
    /// How many comments the panel shows before Show More.
    var limit = 10 { didSet { if limit != oldValue { rebuild() } } }
    var actions: WebWatchCommentActions? { didSet { rebuild() } }
    var onSeek: ((Double) -> Void)?
    var onShowMore: (() -> Void)?
    var onSizeChange: (() -> Void)?
    /// Asks before deleting one of the viewer's comments.
    var onConfirmDelete: ((WebComment) -> Void)?

    private var rows: [WebWatchCommentView] = []
    private var more: WebWatchLinkButton?
    private let status = StatusLineView()
    private let composer = WebWatchComposer(placeholder: WebWatchCopy.addComment, submitTitle: WebWatchCopy.comment)
    private let state = WebWatchCommentsState()

    init(threads: [WebCommentThread] = []) {
        self.threads = threads
        super.init()
        composer.onSubmit = { [weak self] text in
            guard let self, let actions = self.actions else { return }
            self.composer.isBusy = true
            actions.post(text) { [weak self] posted in
                guard let self else { return }
                self.composer.isBusy = false
                if posted { self.composer.clear() }
            }
        }
        composer.onSizeChange = { [weak self] in self?.onSizeChange?() }
        addSubview(status)
        addSubview(composer)
        rebuild()
    }

    func show(_ message: String?, busy: Bool = false, tone: StatusLineView.Tone = .neutral) {
        status.show(message, busy: busy, tone: tone)
        onSizeChange?()
    }

    /// The account's side changed (a vote, a post, an edit): rows take it in place, or the list is rebuilt when comments
    /// came or went.
    func refreshActions() {
        let merged = actions?.threads(from: threads) ?? threads
        let shown = shownThreads(of: merged)
        if shown.map(\.id) == rows.map(\.thread.id), zip(shown, rows).allSatisfy({ $0.replies.map(\.id) == $1.thread.replies.map(\.id) }) {
            for (thread, row) in zip(shown, rows) { row.update(thread) }
            onSizeChange?()
        } else {
            rebuild()
        }
    }

    /// The limit's worth of threads plus the viewer's own new ones; a lifted limit (`Int.max`, after Show More) saturates
    /// instead of overflowing when a comment is posted.
    private func shownThreads(of merged: [WebCommentThread]) -> [WebCommentThread] {
        let (count, overflowed) = max(limit, 0).addingReportingOverflow(extraShown(merged))
        return Array(merged.prefix(overflowed ? Int.max : count))
    }

    /// The viewer's own new comments show on top of the limit rather than pushing others behind Show More.
    private func extraShown(_ merged: [WebCommentThread]) -> Int {
        let readIDs = Set(threads.map(\.id))
        return merged.filter { !readIDs.contains($0.id) }.count
    }

    private func rebuild() {
        for row in rows { row.removeFromSuperview() }
        more?.removeFromSuperview()
        more = nil
        composer.isHidden = actions?.canAct != true
        let merged = actions?.threads(from: threads) ?? threads
        let shown = shownThreads(of: merged)
        rows = shown.map { thread in
            let row = WebWatchCommentView(thread, state: state, actions: actions)
            row.onSeek = { [weak self] seconds in self?.onSeek?(seconds) }
            row.onSizeChange = { [weak self] in self?.onSizeChange?() }
            row.onDelete = { [weak self] comment in self?.onConfirmDelete?(comment) }
            addSubview(row)
            return row
        }
        if merged.count > shown.count {
            let button = WebWatchLinkButton(title: WebWatchCopy.showMore, symbol: "chevron.down")
            button.onPress = { [weak self] in self?.onShowMore?() }
            addSubview(button)
            more = button
        }
        setNeedsLayout()
        onSizeChange?()
    }

    private var inset: Float { Theme.current.metrics.tv(36) }

    override func sizeThatFits(_ size: Size) -> Size {
        var height: Float = 0
        if !composer.isHidden { height += composer.sizeThatFits(Size(width: max(size.width - inset * 2, 1), height: size.height)).height }
        height += status.sizeThatFits(Size(width: max(size.width - inset * 2, 1), height: size.height)).height
        for row in rows {
            height += row.sizeThatFits(Size(width: size.width, height: size.height)).height
        }
        if let more { height += more.sizeThatFits(Size(width: size.width, height: size.height)).height }
        return Size(width: size.width, height: height)
    }

    override func layoutSubviews() {
        let width = max(bounds.width - inset * 2, 1)
        var y: Float = 0
        if !composer.isHidden {
            let height = composer.sizeThatFits(Size(width: width, height: bounds.height)).height
            composer.frame = Rect(x: inset, y: y, width: width, height: height)
            y += height
        }
        let statusHeight = status.sizeThatFits(Size(width: width, height: bounds.height)).height
        status.frame = Rect(x: inset, y: y, width: width, height: statusHeight)
        y += statusHeight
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

/// A box to write a comment, a reply or an edit in: the text grows with what is written, and the button (or
/// Ctrl+Return) sends it; Escape or Cancel puts it away when it has one.
@MainActor
final class WebWatchComposer: View {
    var onSubmit: ((String) -> Void)?
    var onCancel: (() -> Void)?
    var onSizeChange: (() -> Void)?
    var onChange: ((String) -> Void)?
    var isBusy = false { didSet { submit.title = isBusy ? WebWatchCopy.sending : submitTitle } }

    private let editor: TextEditorView
    private let submit: WebWatchLinkButton
    private let cancel = WebWatchLinkButton(title: String(localized: "Cancel"))
    private let submitTitle: String

    init(placeholder: String, submitTitle: String, text: String = "", cancellable: Bool = false) {
        editor = TextEditorView(placeholder: placeholder)
        self.submitTitle = submitTitle
        submit = WebWatchLinkButton(title: submitTitle, symbol: "paperplane.fill")
        super.init()
        editor.minimumLines = 1
        editor.maximumLines = 8
        editor.setText(text, notify: false)
        editor.onSubmit = { [weak self] in self?.send() }
        editor.onChange = { [weak self] text in
            self?.onChange?(text)
            self?.onSizeChange?()
            self?.setNeedsLayout()
        }
        submit.onPress = { [weak self] in self?.send() }
        cancel.onPress = { [weak self] in self?.onCancel?() }
        cancel.isHidden = !cancellable
        [editor, submit, cancel].forEach(addSubview)
    }

    var text: String { editor.text }

    func clear() {
        editor.setText("")
    }

    func focus() {
        window?.focus.focus(editor, animated: true)
    }

    private func send() {
        guard !isBusy, !editor.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        onSubmit?(editor.text)
    }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        guard event.key == .escape, !cancel.isHidden else { return false }
        onCancel?()
        return true
    }

    private var gap: Float { Theme.current.metrics.tv(8) }

    override func sizeThatFits(_ size: Size) -> Size {
        let editorHeight = editor.sizeThatFits(Size(width: size.width, height: 0)).height
        let buttons = submit.sizeThatFits(Size(width: size.width, height: 0)).height
        return Size(width: size.width, height: Theme.current.metrics.tv(12) + editorHeight + gap + buttons + Theme.current.metrics.tv(8))
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        let editorHeight = editor.sizeThatFits(Size(width: bounds.width, height: 0)).height
        editor.frame = Rect(x: 0, y: metrics.tv(12), width: bounds.width, height: editorHeight)
        let y = editor.frame.maxY + gap
        let submitSize = submit.sizeThatFits(Size(width: bounds.width, height: 0))
        submit.frame = Rect(x: bounds.width - submitSize.width + metrics.tv(10), y: y, width: submitSize.width, height: submitSize.height)
        let cancelSize = cancel.sizeThatFits(Size(width: bounds.width, height: 0))
        cancel.frame = Rect(x: submit.frame.minX - cancelSize.width - metrics.tv(4), y: y, width: cancelSize.width, height: cancelSize.height)
    }
}

/// One comment and its answers, with Like, Dislike and Reply under it, and Edit and Delete on the viewer's own.
@MainActor
final class WebWatchCommentView: View {
    private(set) var thread: WebCommentThread
    var onSeek: ((Double) -> Void)?
    var onSizeChange: (() -> Void)?
    var onDelete: ((WebComment) -> Void)?

    private let picture = ArtworkView()
    private let state: WebWatchCommentsState
    private weak var actions: WebWatchCommentActions?
    private var needsMore = false
    private var replyViews: [WebWatchCommentView] = []
    private var stamps: [WebWatchLinkButton] = []
    private var more: WebWatchLinkButton?
    private var repliesButton: WebWatchLinkButton?
    private var toolbar: [WebWatchLinkButton] = []
    private var composer: WebWatchComposer?
    private var isReply = false

    init(_ thread: WebCommentThread, isReply: Bool = false, state: WebWatchCommentsState, actions: WebWatchCommentActions?) {
        self.thread = thread
        self.isReply = isReply
        self.state = state
        self.actions = actions
        super.init()
        picture.source = WebArtwork.source(thread.comment.authorThumbnail)
        addSubview(picture)
        rebuild()
    }

    private var comment: WebComment { thread.comment }
    private var showsAll: Bool { state.showsAll.contains(comment.id) }
    private var showsReplies: Bool { state.expanded.contains(comment.id) }
    private var shownText: String { actions?.text(of: comment) ?? comment.text }

    /// Takes the account's changes in place: the votes, an edit, a reply added under it.
    func update(_ updated: WebCommentThread) {
        thread = updated
        cachedLayouts = nil
        rebuild()
    }

    private func rebuild() {
        stamps.forEach { $0.removeFromSuperview() }
        more?.removeFromSuperview()
        repliesButton?.removeFromSuperview()
        replyViews.forEach { $0.removeFromSuperview() }
        toolbar.forEach { $0.removeFromSuperview() }
        composer?.removeFromSuperview()
        stamps = []
        replyViews = []
        toolbar = []
        more = nil
        repliesButton = nil
        composer = nil
        cachedLayouts = nil

        if !shownText.isEmpty, !state.editing.contains(comment.id) {
            for stamp in WebCommentStamp.stamps(in: shownText, duration: nil) {
                let button = WebWatchLinkButton(title: stamp.text)
                button.onPress = { [weak self] in self?.onSeek?(stamp.seconds) }
                addSubview(button)
                stamps.append(button)
            }
        }
        if let actions, actions.canAct { buildToolbar(actions) }
        if state.editing.contains(comment.id) || state.replyingTo.contains(comment.id) {
            buildComposer(editing: state.editing.contains(comment.id))
        }
        if !thread.replies.isEmpty, !isReply {
            let button = WebWatchLinkButton(title: showsReplies ? String(localized: "Show Less", comment: "A list longer than it shows: the rest of it")
                                                               : WebWatchCopy.replies(thread.replies.count), symbol: showsReplies ? "chevron.up" : "bubble.left")
            button.onPress = { [weak self] in
                guard let self else { return }
                if self.showsReplies { self.state.expanded.remove(self.comment.id) } else { self.state.expanded.insert(self.comment.id) }
                self.rebuild()
            }
            addSubview(button)
            repliesButton = button
        }
        if showsReplies {
            replyViews = thread.replies.map { reply in
                let view = WebWatchCommentView(WebCommentThread(comment: reply, replies: []), isReply: true, state: state, actions: actions)
                view.onSeek = { [weak self] seconds in self?.onSeek?(seconds) }
                view.onSizeChange = { [weak self] in self?.onSizeChange?() }
                view.onDelete = { [weak self] comment in self?.onDelete?(comment) }
                addSubview(view)
                return view
            }
        }
        setNeedsLayout()
        setNeedsDisplay()
        onSizeChange?()
    }

    private func buildToolbar(_ actions: WebWatchCommentActions) {
        let vote = actions.vote(on: comment)
        let likes = actions.likes(of: comment).flatMap { $0 > 0 ? Formatters.compactCount($0) : nil }
        let like = WebWatchLinkButton(title: likes ?? WebWatchCopy.like, symbol: vote == .like ? "hand.thumbsup.fill" : "hand.thumbsup")
        like.isSelected = vote == .like
        like.onPress = { [weak self] in
            guard let self else { return }
            self.actions?.press(.like, on: self.comment)
        }
        let dislike = WebWatchLinkButton(title: "", symbol: vote == .dislike ? "hand.thumbsdown.fill" : "hand.thumbsdown")
        dislike.isSelected = vote == .dislike
        dislike.spokenTitle = WebWatchCopy.dislike
        dislike.onPress = { [weak self] in
            guard let self else { return }
            self.actions?.press(.dislike, on: self.comment)
        }
        let reply = WebWatchLinkButton(title: WebWatchCopy.reply, symbol: "arrowshape.turn.up.left")
        reply.onPress = { [weak self] in self?.toggleComposer(editing: false) }
        toolbar = [like, dislike, reply]
        if actions.isOwn(comment) {
            let edit = WebWatchLinkButton(title: WebWatchCopy.edit, symbol: "pencil")
            edit.onPress = { [weak self] in self?.toggleComposer(editing: true) }
            let delete = WebWatchLinkButton(title: WebWatchCopy.delete, symbol: "trash")
            delete.onPress = { [weak self] in
                guard let self else { return }
                self.onDelete?(self.comment)
            }
            toolbar += [edit, delete]
        }
        toolbar.forEach(addSubview)
    }

    private func toggleComposer(editing: Bool) {
        let id = comment.id
        let opening = !(editing ? state.editing : state.replyingTo).contains(id)
        state.editing.remove(id)
        state.replyingTo.remove(id)
        if opening {
            if editing { state.editing.insert(id) } else { state.replyingTo.insert(id) }
        }
        rebuild()
        composer?.focus()
    }

    private func buildComposer(editing: Bool) {
        let mention = comment.parentID != nil && !comment.author.isEmpty ? "\(comment.author) " : ""
        let key = (editing ? "edit." : "reply.") + comment.id
        let text = state.drafts[key] ?? (editing ? shownText : mention)
        let made = WebWatchComposer(placeholder: editing ? WebWatchCopy.editComment : WebWatchCopy.addReply,
                                    submitTitle: editing ? WebWatchCopy.save : WebWatchCopy.reply, text: text, cancellable: true)
        made.onChange = { [weak self] text in self?.state.drafts[key] = text }
        made.onCancel = { [weak self] in
            guard let self else { return }
            self.state.drafts[key] = nil
            if editing { self.state.editing.remove(self.comment.id) } else { self.state.replyingTo.remove(self.comment.id) }
            self.rebuild()
        }
        made.onSizeChange = { [weak self] in
            self?.setNeedsLayout()
            self?.onSizeChange?()
        }
        made.onSubmit = { [weak self, weak made] text in
            guard let self, let actions = self.actions else { return }
            made?.isBusy = true
            let finish: (Bool) -> Void = { [weak self, weak made] done in
                made?.isBusy = false
                guard let self, done else { return }
                self.state.drafts[key] = nil
                if editing { self.state.editing.remove(self.comment.id) } else {
                    self.state.replyingTo.remove(self.comment.id)
                    self.state.expanded.insert(self.comment.parentID ?? self.comment.id)
                }
                self.rebuild()
            }
            if editing { actions.edit(self.comment, to: text, done: finish) } else { actions.post(text, replyingTo: self.comment, done: finish) }
        }
        addSubview(made)
        composer = made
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
        let body = state.editing.contains(comment.id) ? "" : shownText
        let text = TextLayout(body, font: isReply ? type.footnote : type.body, maxWidth: column, maxLines: showsAll ? 0 : limit, scale: scale)
        cachedLayouts = (width, scale, showsAll, byline, text)
        return (byline, text)
    }

    private var byline: String {
        var parts = [comment.author].filter { !$0.isEmpty }
        if comment.isPinned { parts.append(WebWatchCopy.pinned) }
        if let published = comment.published, let age = Formatters.unixRelativeDate(Int(published.timeIntervalSince1970)) { parts.append(age) }
        if actions?.canAct != true, let likes = comment.likeCount, likes > 0 { parts.append("♥ " + Formatters.compactCount(likes)) }
        if actions?.text(of: comment) != comment.text { parts.append(WebWatchCopy.edited) }
        return parts.joined(separator: " · ")
    }

    private func toolbarFrames(width: Float) -> (height: Float, frames: [Rect]) {
        guard !toolbar.isEmpty else { return (0, []) }
        var x = textX - Theme.current.metrics.tv(10)
        var frames: [Rect] = []
        var height: Float = 0
        for button in toolbar {
            let size = button.sizeThatFits(Size(width: width, height: 0))
            frames.append(Rect(x: x, y: 0, width: size.width, height: size.height))
            x += size.width + Theme.current.metrics.tv(2)
            height = max(height, size.height)
        }
        return (height, frames)
    }

    override func sizeThatFits(_ size: Size) -> Size {
        let metrics = Theme.current.metrics
        let scale = window?.scale ?? 1
        let laidOut = layouts(width: size.width, scale: scale)
        needsMore = laidOut.text.isTruncated && !showsAll
        var height = metrics.tv(18) + laidOut.byline.size.height + metrics.tv(6) + laidOut.text.size.height
        if needsMore { height += metrics.tv(44) }
        if !stamps.isEmpty { height += metrics.tv(8) + stampFrames(width: size.width).height }
        if !toolbar.isEmpty { height += metrics.tv(4) + toolbarFrames(width: size.width).height }
        if let composer { height += composer.sizeThatFits(Size(width: max(size.width - textX - inset, 1), height: 0)).height }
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
                guard let self else { return }
                self.state.showsAll.insert(self.comment.id)
                self.rebuild()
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
        if !toolbar.isEmpty {
            let rowY = y + metrics.tv(4)
            let laidOutTools = toolbarFrames(width: bounds.width)
            for (button, frame) in zip(toolbar, laidOutTools.frames) { button.frame = frame.offsetBy(0, rowY) }
            y = rowY + laidOutTools.height
        }
        if let composer {
            let width = max(bounds.width - textX - inset, 1)
            let height = composer.sizeThatFits(Size(width: width, height: 0)).height
            composer.frame = Rect(x: textX, y: y, width: width, height: height)
            y += height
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
