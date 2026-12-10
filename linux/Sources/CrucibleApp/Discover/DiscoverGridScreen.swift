import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// One Trakt chart seen whole (`TVDiscoveryChartViewController`): its title and how many titles are in, a poster grid that
/// pages as the focus or the scroll nears the end, and every card carrying its place on the chart, its score and where the
/// viewer's server has it. Trakt's chart endpoints take no filters, so the filters the feed was narrowed by are kept for the
/// caller's context only. A refresh that fails keeps the grid and says so above it.
@MainActor
final class DiscoverGridScreen: ScreenView {
    private static let pageSize = 24
    private static let pageThreshold = 6

    private let api: APIClient
    private let kind: DiscoveryKind
    private let chart: DiscoveryChart
    private let filters: DiscoveryFilters
    private let pageView = PageView()
    private let heading: ScreenTitleView
    private let offline = StatusLineView()
    private let grid = CardGridView()

    private let skeleton = SkeletonGridView()
    private let state = StateView()
    private let availability: DiscoverAvailabilityLoader
    private let retryTitle = String(localized: "Retry", comment: "Button that tries loading the chart again")

    private var entries: [DiscoveryEntry] = []
    private var pageIndex = 0
    private var pageCount: Int?
    private var hasMore = false
    private var isPaging = false
    private var hasLoaded = false
    private var loadTask: Task<Void, Never>?
    private var pagingTask: Task<Void, Never>?

    init(api: APIClient, title: String, kind: DiscoveryKind, chart: DiscoveryChart, filters: DiscoveryFilters) {
        self.api = api
        self.kind = kind
        self.chart = chart
        self.filters = filters
        heading = ScreenTitleView(title: title, detail: chart.subtitle)
        availability = DiscoverAvailabilityLoader(api: api)
        super.init()
        grid.titleLines = 2
        [pageView, skeleton, state].forEach(addSubview)
        offline.isHidden = true
        state.isHidden = true
        skeleton.isHidden = true
        pageView.setSections([heading, offline, grid])
        pageView.onScroll = { [weak self] offset in
            self?.rootView?.contentScrolled(offset: offset)
            self?.loadMoreIfNearEnd()
        }
        grid.onActivate = { [weak self] card in self?.open(card.id) }
        grid.onPlay = { [weak self] card in self?.play(card.id) ?? false }
        grid.onContextMenu = { [weak self] card, point in self?.presentMenu(card.id, at: point) }
        grid.onFocus = { [weak self] card in
            guard let self else { return }
            if let item = self.entries.first(where: { $0.id == card.id })?.item {
                self.availability.load([item])
            }
            guard let index = self.grid.index(of: card.id) else { return }
            if index >= max(self.entries.count - Self.pageThreshold, 0) { self.loadNextPage() }
        }
        grid.onHover = { [weak self] card in
            guard let self, let item = self.entries.first(where: { $0.id == card.id })?.item else { return }
            self.availability.load([item])
        }
        availability.onChange = { [weak self] in self?.updateCards() }
    }

    override var preferredFocusView: View? {
        if !skeleton.isHidden { return skeleton }
        return state.isHidden ? grid : state
    }

    override var remembersFocus: Bool { true }

    override func screenDidAppear() {
        guard hasLoaded else {
            load()
            return
        }
        seedAvailability()
        updateCards()
    }

    override func screenWillDisappear() {
        loadTask?.cancel()
        loadTask = nil
        pagingTask?.cancel()
        pagingTask = nil
        availability.cancelAll()
    }

    /// Ctrl+R and the failure state's Retry: page one is read again, and what is on screen stays until it answers.
    func reload() {
        load()
    }

    private func load() {
        loadTask?.cancel()
        pagingTask?.cancel()
        pagingTask = nil
        isPaging = false
        if !hasLoaded {
            let hadFocus = state.containsFocus
            state.isHidden = true
            skeleton.show()
            if hadFocus { window?.focus.focus(skeleton, animated: false) }
        }
        let chart = chart
        let kind = kind
        loadTask = Task { [weak self] in
            do {
                let loaded = try await DiscoveryStore.shared.chart(chart, kind: kind, page: 1, limit: Self.pageSize)
                guard !Task.isCancelled, let self else { return }
                self.adoptFirstPage(loaded)
            } catch {
                guard !Task.isCancelled, let self, !(error is CancellationError) else { return }
                self.fail(error)
            }
        }
    }

    private func adoptFirstPage(_ loaded: TraktPage<DiscoveryEntry>) {
        let hadFocus = skeleton.containsFocus || state.containsFocus
        hasLoaded = true
        entries = loaded.items
        pageIndex = max(loaded.page, 1)
        pageCount = loaded.pageCount
        hasMore = loaded.hasMore(limit: Self.pageSize)
        offline.isHidden = true
        offline.show(nil)
        seedAvailability()
        render()
        if hadFocus, let target = grid.preferredFocusView { window?.focus.focus(target, animated: false) }
    }

