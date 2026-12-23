import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// The scope of a Trakt search: one kind of title or both.
enum DiscoverSearchScope: String, CaseIterable, Sendable {
    case both, movies, shows

    var title: String {
        switch self {
        case .movies: return DiscoveryCopy.movies
        case .shows: return DiscoveryCopy.shows
        case .both: return DiscoveryCopy.both
        }
    }

    /// The kind `DiscoveryStore.search` takes, or nil for both kinds at once.
    var kind: DiscoveryKind? {
        switch self {
        case .movies: return .movie
        case .shows: return .show
        case .both: return nil
        }
    }
}

/// Discover's Trakt search (`TVDiscoverySearchViewController`): a real field pinned with the Both, Movies and Shows chips and
/// the filter sheet's button, the viewer's recent searches and Trakt's trending rail before a query is typed, then a poster
/// grid of what Trakt finds, paged as the focus nears the end, each card carrying where the viewer's server has it. The
/// field's last keystroke decides the query: a search starts 300 ms after it, and an answer for words already replaced is
/// dropped. Escape clears the words first and leaves the screen on the next press.
@MainActor
final class DiscoverSearchScreen: ScreenView {
    private enum Phase {
        case idle
        case loading
        case results
        case empty(String)
        case failed(String)
        case signIn
    }

    private enum ChipID {
        static let scopePrefix = "scope."
        static let recentPrefix = "recent."
        static let clear = "recent.clear"
    }

    private static let debounce: Duration = .milliseconds(300)
    private static let minimumCharacters = 2
    private static let pageSize = 24
    private static let trendingCount = 20
    private static let trendingHalf = 12
    private static let pageThreshold = 6

    private let api: APIClient
    private let veil = DiscoverSearchVeilView()
    private let field = TextFieldView(placeholder: DiscoveryCopy.searchPlaceholder)
    private let scopes = ChipRowView()
    private let filterButton = ButtonView(style: .chip(selected: false), title: DiscoveryCopy.filters,
                                          symbol: "line.3.horizontal.decrease")
    private let page = PageView()
    private let hint = Label(font: Theme.current.type.body, color: Theme.current.palette.labelSecondary, maxLines: 2)
    private lazy var hintRow = MarginRow(content: hint)
    private let trending = ShelfView(header: SectionHeader(title: DiscoveryCopy.chartTitle(.trending)), style: .discoverPoster)
    private let recentsTitle = SectionTitleView(title: DiscoveryCopy.recentSearches)
    private let recents = ChipRowView()
    private let grid = CardGridView()

    private let state = StateView()
    private let skeleton = SkeletonGridView()
    private let availability: DiscoverAvailabilityLoader
    private var coverWatch: CoverWatch?
    private let retryTitle = String(localized: "Retry", comment: "Button that tries loading Trakt search results again")

    private var scope: DiscoverSearchScope = .both
    private var filters = ViewChoices.loadJSON("discover.search.filters", fallback: DiscoveryFilters()) {
        didSet { ViewChoices.saveJSON(filters, key: "discover.search.filters") }
    }
    private var phase = Phase.idle
    private var activeQuery = ""
    private var results: [DiscoveryItem] = []
    private var trendingItems: [DiscoveryItem] = []
    private var recentsList: [String] = []
    private var optionCache: [DiscoveryKind: DiscoveryOptions] = [:]
    private var pageIndex = 1
    private var pageCount: Int?
    private var hasMore = false
    private var isLoadingPage = false
    private var token = 0
    private var queryTask: Task<Void, Never>?
    private var pagingTask: Task<Void, Never>?
    private var trendingTask: Task<Void, Never>?
    private var optionsTask: Task<Void, Never>?
    private var availabilityTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    init(api: APIClient) {
        self.api = api
        availability = DiscoverAvailabilityLoader(api: api)
        super.init()
        grid.titleLines = 2
        hint.text = DiscoveryCopy.searchHint
        [page, skeleton, state, veil, field, scopes, filterButton].forEach(addSubview)
        state.isHidden = true
        skeleton.isHidden = true
        scopes.tint = Brand.trakt
        filterButton.tint = Brand.trakt
        field.tint = Brand.trakt
        field.onChange = { [weak self] text in self?.queryChanged(text) }
        field.onSubmit = { [weak self] text in self?.submitted(text) }
        scopes.onSelect = { [weak self] chip in self?.select(scope: chip.id) }
        filterButton.onPress = { [weak self] in self?.presentFilters() }
        recents.onSelect = { [weak self] chip in self?.recentChosen(chip) }
        page.onScroll = { [weak self] offset in
            self?.rootView?.contentScrolled(offset: offset)
            self?.loadMoreIfNearEnd()
        }
        availability.onChange = { [weak self] in self?.updateCards() }
        coverWatch = CoverWatch { [weak self] in self?.updateCards() }
        installTrending()
        installGrid()
        recentsList = DiscoverSearchRecents.load()
        render()
    }

