import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// A Discover title's page (`MediaDetailViewController`) on Crucible's own detail: Trakt's metadata fills the shared
/// backdrop, hero, synopsis, actions, details grid and community, with the title's scores, cast, where to watch, related
/// titles and other names below. A title the server plays opens its Plex page from the primary action; a title it lacks
/// opens the request sheet.
@MainActor
final class DiscoverDetailScreen: DetailScreen {
    private let item: DiscoveryItem
    private let ratings = DiscoverRatingsRow()
    private let ratingsSection: DiscoverHeadingStack
    private let cast = ShelfView(header: SectionHeader(title: DiscoveryCopy.cast), style: .person)
    /// The cast as the board's people column lists them.
    private let castList = ArtworkListView(shape: .portrait)
    private let whereRows = RowListView()
    private let whereSection: DiscoverHeadingStack
    private let related = ShelfView(header: SectionHeader(title: DiscoveryCopy.relatedOnTrakt), style: .discoverPoster)
    private let aliases = DiscoverParagraphView(text: "")
    private let aliasesSection: DiscoverHeadingStack
    private let availability: DiscoverAvailabilityLoader

    private var detail: DiscoveryDetail?
    private var serverState: DiscoveryAvailability = .unknown
    private var watchlisted = false
    private var isTogglingWatchlist = false
    private var openTask: Task<Void, Never>?
    private var watchlistTask: Task<Void, Never>?
    private var stateTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var watchedWhere: [String: URL] = [:]

    init(_ item: DiscoveryItem, api: APIClient) {
        self.item = item
        availability = DiscoverAvailabilityLoader(api: api)
        ratingsSection = DiscoverHeadingStack(title: DiscoveryCopy.ratings, content: ratings)
        whereSection = DiscoverHeadingStack(title: DiscoveryCopy.whereToWatch, content: whereRows)
        aliasesSection = DiscoverHeadingStack(title: DiscoveryCopy.alsoKnownAs, content: aliases)
        super.init(api: api, placeholder: nil)
        hero.eyebrowColor = Brand.traktOnArt
        actions.tint = Brand.trakt
        information.heading = DiscoveryCopy.details
        whereRows.isLeadingAligned = true
        whereRows.columnWidth = Theme.current.metrics.wideColumn
        backdrop.show(DiscoverArt.backdrop(item) ?? DiscoverArt.poster(item), immediate: true)
        community.titleName = item.title
        community.onReshape = { [weak self] in self?.rebuild() }
        availability.onChange = { [weak self] in self?.updateRelatedCards() }
        cast.onActivate = { [weak self] card in self?.openPerson(card) }
        castList.header = DiscoveryCopy.cast
        castList.onSelect = { [weak self] row in self?.openPerson(CardItem(id: row.id, title: row.title)) }
        related.onActivate = { [weak self] card in self?.openRelated(card) }
        related.onContextMenu = { [weak self] card, point in self?.relatedMenu(card, at: point) }
        related.onPlay = { [weak self] card in self?.primaryRelated(card) ?? false }
        whereRows.onSelect = { [weak self] row in
            guard let url = self?.watchedWhere[row.id] else { return }
            Browser.open(url)
        }
    }

    override var coverSubject: CoverSubject? { CoverSubject(item) }

    override func coversDidChange() {
        rebuild()
    }

    override var boardPage: DetailBoard.Page? { .title }

    override func boardDidChange() {
        rebuild()
    }

    override func screenDidAppear() {
        startObserving()
        community.start()
        isTogglingWatchlist = false
        if detail == nil {
            super.reload()
        } else {
            refreshAvailability()
            refreshWatchlist()
        }
    }

    /// Ctrl+R reads this title again without dropping the other screens' cached feeds.
    override func reload() {
        DiscoveryStore.shared.invalidate(item)
        DiscoveryAvailabilityBook.shared.invalidate(item)
        availability.cancelAll()
        super.reload()
    }

    override func screenWillDisappear() {
        super.screenWillDisappear()
        isTogglingWatchlist = false
        openTask?.cancel()
        watchlistTask?.cancel()
        stateTask?.cancel()
        availability.cancelAll()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
    }

    // MARK: - Loading

