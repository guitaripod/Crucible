import CrucibleCore
import CrucibleStats
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// Home (`TVHomeViewController`): the backdrop and hero follow the focused card over the rows the viewer keeps on Home, in
/// their order: Continue Watching, Up Next, This Week, Recently Added with Surprise Me, Out Now on Your Watchlist and Rate
/// What You Watched. The launch payload paints the first frame; every later appearance reloads, the server's change events reload
/// within seconds, and a reload that fails keeps what is on screen.
@MainActor
final class HomeScreen: ScreenView {
    private enum Row: String {
        case continueWatching, upNext, recentlyAdded, releases, rate

        /// The row as Settings › Home Rows names it.
        var homeRow: HomeRow {
            switch self {
            case .continueWatching: .continueWatching
            case .upNext: .upNext
            case .recentlyAdded: .recentlyAdded
            case .releases: .watchlistReleases
            case .rate: .rateWatched
            }
        }
    }

    private let payload: LaunchPayload
    private let restWatch = StreamWarmUp.restWatch()
    private let feed: HomeFeed
    private let backdrop = StageBackdropView()
    private let logos = TitleLogos()
    private var logoTask: Task<Void, Never>?
    private let hero = HeroInfoView()
    private let page = PageView()
    /// Home's rows as `render` lists them, before the short ones are put side by side for the width.
    private var rows: [View] = []
    private let packer = SectionPacker()
    private var packedWidth: Float = 0
    private let heroRoom = SpacerView(height: 0)
    private let state = StateView()
    private let skeleton = [SkeletonShelfView(style: .landscape), SkeletonShelfView(style: .landscape)]
    private var shelves: [Row: ShelfView] = [:]
    private var refreshTask: Task<Void, Never>?
    private var liveTask: Task<Void, Never>?
    private var asksTask: Task<Void, Never>?
    private var releasesTask: Task<Void, Never>?
    private var skipNextAppearanceLoad = true
    /// What the viewer watched here since Home was last seen, which it draws before the server has said so.
    private lazy var playback = PlaybackFollower(isOnScreen: { [weak self] in
        guard let self else { return false }
        return window != nil && navigation?.top === self && rootView?.isCovered == false
    }, catchUp: { [weak self] news in
        self?.catchUp(with: news)
    }, confirmed: { [weak self] in
        self?.reload()
    })
    private lazy var rateFeed = RatingAsksFeed(api: payload.api)
    private var asks: [RatingAsk] = []
    private var pendingRated = Set<String>()
    private var releases: [WatchlistRelease] = []
    /// The next episodes the server lacks of shows the viewer is caught up on, at the end of Up Next.
    private var missingNext: [MissingNext] = []
    private var missingNextTask: Task<Void, Never>?
    private let week = HomeWeekSection()
    private let invitations = HomeInvitations()
    private var invitationsTask: Task<Void, Never>?
    private let web = HomeWebShelf()
    private let topEdge = SoftTopEdgeView()
    private var weekSummary: HomeWeekSummary?
    private var weekTask: Task<Void, Never>?
    private var hasAwaitedFirstSync = false
    private var observers: [() -> Void] = []
    private static let surpriseID = "home.surprise"
    private static let watchID = "home.watch"

    private var coverWatch: CoverWatch?
    /// The title the hero shows, whose blurred synopsis a click on it shows, and the row it came from.
    private var featured: (media: PlexMetadata, bucket: HomeBucket)?

    init(payload: LaunchPayload) {
        self.payload = payload
        feed = HomeFeed(api: payload.api)
        super.init()
        hero.onReveal = { [weak self] _ in
            guard let media = self?.featured?.media else { return }
            CoverBook.shared.open(media.mediaType == "episode" ? .episodeSynopses : .synopses, of: media.coverSubject)
        }
        coverWatch = CoverWatch { [weak self] in self?.coversChanged() }
        [backdrop, hero, page, topEdge, state].forEach(addSubview)
        hero.isOnDarkStage = true
        for shelf in skeleton { shelf.count = 4 }
        state.isHidden = true
        page.onScroll = { [weak self] offset in self?.scrolled(offset) }
        backdrop.onLight = { [weak self] ground in self?.topEdge.ground = ground }
        feed.apply(container: payload.hubs)
        asks = rateFeed.current()
        releases = WatchlistReleases.shared.releases()
        missingNext = UpNextGaps.shared.entries(nextUp: feed.nextUpItems)
        week.onSelect = { [weak self] in
            guard let self else { return }
            self.rootView?.push(StatisticsScreen(api: self.payload.api))
        }
        invitations.onJoin = { [weak self] group in
            guard let self else { return }
            TogetherMenu.join(group, api: self.payload.api, from: self)
        }
        web.onFeature = { [weak self] info, backdrop in
            guard let self else { return }
            self.restWatch.moved(onto: nil)
            self.hero.configure(info, animated: true)
            self.logoTask?.cancel()
            self.backdrop.show(StageBackdropView.Subject(picture: backdrop), immediate: false)
        }
        web.onChange = { [weak self] in self?.render() }
        web.shelf.onFocus = { [weak self, previous = web.shelf.onFocus] card in
            if let self { self.bringHeroBack(focusing: self.web.shelf) }
            previous?(card)
        }
        observe()
        render()
    }