    override var preferredFocusView: View? { field }

    override var remembersFocus: Bool { true }

    /// Starts a search with `text` typed on the feed, added to whatever the field already holds.
    func begin(with text: String?) {
        window?.focus.focus(field, animated: false)
        guard let text, !text.isEmpty else { return }
        field.setText(field.text + text)
    }

    override func handleBack() -> Bool {
        guard !field.text.isEmpty else { return false }
        field.setText("")
        window?.focus.focus(field, animated: false)
        return true
    }

    override func screenDidAppear() {
        startObserving()
        recentsList = DiscoverSearchRecents.load()
        ensureOptions(for: scopeKind)
        switch phase {
        case .idle:
            if trendingItems.isEmpty {
                loadTrending()
            } else {
                seedAvailability(trendingItems)
                render()
            }
        case .results:
            seedAvailability(results)
        case .signIn:
            if TraktAccount.shared.isConnected {
                if activeQuery.count >= Self.minimumCharacters {
                    scheduleSearch(activeQuery, debounce: false)
                } else {
                    showIdle()
                }
            } else {
                render()
            }
        case .loading:
            if activeQuery.count >= Self.minimumCharacters {
                scheduleSearch(activeQuery, debounce: false)
            } else {
                showIdle()
            }
        case .empty, .failed:
            render()
        }
    }

    override func screenWillDisappear() {
        queryTask?.cancel()
        queryTask = nil
        pagingTask?.cancel()
        pagingTask = nil
        isLoadingPage = false
        trendingTask?.cancel()
        trendingTask = nil
        optionsTask?.cancel()
        optionsTask = nil
        availabilityTask?.cancel()
        availabilityTask = nil
        availability.cancelAll()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
    }

    // MARK: - Querying

    /// The search waits for the typing to settle, then shows the skeleton once it actually starts, so a query in progress
    /// never flashes a placeholder between two keystrokes.
    private func queryChanged(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= Self.minimumCharacters else {
            clearQuery()
            showIdle()
            return
        }
        scheduleSearch(trimmed, debounce: true)
    }

    private func scheduleSearch(_ text: String, debounce: Bool) {
        queryTask?.cancel()
        pagingTask?.cancel()
        pagingTask = nil
        isLoadingPage = false
        token &+= 1
        let current = token
        activeQuery = text
        queryTask = Task { [weak self] in
            if debounce { try? await Task.sleep(for: Self.debounce) }
            guard !Task.isCancelled, let self, self.token == current else { return }
            self.phase = .loading
            self.render()
            do {
                let loaded = try await DiscoveryStore.shared.search(
                    text, kind: self.scope.kind, filters: self.filters, page: 1, limit: Self.pageSize
                )
                guard !Task.isCancelled, self.token == current else { return }
                self.applyFirstPage(loaded)
            } catch {
                guard !Task.isCancelled, self.token == current, !(error is CancellationError) else { return }
                self.fail(error)
            }
        }
    }

    private func clearQuery() {
        queryTask?.cancel()
        queryTask = nil
        pagingTask?.cancel()
        pagingTask = nil
        token &+= 1
        activeQuery = ""
        results = []
        pageIndex = 1
        pageCount = nil
        hasMore = false
        isLoadingPage = false
    }

    private func applyFirstPage(_ loaded: TraktPage<DiscoveryItem>) {
        results = loaded.items
        pageIndex = max(loaded.page, 1)
        pageCount = loaded.pageCount
        hasMore = loaded.hasMore(limit: Self.pageSize)
        isLoadingPage = false
        guard !results.isEmpty else {
            phase = .empty(activeQuery)
            render()
            return
        }
        phase = .results
        seedAvailability(results)
        render()
    }

