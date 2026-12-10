import CrucibleCore
import MidgarCore
@preconcurrency import UIKit

/// The server page's "More Like This" rail: the store's merged Trakt titles, the badge each Trakt card wears, the one action
/// its corner offers and the page or request that action opens. The rail keeps the server's own titles alone until Trakt
/// answers, so a disconnected, unmatched or slow Trakt never changes the page.
extension MediaDetailViewController {
    /// Sets the rail up once: a resolved availability redraws its card, and a Seerr request elsewhere asks the rail again.
    func configureRelated() {
        relatedAvailability.onResolved = { [weak self] item in
            self?.reconfigure([.discoveryRelated(item)])
        }
        discoveryObservers.append(NotificationCenter.default.addObserver(
            forName: .seerrRequestsChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await DiscoveryAvailabilityBook.shared.refresh()
                self?.refreshRelatedAvailability()
            }
        })
    }

    /// The rail a page shows before Trakt answers: the one kept for it, else the server's own related titles.
    func seedRelated(_ model: MovieDetailModel) {
        relatedTitles = RelatedTitlesStore.shared.cached(for: model.item)
            ?? DetailRelated.merged(server: model.related, trakt: [], page: model.item, kind: .movie)
    }

    /// Starts reading the page's merged rail, when Trakt is connected and the page is a movie or a show.
    func startRelated(for item: PlexMetadata) -> Task<[RelatedTitle]?, Never>? {
        guard item.mediaType == "movie" || item.mediaType == "show", TraktAccount.shared.isConnected else { return nil }
        let api = api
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
    func settledRelated(_ task: Task<[RelatedTitle]?, Never>?) async -> [RelatedTitle]? {
        guard let task else { return nil }
        return await Settle.value(of: task, within: Settle.detailGrace) ?? nil
    }

    /// A rail that came after the page appeared joins it when it arrives.
    func finishRelated(_ task: Task<[RelatedTitle]?, Never>) {
        Task { [weak self] in
            guard let titles = await task.value, let self else { return }
            relatedTitles = titles
            await applySnapshot(animated: true)
        }
    }

    var relatedSnapshotItems: [Item] {
        relatedTitles.compactMap { title in
            if let server = title.server { return .related(server) }
            if let trakt = title.trakt { return .discoveryRelated(trakt) }
            return nil
        }
    }

    /// The registration of a Trakt related card: its own poster and meta line, the badge of where it stands, and the one
    /// action its corner offers, which asks Seerr or opens the page the server already holds.
    func relatedDiscoveryRegistration() -> UICollectionView.CellRegistration<UICollectionViewCell, DiscoveryItem> {
        UICollectionView.CellRegistration { [weak self] cell, _, item in
            guard let self else { return }
            var config = DetailLayout.posterConfiguration(
                for: item,
                availability: relatedAvailability.state(for: item)
            )
            config.onQuickPlay = { [weak self] in
                guard let self else { return }
                relatedQuickAction(item, availability: relatedAvailability.state(for: item))
            }
            cell.contentConfiguration = config
            cell.accessibilityIdentifier = "detail.related.trakt"
        }
    }

    /// What the corner of a Trakt related card does: opens the server's page of a title it holds, or asks Seerr for one it lacks.
    func relatedQuickAction(_ item: DiscoveryItem, availability: DiscoveryAvailability) {
        switch DiscoveryRequestState(availability) {
        case .onServer:
            DiscoveryActions.open(item, api: api, from: self)
        case .request where availability != .unknown:
            DiscoveryActions.request(item, api: api, from: self) { [weak self] in
                self?.refreshRelatedAvailability(for: item)
            }
        default:
            break
        }
    }

    /// Asks where each Trakt title of the rail stands again, after a request here or anywhere else changed it.
    func refreshRelatedAvailability(for item: DiscoveryItem? = nil) {
        if let item { DiscoveryAvailabilityBook.shared.invalidate(item) }
        relatedAvailability.forget()
        let items = relatedTitles.compactMap(\.trakt)
        relatedAvailability.resolve(items)
        reconfigure(items.map { .discoveryRelated($0) })
    }
}
