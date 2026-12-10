import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln
import MidgarCore

/// The YouTube destination: what the viewer began and did not finish, the newest videos of the channels they follow,
/// those channels' Shorts on a shelf that opens the Shorts player, what they saved for later and the channels
/// themselves, with Open Link, History and Settings as chips above. All of
/// it is the viewer's own library on this machine; with a browser's cookies set in Settings, the account's own
/// recommendations join as a row.
@MainActor
final class WebHomeScreen: ScreenView, Reloadable {
    private let page = PageView()
    private let heading = ScreenTitleView(title: WebCopy.destination)
    private let chips = ChipRowView()
    private let continueShelf = ShelfView(header: SectionHeader(title: String(localized: "Continue Watching")), style: .episode)
    private let feedShelf = ShelfView(header: SectionHeader(title: WebCopy.feed, hasSeeAll: true), style: .episode)
    private let shortsShelf = ShelfView(header: SectionHeader(title: WebShortsCopy.title), style: WebCards.shortStyle)
    private let recommendedShelf = ShelfView(header: SectionHeader(title: WebCopy.recommended, hasSeeAll: true), style: .episode)
    private let laterShelf = ShelfView(header: SectionHeader(title: WebCopy.watchLater, hasSeeAll: true), style: .episode)
    private let historyShelf = ShelfView(header: SectionHeader(title: WebHistoryCopy.recent, hasSeeAll: true), style: .episode)
    private let channelShelf = ShelfView(header: SectionHeader(title: WebCopy.channels), style: .person)
    private let state = StateView()
    private var entries: [String: WebEntry] = [:]
    private var feed: [WebEntry] = []
    private var shorts: [WebEntry] = []
    private var recommended: [WebEntry] = []
    private var loadTask: Task<Void, Never>?
    private var recommendedTask: Task<Void, Never>?
    private var observer: NSObjectProtocol?
    private var observers: [NSObjectProtocol] = []
    private var downloadsObserver: NSObjectProtocol?
    private var refreshQueued = false
    private var progressQueued = false

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        [page, state].forEach(addSubview)
        state.isHidden = true
        page.onScroll = { [weak self] offset in self?.rootView?.contentScrolled(offset: offset) }
        chips.onSelect = { [weak self] chip in self?.choose(chip.id) }
        for shelf in [continueShelf, feedShelf, recommendedShelf, laterShelf, historyShelf] {
            shelf.onActivate = { [weak self] card in
                guard let self, let entry = self.entries[card.id] else { return }
                WebActions.open(entry, from: self)
            }
            shelf.onPlay = { [weak self] card in
                guard let self, let entry = self.entries[card.id], entry.kind == .video else { return false }
                WebActions.play(entry, from: self)
                return true
            }
            shelf.onContextMenu = { [weak self] card, point in
                guard let self, let entry = self.entries[card.id] else { return }
                WebActions.presentMenu(for: entry, at: point, in: self)
            }
        }
        shortsShelf.onActivate = { [weak self] card in self?.playShort(card) }
        shortsShelf.onPlay = { [weak self] card in
            self?.playShort(card)
            return true
        }
        shortsShelf.onContextMenu = { [weak self] card, point in
            guard let self, let entry = self.entries[card.id] else { return }
            WebActions.presentMenu(for: entry, at: point, in: self)
        }
        continueShelf.onToggleWatched = { [weak self] card in
            guard let self, let entry = self.entries[card.id] else { return }
            WebActions.toggleWatched(entry)
        }
        feedShelf.onSeeAll = { [weak self] in self?.rootView?.open(.subscriptions) }
        laterShelf.onSeeAll = { [weak self] in self?.rootView?.open(.watchLater) }
        historyShelf.onSeeAll = { [weak self] in self?.rootView?.open(.history) }
        recommendedShelf.onSeeAll = { [weak self] in self?.rootView?.push(WebScreens.account(":ytrec", title: WebCopy.recommended)) }
        channelShelf.onActivate = { [weak self] card in
            guard let self, let channel = self.channel(for: card) else { return }
            self.rootView?.push(WebChannelScreen(address: channel.url, title: channel.title))
        }
        channelShelf.onContextMenu = { [weak self] card, point in
            guard let self, let channel = self.channel(for: card) else { return }
            self.presentChannelMenu(channel, at: point)
        }
        feed = WebService.shared.subscriptionsFeedAtHand
        render()
        observer = NotificationCenter.default.addObserver(forName: WebLibrary.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.libraryChanged() }
        }
        let notifications = NotificationCenter.default.addObserver(forName: WebService.notificationsDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.libraryChanged() }
        }
        observers.append(notifications)
        downloadsObserver = NotificationCenter.default.addObserver(forName: WebDownloads.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.libraryChanged() }
        }
        observers.append(NotificationCenter.default.addObserver(forName: WebDownloads.progressDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.downloadsProgressChanged() }
        })
    }

    isolated deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        for extra in observers { NotificationCenter.default.removeObserver(extra) }
        if let downloadsObserver { NotificationCenter.default.removeObserver(downloadsObserver) }
        loadTask?.cancel()
        recommendedTask?.cancel()
    }

    /// Opens the Shorts player on the card's clip, with the shelf's other clips around it.
    private func playShort(_ card: CardItem) {
        guard let entry = entries[card.id] else { return }
        WebActions.playShorts(entry, among: shorts, source: WebShortsCopy.fromYourChannels, from: self)
    }

    private func channel(for card: CardItem) -> WebChannel? {
        let id = String(card.id.dropFirst((WebCards.prefix + "channel.").count))
        return WebService.shared.library.subscriptions.first { $0.id == id }
    }

    override var preferredFocusView: View? {
        if !state.isHidden { return state }
        return [continueShelf, feedShelf, shortsShelf, recommendedShelf, laterShelf, historyShelf, channelShelf].first { $0.superview != nil && !$0.items.isEmpty } ?? chips
    }

    override func screenDidAppear() {
        load(fresh: false)
        Task {
            await WebService.shared.refreshNotificationsIfStale()
            await WebService.shared.syncAccountHistory()
        }
    }

    override func screenWillDisappear() {
        loadTask?.cancel()
        recommendedTask?.cancel()
    }

    func reload() {
        load(fresh: true)
    }

    private func load(fresh: Bool) {
        guard WebService.shared.isAvailable || WebService.shared.locateTool() else {
            render()
            return
        }
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            let loaded = await WebService.shared.subscriptionsFeed(fresh: fresh)
            guard let self, !Task.isCancelled else { return }
            self.feed = loaded
            self.render()
        }
        guard WebSettings.cookiesBrowser != nil else {
            recommended = []
            return
        }
        recommendedTask?.cancel()
        recommendedTask = Task { [weak self] in
            guard let listing = try? await WebService.shared.listing(":ytrec", limit: 30, fresh: fresh) else { return }
            guard let self, !Task.isCancelled else { return }
            self.recommended = listing.entries.filter { $0.kind == .video && !$0.isShort }
            self.render()
        }
    }

    /// The library changes with every ten seconds of a playing video; the rows are drawn again once after a burst.
    private func libraryChanged() {
        guard rootView?.isCovered != true else { return }
        guard !refreshQueued else { return }
        refreshQueued = true
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self else { return }
            self.refreshQueued = false
            self.feed = WebService.shared.subscriptionsFeedAtHand
            self.render()
            if self.window != nil, self.feed.isEmpty, !WebService.shared.library.subscriptions.isEmpty { self.load(fresh: false) }
        }
    }

    /// A download moves on; the chips and rows are drawn again once after a burst of yt-dlp's lines, without reading
    /// anything from the network.
    private func downloadsProgressChanged() {
        guard rootView?.isCovered != true else { return }
        guard !progressQueued else { return }
        progressQueued = true
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self else { return }
            self.progressQueued = false
            self.render()
        }
    }

    private func render() {
        guard WebService.shared.isAvailable else {
            state.isHidden = false
            state.show(.error(title: String(localized: "yt-dlp Is Missing", comment: "Title of the alert shown when web video cannot play"),
                              message: WebService.message(for: YtDlpError.notInstalled), retryTitle: String(localized: "Retry"), retry: { [weak self] in
                                  WebService.shared.locateTool()
                                  self?.load(fresh: false)
                              }))
            return
        }
        state.isHidden = true
        let library = WebService.shared.library
        let channels = library.subscriptions
        let unfinished = library.continueWatching.prefix(20).map(\.entry)
        let later = library.watchLater
        entries = [:]
        func fill(_ shelf: ShelfView, with listed: [WebEntry], togglesWatched: Bool = false) {
            for entry in listed { entries[WebCards.prefix + entry.id] = entry }
            shelf.setItems(listed.map { WebCards.card($0, togglesWatched: togglesWatched) })
        }
        fill(continueShelf, with: Array(unfinished), togglesWatched: true)
        fill(feedShelf, with: Array(feed.prefix(24)))
        shorts = WebService.shared.subscriptionShortsAtHand
        for entry in shorts.prefix(30) { entries[WebCards.prefix + entry.id] = entry }
        shortsShelf.setItems(shorts.prefix(30).map { WebCards.card($0, upright: true) })
        fill(recommendedShelf, with: Array(recommended.prefix(24)))
        fill(laterShelf, with: Array(later.prefix(24)))
        fill(historyShelf, with: library.history.prefix(24).map(\.entry))
        channelShelf.setItems(channels.map { WebCards.card($0) })
        let unread = WebService.shared.notificationUnreadCount
        var listed: [ChipRowView.Chip] = [
            .init(id: "notifications", title: notificationsChipTitle(unread: unread), symbol: "bell"),
            .init(id: "link", title: WebCopy.openLink, symbol: "link"),
            .init(id: "search", title: String(localized: "Search"), symbol: "magnifyingglass"),
            .init(id: "history", title: String(localized: "History"), symbol: "clock.arrow.circlepath"),
        ]
        if !later.isEmpty { listed.append(.init(id: "later", title: WebCopy.watchLater, symbol: "clock")) }
        if !library.downloads.isEmpty || WebDownloads.shared.hasRunning {
            listed.append(.init(id: "downloads", title: downloadsChipTitle(), symbol: "arrow.down.circle"))
        }
        if WebSettings.cookiesBrowser != nil {
            listed.append(.init(id: "account.later", title: String(localized: "Account Watch Later", comment: "YouTube chip: the signed-in account's own Watch Later list"), symbol: "person.crop.circle"))
            listed.append(.init(id: "account.liked", title: String(localized: "Liked Videos", comment: "YouTube chip: the signed-in account's liked videos"), symbol: "hand.thumbsup"))
        }
        listed.append(.init(id: "settings", title: String(localized: "Settings"), symbol: "gearshape"))
        chips.setChips(listed)
        let isNew = channels.isEmpty && unfinished.isEmpty && later.isEmpty && recommended.isEmpty
        heading.detail = isNew ? WebCopy.welcome : nil
        heading.summary = channels.isEmpty ? nil : (channels.count == 1 ? String(localized: "1 channel", comment: "Count of followed channels")
                                                                        : String(localized: "\(channels.count) channels", comment: "Count of followed channels"))
        var sections: [View] = [heading, chips]
        for shelf in [continueShelf, feedShelf, shortsShelf, recommendedShelf, laterShelf, historyShelf, channelShelf] where !shelf.items.isEmpty { sections.append(shelf) }
        page.setSections(sections)
        page.setNeedsLayout()
    }

    private func choose(_ id: String) {
        switch id {
        case "notifications": rootView?.open(.notifications)
        case "link": rootView?.presentOpenLink()
        case "search": rootView?.select("search")
        case "history": rootView?.open(.history)
        case "later": rootView?.open(.watchLater)
        case "downloads": rootView?.open(.downloads)
        case "account.later": rootView?.push(WebWatchLaterScreen(source: .account))
        case "account.liked": rootView?.push(WebScreens.account(":ytfav", title: String(localized: "Liked Videos", comment: "YouTube chip: the signed-in account's liked videos")))
        case "settings": rootView?.push(WebSettingsScreen())
        default: break
        }
    }

    /// The bell's chip, with how many videos are waiting when there are any.
    private func notificationsChipTitle(unread: Int) -> String {
        let title = String(localized: "Notifications")
        return unread > 0 ? "\(title) · \(unread)" : title
    }

    /// The downloads chip while a video is being saved: what the newest download is doing and how far along it is.
    private func downloadsChipTitle() -> String {
        guard WebDownloads.shared.hasRunning else { return WebDownloads.listTitle }
        guard let entry = WebDownloads.shared.active.first, let progress = WebDownloads.shared.progress(of: entry.id) else {
            return WebDownloads.downloadingTitle
        }
        switch progress.phase {
        case .downloading:
            guard let fraction = progress.fraction else { return WebDownloads.downloadingTitle }
            return String(localized: "Downloading \(Int((fraction * 100).rounded()))%", comment: "YouTube chip: a video is being saved, with how much of it has arrived")
        case .finishing:
            return String(localized: "Finishing…", comment: "YouTube chip: a saved video is being muxed")
        case .converting:
            return String(localized: "Converting…", comment: "YouTube chip: a saved video is being re-encoded")
        }
    }

    private func presentChannelMenu(_ channel: WebChannel, at point: Point?) {
        guard let window else { return }
        let frame = window.focusedView?.frameInWindow ?? frameInWindow
        let anchor = Rect(x: point.map { $0.x } ?? frame.minX, y: point.map { $0.y } ?? frame.maxY, width: 1, height: 1)
        let menu = MenuView(title: channel.title, items: [
            .init(id: "open", title: String(localized: "Open"), symbol: "chevron.right"),
            .init(id: "unfollow", title: String(localized: "Unfollow", comment: "Channel menu: stop following the channel"), symbol: "xmark.circle"),
            .init(id: "copy", title: String(localized: "Copy Link", comment: "Web video menu"), symbol: "link"),
        ], anchor: anchor)
        menu.onSelect = { [weak self] item in
            switch item.id {
            case "open": self?.rootView?.push(WebChannelScreen(address: channel.url, title: channel.title))
            case "unfollow": WebService.shared.library.unsubscribe(from: channel.id)
            case "copy": window.copy(channel.url)
            default: break
            }
        }
        menu.present(in: window)
    }

    override func layoutSubviews() {
        page.topInset = Theme.current.metrics.tabBarClearance
        page.frame = bounds
        state.frame = bounds
    }

    override func draw(_ context: inout DrawContext) {
        context.fill(bounds, color: Theme.current.palette.canvas)
    }
}

