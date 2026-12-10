import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// A Discover title's page (`DiscoveryDetailViewController`): the backdrop, the hero with its poster and actions, what the
/// title is about, its facts, every score, what Trakt's community says, its cast, where to watch it and what Trakt relates,
/// each part left out when Trakt has nothing for it. A title the server plays opens Crucible's own page from the hero; a
/// title it lacks opens the request sheet.
@MainActor
final class DiscoverDetailScreen: ScreenView {
    private let item: DiscoveryItem
    private let api: APIClient
    private let backdrop = BackdropView()
    private let page = PageView()
    private let hero = DiscoverDetailHero()
    private let state = StateView()
    private let skeleton = SkeletonShelfView(style: .poster)
    private let overview = SynopsisView(text: "")
    private let overviewSection: DiscoverHeadingStack
    private let translated = DiscoverParagraphView(text: "")
    private let translationSection: DiscoverHeadingStack
    private let information = InformationView()
    private let ratings = DiscoverRatingsRow()
    private let ratingsSection: DiscoverHeadingStack
    private let cast = ShelfView(header: SectionHeader(title: DiscoveryCopy.cast), style: .person)
    private let whereRows = RowListView()
    private let whereSection: DiscoverHeadingStack
    private let related = ShelfView(header: SectionHeader(title: DiscoveryCopy.relatedOnTrakt), style: .discoverPoster)
    private let aliases = DiscoverParagraphView(text: "")
    private let aliasesSection: DiscoverHeadingStack
    private lazy var community = CommunitySection(api: api, host: self)
    private let availability: DiscoverAvailabilityLoader
    private var communityViews: [View] = []

    private var detail: DiscoveryDetail?
    private var serverState: DiscoveryAvailability = .unknown
    private var watchlisted = false
    private var isLoading = true
    private var isTogglingWatchlist = false
    private var liveTask: Task<Void, Never>?
    private var watchlistTask: Task<Void, Never>?
    private var stateTask: Task<Void, Never>?
    private var openTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var watchedWhere: [String: URL] = [:]

    init(_ item: DiscoveryItem, api: APIClient) {
        self.item = item
        self.api = api
        availability = DiscoverAvailabilityLoader(api: api)
        overviewSection = DiscoverHeadingStack(title: DiscoveryCopy.overview, content: overview)
        translationSection = DiscoverHeadingStack(title: DiscoveryCopy.inYourLanguage, content: translated)
        ratingsSection = DiscoverHeadingStack(title: DiscoveryCopy.ratings, content: ratings)
        whereSection = DiscoverHeadingStack(title: DiscoveryCopy.whereToWatch, content: whereRows)
        aliasesSection = DiscoverHeadingStack(title: DiscoveryCopy.alsoKnownAs, content: aliases)
        super.init()
        [backdrop, page, state].forEach(addSubview)
        state.isHidden = true
        backdrop.show(DiscoverArt.backdrop(item) ?? DiscoverArt.poster(item), immediate: true)
        information.heading = DiscoveryCopy.details
        whereRows.isLeadingAligned = true
        whereRows.columnWidth = Theme.current.metrics.wideColumn
        overview.onMore = { [weak self] in self?.presentSynopsis() }
        community.titleName = item.title
        community.onConnected = { [weak self] in self?.load() }
        community.onReshape = { [weak self] in self?.rebuild() }
        availability.onChange = { [weak self] in self?.updateRelatedCards() }
        page.onScroll = { [weak self] offset in
            guard let self else { return }
            self.backdrop.dimming = min(max(offset / max(self.hero.frame.height, 1), 0), 1)
            self.rootView?.contentScrolled(offset: offset)
        }
        hero.onPrimary = { [weak self] in self?.openPrimary() }
        hero.onWatchlist = { [weak self] in self?.toggleWatchlist() }
        hero.onTrailer = { [weak self] in self?.openTrailer() }
        hero.onMore = { [weak self] in self?.presentMenu() }
        cast.onActivate = { [weak self] card in self?.openPerson(card) }
        related.onActivate = { [weak self] card in self?.openRelated(card) }
        related.onContextMenu = { [weak self] card, point in self?.relatedMenu(card, at: point) }
        related.onPlay = { [weak self] card in self?.requestRelated(card) ?? false }
        whereRows.onSelect = { [weak self] row in
            guard let url = self?.watchedWhere[row.id] else { return }
            Browser.open(url)
        }
        rebuild()
    }

