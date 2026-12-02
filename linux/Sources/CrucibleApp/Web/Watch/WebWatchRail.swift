import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln
import MidgarCore

/// What a panel is showing while it reads: nothing yet, the thing itself, or what went wrong.
enum WebWatchLoad<Value> {
    case idle
    case loading
    case loaded(Value)
    case failed(String)
}

/// The rail of panels beside a web video, and what each one reads: the comments (a slower yt-dlp run of its own), the
/// captions as a transcript, and the channel's newest videos from its public feed. The viewer's layout decides which
/// panels show, in what order and open or closed.
@MainActor
final class WebWatchRail: View {
    private(set) var layout: WebWatchLayout
    private(set) var entry: WebEntry?
    private(set) var video: WebVideo?
    private(set) var queue: [WebEntry] = []

    var onSeek: ((Double) -> Void)?
    var onPlay: ((WebEntry) -> Void)?
    var onTogglePanel: ((WebWatchLayout.Panel) -> Void)?
    var onPanelMenu: ((WebWatchLayout.Panel, Rect) -> Void)?
    var onFollow: (() -> Void)?
    var onOpenChannel: (() -> Void)?
    var onEscape: (() -> Void)?
    var onCustomize: (() -> Void)?

    let page = PageView()
    private var cards: [WebWatchLayout.Panel: WebWatchPanelCard] = [:]
    private var comments: WebWatchLoad<[WebCommentThread]> = .idle
    private var transcript: WebWatchLoad<WebTranscript> = .idle
    private var transcriptView: WebWatchTranscriptView?
    private var channelVideos: [WebEntry] = []
    private var transcriptFollows = false
    private var showsAllComments = false
    private var channelTried = false
    private var position: Double = 0
    private var commentsTask: Task<Void, Never>?
    private var transcriptTask: Task<Void, Never>?
    private var channelTask: Task<Void, Never>?
    private var followed = false
    private var channelAvatar: String?

    init(layout: WebWatchLayout) {
        self.layout = layout
        super.init()
        page.showsIndicator = true
        addSubview(page)
        rebuild()
    }