/// The words web video's screens share.
enum WebCopy {
    static let destination = "YouTube"
    static let feed = String(localized: "New from Your Channels", comment: "YouTube row: the newest videos of followed channels")
    static let recommended = String(localized: "Recommended", comment: "YouTube row: the signed-in account's recommendations")
    static let watchLater = String(localized: "Watch Later", comment: "Web video menu: save the video for later")
    static let channels = String(localized: "Your Channels", comment: "YouTube row: the channels the viewer follows")
    static let openLink = String(localized: "Open Link…", comment: "Command that asks for the address of a video to play")
    static let playNext = String(localized: "Play Next", comment: "Web video menu: put the video first in the queue")
    static let addToQueue = String(localized: "Add to Queue", comment: "Web video menu: put the video last in the queue")
    static let playsNext = String(localized: "Plays Next", comment: "Player message: the video was put first in the queue")
    static let addedToQueue = String(localized: "Added to Queue", comment: "Player message: the video was put last in the queue")
    static let welcome = String(localized: "Follow channels to see their newest videos here. Search for a channel or a video, open any link with Ctrl+L, or bring your subscriptions over in Settings. What you follow and watch stays on this computer.",
                                comment: "Shown on the YouTube page before the viewer follows any channel")
}

/// The lists web video's rows and chips open.
@MainActor
enum WebScreens {
    static func feed() -> WebListScreen {
        WebListScreen(title: WebCopy.feed, empty: .init(title: String(localized: "No Videos Yet", comment: "Empty subscriptions feed"),
                                                        message: String(localized: "The channels you follow haven’t posted lately.", comment: "Empty subscriptions feed")),
                      initial: WebService.shared.subscriptionsFeedAtHand) { fresh in
            await WebService.shared.subscriptionsFeed(fresh: fresh)
        }
    }

    static func watchLater() -> WebWatchLaterScreen {
        WebWatchLaterScreen()
    }

    /// The videos saved to this machine, which play from their files.
    static func downloads() -> WebDownloadsScreen {
        WebDownloadsScreen()
    }

    /// One of the signed-in account's own feeds, by yt-dlp's name for it (":ytrec", ":ytwatchlater", ":ytfav").
    static func account(_ feed: String, title: String) -> WebListScreen {
        WebListScreen(title: title) { fresh in
            try await WebService.shared.listing(feed, limit: 120, fresh: fresh).entries.filter { !$0.isShort }
        }
    }

    /// A search of YouTube for `words`.
    static func search(_ words: String) -> WebListScreen {
        WebListScreen(title: String(localized: "“\(words)” on YouTube", comment: "Title of the full list of YouTube results for a search")) { fresh in
            try await WebService.shared.listing("ytsearch60:\(words)", limit: 60, fresh: fresh).entries
        }
    }
}