    override func fetch() async {
        do {
            let loaded = try await DiscoveryStore.shared.detail(item)
            guard !Task.isCancelled else { return }
            adopt(loaded, availability: DiscoveryAvailabilityBook.shared.cached(for: item) ?? serverState)
            async let answer = DiscoveryAvailabilityBook.shared.availability(for: item, api: api)
            async let listed = DiscoveryStore.shared.watchlistContains(item)
            let (resolved, onWatchlist) = await (answer, listed)
            guard !Task.isCancelled else { return }
            patch(availability: resolved, watchlisted: onWatchlist)
        } catch {
            guard !Task.isCancelled else { return }
            fail(error)
        }
    }

    private func adopt(_ loaded: DiscoveryDetail, availability answer: DiscoveryAvailability) {
        detail = loaded
        serverState = answer
        community.titleName = loaded.item.title
        availability.seed(loaded.related)
        availability.load(loaded.related)
        community.show(snapshot(of: loaded))
        rebuild()
    }

    private func patch(availability answer: DiscoveryAvailability, watchlisted listed: Bool) {
        guard answer != serverState || listed != watchlisted else { return }
        serverState = answer
        watchlisted = listed
        rebuild()
    }

    private func fail(_ error: Error) {
        guard detail == nil else {
            alert(DiscoveryCopy.loadFailed, message: error.localizedDescription)
            return
        }
        if let trakt = error as? TraktError, trakt == .signedOut || trakt == .unauthorized {
            showState(.empty(title: DiscoveryCopy.connectTitle, message: DiscoveryCopy.connectStory, symbol: "sparkles",
                             action: StateView.Action(title: TraktCopy.connect) { [weak self] in
                                 self?.navigation?.push(TraktSettingsScreen())
                             }))
        } else {
            showFailure(title: DiscoveryCopy.loadFailed, message: error.localizedDescription)
        }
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
        if let ratingKey = serverState.ratingKey {
            openOnServer(ratingKey)
        } else if DiscoverCards.isRequestable(serverState) {
            DiscoverActions.request(detail?.item ?? item, api: api, from: self)
        } else {
            DiscoverRequestScreen.open(item: detail?.item ?? item, api: api, from: self)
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
                    self.alert(String(localized: "Couldn’t Load"), message: DetailMessage.itemUnavailable)
                    return
                }
                self.rootView?.push(DetailScreen.make(api: api, item: metadata))
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.alert(String(localized: "Couldn’t Load"), message: ConnectionError.message(for: error))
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
                           message: error.localizedDescription)
            }
        }
    }

    private var trailerURL: URL? {
        let target = detail?.item ?? item
        if let slug = target.trailer, !slug.isEmpty, let url = URL(string: "https://www.youtube.com/watch?v=\(slug)") { return url }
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

    private func primaryRelated(_ card: CardItem) -> Bool {
        guard let related = relatedItem(card.id) else { return false }
        DiscoverActions.primary(related, api: api, from: self, availability: availability.state(for: related.id))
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

    // MARK: - The page

    private func rebuild() {
        guard let detail else { return }
        let target = detail.item
        let visible = detail.visibleScores
        let scores = visible.scores
        ratings.onReveal = { [weak self] in
            guard let subject = self?.coverSubject else { return }
            CoverBook.shared.open(.scores, of: subject)
            CoverBook.shared.open(.votes, of: subject)
        }
        ratings.setScores(scores, distribution: visible.distribution, coversScores: visible.coversScores, coversVotes: visible.coversVotes)
        ratingsSection.isHidden = scores.isEmpty
        cast.setItems(castCards())
        cast.isHidden = cast.items.isEmpty
        whereRows.setItems(whereItems())
        whereSection.isHidden = whereRows.items.isEmpty
        updateRelatedCards()
        related.isHidden = related.items.isEmpty
        aliases.text = aliasText
        aliasesSection.isHidden = aliases.text.isEmpty
        information.facts = DiscoverFacts.facts(for: detail, item: target)
        information.isHidden = information.facts.isEmpty
        let board = boardFor(bounds.size)
        var facts: [(DetailBoard.Slot, View)] = []
        if !aliases.text.isEmpty { facts.append((.information, aliasesSection)) }
        if !information.facts.isEmpty { facts.append((.information, information)) }
        var sections: [(DetailBoard.Slot, View)] = []
        if board != nil, !whereRows.items.isEmpty { sections.append((.extras, whereSection)) }
        if !scores.isEmpty { sections.append((.community, ratingsSection)) }
        sections += board == nil ? community.views.map { (.community, $0) } : communityAround(Array(facts.reversed()))
        if !cast.items.isEmpty {
            if board?.hasPeopleColumn == true {
                castList.setItems(DetailMapping.personRows(cast.items))
                sections.append((.cast, castList))
            } else {
                sections.append((.cast, cast))
            }
        }
        if board == nil, !whereRows.items.isEmpty { sections.append((.extras, whereSection)) }
        if !related.items.isEmpty { sections.append((.related, related)) }
        if board == nil { sections += facts }
        present(hero: heroInfo(for: target, scores: scores, isCovered: visible.coversScores),
                remoteArtwork: DiscoverArt.backdrop(target) ?? DiscoverArt.poster(target),
                synopsis: target.visibleOverview, synopsisTitle: target.title, actions: actionList(for: target),
                sections: sections.map(\.1), slots: sections.map(\.0))
    }

    private func heroInfo(for target: DiscoveryItem, scores: [TraktScore], isCovered: Bool) -> HeroInfo {
        var meta: [String] = []
        if let year = target.year { meta.append(String(year)) }
        if let runtime = target.runtimeText { meta.append(runtime) }
        if let certification = target.certification, !certification.isEmpty { meta.append(certification) }
        let genres = target.displayGenres.prefix(3).joined(separator: ", ")
        if !genres.isEmpty { meta.append(genres) }
        let badge = DiscoveryCopy.badge(serverState)
        return HeroInfo(eyebrow: TraktCopy.name.uppercased(), title: target.title, metaParts: meta,
                        ratings: scores.map { score in
                            var rating = DetailMapping.rating(DetailRating(score: score))
                            rating.isCovered = isCovered
                            return rating
                        },
                        badges: badge.map { [$0] } ?? [], titleStyle: .title1)
    }

    private func actionList(for target: DiscoveryItem) -> [DetailAction] {
        let onServer = serverState.ratingKey != nil
        var list = [
            DetailAction(id: "discover.primary",
                         title: onServer ? DiscoveryCopy.openInCrucible : DiscoverActions.requestTitle(serverState),
                         symbol: DiscoverActions.requestSymbol(serverState), isPrimary: true,
                         behaviour: .run { [weak self] in self?.openPrimary() }),
        ]
        let canWatchlist = TraktAccount.shared.isConnected && target.ids.trakt != nil
        list.append(DetailAction(id: "discover.watchlist",
                                 title: String(localized: "Watchlist", comment: "Button that saves a Discover title to the Trakt watchlist"),
                                 symbol: watchlisted ? "bookmark.fill" : "bookmark", isEnabled: canWatchlist,
                                 behaviour: .run { [weak self] in self?.toggleWatchlist() }))
        if trailerURL != nil {
            list.append(DetailAction(id: "discover.trailer", title: DiscoveryCopy.trailer, symbol: "play.rectangle",
                                     behaviour: .run { [weak self] in self?.openTrailer() }))
        }
        list.append(CoverMenu.action(for: CoverSubject(target), isShow: target.kind == .show))
        list.append(DetailAction(id: "discover.more",
                                 title: String(localized: "More", comment: "Button that opens the rest of a Discover title's actions"),
                                 symbol: "ellipsis", behaviour: .run { [weak self] in self?.presentMenu() }))
        return list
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

    private func snapshot(of detail: DiscoveryDetail) -> TraktCommunity.Snapshot? {
        guard let subject = detail.subject else { return nil }
        let snapshot = TraktCommunity.Snapshot(subject: subject, stats: detail.stats, score: detail.scores.first { $0.source == .trakt },
                                               distribution: detail.distribution, sentiments: detail.sentiments, watching: detail.watching,
                                               comments: detail.comments, commentCount: detail.commentCount)
        return snapshot.isEmpty ? nil : snapshot
    }

    private var aliasText: String {
        (detail?.aliases ?? []).map(\.title).filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
