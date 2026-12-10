import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// The "More Like This" rail of a movie or show page: the server's related titles with Trakt's woven between them, one
/// card each. The server's titles paint first from the page's own model; Trakt's join when they arrive without laying the
/// page out again, so focus and the hero animation stay where they are. A server title opens its Plex page, a Trakt-only
/// title opens the page that asks for it or, when the server holds it, the Plex page too.
@MainActor
final class DetailRelatedRail {
    let view: ShelfView
    private(set) var titles: [RelatedTitle] = []
    private let api: APIClient
    private unowned let host: DetailScreen
    private let availability: DiscoverAvailabilityLoader
    private var loadTask: Task<Void, Never>?
    private var pageID: String?
    private var requestObserver: NSObjectProtocol?

    init(api: APIClient, host: DetailScreen) {
        self.api = api
        self.host = host
        availability = DiscoverAvailabilityLoader(api: api)
        view = ShelfView(header: SectionHeader(title: String(localized: "More Like This")), style: .discoverPoster)
        view.wraps = true
        view.collapsedLines = 2
        view.isHidden = true
        view.onActivate = { [weak self] card in self?.activate(card) }
        view.onContextMenu = { [weak self] card, point in self?.presentMenu(card, at: point) }
        view.onPlay = { [weak self] card in self?.play(card) ?? false }
        availability.onChange = { [weak self] in self?.updateCards() }
        observeRequests()
    }

    /// The rail a page paints before Trakt answers: the one kept for it, else the server's own related titles.
    func show(page: PlexMetadata, server: [PlexMetadata]) {
        loadTask?.cancel()
        loadTask = nil
        pageID = page.id
        observeRequests()
        apply(seed(page: page, server: server))
    }

    /// Reads the page's merged rail: the server's titles with Trakt's woven in, from the store's cache or its one request.
    /// A failure leaves the server's own titles on screen and the next appearance tries again.
    func load(page: PlexMetadata) {
        guard page.mediaType == "movie" || page.mediaType == "show" else { return }
        loadTask?.cancel()
        pageID = page.id
        observeRequests()
        let api = api
        loadTask = Task { [weak self] in
            do {
                let titles = try await RelatedTitlesStore.shared.titles(for: page, api: api)
                guard !Task.isCancelled, let self, self.pageID == page.id else { return }
                self.apply(titles)
            } catch {
                guard !Task.isCancelled, !(error is CancellationError), let self, self.pageID == page.id else { return }
                MidgarLog.notice("Related titles not loaded for \(page.id): \(error.localizedDescription)", category: .trakt)
            }
        }
    }

    /// Stops the read, the availability lookups and the request observation while the page is away.
    func cancel() {
        loadTask?.cancel()
        loadTask = nil
        pageID = nil
        availability.cancelAll()
        if let requestObserver { NotificationCenter.default.removeObserver(requestObserver) }
        requestObserver = nil
    }

    func entry(for cardID: String) -> RelatedTitle? {
        titles.first { $0.cardID == cardID }
    }

    func availability(for item: DiscoveryItem) -> DiscoveryAvailability {
        availability.state(for: item.id)
    }

    /// The page's own related titles, or the rail Trakt gave it, as the first paint; a page that is not a movie or a show
    /// keeps its server titles alone.
    private func seed(page: PlexMetadata, server: [PlexMetadata]) -> [RelatedTitle] {
        guard let kind = DiscoveryKind(rawValue: page.mediaType) else { return server.map(RelatedTitle.init(server:)) }
        return RelatedTitlesStore.shared.cached(for: page)
            ?? DetailRelated.merged(server: server, trakt: [], page: page, kind: kind)
    }

    /// The merged rail as it now stands, with where each Trakt title stands on the server asked for in the background.
    private func apply(_ titles: [RelatedTitle]) {
        self.titles = titles
        let items = titles.compactMap(\.trakt)
        availability.seed(items)
        availability.load(items)
        updateCards()
    }

    /// Redraws the cards in place: the ids the server titles and Trakt's keep across a redraw, so `setItems` reuses their
    /// views and the focus stays on the card that had it.
    private func updateCards() {
        view.isHidden = titles.isEmpty
        view.setItems(DetailMapping.related(titles, availability: { [weak self] item in self?.availability(for: item) ?? .unknown }))
        view.superview?.setNeedsLayout()
    }

    private func activate(_ card: CardItem) {
        guard let entry = entry(for: card.id) else { return }
        if let item = entry.server {
            host.push(.related(item))
        } else if let item = entry.trakt {
            DiscoverActions.open(item, api: api, from: host, availability: availability(for: item))
        }
    }

    /// Space and the poster's corner action: a title Seerr can still be asked for opens the request sheet, anything else
    /// opens the page it belongs on. A Plex title keeps the Play/Pause it always had.
    private func play(_ card: CardItem) -> Bool {
        guard let entry = entry(for: card.id) else { return false }
        if let item = entry.server { return ItemActions.playPause(item, api: api, from: host) }
        guard let item = entry.trakt else { return false }
        if DiscoverCards.isRequestable(availability(for: item)) {
            DiscoverActions.request(item, api: api, from: host)
        } else {
            DiscoverActions.open(item, api: api, from: host, availability: availability(for: item))
        }
        return true
    }

    /// A Plex title keeps today's menu; a Trakt title gets Discover's, whose watchlist and request changes answer the rail
    /// again so the badge shows what the server now holds.
    private func presentMenu(_ card: CardItem, at point: Point?) {
        guard let entry = entry(for: card.id) else { return }
        if let item = entry.server {
            ItemActions.present(for: item, api: api, at: point, in: host) { [weak host] in host?.reload() }
            return
        }
        guard let item = entry.trakt else { return }
        DiscoverActions.menu(for: item, api: api, from: host, availability: availability(for: item), at: point,
                             allowsNotInterested: false) { [weak self] in self?.refreshAvailability() }
    }

    /// A request sent anywhere, or a title Seerr learned about, is asked about again: every answer the loader kept is
    /// dropped and the cards' badges are drawn from what the book says next.
    private func refreshAvailability() {
        Task { @MainActor [weak self] in
            await DiscoveryAvailabilityBook.shared.refresh()
            guard let self else { return }
            availability.reset()
            apply(titles)
        }
    }

    private func observeRequests() {
        guard requestObserver == nil else { return }
        requestObserver = NotificationCenter.default.addObserver(forName: .seerrRequestsChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshAvailability() }
        }
    }
}