    isolated deinit {
        observers.forEach { $0() }
        liveTask?.cancel()
        invitationsTask?.cancel()
        logoTask?.cancel()
    }

    /// Keeps the rows in step with what the rest of the app changes: libraries shown on Home, the rows themselves,
    /// titles finished or rated, and new releases of watchlisted shows.
    private func observe() {
        let visibility = LibraryVisibility.addObserver { [weak self] in self?.homeSettingsChanged() }
        let layout = HomeLayout.addObserver { [weak self] in self?.homeSettingsChanged() }
        let ledger = FinishedTitlesLedger.shared.addObserver { [weak self] in
            guard let self else { return }
            self.adoptAsks(self.rateFeed.current())
        }
        let watchlist = WatchlistReleases.shared.addObserver { [weak self] in self?.releasesChanged() }
        let gaps = UpNextGaps.shared.addObserver { [weak self] in self?.missingNextChanged() }
        observers = [
            { LibraryVisibility.removeObserver(visibility) },
            { HomeLayout.removeObserver(layout) },
            { FinishedTitlesLedger.shared.removeObserver(ledger) },
            { WatchlistReleases.shared.removeObserver(watchlist) },
            { UpNextGaps.shared.removeObserver(gaps) },
        ]
    }

    /// The first card of the first row in a fixed order, whatever order the rows are in.
    override var preferredFocusView: View? {
        guard state.isHidden else { return state }
        for row in [Row.continueWatching, .upNext, .recentlyAdded, .releases, .rate] {
            if let shelf = shelves[row], shelf.superview != nil { return shelf }
        }
        return nil
    }

    override func screenDidAppear() {
        loadWeek()
        loadAsks()
        loadReleases()
        loadMissingNext()
        web.refresh()
        let asksServer = playback.settle()
        if skipNextAppearanceLoad {
            skipNextAppearanceLoad = false
        } else if asksServer {
            reload()
        }
        let api = payload.api
        liveTask?.cancel()
        liveTask = Task { [weak self] in
            await ServerEventHub.shared.listen(api: api, every: .seconds(3), matching: \.changesHome) { self?.reload() }.hold()
        }
        invitationsTask?.cancel()
        invitationsTask = Task { [weak self] in
            await Together.shared.watchOffers { [weak self] found in
                if self?.invitations.show(found) == true { self?.render() }
            }
        }
    }

    /// Moves Continue Watching and Up Next on past what the viewer just watched, and with them the focus when it was on the
    /// card they started from: that card is now the show's next episode, wherever it stands.
    private func catchUp(with news: PlaybackBookmark.News) {
        guard !news.titles.isEmpty, !feed.isEmpty else { return }
        let startedHere = news.landing.map { isOnCard(of: $0) } ?? false
        feed.apply(left: news.titles)
        render()
        guard startedHere, let left = news.landing, let place = feed.place(of: left),
              let shelf = shelves[place.bucket == .upNext ? .upNext : .continueWatching] else { return }
        rootView?.layoutIfNeeded()
        window?.focus.focus(shelf.card(for: place.id), animated: false)
    }

    /// Whether focus is on the card, in Continue Watching or Up Next, that stands for `left`.
    private func isOnCard(of left: LeftTitle) -> Bool {
        [Row.continueWatching, .upNext].contains { row in
            guard let shelf = shelves[row], shelf.containsFocus else { return false }
            return shelf.items.contains { item in
                guard let media = feed.item(id: item.id), let card = shelf.card(for: item.id), card.containsFocus else { return false }
                return HomeBuckets.stands(media, for: left)
            }
        }
    }

    /// Leaving Home also gives back the title made ready for the card focus was on, and lets the same card count afresh
    /// when Home comes back with focus still on it.
    override func screenWillDisappear() {
        liveTask?.cancel()
        liveTask = nil
        invitationsTask?.cancel()
        restWatch.moved(onto: nil)
    }