    /// Asks for the next page, indexed after the one on screen: the search's page one is never read twice, and the ranks
    /// carry on from where the last page ended.
    private func loadNextPage() {
        guard hasLoaded, !entries.isEmpty, hasMore, !isPaging else { return }
        if let pageCount, pageIndex >= pageCount {
            hasMore = false
            return
        }
        isPaging = true
        let next = pageIndex + 1
        let chart = chart
        let kind = kind
        pagingTask = Task { [weak self] in
            do {
                let loaded = try await DiscoveryStore.shared.chart(chart, kind: kind, page: next, limit: Self.pageSize)
                guard !Task.isCancelled, let self else { return }
                self.append(loaded)
            } catch {
                guard !Task.isCancelled, let self, !(error is CancellationError) else { return }
                self.isPaging = false
                self.hasMore = false
                self.showOffline()
            }
        }
    }

    private func append(_ loaded: TraktPage<DiscoveryEntry>) {
        isPaging = false
        pageIndex = max(loaded.page, pageIndex + 1)
        pageCount = loaded.pageCount
        hasMore = loaded.hasMore(limit: Self.pageSize)
        let existing = Set(entries.map(\.id))
        let additions = loaded.items.filter { !existing.contains($0.id) }
        guard !additions.isEmpty else {
            hasMore = false
            return
        }
        entries.append(contentsOf: additions)
        availability.seed(additions.map(\.item))
        availability.load(additions.map(\.item))
        updateCards()
    }

    private func loadMoreIfNearEnd() {
        guard !entries.isEmpty, hasMore, !isPaging, grid.frame.height > 0 else { return }
        let visibleBottom = pageView.offset + pageView.frame.height
        guard grid.frame.maxY - visibleBottom < pageView.frame.height else { return }
        loadNextPage()
    }

    private func seedAvailability() {
        let items = entries.map(\.item)
        availability.seed(items)
        availability.load(items)
    }

    private func updateCards() {
        guard !entries.isEmpty else { return }
        grid.setItems(entries.enumerated().map { index, entry in
            DiscoverCards.card(for: entry, kind: kind, position: index, showsMovement: chart.showsRankMovement,
                               availability: availability.state(for: entry.id), showsRank: true)
        })
        heading.summary = countText
        pageView.setNeedsLayout()
    }

    private var countText: String? {
        guard !entries.isEmpty else { return nil }
        return entries.count == 1
            ? String(localized: "1 title", comment: "Count of titles in a chart")
            : String(localized: "\(entries.count) titles", comment: "Count of titles in a chart")
    }

    private func fail(_ error: Error) {
        if hasLoaded, !entries.isEmpty {
            showOffline()
            return
        }
        skeleton.isHidden = true
        pageView.isHidden = true
        state.isHidden = false
        state.show(.error(title: DiscoveryCopy.loadFailed, message: error.localizedDescription, retryTitle: retryTitle,
                          retry: { [weak self] in self?.load() }))
    }

    private func showOffline() {
        offline.isHidden = false
        offline.show(DiscoveryCopy.offlineRefresh, tone: .error)
        pageView.setNeedsLayout()
    }

    private func render() {
        guard !entries.isEmpty else {
            skeleton.isHidden = true
            pageView.isHidden = true
            state.isHidden = false
            heading.summary = nil
            state.show(.empty(title: DiscoveryCopy.emptyTitle, message: nil, symbol: "chart.bar", action: nil))
            setNeedsLayout()
            return
        }
        updateCards()
        skeleton.isHidden = true
        state.isHidden = true
        pageView.isHidden = false
        pageView.setSections([heading, offline, grid])
        setNeedsLayout()
    }

    private func open(_ id: String) {
        guard let item = entries.first(where: { $0.id == id })?.item else { return }
        DiscoverActions.open(item, api: api, from: self, availability: availability.state(for: item.id))
    }

    private func play(_ id: String) -> Bool {
        guard let item = entries.first(where: { $0.id == id })?.item else { return false }
        let state = availability.state(for: item.id)
        if DiscoverCards.isRequestable(state) {
            DiscoverActions.request(item, api: api, from: self)
        } else {
            DiscoverActions.open(item, api: api, from: self, availability: state)
        }
        return true
    }

    private func presentMenu(_ id: String, at point: Point?) {
        guard let item = entries.first(where: { $0.id == id })?.item else { return }
        DiscoverActions.menu(for: item, api: api, from: self, availability: availability.state(for: item.id), at: point,
                             allowsNotInterested: false)
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        pageView.topInset = metrics.tabBarClearance
        pageView.frame = bounds
        state.frame = bounds
        let top = pageView.topInset + heading.sizeThatFits(Size(width: bounds.width, height: 0)).height
        skeleton.frame = Rect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top))
        pageView.setNeedsLayout()
    }

    override func draw(_ context: inout DrawContext) {
        context.fill(bounds, color: Theme.current.palette.canvas)
    }
}

extension DiscoverGridScreen: Reloadable {}