    /// Asks for the next page of the same words, and never for page one again: Trakt's exact matches are merged into the
    /// first page only, so repeating it would just repeat what the grid already holds.
    private func loadNextPage() {
        guard hasMore, !isLoadingPage, activeQuery.count >= Self.minimumCharacters else { return }
        if let pageCount, pageIndex >= pageCount {
            hasMore = false
            return
        }
        isLoadingPage = true
        let current = token
        let text = activeQuery
        let kind = scope.kind
        let filters = self.filters
        let next = pageIndex + 1
        pagingTask = Task { [weak self] in
            guard let self else { return }
            do {
                let loaded = try await DiscoveryStore.shared.search(text, kind: kind, filters: filters, page: next, limit: Self.pageSize)
                guard !Task.isCancelled, self.token == current else { return }
                self.appendPage(loaded)
            } catch {
                guard !Task.isCancelled, self.token == current else { return }
                self.isLoadingPage = false
                self.hasMore = false
            }
        }
    }

    private func appendPage(_ loaded: TraktPage<DiscoveryItem>) {
        isLoadingPage = false
        pageIndex = max(loaded.page, pageIndex)
        pageCount = loaded.pageCount
        hasMore = loaded.hasMore(limit: Self.pageSize)
        let existing = Set(results.map(\.id))
        let additions = loaded.items.filter { !existing.contains($0.id) }
        guard !additions.isEmpty else {
            hasMore = false
            return
        }
        results.append(contentsOf: additions)
        seedAvailability(additions)
        grid.setItems(results.map(card(_:)))
        page.setNeedsLayout()
    }

    private func loadMoreIfNearEnd() {
        guard case .results = phase, !results.isEmpty, hasMore, !isLoadingPage, grid.frame.height > 0 else { return }
        let visibleBottom = page.offset + page.frame.height
        guard grid.frame.maxY - visibleBottom < page.frame.height else { return }
        loadNextPage()
    }

    private func fail(_ error: Error) {
        if let trakt = error as? TraktError {
            switch trakt {
            case .signedOut, .unauthorized:
                phase = .signIn
                render()
                return
            default:
                break
            }
        }
        phase = .failed(error.localizedDescription)
        render()
    }

    private func retry() {
        guard activeQuery.count >= Self.minimumCharacters else {
            showIdle()
            return
        }
        scheduleSearch(activeQuery, debounce: false)
    }

    // MARK: - Scopes, filters and the idle rail

    private var scopeKind: DiscoveryKind { scope.kind ?? .movie }

    private func updateScopes() {
        scopes.setChips(DiscoverSearchScope.allCases.map { choice in
            ChipRowView.Chip(id: ChipID.scopePrefix + choice.rawValue, title: choice.title, isSelected: choice == scope)
        })
    }

    private func select(scope id: String) {
        guard let chosen = DiscoverSearchScope(rawValue: String(id.dropFirst(ChipID.scopePrefix.count))), chosen != scope else { return }
        scope = chosen
        updateScopes()
        ensureOptions(for: scopeKind)
        let trimmed = field.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count >= Self.minimumCharacters {
            scheduleSearch(trimmed, debounce: false)
        } else {
            trendingItems = []
            showIdle()
        }
    }

    private func ensureOptions(for kind: DiscoveryKind) {
        guard optionCache[kind] == nil else { return }
        optionsTask?.cancel()
        optionsTask = Task { [weak self] in
            let loaded = try? await DiscoveryStore.shared.options(kind: kind)
            guard !Task.isCancelled, let self, let loaded else { return }
            self.optionCache[kind] = loaded
        }
    }

    private func presentFilters() {
        let kind = scopeKind
        ensureOptions(for: kind)
        let screen = DiscoverFilterScreen(kind: kind, filters: filters, options: optionCache[kind], api: api) { [weak self] applied in
            self?.apply(filters: applied)
        }
        navigation?.push(screen)
    }

    private func apply(filters applied: DiscoveryFilters) {
        guard applied != filters else { return }
        filters = applied
        let trimmed = field.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count >= Self.minimumCharacters {
            scheduleSearch(trimmed, debounce: false)
        } else {
            render()
        }
    }

