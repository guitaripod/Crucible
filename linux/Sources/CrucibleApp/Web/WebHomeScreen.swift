import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln
import MidgarCore

/// The YouTube destination, laid out as Home is: a backdrop and hero that follow the card the pointer or focus rests on,
/// over rows that lead with what the viewer is likely to watch. A video rested on plays a muted preview behind the hero
/// (`WebFeedPreview`). The rows: the followed channels' broadcasts going on now, what they began, For You (the feed
/// ordered by `WebFeedRanker`: the channels they watch first, no channel flooding it), Quick Watches under twelve minutes,
/// the Shorts shelf, the account's recommendations with a browser's cookies, the newest videos as they came, Watch Later,
/// Recently Watched and the channels, those watched most first. Every card carries its length and broadcast state
/// (`WebFeedPicks`). All of it is the viewer's own library on this machine.
@MainActor
final class WebHomeScreen: ScreenView, Reloadable {
    private enum Row: String, CaseIterable {
        case live, forYou, continueWatching, quick, shorts, recommended, latest, later, history, channels
    }

    private let backdrop = BackdropView()
    private let hero = HeroInfoView()
    private let page = PageView()
    private let heroRoom = SpacerView(height: 0)
    private let topEdge = SoftTopEdgeView()
    private let heading = ScreenTitleView(title: WebCopy.destination)
    private let chips = ChipRowView()
    private let undoChips = ChipRowView()
    private let preview = WebFeedPreview()
    private let state = StateView()
    private let playButton = ButtonView(style: .primary, title: String(localized: "Play"), symbol: "play.fill")
    private let laterButton = ButtonView(style: .glass, title: WebCopy.watchLater, symbol: "clock")
    private let detailsButton = ButtonView(style: .glass, title: String(localized: "Details"), symbol: "info.circle")
    private var actionButtons: [ButtonView] { [playButton, laterButton, detailsButton] }
    private var actionsTop: Float = 0
    private var shelves: [Row: ShelfView] = [:]
    private var entries: [String: WebEntry] = [:]
    private var reasons: [String: String] = [:]
    private var rows: [Row: [WebEntry]] = [:]
    private var shorts: [WebEntry] = []
    private var recommended: [WebEntry] = []
    private var featuredID: String?
    private var restedID: String?
    private var hidden: [WebEntry] = []
    private var loadTask: Task<Void, Never>?
    private var recommendedTask: Task<Void, Never>?
    private var factsTimer: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var refreshQueued = false
    private var progressQueued = false

