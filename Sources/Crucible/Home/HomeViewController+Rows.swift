import CrucibleCore
import CrucibleDesign
import CrucibleStats
import MidgarCore
import os
@preconcurrency import UIKit

extension HomeViewController {
    // MARK: - Top 10 on Your Server

    func shareTopTen() {
        ShareActions.shareList(.top, name: SharingCopy.topTenName, items: topTen.entries.compactMap(\.item), api: api, from: self)
    }

    func topTenItem(_ id: String) -> PlexMetadata? {
        topTen.entries.first { $0.id == id }?.item
    }

    /// Ranks what the people on the server watched this week while the row is on Home; a board under a quarter of an hour old
    /// stands unless the viewer pulled to refresh or changed the libraries Home leaves out.
    func loadTopTen(force: Bool) {
        guard HomeLayout.isOn(.topTen), let viewer = ServerTopTenStore.currentViewer() else { return }
        let excluded = LibraryVisibility.excluded
        topTenTask?.cancel()
        topTenTask = Task { [weak self, api] in
            let board = await ServerTopTenStore.shared.refresh(api: api, viewer: viewer, excluded: excluded, force: force)
            guard !Task.isCancelled, let self, board != topTen else { return }
            topTen = board
            if !isShowingSkeleton { rebuildSnapshot(animated: true) }
        }
    }

    // MARK: - Rate What You Watched

    var visibleAsks: [RatingAsk] {
        asks.filter { !pendingRated.contains($0.id) }
    }

    func loadAsks() {
        asksTask?.cancel()
        asksTask = Task { [weak self] in
            guard let self else { return }
            let loaded = await rateFeed.load()
            guard !Task.isCancelled else { return }
            adoptAsks(loaded)
        }
    }

    func asksChanged() {
        adoptAsks(rateFeed.current())
    }

    private func adoptAsks(_ loaded: [RatingAsk]) {
        pendingRated = pendingRated.filter { key in loaded.contains { $0.id == key } }
        guard loaded != asks else { return }
        asks = loaded
        if !isShowingSkeleton { rebuildSnapshot(animated: true) }
    }

    func rate(_ ask: RatingAsk, source: UIView) {
        RateAskActions.rate(ask, api: api, from: self, source: source) { [weak self] picked in
            guard let self else { return }
            if picked { pendingRated.insert(ask.id) } else { pendingRated.remove(ask.id) }
            if !isShowingSkeleton { rebuildSnapshot(animated: true) }
        }
    }

    // MARK: - Out Now on Your Watchlist

    /// Looks for new seasons and episodes of watchlisted shows while their row is on Home; a fresh look is reused unless the
    /// viewer pulled to refresh.
    func loadReleases(force: Bool) {
        guard HomeLayout.isOn(.watchlistReleases), releasesTask == nil || force else { return }
        releasesTask?.cancel()
        releasesTask = Task { [weak self, api] in
            await WatchlistReleases.shared.refresh(api: api, force: force)
            self?.releasesTask = nil
        }
    }

    /// Looks for the next episode, aired but not on the server, of the shows the viewer is caught up on, once Home's own
    /// rows have said which shows the server has a next episode for.
    func loadMissingNext(force: Bool) {
        guard HomeLayout.isOn(.upNext) else { return }
        let followed = FollowedShows.recentlyFinished()
        let nextUp = feed.nextUpItems
        missingNextTask?.cancel()
        missingNextTask = Task { [api] in
            await UpNextGaps.shared.refresh(api: api, followed: followed, nextUp: nextUp, force: force)
        }
    }

    func missingNextChanged() {
        let current = UpNextGaps.shared.entries(nextUp: feed.nextUpItems)
        guard current != missingNext else { return }
        missingNext = current
        if !isShowingSkeleton { rebuildSnapshot(animated: true) }
    }

    func releasesChanged() {
        let current = WatchlistReleases.shared.releases()
        guard current != releases else { return }
        releases = current
        if !isShowingSkeleton { rebuildSnapshot(animated: true) }
    }

    // MARK: - Arranging

    /// Folds Home's rows to tiles that can be moved, over Home itself.
    func arrangeRows() {
        HomeArrangeViewController.present(over: self) { [weak self] row in self?.artwork(of: row) ?? [] }
    }

    private func artwork(of row: HomeRow) -> [String] {
        let paths: [String?] = switch row {
        case .continueWatching: feed.arrangement.items(for: .continueWatching).map { $0.art ?? $0.posterPath }
        case .upNext: feed.arrangement.items(for: .upNext).map { $0.grandparentThumb ?? $0.posterPath }
        case .recentlyAdded: feed.arrangement.items(for: .recentlyAdded).map { $0.grandparentThumb ?? $0.posterPath }
        case .topTen: topTen.entries.map { $0.item?.posterPath }
        case .watchlistReleases: []
        case .rateWatched: visibleAsks.map(\.posterPath)
        case .thisWeek: []
        }
        return Array(paths.compactMap { $0 }.prefix(5))
    }
}