    /// The rail before a query: trending for one scope, the two scopes woven together for both, and the popular chart
    /// wherever trending answered nothing. It belongs to the idle state only, so a query never waits for it.
    private func loadTrending() {
        trendingTask?.cancel()
        let scope = self.scope
        trendingTask = Task { [weak self] in
            let items = await Self.trendingItems(for: scope)
            guard !Task.isCancelled, let self, self.scope == scope else { return }
            self.trendingItems = items
            guard case .idle = self.phase else { return }
            self.seedAvailability(items)
            self.render()
        }
    }

    private static func trendingItems(for scope: DiscoverSearchScope) async -> [DiscoveryItem] {
        if let kind = scope.kind {
            return await chartItems(kind: kind, limit: trendingCount)
        }
        async let movies = chartItems(kind: .movie, limit: trendingHalf)
        async let shows = chartItems(kind: .show, limit: trendingHalf)
        return interleaved(await movies, await shows)
    }

    private static func chartItems(kind: DiscoveryKind, limit: Int) async -> [DiscoveryItem] {
        let trending = (try? await DiscoveryStore.shared.chart(.trending, kind: kind, limit: limit))?.items ?? []
        guard trending.isEmpty else { return trending.map(\.item) }
        return ((try? await DiscoveryStore.shared.chart(.popular, kind: kind, limit: limit))?.items ?? []).map(\.item)
    }

    /// The two kinds' titles taken in turn, each once, so neither leads the whole rail.
    private static func interleaved(_ first: [DiscoveryItem], _ second: [DiscoveryItem]) -> [DiscoveryItem] {
        var seen = Set<String>()
        var mixed: [DiscoveryItem] = []
        for index in 0..<max(first.count, second.count) {
            if first.indices.contains(index), seen.insert(first[index].id).inserted { mixed.append(first[index]) }
            if second.indices.contains(index), seen.insert(second[index].id).inserted { mixed.append(second[index]) }
        }
        return mixed
    }

    // MARK: - Recents

    private func submitted(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= Self.minimumCharacters else { return }
        DiscoverSearchRecents.remember(trimmed)
        recentsList = DiscoverSearchRecents.load()
        scheduleSearch(trimmed, debounce: false)
        if Theme.current.density == .desk { _ = window?.focus.move(.down) }
    }

    private func rememberQuery() {
        let term = field.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard term.count >= Self.minimumCharacters else { return }
        DiscoverSearchRecents.remember(term)
        recentsList = DiscoverSearchRecents.load()
    }

    private func recentChosen(_ chip: ChipRowView.Chip) {
        if chip.id == ChipID.clear {
            DiscoverSearchRecents.clear()
            recentsList = []
            if case .idle = phase { render() }
            return
        }
        window?.focus.focus(field, animated: false)
        field.setText(chip.title)
    }

    private func recentChips() -> [ChipRowView.Chip] {
        recentsList.map { ChipRowView.Chip(id: ChipID.recentPrefix + $0, title: $0, symbol: "clock.arrow.circlepath") }
            + [ChipRowView.Chip(id: ChipID.clear, title: DiscoveryCopy.clear, symbol: "xmark")]
    }

    // MARK: - Availability

    private func seedAvailability(_ items: [DiscoveryItem]) {
        availability.seed(items)
        availability.load(items)
    }

    private func card(_ item: DiscoveryItem) -> CardItem {
        DiscoverCards.card(for: item, availability: availability.state(for: item.id))
    }

    /// Answers from the availability book land coalesced: the cards the idle rail and the grid hold take their new badges,
    /// while the query itself is not read again.
    private func updateCards() {
        switch phase {
        case .results:
            grid.setItems(results.map(card(_:)))
            page.setNeedsLayout()
        case .idle:
            guard !trendingItems.isEmpty else { return }
            trending.setItems(trendingItems.map(card(_:)))
            page.setNeedsLayout()
        case .loading, .empty, .failed, .signIn:
            break
        }
    }