    /// How often the page asks again whether its broadcasts are still on while it shows.
    private static let factsInterval: Duration = .seconds(150)

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        [backdrop, hero, page, topEdge, state].forEach(addSubview)
        actionButtons.forEach { insertSubview($0, below: topEdge) }
        playButton.onPress = { [weak self] in self?.playFeatured() }
        laterButton.onPress = { [weak self] in self?.toggleFeaturedLater() }
        detailsButton.onPress = { [weak self] in self?.openFeatured() }
        state.isHidden = true
        page.onScroll = { [weak self] offset in self?.scrolled(offset) }
        chips.onSelect = { [weak self] chip in self?.choose(chip.id) }
        undoChips.onSelect = { [weak self] chip in self?.choose(chip.id) }
        for row in Row.allCases { shelves[row] = makeShelf(row) }
        backdrop.livePicture = { [weak self] context, rect in
            guard let self, let window = self.window else { return false }
            return self.preview.draw(in: rect, context: &context, window: window)
        }
        preview.onRedraw = { [weak self] in
            guard let self else { return }
            if self.preview.entry != nil, self.rootView?.isCovered == true || self.window == nil {
                self.preview.stop()
            }
            self.backdrop.setNeedsDisplay()
            self.startAnimating()
        }
        render()
        let center = NotificationCenter.default
        for name in [WebLibrary.didChange, WebService.notificationsDidChange, WebDownloads.didChange, WebFeedPicks.didChange] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.libraryChanged() }
            })
        }
        observers.append(center.addObserver(forName: WebDownloads.progressDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.downloadsProgressChanged() }
        })
    }

    isolated deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        loadTask?.cancel()
        recommendedTask?.cancel()
        factsTimer?.cancel()
    }

    // MARK: Rows

    private func makeShelf(_ row: Row) -> ShelfView {
        let shelf: ShelfView
        switch row {
        case .live: shelf = ShelfView(header: SectionHeader(title: WebCopy.liveNow), style: WebCards.spotlightStyle)
        case .continueWatching: shelf = ShelfView(header: SectionHeader(title: String(localized: "Continue Watching")), style: WebCards.videoStyle)
        case .forYou: shelf = ShelfView(header: SectionHeader(title: WebCopy.forYou, hasSeeAll: true), style: WebCards.spotlightStyle)
        case .quick: shelf = ShelfView(header: SectionHeader(title: WebCopy.quickWatches, hasSeeAll: true), style: WebCards.videoStyle)
        case .shorts: shelf = ShelfView(header: SectionHeader(title: WebShortsCopy.title), style: WebCards.shortStyle)
        case .recommended: shelf = ShelfView(header: SectionHeader(title: WebCopy.recommended, hasSeeAll: true), style: WebCards.videoStyle)
        case .latest: shelf = ShelfView(header: SectionHeader(title: WebCopy.feed, hasSeeAll: true), style: WebCards.videoStyle)
        case .later: shelf = ShelfView(header: SectionHeader(title: WebCopy.watchLater, hasSeeAll: true), style: WebCards.videoStyle)
        case .history: shelf = ShelfView(header: SectionHeader(title: WebHistoryCopy.recent, hasSeeAll: true), style: WebCards.videoStyle)
        case .channels: shelf = ShelfView(header: SectionHeader(title: WebCopy.channels), style: .person)
        }
        if row == .channels {
            shelf.onActivate = { [weak self] card in
                guard let self, let channel = self.channel(for: card) else { return }
                self.rootView?.push(WebChannelScreen(address: channel.url, title: channel.title))
            }
            shelf.onContextMenu = { [weak self] card, point in
                guard let self, let channel = self.channel(for: card) else { return }
                self.presentChannelMenu(channel, at: point)
            }
            shelf.onFocus = { [weak self] _ in self?.preview.stop() }
            return shelf
        }
        shelf.onFocus = { [weak self, weak shelf] card in
            guard let self else { return }
            if let shelf { self.bringHeroBack(focusing: shelf) }
            self.feature(card.id, animated: true)
        }
        shelf.onHover = { [weak self] card in self?.feature(card.id, animated: true) }
        shelf.onActivate = { [weak self] card in
            guard let self, let entry = self.entries[card.id] else { return }
            if row == .shorts { return self.playShort(entry) }
            WebActions.open(entry, queue: self.queue(after: entry, in: row), from: self)
        }
        shelf.onPlay = { [weak self] card in
            guard let self, let entry = self.entries[card.id], entry.kind == .video else { return false }
            if row == .shorts {
                self.playShort(entry)
            } else {
                WebActions.play(entry, queue: self.queue(after: entry, in: row), from: self)
            }
            return true
        }
        shelf.onContextMenu = { [weak self] card, point in
            guard let self, let entry = self.entries[card.id] else { return }
            let offers = [Row.live, .forYou, .quick, .latest].contains(row)
            WebActions.presentMenu(for: entry, at: point, in: self, afterChange: { [weak self] in
                guard let self, offers, WebService.shared.library.notInterested.contains(entry.id) else { return }
                self.hidden.removeAll { $0.id == entry.id }
                self.hidden.append(entry)
                self.render()
            }, offersNotInterested: offers)
        }
        if row == .continueWatching {
            shelf.onToggleWatched = { [weak self] card in
                guard let self, let entry = self.entries[card.id] else { return }
                WebActions.toggleWatched(entry)
            }
        }
        shelf.onSeeAll = { [weak self] in self?.seeAll(row) }
        return shelf
    }

    /// What plays after `entry` when it is started from `row`: the rest of the row, so a sitting goes on through the picks.
    private func queue(after entry: WebEntry, in row: Row) -> [WebEntry] {
        guard [Row.forYou, .quick, .latest, .later].contains(row), let listed = rows[row],
              let index = listed.firstIndex(where: { $0.id == entry.id }) else { return [] }
        return Array(listed[index...].prefix(25))
    }

    private func seeAll(_ row: Row) {
        switch row {
        case .forYou: rootView?.push(WebScreens.forYou())
        case .quick: rootView?.push(WebScreens.quickWatches())
        case .latest: rootView?.open(.subscriptions)
        case .later: rootView?.open(.watchLater)
        case .history: rootView?.open(.history)
        case .recommended: rootView?.push(WebScreens.account(":ytrec", title: WebCopy.recommended))
        default: break
        }
    }

    private func playShort(_ entry: WebEntry) {
        WebActions.playShorts(entry, among: shorts, source: WebShortsCopy.fromYourChannels, from: self)
    }

    private func channel(for card: CardItem) -> WebChannel? {
        let id = String(card.id.dropFirst((WebCards.prefix + "channel.").count))
        return WebService.shared.library.subscriptions.first { $0.id == id }
    }

    override var preferredFocusView: View? {
        if !state.isHidden { return state }
        for row in Row.allCases {
            if let shelf = shelves[row], shelf.superview != nil, !shelf.items.isEmpty { return shelf }
        }
        return chips
    }

    // MARK: Appearing

    override func screenDidAppear() {
        load(fresh: false)
        WebFeedPicks.shared.refresh()
        factsTimer?.cancel()
        factsTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.factsInterval)
                guard !Task.isCancelled, self?.window != nil else { return }
                WebFeedPicks.shared.refresh()
            }
        }
        Task {
            await WebService.shared.refreshNotificationsIfStale()
            await WebService.shared.syncAccountHistory()
        }
        if let featuredID { restPreview(on: featuredID) }
    }

    override func screenWillDisappear() {
        loadTask?.cancel()
        recommendedTask?.cancel()
        factsTimer?.cancel()
        factsTimer = nil
        preview.tearDown()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { preview.tearDown() }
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
            _ = await WebService.shared.subscriptionsFeed(fresh: fresh)
            guard let self, !Task.isCancelled else { return }
            self.render()
            WebFeedPicks.shared.refresh()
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
            self.render()
            if self.window != nil, WebService.shared.subscriptionsFeedAtHand.isEmpty, !WebService.shared.library.subscriptions.isEmpty {
                self.load(fresh: false)
            }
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

    // MARK: Drawing the rows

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
        let picks = WebFeedPicks.shared
        let library = WebService.shared.library
        let ranked = picks.picks
        let ranker = picks.ranker
        entries = [:]
        reasons = [:]
        rows = [:]
        var cardEyebrows = Dictionary(ranked.prefix(200).map { ($0.entry.id, WebFeedPicks.cardEyebrow(for: $0)) }) { first, _ in first }
        func fill(_ row: Row, _ listed: [WebEntry], reason: (WebEntry) -> String?, togglesWatched: Bool = false, upright: Bool = false) {
            rows[row] = listed
            for entry in listed {
                let id = WebCards.prefix + entry.id
                if entries[id] == nil {
                    entries[id] = entry
                    reasons[id] = reason(entry)
                }
            }
            shelves[row]?.setItems(listed.map { entry in
                var card = WebCards.card(entry, upright: upright, togglesWatched: togglesWatched)
                card.eyebrow = cardEyebrows[entry.id]
                return card
            })
        }
        let pickReasons = Dictionary(ranked.prefix(200).map { ($0.entry.id, WebFeedPicks.eyebrow(for: $0)) }) { first, _ in first }
        let live = picks.liveNow
        for entry in live { cardEyebrows[entry.id] = Self.liveEyebrow(entry) }
        fill(.live, Array(live.prefix(20))) { _ in WebCopy.liveNow.uppercased() }
        fill(.continueWatching, library.continueWatching.prefix(20).map { picks.applied($0.entry) }, reason: { _ in
            String(localized: "Continue Watching").uppercased()
        }, togglesWatched: true)
        let liveIDs = Set(live.map(\.id))
        fill(.forYou, ranked.lazy.filter { !liveIDs.contains($0.entry.id) }.prefix(30).map(\.entry)) { pickReasons[$0.id] }
        let quick = picks.quickWatches.prefix(24).map(\.entry)
        fill(.quick, quick.count >= 4 ? Array(quick) : []) { _ in WebCopy.quickWatches.uppercased() }
        shorts = WebService.shared.subscriptionShortsAtHand
        fill(.shorts, Array(shorts.prefix(30)), reason: { _ in WebShortsCopy.title.uppercased() }, upright: true)
        fill(.recommended, Array(recommended.prefix(24))) { _ in WebCopy.recommended.uppercased() }
        let watched = Set(library.history.lazy.filter(\.isFinished).map(\.entry.id))
        fill(.latest, Array(picks.feed.lazy.filter { !watched.contains($0.id) }.prefix(24))) { pickReasons[$0.id] ?? WebCopy.feed.uppercased() }
        fill(.later, library.watchLater.prefix(24).map(picks.applied)) { _ in WebCopy.watchLater.uppercased() }
        fill(.history, library.history.prefix(24).map { picks.applied($0.entry) }) { _ in WebHistoryCopy.recent.uppercased() }
        let channels = library.subscriptions.enumerated().sorted { lhs, rhs in
            let left = ranker.affinities[lhs.element.id] ?? 0
            let right = ranker.affinities[rhs.element.id] ?? 0
            return left != right ? left > right : lhs.offset < rhs.offset
        }.map(\.element)
        shelves[.channels]?.setItems(channels.map { WebCards.card($0) })

        chips.setChips(chipList(library: library))
        undoChips.setChips(hidden.isEmpty ? [] : [.init(id: "undoHidden", title: WebCopy.undoNotInterested(hidden.count), symbol: "arrow.uturn.backward")])
        let isNew = library.subscriptions.isEmpty && library.continueWatching.isEmpty && library.watchLater.isEmpty && recommended.isEmpty
        heading.detail = isNew ? WebCopy.welcome : nil
        heading.summary = nil
        let desk = Theme.current.density == .desk
        var sections: [View] = isNew ? [heading, chips] : [heroRoom]
        if !isNew {
            if !hidden.isEmpty { sections.append(undoChips) }
            if !desk { sections.append(chips) }
        }
        for row in Row.allCases {
            if let shelf = shelves[row], !shelf.items.isEmpty { sections.append(shelf) }
        }
        if !isNew, desk { sections.append(chips) }
        page.setSections(sections)
        hero.isHidden = isNew
        backdrop.isHidden = isNew
        placeActions(offset: page.offset)
        if featuredID.map({ entries[$0] == nil }) ?? true || window?.focusedView?.isDescendant(of: page) != true {
            featureDefault()
        } else if let featuredID {
            feature(featuredID, animated: false, rests: false)
        }
        setNeedsLayout()
    }

    /// The chips: on a couch all of the destination's places, since it has no sidebar; on a desk only what the sidebar does
    /// not already list.
    private func chipList(library: WebLibrary) -> [ChipRowView.Chip] {
        let desk = Theme.current.density == .desk
        var listed: [ChipRowView.Chip] = [.init(id: WebFeedChip.new, title: WebFeedCopy.title, symbol: "plus")]
        listed += library.customFeeds.map { ChipRowView.Chip(id: WebFeedChip.prefix + $0.id, title: $0.title, symbol: "sparkles") }
        if !desk {
            let unread = WebService.shared.notificationUnreadCount
            listed.append(.init(id: "notifications", title: notificationsChipTitle(unread: unread), symbol: "bell"))
        }
        listed.append(.init(id: "link", title: WebCopy.openLink, symbol: "link"))
        listed.append(.init(id: "search", title: String(localized: "Search"), symbol: "magnifyingglass"))
        if !desk {
            listed.append(.init(id: "history", title: String(localized: "History"), symbol: "clock.arrow.circlepath"))
            if !library.watchLater.isEmpty { listed.append(.init(id: "later", title: WebCopy.watchLater, symbol: "clock")) }
        }
        if !desk || WebDownloads.shared.hasRunning, !library.downloads.isEmpty || WebDownloads.shared.hasRunning {
            listed.append(.init(id: "downloads", title: downloadsChipTitle(), symbol: "arrow.down.circle"))
        }
        if WebSettings.cookiesBrowser != nil {
            listed.append(.init(id: "account.later", title: String(localized: "Account Watch Later", comment: "YouTube chip: the signed-in account's own Watch Later list"), symbol: "person.crop.circle"))
            listed.append(.init(id: "account.liked", title: String(localized: "Liked Videos", comment: "YouTube chip: the signed-in account's liked videos"), symbol: "hand.thumbsup"))
        }
        listed.append(.init(id: "settings", title: String(localized: "Settings"), symbol: "gearshape"))
        return listed
    }

    // MARK: The hero

    /// The hero shows the first card of the first row when nothing on the page has focus.
    private func featureDefault() {
        for row in Row.allCases where row != .channels {
            if let first = rows[row]?.first {
                feature(WebCards.prefix + first.id, animated: featuredID != nil)
                return
            }
        }
        featuredID = nil
        hero.configure(nil, animated: false)
        backdrop.show(nil, immediate: true)
        preview.stop()
    }

    /// The hero and backdrop show the card `id`, and its preview starts after a moment's rest.
    private func feature(_ id: String, animated: Bool, rests: Bool = true) {
        guard let entry = entries[id] else { return }
        featuredID = id
        let watch = WebService.shared.library.watch(of: entry.id)
        hero.configure(HeroInfo(eyebrow: reasons[id] ?? nil, title: entry.title, metaParts: Self.meta(entry, watch: watch),
                                synopsis: Self.synopsis(entry.summary), progress: watch.flatMap { $0.isFinished ? nil : $0.progress },
                                titleStyle: .title1),
                       animated: animated)
        updateActions(entry, watch: watch)
        backdrop.show(Self.backdropSource(entry), immediate: !animated)
        if rests { restPreview(on: id) }
    }

    private func restPreview(on id: String) {
        guard page.offset <= max(heroRoom.height * 0.5, 1), rootView?.isCovered != true, !backdrop.isHidden else {
            preview.stop()
            return
        }
        restedID = id
        preview.rest(on: entries[id], in: window) { [weak self] in
            guard let self else { return (1920, 1080) }
            let scale = self.window?.scale ?? 1
            return (Int(self.backdrop.bounds.width * scale), Int(self.backdrop.bounds.height * scale))
        }
    }

    /// The channel, the length or how long a broadcast has run, the age and the views.
    static func meta(_ entry: WebEntry, watch: WebWatch?) -> [String] {
        var parts: [String] = []
        if let channel = entry.channel?.trimmingCharacters(in: .whitespaces), !channel.isEmpty { parts.append(channel) }
        if entry.isLive {
            parts.append(String(localized: "Live now", comment: "A web video that is being broadcast now"))
        } else if let duration = entry.duration, duration > 0 {
            if let watch, !watch.isFinished, watch.position >= WebLibrary.worthResuming {
                parts.append(String(localized: "\(Formatters.timestamp(max(duration - watch.position, 0))) left",
                                    comment: "YouTube hero: how much of a begun video is left, as in \"12:30 left\""))
            } else {
                parts.append(Formatters.timestamp(duration))
            }
        }
        if let published = entry.published, let age = Formatters.unixRelativeDate(Int(published.timeIntervalSince1970)) { parts.append(age) }
        if let views = entry.viewCount, views > 0 { parts.append(WebFormatting.views(views)) }
        return parts
    }

    /// A broadcast's eyebrow: how long it has run when known, else that it is on now.
    static func liveEyebrow(_ entry: WebEntry) -> String {
        guard let started = entry.published, let age = Formatters.unixRelativeDate(Int(started.timeIntervalSince1970)) else {
            return WebCopy.liveNow
        }
        return String(localized: "Live · Started \(age)", comment: "YouTube card eyebrow: a broadcast on now and when it began, as in \"Live · Started 2 hours ago\"")
    }

    /// The opening of what the publisher wrote, without its links, hashtags and sponsor lines, for three lines of the hero.
    static func synopsis(_ text: String?) -> String? {
        guard let text else { return nil }
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { line in
            guard !line.isEmpty, !line.contains("http"), !line.hasPrefix("#"), !line.hasPrefix("►"), !line.hasPrefix("▶") else { return false }
            let lower = line.lowercased()
            return !lower.contains("sponsor") && !lower.contains("use code") && !lower.contains("subscribe")
        }
        let joined = lines.prefix(3).joined(separator: " ")
        return joined.isEmpty ? nil : joined
    }

    /// The video's sharpest still, the largest first.
    static func backdropSource(_ entry: WebEntry) -> ArtworkSource? {
        guard let video = WebLink.youTubeVideoID(in: entry.url) ?? (entry.id.count == 11 ? entry.id : nil) else { return WebArtwork.source(for: entry) }
        let name = entry.isLive ? "maxresdefault_live" : "maxresdefault"
        return WebArtwork.url(["https://i.ytimg.com/vi/\(video)/\(name).jpg", "https://i.ytimg.com/vi/\(video)/maxresdefault.jpg",
                               "https://i.ytimg.com/vi/\(video)/hq720.jpg", "https://i.ytimg.com/vi/\(video)/hqdefault.jpg"]).map(ArtworkSource.url)
    }

    private func bringHeroBack(focusing shelf: View) {
        guard let first = page.sections.first(where: { $0 is ShelfView }), first === shelf, page.offset > 0 else { return }
        page.setOffset(0, animated: true)
    }

    private func scrolled(_ offset: Float) {
        hero.translation = Point(x: 0, y: -offset)
        placeActions(offset: offset)
        backdrop.dimming = min(max(offset / max(heroRoom.height * 0.8, 1), 0), 1)
        topEdge.alpha = min(max(offset / Theme.current.metrics.tv(160), 0), 1)
        rootView?.contentScrolled(offset: offset)
        if offset >= heroRoom.height * 0.5 {
            preview.stop()
        } else if offset < heroRoom.height * 0.25, preview.entry == nil, let featuredID, restedID != featuredID || offset <= 0 {
            restPreview(on: featuredID)
        }
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = preview.advance(dt)
        backdrop.livePictureOpacity = preview.opacity.value
        return moving
    }

    // MARK: The hero's buttons

    /// Play (Resume for a begun video, Watch Live for a broadcast), Watch Later or Saved, and Details, for the featured video.
    private func updateActions(_ entry: WebEntry, watch: WebWatch?) {
        if entry.isLive {
            playButton.title = String(localized: "Watch Live")
        } else if let watch, !watch.isFinished, watch.position >= WebLibrary.worthResuming {
            playButton.title = String(localized: "Resume")
        } else {
            playButton.title = String(localized: "Play")
        }
        let saved = WebService.shared.library.watchLater.contains { $0.id == entry.id }
        laterButton.title = saved ? String(localized: "Saved") : WebCopy.watchLater
        laterButton.symbol = saved ? "checkmark" : "clock"
        laterButton.spokenTitle = saved ? String(localized: "Remove from Watch Later") : nil
        playButton.isEnabled = entry.kind == .video
        laterButton.isEnabled = entry.kind == .video
        setNeedsLayout()
    }

    /// The buttons in a line under the hero's text, moving up with it as the page scrolls.
    private func placeActions(offset: Float) {
        let metrics = Theme.current.metrics
        var x = metrics.sideMargin
        for button in actionButtons {
            let size = button.sizeThatFits(Size(width: 600, height: 200))
            button.frame = Rect(x: x, y: actionsTop - offset, width: size.width, height: size.height)
            x += size.width + metrics.gutter * 0.6
        }
        let fade = 1 - min(max(offset / max(heroRoom.height * 0.4, 1), 0), 1)
        for button in actionButtons {
            button.alpha = fade
            button.isHidden = hero.isHidden || fade < 0.05
        }
    }

    private var featuredEntry: WebEntry? { featuredID.flatMap { entries[$0] } }

    private func playFeatured() {
        guard let entry = featuredEntry, entry.kind == .video else { return }
        let row = Row.allCases.first { row in rows[row]?.contains { $0.id == entry.id } == true }
        WebActions.play(entry, queue: row.map { queue(after: entry, in: $0) } ?? [], from: self)
    }

    private func toggleFeaturedLater() {
        guard let entry = featuredEntry else { return }
        let library = WebService.shared.library
        if library.watchLater.contains(where: { $0.id == entry.id }) {
            library.removeFromWatchLater(entry.id)
        } else {
            library.saveForLater(entry)
        }
        updateActions(entry, watch: library.watch(of: entry.id))
    }

    private func openFeatured() {
        guard let entry = featuredEntry else { return }
        WebActions.open(entry, from: self)
    }

    // MARK: Chips and menus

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
        case "undoHidden":
            for entry in hidden { WebFeedPicks.shared.setNotInterested(false, in: entry) }
            hidden = []
            render()
        case WebFeedChip.new: rootView?.push(WebFeedAskScreen())
        default:
            if id.hasPrefix(WebFeedChip.prefix) {
                rootView?.push(WebFeedScreen(feedID: String(id.dropFirst(WebFeedChip.prefix.count))))
            }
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
        let metrics = Theme.current.metrics
        backdrop.frame = bounds
        page.frame = bounds
        state.frame = bounds
        topEdge.frame = Rect(x: 0, y: 0, width: bounds.width, height: SoftTopEdgeView.height)
        let heroHeight = max(metrics.heroHeight, min(frame.height * 0.6, frame.width * 0.34))
        heroRoom.height = heroHeight
        let buttonHeight = playButton.sizeThatFits(Size(width: 600, height: 200)).height
        let actionsGap = metrics.heroBlockSpacing * 2
        actionsTop = heroHeight - metrics.heroBottomClearance - buttonHeight
        hero.textColumn = min((frame.width - metrics.sideMargin * 2) * 0.55, metrics.tv(1500))
        hero.frame = Rect(x: metrics.sideMargin, y: metrics.heroTopClearance, width: frame.width - metrics.sideMargin * 2,
                          height: actionsTop - actionsGap - metrics.heroTopClearance)
        placeActions(offset: page.offset)
        page.topInset = heading.superview === page ? metrics.tabBarClearance : 0
        page.setNeedsLayout()
        if preview.entry == nil, let featuredID, window != nil, page.offset <= 0 { restPreview(on: featuredID) }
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
    static let forYou = String(localized: "For You", comment: "YouTube row: the followed channels' new videos, those the viewer watches most first")
    static let liveNow = String(localized: "Live Now", comment: "YouTube row: followed channels broadcasting now")
    static let quickWatches = String(localized: "Quick Watches", comment: "YouTube row: picks that take twelve minutes or less")
    static let notInterested = String(localized: "Not Interested", comment: "Web video menu: keep the video out of the YouTube page's picks")
    static func undoNotInterested(_ count: Int) -> String {
        String(localized: "Undo Not Interested (\(count))", comment: "YouTube chip: puts back the videos just marked Not Interested")
    }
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
                      initial: WebFeedPicks.shared.feed) { fresh in
            _ = await WebService.shared.subscriptionsFeed(fresh: fresh)
            return WebFeedPicks.shared.feed
        }
    }

    /// Every pick of the followed channels' videos, best first.
    static func forYou() -> WebListScreen {
        WebListScreen(title: WebCopy.forYou, empty: .init(title: String(localized: "No Videos Yet", comment: "Empty subscriptions feed"),
                                                          message: String(localized: "The channels you follow haven’t posted lately.", comment: "Empty subscriptions feed")),
                      initial: WebFeedPicks.shared.picks.prefix(240).map(\.entry)) { fresh in
            _ = await WebService.shared.subscriptionsFeed(fresh: fresh)
            return WebFeedPicks.shared.picks.prefix(240).map(\.entry)
        }
    }

    /// The picks that take twelve minutes or less.
    static func quickWatches() -> WebListScreen {
        WebListScreen(title: WebCopy.quickWatches, initial: WebFeedPicks.shared.quickWatches.map(\.entry)) { _ in
            WebFeedPicks.shared.quickWatches.map(\.entry)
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