    override var preferredFocusView: View? { state.isHidden ? hero.preferredFocus : state }
    override var remembersFocus: Bool { true }

    // MARK: - Loading

    override func screenDidAppear() {
        startObserving()
        community.start()
        load()
    }

    override func screenWillDisappear() {
        liveTask?.cancel()
        watchlistTask?.cancel()
        stateTask?.cancel()
        openTask?.cancel()
        availability.cancelAll()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        community.stop()
    }

    private func load() {
        liveTask?.cancel()
        isLoading = detail == nil
        let item = item
        let api = api
        liveTask = Task { [weak self] in
            do {
                let loaded = try await DiscoveryStore.shared.detail(item)
                guard !Task.isCancelled, let self else { return }
                let known = DiscoveryAvailabilityBook.shared.cached(for: item) ?? .unknown
                self.adopt(loaded, availability: known, watchlisted: self.watchlisted)
                async let answer = DiscoveryAvailabilityBook.shared.availability(for: item, api: api)
                async let listed = DiscoveryStore.shared.watchlistContains(item)
                let (availability, onWatchlist) = await (answer, listed)
                guard !Task.isCancelled else { return }
                self.patch(availability: availability, watchlisted: onWatchlist)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.fail(error)
            }
        }
    }

    private func adopt(_ loaded: DiscoveryDetail, availability answer: DiscoveryAvailability, watchlisted listed: Bool) {
        detail = loaded
        serverState = answer
        watchlisted = listed
        isLoading = false
        state.isHidden = true
        page.isHidden = false
        backdrop.show(DiscoverArt.backdrop(loaded.item) ?? DiscoverArt.poster(loaded.item), immediate: false)
        availability.seed(loaded.related)
        availability.load(loaded.related)
        community.show(snapshot(of: loaded))
        rebuild()
        if !containsFocus, let target = preferredFocusView { window?.focus.focus(target, animated: false) }
    }

    private func patch(availability answer: DiscoveryAvailability, watchlisted listed: Bool) {
        guard answer != serverState || listed != watchlisted else { return }
        serverState = answer
        watchlisted = listed
        rebuild()
    }

    private func fail(_ error: Error) {
        isLoading = false
        guard detail == nil else {
            rebuild()
            alert(DiscoveryCopy.loadFailed, error.localizedDescription)
            return
        }
        page.isHidden = true
        state.isHidden = false
        if let trakt = error as? TraktError, trakt == .signedOut || trakt == .unauthorized {
            state.show(.empty(title: DiscoveryCopy.connectTitle, message: DiscoveryCopy.connectStory, symbol: "sparkles",
                              action: StateView.Action(title: TraktCopy.connect) { [weak self] in
                                  self?.navigation?.push(TraktSettingsScreen())
                              }))
        } else {
            state.show(.error(title: DiscoveryCopy.loadFailed, message: error.localizedDescription,
                              retryTitle: String(localized: "Retry", comment: "Button that tries loading a Discover title page again"),
                              retry: { [weak self] in self?.load() }))
        }
        window?.focus.focus(state, animated: false)
    }

    /// The store keeps no per-title invalidation, so a reload clears what it kept and reads the page again from Trakt.
    func reload() {
        DiscoveryStore.shared.forgetAll()
        DiscoveryAvailabilityBook.shared.forgetAll()
        availability.cancelAll()
        load()
    }

    // MARK: - Live state