    /// Ctrl+R and the server's change events. A read that failed while the rows already have content is tried again with
    /// `RefreshRetry`: the machine may have just woken, and rows from before the sleep would otherwise stay there until the
    /// next event.
    func reload() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            guard let self else { return }
            for (index, wait) in RefreshRetry.waits.enumerated() {
                if index > 0 { try? await Task.sleep(for: wait) }
                guard !Task.isCancelled else { return }
                do {
                    try await self.feed.refresh()
                    WatchlistReleases.shared.noteOnServer(self.feed.fetchedItems)
                    self.missingNext = UpNextGaps.shared.entries(nextUp: self.feed.nextUpItems)
                    self.render()
                    self.loadMissingNext()
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    MidgarLog.error("Home refresh failed: \(error)", category: .networking)
                    guard !self.feed.isEmpty, RefreshRetry.isTransport(error) else {
                        if self.feed.isEmpty { self.showLoadError(error) } else { self.render() }
                        return
                    }
                }
            }
        }
    }

    /// Reads this week's watch time from Statistics' store for the This Week tile, waiting for the first sync once when the
    /// store has nothing yet (`TVHomeViewController.loadWeek`).
    private func loadWeek() {
        guard let store = StatsManager.shared.store else { return }
        weekTask?.cancel()
        weekTask = Task { [weak self] in
            var summary = await store.homeWeekSummaryOrNil()
            if let self, !self.hasAwaitedFirstSync {
                self.hasAwaitedFirstSync = true
                if summary?.isEmpty != false {
                    _ = await StatsManager.shared.refreshNow()
                    summary = await store.homeWeekSummaryOrNil()
                }
            }
            guard !Task.isCancelled, let self, summary != self.weekSummary else { return }
            self.weekSummary = summary
            self.render()
        }
    }

    private func retry() {
        state.isHidden = true
        page.isHidden = false
        page.setSections([heroRoom] + skeleton)
        reload()
    }

    private func showLoadError(_ error: Error) {
        let copy = HomeStateCopy.loadFailed(error)
        backdrop.show(nil, immediate: true)
        hero.configure(nil, animated: false)
        state.isHidden = false
        page.isHidden = true
        state.show(.error(title: copy.title, message: copy.message, retryTitle: String(localized: "Retry"), retry: { [weak self] in self?.retry() }))
    }

    /// Draws the cards and the title above them again with what the viewer has blurred by now.
    private func coversChanged() {
        render()
        guard !feed.isEmpty, let featured else { return }
        feature(featured.media, bucket: featured.bucket, animated: false)
    }

    private func homeSettingsChanged() {
        feed.reapplyLibraryVisibility()
        asks = rateFeed.current()
        render()
        loadWeek()
        loadReleases()
    }

    /// Paints the rows the viewer keeps on Home, or why Home is empty.
    private func render() {
        let arrangement = feed.arrangement
        guard !feed.isEmpty else {
            let copy = HomeStateCopy.empty(librariesAreFiltered: LibraryVisibility.isCustomized, rowsAreHidden: HomeLayout.contentRowsAreOff)
            backdrop.show(nil, immediate: true)
            hero.configure(nil, animated: false)
            state.isHidden = false
            page.isHidden = true
            state.show(.empty(title: copy.title, message: copy.message, symbol: "play.rectangle",
                              action: StateView.Action(title: String(localized: "Refresh", comment: "Button that retries loading the home screen")) { [weak self] in
                                  self?.retry()
                              }))
            return
        }
        let hadFocus = !state.isHidden
        if hadFocus { page.fadeIn() }
        state.isHidden = true
        page.isHidden = false
        var sections: [View] = [heroRoom]
        var used = Set<Row>()
        func add(_ row: Row, title: String, seeAll: HomeBucket?, items: [CardItem]) {
            guard !items.isEmpty else { return }
            let shelf = shelves[row] ?? makeShelf(row)
            shelf.header = SectionHeader(title: title, hasSeeAll: seeAll != nil)
            shelf.onSeeAll = seeAll.map { bucket in { [weak self] in self?.showAll(bucket) } }
            shelf.setItems(items)
            sections.append(shelf)
            used.insert(row)
        }
        if !invitations.groups.isEmpty { sections.append(invitations) }
        for row in HomeLayout.visibleRows() {
            switch row {
            case .continueWatching:
                add(.continueWatching, title: arrangement.title(for: .continueWatching), seeAll: nil,
                    items: arrangement.shelf(for: .continueWatching).map { card(for: $0, bucket: .continueWatching) })
            case .upNext:
                let missing = arrangement.isEmpty ? [] : missingNext.map(card(for:))
                add(.upNext, title: arrangement.title(for: .upNext), seeAll: .upNext,
                    items: arrangement.shelf(for: .upNext).map { card(for: $0, bucket: .upNext) } + missing)
            case .thisWeek where arrangement.showsWeekCard(hasWeekActivity: weekSummary?.isEmpty == false):
                guard let model = weekSummary?.cardModel else { break }
                week.configure(model)
                sections.append(week)
            case .recentlyAdded where !arrangement.recent.isEmpty:
                let surprise = CardItem(id: Self.surpriseID, title: String(localized: "Surprise Me"), subtitle: String(localized: "A random pick"),
                                        placeholderSymbol: "shuffle")
                var tiles = [surprise]
                if HostedBrain.isAvailable {
                    tiles.append(CardItem(id: Self.watchID, title: WatchCopy.title, subtitle: WatchCopy.tileSubtitle, placeholderSymbol: "wand.and.stars"))
                }
                add(.recentlyAdded, title: arrangement.title(for: .recentlyAdded), seeAll: .recentlyAdded,
                    items: arrangement.recent.map { card(for: $0, bucket: .recentlyAdded) } + tiles)
            case .watchlistReleases where !arrangement.isEmpty:
                add(.releases, title: WatchlistReleaseCopy.rowTitle, seeAll: nil, items: releases.map(card(for:)))
            case .rateWatched where !arrangement.isEmpty:
                add(.rate, title: RatingAskCopy.rowTitle, seeAll: nil, items: visibleAsks.map(card(for:)))
            default:
                break
            }
        }
        if web.hasItems {
            let anchor = [shelves[.upNext], shelves[.continueWatching]].compactMap { $0 }
                .compactMap { shelf in sections.firstIndex { $0 === shelf } }.max() ?? 0
            sections.insert(web.shelf, at: anchor + 1)
        }
        for (row, shelf) in shelves where !used.contains(row) {
            shelf.removeFromSuperview()
            shelves[row] = nil
        }
        rows = sections
        placeRows()
        prepareLogos()
        if let first = arrangement.hero, window?.focusedView?.isDescendant(of: page) != true { feature(first, bucket: .hero, animated: false) }
        if hadFocus, let target = preferredFocusView { window?.focus.focus(target, animated: false) }
        setNeedsLayout()
    }

    private func makeShelf(_ row: Row) -> ShelfView {
        let style: CardStyle = row == .continueWatching || row == .upNext ? .landscape : .poster
        let shelf = ShelfView(header: nil, style: style)
        shelf.onFocus = { [weak self, weak shelf] item in
            guard let self else { return }
            if let shelf { self.bringHeroBack(focusing: shelf) }
            guard let bucket = Self.bucket(row), let media = self.feed.item(id: item.id) else { return }
            self.feature(media, bucket: bucket, animated: true)
            self.rested(on: media, in: bucket)
        }
        shelf.onHover = { [weak self] item in
            guard let self, let bucket = Self.bucket(row), let media = self.feed.item(id: item.id) else { return }
            self.feature(media, bucket: bucket, animated: true)
            self.rested(on: media, in: bucket)
        }
        shelf.onActivate = { [weak self] item in self?.activate(item.id, in: row) }
        shelf.onPlay = { [weak self] item in
            guard let self, Self.bucket(row) != nil else { return false }
            if let entry = self.missingNext.first(where: { $0.id == item.id }) {
                guard SeerrAccount.shared.isConnected else { return false }
                SeerrQuickRequest.send(entry.showMetadata, api: self.payload.api, isOnServer: true, missing: [entry.seerrMissing], from: self)
                return true
            }
            guard let media = self.feed.item(id: item.id) else { return false }
            return ItemActions.playPause(media, api: self.payload.api, from: self)
        }
        shelf.onContextMenu = { [weak self] item, point in self?.presentMenu(for: item.id, in: row, at: point) }
        shelf.onHoldHeader = { [weak self] in self?.arrangeRows(carrying: row) }
        shelves[row] = shelf
        return shelf
    }

    /// Home Rows with every row jiggling and `row` picked up; Done or Back comes back to Home in the new order.
    private func arrangeRows(carrying row: Row) {
        rootView?.push(HomeRowsScreen(arranging: true, carrying: row.homeRow))
    }

    /// The way to arrange Home's rows from a card's menu, for a keyboard or a gamepad.
    private static let arrangeItem = MenuView.Item(id: "arrangeRows", title: ArrangeCopy.arrangeRows, symbol: "arrow.up.arrow.down")

    /// Instant Start: focus or the pointer that stops on a card which plays when chosen has that title made ready, while
    /// Home is the screen in the window; Home is also built, and given focus, behind another tab the app opened on.
    private func rested(on media: PlexMetadata, in bucket: HomeBucket) {
        guard window != nil, HomeTapPolicy.action(for: media, in: bucket) == .play else {
            restWatch.moved(onto: nil)
            return
        }
        let api = payload.api
        restWatch.moved(onto: media.id) { [weak self] _ in StreamWarmUp.shared.warm(api: api, item: media, in: self?.window) }
    }

    private static func bucket(_ row: Row) -> HomeBucket? {
        switch row {
        case .continueWatching: .continueWatching
        case .upNext: .upNext
        case .recentlyAdded: .recentlyAdded
        case .releases, .rate: nil
        }
    }

    private func activate(_ id: String, in row: Row) {
        let api = payload.api
        switch row {
        case .rate:
            if let ask = asks.first(where: { $0.id == id }) { rate(ask) }
        case .releases:
            if let release = releases.first(where: { $0.id == id }) { SeerrQuickRequest.send(release.asMetadata, api: api, isOnServer: false, from: self) }
        default:
            if let entry = missingNext.first(where: { $0.id == id }) {
                rootView?.push(DetailScreen.make(api: api, route: .show(ratingKey: entry.showRatingKey, initialSeasonKey: entry.initialSeasonKey)))
            } else if id == Self.watchID {
                rootView?.push(WhatToWatchAskScreen(api: api))
            } else if id == Self.surpriseID {
                presentSurpriseMenu()
            } else if let bucket = Self.bucket(row), let media = feed.item(id: id) {
                ItemActions.select(media, in: bucket, api: api, from: self)
            }
        }
    }

    private func presentMenu(for id: String, in row: Row, at point: Point?) {
        switch row {
        case .rate:
            if let ask = asks.first(where: { $0.id == id }) { presentAskMenu(ask, at: point) }
        case .releases:
            if let release = releases.first(where: { $0.id == id }) { presentReleaseMenu(release, at: point) }
        default:
            if let entry = missingNext.first(where: { $0.id == id }) { return presentMissingNextMenu(entry, at: point) }
            guard let media = feed.item(id: id) else { return }
            let arrange = (item: Self.arrangeItem, run: { [weak self] in self?.arrangeRows(carrying: row) ?? () })
            ItemActions.present(for: media, bucket: Self.bucket(row), api: payload.api, at: point, in: self, extras: [arrange]) { [weak self] in
                self?.reload()
            }
        }
    }

    private func card(for media: PlexMetadata, bucket: HomeBucket) -> CardItem {
        let layout: HomeCardModel.Layout = bucket == .recentlyAdded ? .poster : .landscape
        let model = HomeCardModel(item: media, bucket: bucket, layout: layout)
        return CardItem(
            id: model.id,
            artwork: model.imagePath.map { .path($0, layout == .poster ? .poster : .backdrop) },
            title: model.title,
            subtitle: model.subtitle,
            detail: model.trailingText,
            eyebrow: model.news?.eyebrow,
            progress: model.progress,
            isUnwatched: model.isUnwatched,
            badgeText: model.news?.badge.uppercased(),
            placeholderSymbol: model.usesSeriesPlaceholder ? "tv" : "film"
        ).linked(to: media)
    }

    /// A finished title to rate; its hover button is a star that opens the rating, as selecting it does.
    private func card(for ask: RatingAsk) -> CardItem {
        var card = CardItem(id: ask.id, artwork: ask.posterPath.map { .path($0, .poster) }, title: ask.title, subtitle: ask.caption(now: Date()),
                            placeholderSymbol: ask.isShow ? "tv" : "film")
        card.primarySymbol = "star"
        card.primaryName = UserRatingCopy.actionTitle(for: nil)
        return card
    }

    /// The next episode of a show the viewer is caught up on that aired and the server lacks: dimmed, "S3 · E5 · Not on your
    /// server"; it opens the show on that season, and its hover button asks Seerr for it (or opens the show without Seerr).
    private func card(for entry: MissingNext) -> CardItem {
        var card = CardItem(id: entry.id, artwork: (entry.artPath ?? entry.posterPath).map { .path($0, .backdrop) }, title: entry.showTitle,
                            subtitle: entry.caption, isDimmed: true, placeholderSymbol: "tv")
        card.primarySymbol = SeerrAccount.shared.isConnected ? "plus" : "info.circle"
        card.primaryName = SeerrAccount.shared.isConnected ? SeerrCopy.request : String(localized: "Go to Show")
        card.canToggleWatched = false
        return card
    }

    /// A watchlist title that came out and the server lacks; choosing it requests it from Seerr, as its hover button says.
    private func card(for release: WatchlistRelease) -> CardItem {
        var card = CardItem(id: release.id, artwork: release.posterPath.map { .path($0, .poster) }, title: release.title,
                            subtitle: release.caption(now: Date()), badgeText: release.news.badge.uppercased(), placeholderSymbol: "tv")
        card.primarySymbol = "plus"
        card.primaryName = SeerrCopy.request
        card.canToggleWatched = false
        return card
    }

    /// The hero and backdrop show the focused card.
    private func feature(_ media: PlexMetadata, bucket: HomeBucket, animated: Bool) {
        let continuing = bucket == .continueWatching || (bucket == .hero && feed.arrangement.heroIsContinue)
        let model = feed.heroModel(for: media, bucket: bucket, continuing: continuing)
        let synopsis = media.visibleSynopsis
        var info = HeroInfo(eyebrow: model.isNews ? model.eyebrow : nil, title: model.title, metaParts: model.metaParts, badges: model.badges,
                            synopsis: synopsis?.text, progress: model.progress, titleStyle: .title1, spokenText: model.accessibilityText)
        info.coversSynopsis = synopsis?.isCovered ?? false
        info.inlinesBadges = true
        featured = (media, bucket)
        letter(info, logoPath: model.logoPath, animated: animated)
        backdrop.show(StageBackdropView.Subject(picture: model.backdropPath.map { .path($0, .backdrop) }, light: model.light), immediate: !animated)
    }

    /// Puts the hero's text up with the title's logo when it is at hand; one still on its way takes the name's place when it
    /// comes.
    private func letter(_ info: HeroInfo, logoPath: String?, animated: Bool) {
        logoTask?.cancel()
        var info = info
        guard let logoPath, let window else { return hero.configure(info, animated: animated) }
        info.logo = logos.ready(logoPath, in: window)
        hero.configure(info, animated: animated)
        guard info.logo == nil else { return }
        logoTask = Task { [weak self] in
            guard let self, let logo = await self.logos.load(logoPath, in: window), !Task.isCancelled else { return }
            info.logo = logo
            self.hero.configure(info, animated: true)
        }
    }

    /// Reads ahead the logos of the titles on the page, the ones nearest the hero first.
    private func prepareLogos() {
        guard let window else { return }
        let arrangement = feed.arrangement
        let titles = [arrangement.hero].compactMap { $0 } + arrangement.shelf(for: .continueWatching) + arrangement.shelf(for: .upNext) + arrangement.recent
        var seen = Set<String>()
        logos.prepare(titles.compactMap(\.artKit?.logo).filter { seen.insert($0).inserted }, in: window)
    }

    /// Home is built before it is in a window, and only a window can hold its logos.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        prepareLogos()
        if let featured { feature(featured.media, bucket: featured.bucket, animated: false) }
    }

    // MARK: See All

    private func showAll(_ bucket: HomeBucket) {
        let screen = HomeSeeAllScreen(api: payload.api, bucket: bucket, title: feed.arrangement.title(for: bucket),
                                      items: { [weak self] in self?.feed.arrangement.shelf(for: bucket) ?? [] }) { [weak self] in self?.reload() }
        rootView?.push(screen)
    }

    // MARK: Surprise Me

    private func presentSurpriseMenu() {
        guard let window else { return }
        var actions = [SurpriseMe.Kind.any, .movie, .show].map { kind in
            AlertView.Action(kind.menuTitle) { [weak self] in self?.surprise(kind) }
        }
        actions.append(AlertView.Action(String(localized: "Cancel"), role: .cancel))
        AlertView(title: String(localized: "Surprise Me"), actions: actions).present(in: window)
    }

    private func surprise(_ kind: SurpriseMe.Kind) {
        Task { [weak self] in
            guard let self else { return }
            do {
                guard let pick = try await self.feed.surprise(kind) else {
                    self.notice(SurpriseMe.nothingToPickTitle, message: SurpriseMe.nothingToPickMessage(for: kind))
                    return
                }
                switch pick {
                case .movie(let key): self.rootView?.push(DetailScreen.make(api: self.payload.api, route: .item(ratingKey: key, mediaType: "movie",
                                                                                                               showRatingKey: nil, seasonRatingKey: nil)))
                case .show(let key): self.rootView?.push(DetailScreen.make(api: self.payload.api, route: .show(ratingKey: key, initialSeasonKey: nil)))
                }
            } catch let failure as SurpriseMe.LookupFailure {
                self.notice(SurpriseMe.lookupFailedTitle, message: failure.message)
            } catch {
                return
            }
        }
    }

    private func notice(_ title: String, message: String?) {
        guard let window else { return }
        AlertView.notice(title: title, message: message, in: window)
    }

    // MARK: Rate What You Watched

    private var visibleAsks: [RatingAsk] { asks.filter { !pendingRated.contains($0.id) } }

    private func loadAsks() {
        asksTask?.cancel()
        asksTask = Task { [weak self] in
            guard let self else { return }
            let loaded = await self.rateFeed.load()
            guard !Task.isCancelled else { return }
            self.adoptAsks(loaded)
        }
    }

    private func adoptAsks(_ loaded: [RatingAsk]) {
        pendingRated = pendingRated.filter { key in loaded.contains { $0.id == key } }
        guard loaded != asks else { return }
        asks = loaded
        render()
    }

    /// The half-star panel for a title the viewer finished; its card leaves at once, and comes back if the server refuses.
    private func rate(_ ask: RatingAsk) {
        guard let window else { return }
        let api = payload.api
        let panel = RatingPanelView(title: RatingAskCopy.question(for: ask), halfStars: nil, clearTitle: String(localized: "Clear Rating"))
        panel.onCommit = { [weak self] halfStars in
            guard let rating = halfStars.flatMap(UserRating.init(halfStars:)) else { return }
            self?.pendingRated.insert(ask.id)
            self?.render()
            Task { [weak self] in
                do {
                    try await RatingService.setRating(rating, ratingKey: ask.ratingKey, api: api)
                } catch {
                    self?.pendingRated.remove(ask.id)
                    self?.render()
                    self?.notice(String(localized: "Couldn’t Save Rating", comment: "Alert title when the server refused a star rating"), message: nil)
                }
            }
        }
        panel.present(in: window)
    }

    private func presentAskMenu(_ ask: RatingAsk, at point: Point?) {
        guard let window else { return }
        let menu = MenuView(title: ask.title, items: [
            .init(id: "rate", title: UserRatingCopy.rate, symbol: "star"),
            .init(id: "details", title: String(localized: "View Details"), symbol: "info.circle"),
            .init(id: "notNow", title: RatingAskCopy.notNow, symbol: "xmark.circle"),
        ], anchor: menuAnchor(point))
        menu.onSelect = { [weak self] item in
            guard let self else { return }
            switch item.id {
            case "rate": self.rate(ask)
            case "details":
                let route: DetailRoute = ask.isShow ? .show(ratingKey: ask.ratingKey, initialSeasonKey: nil)
                    : .item(ratingKey: ask.ratingKey, mediaType: ask.mediaType, showRatingKey: nil, seasonRatingKey: nil)
                self.rootView?.push(DetailScreen.make(api: self.payload.api, route: route))
            case "notNow": FinishedTitlesLedger.shared.dismiss(ask.ratingKey)
            default: break
            }
        }
        menu.present(in: window)
    }

    // MARK: Out Now on Your Watchlist

    /// Looks for new seasons and episodes of watchlisted shows while their row is on Home; a look under six hours old stands.
    private func loadReleases() {
        guard HomeLayout.isOn(.watchlistReleases) else { return }
        let api = payload.api
        releasesTask?.cancel()
        releasesTask = Task { await WatchlistReleases.shared.refresh(api: api) }
    }

    private func releasesChanged() {
        let current = WatchlistReleases.shared.releases()
        guard current != releases else { return }
        releases = current
        render()
    }

    /// Request (with Seerr connected) and Remove from Watchlist.
    private func presentReleaseMenu(_ release: WatchlistRelease, at point: Point?) {
        guard let window else { return }
        let api = payload.api, token = payload.api.token
        var items: [MenuView.Item] = []
        if SeerrAccount.shared.isConnected { items.append(.init(id: "request", title: SeerrCopy.request, symbol: "plus.circle")) }
        items.append(.init(id: "remove", title: WatchlistService.remove, symbol: "bookmark.slash", isDestructive: true))
        let menu = MenuView(title: release.title, items: items, anchor: menuAnchor(point))
        menu.onSelect = { [weak self] chosen in
            guard let self else { return }
            guard chosen.id == "remove" else {
                SeerrQuickRequest.send(release.asMetadata, api: api, isOnServer: false, from: self)
                return
            }
            Task { [weak self] in
                do {
                    try await WatchlistService.remove(guid: release.guid, token: token)
                } catch {
                    self?.notice(String(localized: "Couldn’t Update"), message: ConnectionError.message(for: error))
                }
            }
        }
        menu.present(in: window)
    }

    // MARK: Missing next episodes

    /// Looks for the next episode, aired but not on the server, of the shows the viewer is caught up on, once Home's own
    /// rows have said which shows the server has a next episode for.
    private func loadMissingNext() {
        guard HomeLayout.isOn(.upNext) else { return }
        let api = payload.api
        let followed = FollowedShows.recentlyFinished()
        let nextUp = feed.nextUpItems
        missingNextTask?.cancel()
        missingNextTask = Task { await UpNextGaps.shared.refresh(api: api, followed: followed, nextUp: nextUp) }
    }

    private func missingNextChanged() {
        let current = UpNextGaps.shared.entries(nextUp: feed.nextUpItems)
        guard current != missingNext else { return }
        missingNext = current
        render()
    }

    /// Request through Seerr when it is connected, and Go to Show.
    private func presentMissingNextMenu(_ entry: MissingNext, at point: Point?) {
        guard let window else { return }
        let api = payload.api
        var items: [MenuView.Item] = []
        if SeerrAccount.shared.isConnected { items.append(.init(id: "request", title: SeerrCopy.request, symbol: "plus.circle")) }
        items.append(.init(id: "show", title: String(localized: "Go to Show"), symbol: "tv"))
        let menu = MenuView(title: entry.showTitle, items: items, anchor: menuAnchor(point))
        menu.onSelect = { [weak self] chosen in
            guard let self else { return }
            guard chosen.id == "request" else {
                self.rootView?.push(DetailScreen.make(api: api, route: .show(ratingKey: entry.showRatingKey, initialSeasonKey: entry.initialSeasonKey)))
                return
            }
            SeerrQuickRequest.send(entry.showMetadata, api: api, isOnServer: true, missing: [entry.seerrMissing], from: self)
        }
        menu.present(in: window)
    }

    private func menuAnchor(_ point: Point?) -> Rect {
        let frame = window?.focusedView?.frameInWindow ?? frameInWindow
        return Rect(x: point?.x ?? frame.minX, y: point?.y ?? frame.maxY, width: 1, height: 1)
    }

    // MARK: Layout

    /// Focus on the first row under the hero scrolls back to the top so the hero shows whole again
    /// (`TVHomeCollectionView.bringHeroBack`); the lower rows scroll as far as they need.
    private func bringHeroBack(focusing shelf: View) {
        guard let first = page.sections.dropFirst().first, shelf === first || shelf.isDescendant(of: first), page.offset > 0 else { return }
        page.setOffset(0, animated: true)
    }

    private func scrolled(_ offset: Float) {
        hero.translation = Point(x: 0, y: -offset)
        backdrop.scrolled = offset
        let stage = Theme.current.palette.appearance == .dark ? 0 : max(heroRoom.height - SoftTopEdgeView.height, 0)
        topEdge.alpha = min(max((offset - stage) / Theme.current.metrics.tv(160), 0), 1)
        rootView?.contentScrolled(offset: offset)
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        backdrop.frame = bounds
        page.frame = bounds
        topEdge.frame = Rect(x: 0, y: 0, width: bounds.width, height: SoftTopEdgeView.height)
        state.frame = bounds
        let heroHeight = max(metrics.heroHeight, min(frame.height * 0.52, frame.width * 0.3))
        heroRoom.height = heroHeight
        backdrop.stageHeight = heroHeight - metrics.tv(14)
        hero.frame = Rect(x: metrics.sideMargin, y: metrics.heroTopClearance, width: frame.width - metrics.sideMargin * 2,
                          height: heroHeight - metrics.heroTopClearance - metrics.heroBottomClearance)
        if abs(bounds.width - packedWidth) > 0.5 { placeRows() }
        page.setNeedsLayout()
    }

    /// Puts Home's rows on the page, the short ones side by side on a desk wide enough (Continue Watching beside Up Next and
    /// This Week), keeping the focus where it was when a row moves into or out of a shared line.
    private func placeRows() {
        packedWidth = bounds.width
        let focused = window?.focusedView.flatMap { $0.isDescendant(of: page) ? $0 : nil }
        let placed = Theme.current.density == .desk && bounds.width > 0
            ? packer.pack(rows, width: bounds.width, margin: Theme.current.metrics.sideMargin)
            : packer.pack([], width: 0, margin: 0) + rows
        page.setSections(placed)
        if let focused, focused.window == nil || window?.focusedView !== focused, focused.isDescendant(of: page) {
            window?.focus.focus(focused, animated: false, reveal: false)
        }
    }
}