    /// A request changed what Seerr answers, so the book is read again and the titles on screen ask afresh; a watchlist
    /// change cannot alter a card here, so it is not observed.
    private func startObserving() {
        guard observers.isEmpty else { return }
        observers = [
            NotificationCenter.default.addObserver(forName: .seerrRequestsChanged, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.requestsChanged() }
            },
        ]
    }

    private func requestsChanged() {
        guard TraktAccount.shared.isConnected else { return }
        availabilityTask?.cancel()
        availabilityTask = Task { [weak self] in
            await DiscoveryAvailabilityBook.shared.refresh()
            guard !Task.isCancelled, let self else { return }
            self.availability.cancelAll()
            let items = self.visibleItems
            self.seedAvailability(items)
            self.updateCards()
        }
    }

    private var visibleItems: [DiscoveryItem] {
        switch phase {
        case .results: return results
        case .idle: return trendingItems
        case .loading, .empty, .failed, .signIn: return []
        }
    }

    // MARK: - Cards

    private func installTrending() {
        trending.onActivate = { [weak self] card in self?.open(trending: card.id) }
        trending.onPlay = { [weak self] card in self?.play(trending: card.id) ?? false }
        trending.onContextMenu = { [weak self] card, point in self?.presentMenu(trending: card.id, at: point) }
        trending.onFocus = { [weak self] card in self?.focusAvailability(trending: card.id) }
        trending.onHover = { [weak self] card in self?.focusAvailability(trending: card.id) }
    }

    private func installGrid() {
        grid.onActivate = { [weak self] card in self?.open(result: card.id) }
        grid.onPlay = { [weak self] card in self?.play(result: card.id) ?? false }
        grid.onContextMenu = { [weak self] card, point in self?.presentMenu(result: card.id, at: point) }
        grid.onHover = { [weak self] card in
            guard let self, let item = self.results.first(where: { $0.id == card.id }) else { return }
            self.availability.load([item])
        }
        grid.onFocus = { [weak self] card in
            guard let self, let index = self.grid.index(of: card.id) else { return }
            if self.results.indices.contains(index) {
                self.availability.load([self.results[index]])
            }
            if index >= max(self.results.count - Self.pageThreshold, 0) { self.loadNextPage() }
        }
    }

    private func trendingItem(_ id: String) -> DiscoveryItem? {
        trendingItems.first { $0.id == id }
    }

    private func focusAvailability(trending id: String) {
        guard let item = trendingItem(id) else { return }
        availability.load([item])
    }

    private func open(trending id: String) {
        guard let item = trendingItem(id) else { return }
        DiscoverActions.open(item, api: api, from: self, availability: availability.state(for: item.id))
    }

    private func play(trending id: String) -> Bool {
        guard let item = trendingItem(id) else { return false }
        run(primary: item)
        return true
    }

    private func presentMenu(trending id: String, at point: Point?) {
        guard let item = trendingItem(id) else { return }
        presentMenu(item, at: point)
    }

    private func open(result id: String) {
        guard let item = results.first(where: { $0.id == id }) else { return }
        rememberQuery()
        DiscoverActions.open(item, api: api, from: self, availability: availability.state(for: item.id))
    }

    private func play(result id: String) -> Bool {
        guard let item = results.first(where: { $0.id == id }) else { return false }
        rememberQuery()
        run(primary: item)
        return true
    }

    private func presentMenu(result id: String, at point: Point?) {
        guard let item = results.first(where: { $0.id == id }) else { return }
        presentMenu(item, at: point)
    }

    /// A card's hover button (`DiscoverActions.primary`).
    private func run(primary item: DiscoveryItem) {
        DiscoverActions.primary(item, api: api, from: self, availability: availability.state(for: item.id))
    }

    private func presentMenu(_ item: DiscoveryItem, at point: Point?) {
        DiscoverActions.menu(for: item, api: api, from: self, availability: availability.state(for: item.id), at: point,
                             allowsNotInterested: false)
    }

    // MARK: - Rendering

    private func showIdle() {
        phase = .idle
        if !trendingItems.isEmpty { seedAvailability(trendingItems) }
        render()
        if trendingItems.isEmpty { loadTrending() }
    }

    private func render() {
        updateScopes()
        filterButton.style = .chip(selected: filters.isActive)
        switch phase {
        case .idle:
            renderIdle()
        case .loading:
            renderLoading()
        case .results:
            renderResults()
        case .empty(let asked):
            renderEmpty(asked)
        case .failed(let message):
            renderFailure(message)
        case .signIn:
            renderSignIn()
        }
        setNeedsLayout()
    }

    private func renderIdle() {
        let hadFocus = state.containsFocus || skeleton.containsFocus
        var sections: [View] = [hintRow]
        if !trendingItems.isEmpty {
            trending.setItems(trendingItems.map(card(_:)))
            sections.append(trending)
        }
        if !recentsList.isEmpty {
            recents.setChips(recentChips())
            sections += [recentsTitle, recents]
        }
        state.isHidden = true
        skeleton.isHidden = true
        page.isHidden = false
        page.setSections(sections)
        if hadFocus { window?.focus.focus(field, animated: false) }
    }

    private func renderLoading() {
        let hadFocus = state.containsFocus
        state.isHidden = true
        page.isHidden = true
        skeleton.show()
        skeleton.frame = Rect(x: 0, y: page.topInset, width: frame.width, height: max(frame.height - page.topInset, 0))
        if hadFocus { window?.focus.focus(field, animated: false) }
    }

    private func renderResults() {
        let hadFocus = state.containsFocus || skeleton.containsFocus
        grid.setItems(results.map(card(_:)))
        state.isHidden = true
        skeleton.isHidden = true
        page.isHidden = false
        page.setSections([grid])
        if hadFocus { window?.focus.focus(grid, animated: false) }
    }

    private func renderEmpty(_ asked: String) {
        page.isHidden = true
        skeleton.isHidden = true
        state.isHidden = false
        state.show(.empty(title: DiscoveryCopy.noResultsTitle, message: DiscoveryCopy.noResultsText(asked), symbol: "magnifyingglass",
                          action: nil))
    }

    private func renderFailure(_ message: String) {
        page.isHidden = true
        skeleton.isHidden = true
        state.isHidden = false
        state.show(.error(title: DiscoveryCopy.loadFailed, message: message, retryTitle: retryTitle, retry: { [weak self] in self?.retry() }))
    }

    private func renderSignIn() {
        page.isHidden = true
        skeleton.isHidden = true
        state.isHidden = false
        state.show(.empty(title: DiscoveryCopy.connectTitle, message: DiscoveryCopy.connectStory, symbol: "sparkles",
                          action: StateView.Action(title: TraktCopy.connect) { [weak self] in
                              self?.navigation?.push(TraktLinkScreen())
                          }))
    }

    // MARK: - Layout

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        hint.font = Theme.current.type.body
        hint.color = Theme.current.palette.labelSecondary
        let margin = metrics.sideMargin
        let gap = metrics.tv(16)
        let fieldHeight = metrics.primaryControlHeight
        let filterSize = filterButton.sizeThatFits(Size(width: metrics.tv(600), height: fieldHeight))
        let fieldWidth = max(min(frame.width - margin * 2 - filterSize.width - gap, metrics.tv(1200)), metrics.tv(320))
        field.frame = Rect(x: margin, y: metrics.tabBarClearance, width: fieldWidth, height: fieldHeight)
        filterButton.frame = Rect(x: field.frame.maxX + gap, y: field.frame.midY - filterSize.height / 2, width: filterSize.width,
                                  height: filterSize.height)
        let scopesHeight = scopes.sizeThatFits(Size(width: frame.width, height: 0)).height
        scopes.frame = Rect(x: 0, y: field.frame.maxY + metrics.tv(8), width: frame.width, height: scopesHeight)
        let contentTop = scopes.frame.maxY
        veil.frame = Rect(x: 0, y: 0, width: frame.width, height: contentTop + metrics.tv(24))
        page.topInset = contentTop + metrics.tv(24)
        page.frame = bounds
        skeleton.frame = Rect(x: 0, y: page.topInset, width: frame.width, height: max(frame.height - page.topInset, 0))
        state.frame = Rect(x: 0, y: contentTop, width: frame.width, height: max(frame.height - contentTop, 0))
        page.setNeedsLayout()
    }

    override func draw(_ context: inout DrawContext) {
        context.fill(bounds, color: Theme.current.palette.canvas)
    }
}

/// The search field and scope chips sit over the results: a canvas veil keeps the cards from sliding through the gaps.
@MainActor
private final class DiscoverSearchVeilView: View {
    override func draw(_ context: inout DrawContext) {
        let canvas = Theme.current.palette.canvas
        let foot = Theme.current.metrics.tv(28)
        let solid = max(bounds.height - foot, 0)
        context.fill(Rect(x: 0, y: 0, width: bounds.width, height: solid), color: canvas.withAlpha(0.94))
        context.gradient(Rect(x: 0, y: solid, width: bounds.width, height: foot), vertical: true,
                         stops: [(0, canvas.withAlpha(0.94)), (1, canvas.withAlpha(0))])
    }
}