    private func startObserving() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: .traktWatchlistChanged, object: nil, queue: .main) { [weak self] note in
                let changed = (note.object as? DiscoveryItem)?.id
                Task { @MainActor [weak self] in
                    guard let self, changed == self.item.id else { return }
                    self.refreshWatchlist()
                }
            },
            center.addObserver(forName: .seerrRequestsChanged, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.refreshAvailability() }
            },
        ]
    }

    private func refreshWatchlist() {
        watchlistTask?.cancel()
        let item = item
        watchlistTask = Task { [weak self] in
            let listed = await DiscoveryStore.shared.watchlistContains(item, refresh: true)
            guard !Task.isCancelled, let self, listed != self.watchlisted else { return }
            self.watchlisted = listed
            self.rebuild()
        }
    }

    private func refreshAvailability() {
        stateTask?.cancel()
        DiscoveryAvailabilityBook.shared.invalidate(item)
        let item = item
        let api = api
        stateTask = Task { [weak self] in
            let answer = await DiscoveryAvailabilityBook.shared.availability(for: item, api: api)
            guard !Task.isCancelled, let self, answer != self.serverState else { return }
            self.serverState = answer
            self.rebuild()
        }
    }

    // MARK: - Actions

    private func openPrimary() {
        let target = detail?.item ?? item
        if let ratingKey = serverState.ratingKey {
            openOnServer(ratingKey)
        } else {
            DiscoverRequestScreen.open(item: target, api: api, from: self)
        }
    }

    /// A title the server plays opens Crucible's own page, looked up by the rating key; the Discover page is never pushed
    /// over itself.
    private func openOnServer(_ ratingKey: String) {
        openTask?.cancel()
        let api = api
        openTask = Task { [weak self] in
            do {
                let metadata = try await api.requestContainer(.metadata(ratingKey: ratingKey)).Metadata?.first
                guard !Task.isCancelled, let self else { return }
                guard let metadata else {
                    self.alert(String(localized: "Couldn’t Load"), DetailMessage.itemUnavailable)
                    return
                }
                self.rootView?.push(DetailScreen.make(api: api, item: metadata))
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.alert(String(localized: "Couldn’t Load"), ConnectionError.message(for: error))
            }
        }
    }

    /// Flips the button the moment it is pressed, then tells Trakt; a refusal flips it back and says so.
    private func toggleWatchlist() {
        guard item.ids.trakt != nil, TraktAccount.shared.isConnected, !isTogglingWatchlist else { return }
        let wanted = !watchlisted
        isTogglingWatchlist = true
        watchlisted = wanted
        rebuild()
        let item = item
        watchlistTask?.cancel()
        watchlistTask = Task { [weak self] in
            do {
                try await DiscoveryStore.shared.setWatchlist(wanted, for: item)
                guard !Task.isCancelled, let self else { return }
                self.isTogglingWatchlist = false
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.isTogglingWatchlist = false
                self.watchlisted = !wanted
                self.rebuild()
                self.alert(String(localized: "Couldn’t Update", comment: "Title of the alert when a Trakt watchlist change failed"),
                           error.localizedDescription)
            }
        }
    }

    private var trailerURL: URL? {
        if let slug = item.trailer, !slug.isEmpty, let url = URL(string: "https://www.youtube.com/watch?v=\(slug)") { return url }
        guard let videos = detail?.videos else { return nil }
        let trailer = videos.first { $0.kind == "trailer" } ?? videos.first { $0.site?.lowercased() == "youtube" }
        return trailer?.url
    }

    private func openTrailer() {
        guard let url = trailerURL else { return }
        Browser.open(url)
    }

    private func presentMenu() {
        DiscoverActions.menu(for: detail?.item ?? item, api: api, from: self, availability: serverState, at: nil,
                             allowsNotInterested: true) { [weak self] in self?.refreshAvailability() }
    }

    private func presentSynopsis() {
        guard let window else { return }
        let text = overview.text
        guard !text.isEmpty else { return }
        AlertView(title: detail?.item.title ?? item.title, message: text, actions: [AlertView.Action(String(localized: "Close"), role: .cancel)])
            .present(in: window)
    }

    private func openPerson(_ card: CardItem) {
        guard let index = Int(card.id.dropFirst("cast.".count)), let members = detail?.cast, members.indices.contains(index) else { return }
        let member = members[index]
        guard member.id > 0 else { return }
        navigation?.push(DiscoverPersonScreen(personID: member.id, api: api, name: member.name, headshot: member.headshotURL))
    }

    private func openRelated(_ card: CardItem) {
        guard let related = relatedItem(card.id) else { return }
        DiscoverActions.open(related, api: api, from: self, availability: availability.state(for: related.id))
    }

    private func relatedMenu(_ card: CardItem, at point: Point?) {
        guard let related = relatedItem(card.id) else { return }
        DiscoverActions.menu(for: related, api: api, from: self, availability: availability.state(for: related.id), at: point,
                             allowsNotInterested: false) { [weak self] in self?.refreshRelatedCards() }
    }

    private func requestRelated(_ card: CardItem) -> Bool {
        guard let related = relatedItem(card.id), DiscoverCards.isRequestable(availability.state(for: related.id)) else { return false }
        DiscoverActions.request(related, api: api, from: self)
        return true
    }

    private func relatedItem(_ id: String) -> DiscoveryItem? {
        detail?.related.first { $0.id == id }
    }

    private func refreshRelatedCards() {
        availability.seed(detail?.related ?? [])
        availability.load(detail?.related ?? [])
        updateRelatedCards()
    }

    private func updateRelatedCards() {
        guard let relatedItems = detail?.related else { return }
        related.setItems(relatedItems.map { DiscoverCards.card(for: $0, availability: availability.state(for: $0.id)) })
        page.setNeedsLayout()
    }

    // MARK: - Sections

    private func snapshot(of detail: DiscoveryDetail) -> TraktCommunity.Snapshot? {
        guard let subject = detail.subject else { return nil }
        let snapshot = TraktCommunity.Snapshot(subject: subject, stats: detail.stats, score: detail.scores.first { $0.source == .trakt },
                                               distribution: detail.distribution, sentiments: detail.sentiments, watching: detail.watching,
                                               comments: detail.comments, commentCount: detail.commentCount)
        return snapshot.isEmpty ? nil : snapshot
    }

    private var translationText: String {
        guard let detail, let translation = detail.translation else { return "" }
        var parts: [String] = []
        if let title = translation.title, title != detail.item.title { parts.append(title) }
        if let overview = translation.overview, overview != (detail.item.overview ?? "") { parts.append(overview) }
        return parts.joined(separator: "\n\n")
    }

    private var aliasText: String {
        (detail?.aliases ?? []).map(\.title).filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func rebuild() {
        let target = detail?.item ?? item
        hero.configure(DiscoverHeroConfiguration(item: target, detail: detail, availability: serverState, watchlisted: watchlisted,
                                                 trailer: trailerURL))
        overview.text = target.overview ?? ""
        overviewSection.isHidden = overview.text.isEmpty
        translated.text = translationText
        translationSection.isHidden = translated.text.isEmpty
        information.facts = DiscoverFacts.facts(for: detail, item: target)
        information.isHidden = information.facts.isEmpty
        let scores = detail?.scores ?? []
        ratings.setScores(scores, distribution: detail?.distribution)
        ratingsSection.isHidden = scores.isEmpty
        cast.setItems(castCards())
        cast.isHidden = cast.items.isEmpty
        whereRows.setItems(whereItems())
        whereSection.isHidden = whereRows.items.isEmpty
        updateRelatedCards()
        related.isHidden = related.items.isEmpty
        aliases.text = aliasText
        aliasesSection.isHidden = aliases.text.isEmpty
        communityViews = detail == nil ? [] : community.views

        var sections: [View] = [hero]
        if detail == nil, isLoading {
            sections.append(skeleton)
        } else {
            sections.append(contentsOf: [overviewSection, translationSection, information, ratingsSection])
            sections += communityViews
            sections.append(contentsOf: [cast, whereSection, related, aliasesSection])
        }
        page.setSections(sections)
        page.setNeedsLayout()
    }

    private func castCards() -> [CardItem] {
        guard let members = detail?.cast else { return [] }
        return members.enumerated().map { index, member in
            var card = CardItem(id: "cast.\(index)", artwork: DiscoverArt.headshot(member.headshotURL), title: member.name,
                                subtitle: member.character, placeholderSymbol: "person")
            let gradient = CastAvatar.gradient(for: member.name)
            card.monogram = CardItem.Monogram(initials: DetailFormat.initials(member.name), top: Color(hex: gradient.start),
                                              bottom: Color(hex: gradient.end))
            return card
        }
    }

    private func whereItems() -> [RowItem] {
        guard let watches = detail?.whereToWatch else {
            watchedWhere = [:]
            return []
        }
        var items: [RowItem] = []
        var urls: [String: URL] = [:]
        for (index, watch) in watches.enumerated() {
            let id = "watch.\(index)"
            if let url = watch.url {
                urls[id] = url
                items.append(RowItem(id: id, title: watch.source, symbol: "link", accessory: .chevron))
            } else {
                items.append(RowItem(id: id, title: watch.source, symbol: "link", isStatic: true))
            }
        }
        watchedWhere = urls
        return items
    }

    private func alert(_ title: String, _ message: String?) {
        guard let window else { return }
        AlertView.notice(title: title, message: message, in: window)
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        backdrop.frame = bounds
        page.frame = bounds
        state.frame = bounds
        page.topInset = metrics.tabBarClearance
    }
}

extension DiscoverDetailScreen: Reloadable {}