/// See All for a Home row (`TVHomeSeeAllViewController`): every card of the row in a grid, posters for Recently Added and
/// landscape cards for the others, with the row's card actions; it follows Home's refreshes while it is open.
@MainActor
final class HomeSeeAllScreen: ScreenView {
    private let api: APIClient
    private let bucket: HomeBucket
    private let items: () -> [PlexMetadata]
    private let onChange: () -> Void
    private let page = PageView()
    private let heading: ScreenTitleView
    private let grid = CardGridView()
    private let state = StateView()
    private var byID: [String: PlexMetadata] = [:]
    private var shown: [PlexMetadata] = []
    private lazy var artworkShape = ArtworkShapeTracker { [weak self] limit in
        self?.artworkSamples(limit) ?? []
    } isScrolled: { [weak self] in
        (self?.page.offset ?? 0) > 1
    } onChange: { [weak self] in
        self?.applyArtworkShape()
    }

    private var coverWatch: CoverWatch?

    init(api: APIClient, bucket: HomeBucket, title: String, items: @escaping () -> [PlexMetadata], onChange: @escaping () -> Void) {
        self.api = api
        self.bucket = bucket
        self.items = items
        self.onChange = onChange
        heading = ScreenTitleView(title: title)
        super.init()
        grid.aspect = bucket == .recentlyAdded ? 1.5 : 9.0 / 16.0
        [page, state].forEach(addSubview)
        page.setSections([heading, grid])
        page.onScroll = { [weak self] offset in self?.rootView?.contentScrolled(offset: offset) }
        grid.onActivate = { [weak self] card in
            guard let self, let media = self.byID[card.id] else { return }
            ItemActions.select(media, in: self.bucket, api: self.api, from: self)
        }
        grid.onPlay = { [weak self] card in
            guard let self, let media = self.byID[card.id] else { return false }
            return ItemActions.playPause(media, api: self.api, from: self)
        }
        grid.onContextMenu = { [weak self] card, point in
            guard let self, let media = self.byID[card.id] else { return }
            ItemActions.present(for: media, bucket: self.bucket, api: self.api, at: point, in: self) { [weak self] in
                self?.onChange()
                self?.refresh()
            }
        }
        coverWatch = CoverWatch { [weak self] in self?.refresh() }
        refresh()
    }

