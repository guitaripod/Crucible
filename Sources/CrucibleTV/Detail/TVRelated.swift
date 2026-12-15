import CrucibleCore
import MidgarCore
import UIKit

/// The "More Like This" rail shared by movie and show detail pages: the store's merged server and Trakt titles, the
/// availability badge each Trakt card wears, and the page, request or menu each card opens. The rail keeps the server's
/// own titles alone until Trakt answers, so a disconnected, unmatched or slow Trakt never changes the page.
extension TVDetailViewController {
    /// Sets the rail up once: a resolved availability redraws its card in place, and a Seerr request elsewhere asks the
    /// rail again.
    func configureRelated() {
        guard relatedObserver == nil else { return }
        relatedAvailability.onResolved = { [weak self] item in
            self?.relatedAvailabilityResolved(item)
        }
        relatedObserver = NotificationCenter.default.addObserver(
            forName: .seerrRequestsChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await DiscoveryAvailabilityBook.shared.refresh()
                self?.refreshRelatedAvailability()
            }
        }
    }

    /// Seeds the rail the page shows before Trakt answers: the one kept for it, else the server's own related titles.
    /// Episodes keep the server's related titles alone.
    func seedRelated(for item: PlexMetadata, server: [PlexMetadata]) {
        guard let kind = DiscoveryKind(rawValue: item.mediaType) else {
            applyRelatedTitles(server.map(RelatedTitle.init(server:)))
            return
        }
        let titles = RelatedTitlesStore.shared.cached(for: item)
            ?? DetailRelated.merged(server: server, trakt: [], page: item, kind: kind)
        applyRelatedTitles(titles)
    }

    /// Starts reading the page's merged rail, when Trakt is connected and the page is a movie or a show.
    func startRelated(for item: PlexMetadata) -> Task<[RelatedTitle]?, Never>? {
        cancelRelatedLoad()
        guard ["movie", "show"].contains(item.mediaType), TraktAccount.shared.isConnected else { return nil }
        let api = env.api
        let task = Task<[RelatedTitle]?, Never> {
            do {
                return try await RelatedTitlesStore.shared.titles(for: item, api: api)
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return nil }
                MidgarLog.notice("Related titles not loaded for \(item.id): \(error.localizedDescription)", category: .trakt)
                return nil
            }
        }
        relatedTask = task
        return task
    }

    /// The rail from the task when it answered inside the detail grace, so most pages paint in one piece.
    func settleRelated(_ task: Task<[RelatedTitle]?, Never>?) async -> [RelatedTitle]? {
        guard let task else { return nil }
        return await Settle.value(of: task, within: Settle.detailGrace) ?? nil
    }

    /// A rail that came after the page appeared joins it when it arrives.
    func finishRelated(_ task: Task<[RelatedTitle]?, Never>, rebuild: @escaping @MainActor () -> Void) {
        relatedSlot.run { [weak self] in
            guard let titles = await task.value, let self, !Task.isCancelled else { return }
            self.applyRelatedTitles(titles)
            self.easeIn { rebuild() }
        }
    }

    /// Replaces the rail's titles and the lookup used by selection, the context menu and Play/Pause.
    func applyRelatedTitles(_ titles: [RelatedTitle]) {
        relatedTitles = titles
        relatedByID = Dictionary(titles.map { ($0.cardID, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The rail's cards, with each Trakt card's badge read from the screen's availability loader.
    func currentRelatedCards() -> [TVCardItem] {
        TVDetailMapping.related(relatedTitles, availability: { [weak self] item in
            self?.relatedAvailability.state(for: item) ?? .unknown
        })
    }

    /// Opens the page a related title leads to: a server title in Crucible, a Trakt title through the shared Discover action.
    func openRelated(_ id: String) {
        guard let title = relatedByID[id] else { return }
        switch title.source {
        case .server(let item):
            push(.related(item))
        case .trakt(let item):
            TVDiscoveryActions.open(item, env: env, from: self)
        }
    }

    /// The long-press menu of a related card: the server title's own actions, or the shared Discover menu for one only
    /// Trakt relates, whose request or watchlist change asks the rail's badges again.
    func relatedContextMenu(for id: String) -> UIMenu? {
        guard let title = relatedByID[id] else { return nil }
        switch title.source {
        case .server(let item):
            return relatedActions.menu(for: item, from: self)
        case .trakt(let item):
            return TVDiscoveryActions.menu(for: item, env: env, host: self, onChange: { [weak self] in
                self?.refreshRelatedAvailability()
            })
        }
    }

    /// Play/Pause on a Trakt related card is declined; the server's own related cards keep the page's existing handling.
    func declinesRelatedPlay(_ item: Item?) -> Bool {
        guard case .related(let id)? = item, let title = relatedByID[id] else { return false }
        if case .trakt = title.source { return true }
        return false
    }

    /// Asks where each Trakt title of the rail stands again, after a request here or anywhere else changed it. Only the
    /// cards whose badges changed are reconfigured, in place, so focus never moves.
    func refreshRelatedAvailability(for item: DiscoveryItem? = nil) {
        if let item { DiscoveryAvailabilityBook.shared.invalidate(item) }
        relatedAvailability.forget()
        let items = relatedTitles.compactMap(\.trakt)
        relatedAvailability.resolve(items)
        refreshRelatedCards()
    }

    /// Asks the loader about every Trakt title of the rail, called after a rebuild so the first pass resolves badges.
    func resolveRelatedAvailability() {
        let items = relatedTitles.compactMap(\.trakt)
        guard !items.isEmpty else { return }
        relatedAvailability.resolve(items)
    }

    /// Cancels the rail load in flight when the page disappears or reloads.
    func cancelRelatedLoad() {
        relatedTask?.cancel()
        relatedTask = nil
        relatedSlot.cancel()
    }

    /// One Trakt title's availability resolved: redraw its card in place when the badge changed.
    private func relatedAvailabilityResolved(_ item: DiscoveryItem) {
        let id = RelatedTitle(trakt: item).cardID
        guard let title = relatedByID[id], let content else { return }
        let card = TVDetailMapping.relatedCard(title, availability: { [weak self] item in
            self?.relatedAvailability.state(for: item) ?? .unknown
        })
        guard let index = content.related.firstIndex(where: { $0.id == id }), content.related[index] != card else { return }
        var cards = content.related
        cards[index] = card
        updateRelatedCards(cards, reconfiguring: [id])
    }

    private func refreshRelatedCards() {
        guard let content else { return }
        let updated = currentRelatedCards()
        guard updated != content.related else { return }
        let previous = Dictionary(content.related.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let changed = updated.filter { previous[$0.id] != $0 }.map(\.id)
        updateRelatedCards(updated, reconfiguring: changed)
    }
}
