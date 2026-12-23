import CrucibleCore
import CrucibleDesign
import CrucibleStats
import MidgarCore
import UIKit

extension TVHomeViewController {
    // MARK: - Top 10 on Your Server

    /// Shares the whole board, from any of its cards.
    var shareTopTenAction: UIAction? {
        TVShareActions.listElement(.top, name: SharingCopy.topTenName, api: env.api, host: self) { [weak self] in
            self?.topTen.entries.compactMap(\.item) ?? []
        }
    }

    func topTenItem(at indexPath: IndexPath) -> PlexMetadata? {
        guard case .top(let id)? = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return topTen.entries.first { $0.id == id }?.item
    }

    /// Ranks what the people on the server watched this week while the shelf is on Home; a board under a quarter of an hour
    /// old stands unless the libraries Home leaves out changed.
    func loadTopTen() {
        guard HomeLayout.isOn(.topTen), let viewer = ServerTopTenStore.currentViewer() else { return }
        let api = env.api
        let excluded = LibraryVisibility.excluded
        topTenSlot.run { [weak self] in
            let board = await ServerTopTenStore.shared.refresh(api: api, viewer: viewer, excluded: excluded)
            guard !Task.isCancelled, let self, board != topTen else { return }
            topTen = board
            if !collectionView.isHidden { applySnapshot(animated: true) }
        }
    }

    // MARK: - Out Now on Your Watchlist

    func release(at indexPath: IndexPath) -> WatchlistRelease? {
        guard case .release(let id)? = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return releases.first { $0.id == id }
    }

    /// Looks for new seasons and episodes of watchlisted shows while their row is on Home; a look under six hours old stands.
    func loadReleases() {
        guard HomeLayout.isOn(.watchlistReleases) else { return }
        let api = env.api
        releasesSlot.run {
            await WatchlistReleases.shared.refresh(api: api)
        }
    }

    /// Looks for the next episode, aired but not on the server, of the shows the viewer is caught up on, once Home's own
    /// rows have said which shows the server has a next episode for.
    func loadMissingNext() {
        guard HomeLayout.isOn(.upNext) else { return }
        let api = env.api
        let followed = FollowedShows.recentlyFinished()
        let nextUp = feed.nextUpItems
        missingNextSlot.run {
            await UpNextGaps.shared.refresh(api: api, followed: followed, nextUp: nextUp)
        }
    }

    func missingNextChanged() {
        let current = UpNextGaps.shared.entries(nextUp: feed.nextUpItems)
        guard current != missingNext else { return }
        missingNext = current
        if !collectionView.isHidden { applySnapshot(animated: true) }
    }

    func releasesChanged() {
        let current = WatchlistReleases.shared.releases()
        guard current != releases else { return }
        releases = current
        if !collectionView.isHidden { applySnapshot(animated: true) }
    }

    func releaseMenu(for release: WatchlistRelease) -> UIMenu {
        let entry = release.asMetadata
        let token = env.api.token
        var children: [UIMenuElement] = []
        if SeerrAccount.shared.isConnected {
            children.append(UIAction(title: SeerrCopy.request, image: UIImage(systemName: "plus.circle")) { [weak self] _ in
                guard let self else { return }
                TVSeerrRequestViewController.open(entry, env: env, isOnServer: false, from: self)
            })
        }
        children.append(UIAction(title: WatchlistService.remove, image: UIImage(systemName: "bookmark.slash"), attributes: .destructive) { [weak self] _ in
            Task { @MainActor in
                do {
                    try await WatchlistService.remove(guid: release.guid, token: token)
                } catch {
                    self?.presentAlert(title: String(localized: "Couldn\u{2019}t Update"), message: error.localizedDescription)
                }
            }
        })
        return UIMenu(title: release.title, children: children)
    }

    // MARK: - Rate What You Watched

    var visibleAsks: [RatingAsk] {
        asks.filter { !pendingRated.contains($0.id) }
    }

    func ask(at indexPath: IndexPath) -> RatingAsk? {
        guard case .rate(let id)? = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return asks.first { $0.id == id }
    }

    func loadAsks() {
        asksSlot.run { [weak self] in
            guard let self else { return }
            let loaded = await rateFeed.load()
            guard !Task.isCancelled else { return }
            adoptAsks(loaded)
        }
    }

    func adoptAsks(_ loaded: [RatingAsk]) {
        pendingRated = pendingRated.filter { key in loaded.contains { $0.id == key } }
        guard loaded != asks else { return }
        asks = loaded
        if !collectionView.isHidden { applySnapshot(animated: true) }
    }

    func markPicked(_ ask: RatingAsk, _ picked: Bool) {
        if picked { pendingRated.insert(ask.id) } else { pendingRated.remove(ask.id) }
        if !collectionView.isHidden { applySnapshot(animated: true) }
    }
}