    override var preferredFocusView: View? { state.isHidden ? grid : state }

    override func screenDidAppear() {
        refresh()
    }

    /// Recently Added takes the shape most of its artwork has (posters, or the frames of videos without one); the other rows
    /// stay landscape stills.
    private func artworkSamples(_ limit: Int) -> [ArtworkAspect.Sample] {
        shown.prefix(limit).map { item in
            let path = HomeCardModel(item: item, bucket: bucket, layout: .poster).imagePath
            return ArtworkAspect.Sample(path: path, guess: ArtworkAspect.of(item, path: path))
        }
    }

    private func applyArtworkShape() {
        guard bucket == .recentlyAdded else { return }
        grid.aspect = Float(artworkShape.aspect)
        page.setNeedsLayout()
    }

    private func refresh() {
        let sortable = SortableList.homeRow(bucket)
        let current = sortable.sorted(items())
        shown = current
        SortMenu.show(sortable.menu(for: current), on: heading) { [weak self] key in
            sortable.select(key: key)
            self?.refresh()
        }
        byID = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        if bucket == .recentlyAdded {
            artworkShape.update()
            grid.aspect = Float(artworkShape.aspect)
        }
        let layout: HomeCardModel.Layout = bucket == .recentlyAdded ? .poster : .landscape
        grid.setItems(current.map { media in
            let model = HomeCardModel(item: media, bucket: bucket, layout: layout)
            return CardItem(id: media.id, artwork: model.imagePath.map { .path($0, layout == .poster ? .poster : .backdrop) }, title: model.title,
                            subtitle: model.subtitle, detail: model.trailingText, progress: model.progress, isUnwatched: model.isUnwatched,
                            placeholderSymbol: model.usesSeriesPlaceholder ? "tv" : "film").linked(to: media)
        })
        heading.summary = current.count == 1 ? String(localized: "1 title") : String(localized: "\(current.count) titles")
        state.isHidden = !current.isEmpty
        if current.isEmpty {
            state.show(.empty(title: String(localized: "Nothing Here"), message: String(localized: "This list is empty right now."),
                              symbol: "rectangle.stack", action: nil))
        }
        page.setNeedsLayout()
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

extension HomeScreen: Reloadable {}

extension MissingNext {
    /// The episode as a report of missing episodes names it.
    var seerrMissing: SeerrMissingEpisode { SeerrMissingEpisode(season: season, episode: episode, title: title) }
}