    isolated deinit {
        commentsTask?.cancel()
        transcriptTask?.cancel()
        channelTask?.cancel()
    }

    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .default }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        guard event.key == .escape || event.key == .back else { return false }
        onEscape?()
        return true
    }

    /// The wheel over the rail scrolls its page and stops there: past either end it must not reach the picture and seek.
    override func scrolled(_ event: ScrollEvent) -> Bool { true }

    /// The header of `panel`'s card, for the focus to return to after a panel was opened, closed or moved.
    func header(for panel: WebWatchLayout.Panel) -> View? {
        cards[panel]?.headerView
    }

    /// The video the rail stands beside, what plays after it, and whether the viewer follows its channel.
    func show(_ entry: WebEntry, video: WebVideo?, queue: [WebEntry], isFollowing: Bool, avatar: String?) {
        let changed = self.entry?.id != entry.id
        let rebuilds = changed || self.video?.id != video?.id || self.queue != queue || followed != isFollowing
        self.entry = entry
        self.video = video
        self.queue = queue
        followed = isFollowing
        channelAvatar = avatar
        if changed {
            commentsTask?.cancel()
            transcriptTask?.cancel()
            channelTask?.cancel()
            comments = .idle
            transcript = .idle
            transcriptView = nil
            channelVideos = []
            channelTried = false
            channelTask = nil
            position = 0
            transcriptFollows = false
            showsAllComments = false
            page.setOffset(0, animated: false)
            if layout.isShown(.comments) { startComments() }
        }
        startChannel()
        if layout.isExpanded(.transcript) { startTranscript() }
        if rebuilds { rebuild() }
    }

    /// Stops what the rail is reading, as the player closes.
    func tearDown() {
        commentsTask?.cancel()
        transcriptTask?.cancel()
        channelTask?.cancel()
    }

    func setLayout(_ newLayout: WebWatchLayout) {
        let arrangement = layout.panels != newLayout.panels
        layout = newLayout
        if layout.isShown(.comments) { startComments() }
        if layout.isExpanded(.transcript) { startTranscript() }
        if arrangement {
            rebuild()
        } else {
            page.setNeedsLayout()
            setNeedsLayout()
        }
    }

    func setFollowed(_ isFollowing: Bool, avatar: String?) {
        followed = isFollowing
        channelAvatar = avatar
        rebuild()
    }

    func update(position: Double) {
        self.position = position
        transcriptView?.position = position
        followTranscript()
    }

    /// The layout change that puts the rail back to its standard arrangement, from the header's menu or the sheet.
    func relayout() {
        page.setNeedsLayout()
    }

    // MARK: Reading what the panels show

    private func startComments() {
        guard case .idle = comments, let address = entry?.url, !address.isEmpty else { return }
        comments = .loading
        commentsTask = Task { [weak self] in
            let outcome: Result<[WebCommentThread], any Error>
            do {
                let video = try await WebService.shared.videoWithComments(address)
                outcome = .success(WebCommentThread.threads(video.comments))
            } catch {
                outcome = .failure(error)
            }
            guard let self, !Task.isCancelled else { return }
            switch outcome {
            case .success(let threads):
                self.comments = .loaded(threads)
            case .failure(let error):
                self.comments = .failed(WebService.message(for: error))
            }
            self.rebuild()
        }
    }

    private func startTranscript() {
        guard case .idle = transcript, let video else { return }
        guard let track = Self.transcriptTrack(of: video) else {
            transcript = .loaded(WebTranscript(cues: []))
            rebuild()
            return
        }
        transcript = .loading
        transcriptTask = Task { [weak self] in
            let outcome: Result<WebTranscript, any Error>
            do {
                guard let file = await WebService.shared.subtitleFile(track, of: video),
                      let text = try? String(contentsOf: file, encoding: .utf8) else { throw YtDlpError.malformed }
                outcome = .success(WebTranscript(text: text))
            } catch {
                outcome = .failure(error)
            }
            guard let self, !Task.isCancelled else { return }
            switch outcome {
            case .success(let read):
                self.transcript = .loaded(read)
            case .failure(let error):
                self.transcript = .failed(WebService.message(for: error))
            }
            self.rebuild()
        }
    }

    /// The captions a transcript reads: the publisher's own in the video's language, else the automatic one in it, else
    /// whatever the video has.
    private static func transcriptTrack(of video: WebVideo) -> WebSubtitle? {
        let spoken = video.language
        return video.subtitles.first { !$0.isAutomatic && $0.language == spoken }
            ?? video.subtitles.first { $0.isAutomatic && $0.isOriginal }
            ?? video.subtitles.first { !$0.isAutomatic }
            ?? video.subtitles.first
    }

    private func startChannel() {
        guard let channelID = entry?.channelID ?? video?.channelID, !channelTried else { return }
        channelTried = true
        channelTask = Task { [weak self] in
            let videos = await WebService.shared.channelVideos(channelID: channelID)
            guard let self, !Task.isCancelled else { return }
            self.channelTask = nil
            self.channelVideos = videos
            if self.layout.isShown(.upNext), self.queue.isEmpty { self.rebuild() }
        }
    }

    /// Keeps the line being said in view while Follow Playback is on, once every couple of seconds at most.
    private func followTranscript() {
        guard transcriptFollows, let view = transcriptView, let frame = view.currentFrame(), let card = view.superview as? WebWatchPanelCard else { return }
        let now = ContinuousClock.now
        if let last = lastFollow, last.duration(to: now) < .seconds(2) { return }
        lastFollow = now
        page.reveal(card.frameInPage(ofContentRect: frame), of: card, animated: true)
    }

    private var lastFollow: ContinuousClock.Instant?

    // MARK: The panels

    private func rebuild() {
        var sections: [View] = []
        var next: [WebWatchLayout.Panel: WebWatchPanelCard] = [:]
        transcriptView = nil
        if layout.shown.isEmpty {
            let empty = WebWatchEmptyRail()
            empty.onCustomize = { [weak self] in self?.onCustomize?() }
            sections.append(empty)
        }
        for placement in layout.panels where placement.isShown {
            let card = makeCard(for: placement.panel)
            sections.append(card)
            next[placement.panel] = card
        }
        for (panel, card) in cards where next[panel] == nil { card.removeFromSuperview() }
        cards = next
        page.setSections(sections)
        page.setNeedsLayout()
        setNeedsLayout()
        transcriptView?.position = position
    }

    private func makeCard(for panel: WebWatchLayout.Panel) -> WebWatchPanelCard {
        let content: View
        var detail: String?
        switch panel {
        case .comments:
            let view = WebWatchCommentsView(threads: commentsThreads)
            view.limit = showsAllComments ? Int.max : 10
            view.onShowMore = { [weak self] in
                self?.showsAllComments = true
                self?.rebuild()
            }
            switch comments {
            case .idle, .loading:
                view.show(WebWatchCopy.loadingComments, busy: true)
            case .failed(let message):
                view.show(message, tone: .error)
            case .loaded(let threads):
                view.show(threads.isEmpty ? (video?.commentCount == 0 ? WebWatchCopy.commentsOff : String(localized: "No comments.", comment: "A web video without comments")) : nil)
            }
            view.onSeek = { [weak self] seconds in self?.onSeek?(seconds) }
            view.onSizeChange = { [weak self] in self?.page.setNeedsLayout() }
            content = view
            if let count = video?.commentCount, count > 0 { detail = Formatters.compactCount(count) }
        case .upNext:
            let view = WebWatchUpNextView(entries: upNextEntries)
            view.onPlay = { [weak self] entry in self?.onPlay?(entry) }
            view.onSizeChange = { [weak self] in self?.page.setNeedsLayout() }
            if upNextEntries.isEmpty, channelTried, channelTask == nil {
                view.show(WebWatchCopy.nothingNext)
            }
            content = view
            if !queue.isEmpty {
                detail = WebWatchCopy.inTheQueue
            } else if let channel = entry?.channel {
                detail = WebWatchCopy.moreFrom(channel)
            }
        case .description:
            let view = WebWatchDescriptionView()
            view.summary = video?.summary ?? ""
            view.facts = descriptionFacts
            view.chapters = video?.chapters.filter { $0.start > 0 } ?? []
            view.links = WebWatchLinks.inText(video?.summary ?? "")
            view.onSeek = { [weak self] seconds in self?.onSeek?(seconds) }
            view.onLink = { url in Browser.open(url) }
            view.onSizeChange = { [weak self] in self?.page.setNeedsLayout() }
            content = view
        case .transcript:
            let view = WebWatchTranscriptView()
            view.language = transcriptLanguage
            view.follows = transcriptFollows
            view.onSeek = { [weak self] seconds in self?.onSeek?(seconds) }
            view.onToggleFollow = { [weak self] in
                guard let self else { return }
                self.transcriptFollows.toggle()
                self.rebuild()
            }
            view.onSizeChange = { [weak self] in self?.page.setNeedsLayout() }
            switch transcript {
            case .idle, .loading:
                view.show(WebWatchCopy.loadingTranscript, busy: true)
            case .failed(let message):
                view.show(message, tone: .error)
            case .loaded(let read):
                view.cues = read.cues
                view.show(read.isEmpty ? WebWatchCopy.noTranscript : nil)
            }
            content = view
            transcriptView = view
        case .channel:
            let view = WebWatchChannelView()
            if let entry {
                view.show(entry, video: video, avatar: channelAvatar)
            }
            view.isFollowing = followed
            view.onFollow = { [weak self] in self?.onFollow?() }
            view.onOpen = { [weak self] in self?.onOpenChannel?() }
            view.onSizeChange = { [weak self] in self?.page.setNeedsLayout() }
            content = view
            detail = video?.channelHandle
        }
        let card = WebWatchPanelCard(panel: panel, title: WebWatchCopy.title(of: panel), detail: detail,
                                     isExpanded: layout.isExpanded(panel), content: content)
        card.onToggle = { [weak self] in self?.onTogglePanel?(panel) }
        card.onMenu = { [weak self] anchor in self?.onPanelMenu?(panel, anchor) }
        return card
    }

    private var commentsThreads: [WebCommentThread] {
        if case .loaded(let threads) = comments { return threads }
        return []
    }

    private var upNextEntries: [WebEntry] {
        if !queue.isEmpty { return queue }
        return channelVideos.filter { $0.id != entry?.id }
    }

    private var descriptionFacts: String? {
        guard let entry, let video else { return nil }
        var parts: [String] = []
        if let likes = video.likeCount, likes > 0 {
            parts.append(String(localized: "\(Formatters.compactCount(likes)) likes", comment: "How many liked a web video, as in \"12K likes\""))
        }
        if let facts = WebFormatting.facts(entry) { parts.append(facts) }
        if let duration = video.duration, duration > 0, !video.isLive { parts.append(Formatters.timestamp(duration)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var transcriptLanguage: String? {
        guard let video, let track = Self.transcriptTrack(of: video) else { return nil }
        return Locale.current.localizedString(forLanguageCode: track.language)?.capitalized ?? track.language
    }

    override func layoutSubviews() {
        page.frame = bounds
    }
}

/// What the rail says when the viewer has hidden every panel: a way back to the sheet that arranges them.
@MainActor
final class WebWatchEmptyRail: View {
    var onCustomize: (() -> Void)?
    private let link = WebWatchLinkButton(title: WebWatchCopy.customizeRow, symbol: "slider.horizontal.3")

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        link.onPress = { [weak self] in self?.onCustomize?() }
        addSubview(link)
    }

    private var inset: Float { Theme.current.metrics.tv(36) }
    private var top: Float { Theme.current.metrics.tv(36) }

    private func message(width: Float, scale: Float) -> TextLayout {
        TextLayout(WebWatchCopy.noPanels, font: Theme.current.type.callout, maxWidth: max(width - inset * 2, 1), maxLines: 2, scale: scale)
    }

    override func sizeThatFits(_ size: Size) -> Size {
        let layout = message(width: size.width, scale: window?.scale ?? 1)
        let linkHeight = link.sizeThatFits(Size(width: size.width, height: 0)).height
        return Size(width: size.width, height: top + layout.size.height + Theme.current.metrics.tv(12) + linkHeight + top)
    }

    override func layoutSubviews() {
        let layout = message(width: bounds.width, scale: window?.scale ?? 1)
        let size = link.sizeThatFits(Size(width: bounds.width, height: 0))
        link.frame = Rect(x: inset - Theme.current.metrics.tv(10), y: top + layout.size.height + Theme.current.metrics.tv(6),
                          width: min(size.width, bounds.width - inset * 2), height: size.height)
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        context.text(message(width: bounds.width, scale: scale), at: Point(x: inset, y: top), color: Theme.current.palette.labelSecondary)
    }
}

/// One panel of the rail: its header and, when open, what it holds.
@MainActor
final class WebWatchPanelCard: View {
    let panel: WebWatchLayout.Panel
    let content: View
    var isExpanded: Bool
    var onToggle: (() -> Void)?
    var onMenu: ((Rect) -> Void)?

    private let header: WebWatchPanelHeader

    var headerView: View { header }

    init(panel: WebWatchLayout.Panel, title: String, detail: String?, isExpanded: Bool, content: View) {
        self.panel = panel
        self.content = content
        self.isExpanded = isExpanded
        header = WebWatchPanelHeader(panel: panel, title: title, detail: detail, isExpanded: isExpanded)
        super.init()
        addSubview(header)
        addSubview(content)
        header.onPress = { [weak self] in self?.onToggle?() }
        header.onMenu = { [weak self] anchor in self?.onMenu?(anchor) }
        content.isHidden = !isExpanded
    }

    private var headerHeight: Float { Theme.current.metrics.tv(88) }
    private var inset: Float { Theme.current.metrics.tv(36) }
    private var corner: Float { Theme.current.metrics.tv(30) }
    /// The room under the card, so two panels never touch.
    private var spacing: Float { Theme.current.metrics.tv(22) }

    /// The card itself, less the room under it.
    private var body: Rect { Rect(x: 0, y: 0, width: bounds.width, height: max(bounds.height - spacing, 0)) }

    override func sizeThatFits(_ size: Size) -> Size {
        var height = headerHeight
        if isExpanded {
            height += content.sizeThatFits(Size(width: max(size.width - inset * 2, 1), height: size.height)).height + inset
        }
        return Size(width: size.width, height: height + spacing)
    }

    override func layoutSubviews() {
        header.frame = Rect(x: 0, y: 0, width: bounds.width, height: headerHeight)
        content.isHidden = !isExpanded
        guard isExpanded else { return }
        let height = content.sizeThatFits(Size(width: max(bounds.width - inset * 2, 1), height: bounds.height)).height
        content.frame = Rect(x: inset, y: headerHeight, width: max(bounds.width - inset * 2, 1), height: height)
    }

    /// Where something inside the panel's content stands in the rail's page, for the page to scroll it into view.
    func frameInPage(ofContentRect rect: Rect) -> Rect {
        rect.offsetBy(frame.minX + content.frame.minX, frame.minY + content.frame.minY)
    }

    override func draw(_ context: inout DrawContext) {
        let theme = Theme.current
        context.fill(body, radius: corner, color: theme.palette.surface)
        context.stroke(body, radius: corner, width: 1, color: theme.palette.label.withAlpha(0.07))
        context.fill(Rect(x: inset, y: headerHeight - 1, width: bounds.width - inset * 2, height: 1), color: theme.palette.separator)
    }
}

/// A panel's header: its name, what it holds, whether it is open, and the way to arrange it.
@MainActor
final class WebWatchPanelHeader: View {
    let panel: WebWatchLayout.Panel
    let title: String
    let detail: String?
    var isExpanded: Bool
    var onPress: (() -> Void)?
    var onMenu: ((Rect) -> Void)?

    private var hover = Animated(0)
    private var menuHover = Animated(0)
    private var focus = Animated(0)
    private var hoveredMenu = false

    init(panel: WebWatchLayout.Panel, title: String, detail: String?, isExpanded: Bool) {
        self.panel = panel
        self.title = title
        self.detail = detail
        self.isExpanded = isExpanded
        super.init()
    }

    override var canBecomeFocused: Bool { true }
    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .pointer }
    override var accessibilityRole: AccessibilityRole { .button }
    override var accessibilityLabel: String? { [title, detail].compactMap { $0 }.joined(separator: ", ") }
    override var accessibilityHint: String? {
        isExpanded ? String(localized: "Collapses the panel", comment: "What activating a panel's header does while it is open")
                   : String(localized: "Opens the panel", comment: "What activating a panel's header does while it is closed")
    }

    private var inset: Float { Theme.current.metrics.tv(36) }
    private var symbolSide: Float { Theme.current.metrics.tv(32) }
    private var menuSide: Float { Theme.current.metrics.tv(52) }
    private var chevronSide: Float { Theme.current.metrics.tv(30) }

    private var menuRect: Rect {
        Rect(x: bounds.width - inset - chevronSide - menuSide, y: (bounds.height - menuSide) / 2, width: menuSide, height: menuSide)
    }

    private var chevronRect: Rect {
        Rect(x: bounds.width - inset - chevronSide, y: (bounds.height - chevronSide) / 2, width: chevronSide, height: chevronSide)
    }

    private var cachedLayouts: (width: Float, scale: Float, title: TextLayout, detail: TextLayout?)?

    private func layouts(width: Float, scale: Float) -> (title: TextLayout, detail: TextLayout?) {
        if let cachedLayouts, cachedLayouts.width == width, cachedLayouts.scale == scale { return (cachedLayouts.title, cachedLayouts.detail) }
        let theme = Theme.current
        let metrics = theme.metrics
        let x = inset + symbolSide + metrics.tv(14)
        let trailing = menuSide + chevronSide + metrics.tv(18)
        let title = TextLayout(title, font: theme.type.callout, maxWidth: max(width - x - inset - trailing, 1), maxLines: 1, scale: scale)
        let detail = detail.map {
            TextLayout($0, font: theme.type.footnote, maxWidth: max(width - x - title.size.width - metrics.tv(10) - inset - trailing, 1), maxLines: 1, scale: scale)
        }
        cachedLayouts = (width, scale, title, detail)
        return (title, detail)
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let theme = Theme.current
        let metrics = theme.metrics
        if hover.value > 0.01 || focus.value > 0.01 {
            let plate = Rect(x: metrics.tv(12), y: metrics.tv(8), width: bounds.width - metrics.tv(24), height: bounds.height - metrics.tv(16))
            context.fill(plate, radius: metrics.tv(16), color: theme.palette.label.withAlpha(0.05 * hover.value))
            if focus.value > 0.01 {
                context.stroke(plate, radius: metrics.tv(16), width: max(1.5, 2 / scale), color: theme.palette.accent.withAlpha(focus.value))
            }
        }
        let symbolRect = Rect(x: inset, y: (bounds.height - symbolSide) / 2, width: symbolSide, height: symbolSide)
        context.symbol(WebWatchCopy.symbol(of: panel), in: symbolRect, color: theme.palette.accentText)
        var x = inset + symbolSide + metrics.tv(14)
        let titleLayout = layouts(width: bounds.width, scale: scale).title
        context.text(titleLayout, at: Point(x: x, y: (bounds.height - titleLayout.size.height) / 2), color: theme.palette.label)
        x += titleLayout.size.width + metrics.tv(10)
        if let detailLayout = layouts(width: bounds.width, scale: scale).detail {
            context.text(detailLayout, at: Point(x: x, y: (bounds.height - detailLayout.size.height) / 2), color: theme.palette.labelSecondary)
        }
        if menuHover.value > 0.01 {
            context.fill(menuRect, radius: menuSide / 2, color: theme.palette.label.withAlpha(0.10 * menuHover.value))
        }
        let dots = Rect(x: menuRect.midX - chevronSide / 2, y: menuRect.midY - chevronSide / 2, width: chevronSide, height: chevronSide)
        context.symbol("ellipsis", in: dots, color: theme.palette.labelSecondary)
        let chevron: Symbol = isExpanded ? "chevron.up" : "chevron.down"
        context.symbol(chevron, in: chevronRect, color: theme.palette.labelSecondary)
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = [hover.advance(dt), menuHover.advance(dt), focus.advance(dt)].contains(true)
        setNeedsDisplay()
        return moving
    }

    override func pointerEntered() {
        hover.set(1, animation: .fade)
        startAnimating()
    }

    override func pointerExited() {
        hover.set(0, animation: .fade)
        hoveredMenu = false
        menuHover.set(0, animation: .fade)
        startAnimating()
    }

    override func pointerMoved(to point: Point) {
        let inside = menuRect.contains(point)
        guard inside != hoveredMenu else { return }
        hoveredMenu = inside
        menuHover.set(inside ? 1 : 0, animation: .fade)
        startAnimating()
    }

    override func focusDidChange(focused: Bool, animated: Bool) {
        focus.set(focused ? 1 : 0, animation: .fade)
        startAnimating()
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        guard button == .primary else { return false }
        if menuRect.contains(point) {
            onMenu?(transformToWindow.apply(menuRect))
        } else {
            onPress?()
        }
        return true
    }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        switch event.key {
        case .return, .keypadEnter, .space:
            onPress?()
        case .menu:
            onMenu?(transformToWindow.apply(menuRect))
        default:
            return false
        }
        return true
    }

    override func showContextMenu(at point: Point?) -> Bool {
        let anchor = point.map { transformToWindow.apply(Rect(x: $0.x, y: $0.y, width: 1, height: 1)) } ?? transformToWindow.apply(menuRect)
        onMenu?(anchor)
        return true
    }
}
