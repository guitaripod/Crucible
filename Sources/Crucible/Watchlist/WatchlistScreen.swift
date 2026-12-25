import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// The viewer's Plex watchlist: a title the server has opens, one it does not says so.
@MainActor
enum WatchlistScreen {
    static func watchlist(api: APIClient) -> MediaGridViewController {
        let token = api.token
        let book = SeerrStateBook()
        let grid = MediaGridViewController(
            title: WatchlistService.title,
            empty: .init(symbol: "bookmark", title: WatchlistService.emptyTitle, text: WatchlistService.emptyText)
        ) {
            try await WatchlistService.items(token: token)
        }
        grid.sortable = .watchlist
        let releases = WatchlistReleaseWatcher()
        releases.changed = { [weak grid] ids in grid?.reconfigure(ids) }
        grid.configuration = { item in
            var config = DetailLayout.posterConfiguration(for: item)
            let card = releases.card(
                for: item, seerr: book.states[item.entryID], seerrLabel: book.cardSubtitle(for: item, fallback: nil), fallback: config.subtitle
            )
            config.subtitle = card.subtitle
            config.badgeText = card.badge
            return config
        }
        grid.onLoaded = { [weak grid] items in
            book.load(items) { ids in grid?.reconfigure(ids) }
            releases.loaded(items, api: api)
        }
        grid.onSelect = { [weak grid] entry in
            open(entry, api: api, from: grid)
        }
        grid.contextMenu = { [weak grid] entry in
            guard let guid = entry.guid else { return nil }
            var request: [UIMenuElement] = []
            if let state = book.states[entry.entryID], state.availability != .available, state.canRequest(with: SeerrAccount.shared.permissions) {
                request.append(UIAction(title: SeerrCopy.request, image: UIImage(systemName: "plus.circle")) { _ in
                    SeerrRequestViewController.present(for: entry, api: api, isOnServer: false, from: grid)
                })
            }
            if SharedTitles.isAvailable {
                request.append(UIAction(title: SharingCopy.share, image: UIImage(systemName: "square.and.arrow.up")) { [weak grid] _ in
                    guard let grid else { return }
                    ShareActions.share(watchlisted: entry, from: grid)
                })
            }
            return UIMenu(children: request + [
                UIAction(title: WatchlistService.remove, image: UIImage(systemName: "bookmark.slash"), attributes: .destructive) { _ in
                    Task { @MainActor in
                        do {
                            try await WatchlistService.remove(guid: guid, token: token)
                            Haptics.light()
                            grid?.reload()
                        } catch {
                            Haptics.error()
                            grid?.presentSimpleAlert(title: String(localized: "Couldn\u{2019}t Update"), message: error.localizedDescription)
                        }
                    }
                },
            ])
        }
        let list = ShareActions.listElement(.watchlist, name: SharingCopy.watchlistName, api: nil, host: grid) {
            try await WatchlistService.items(token: token)
        }
        if let list {
            let item = UIBarButtonItem(primaryAction: list)
            item.title = nil
            item.accessibilityLabel = SharingCopy.shareList
            grid.navigationItem.rightBarButtonItem = item
        }
        return grid
    }

    private static func open(_ entry: PlexMetadata, api: APIClient, from grid: MediaGridViewController?) {
        Task { @MainActor in
            do {
                guard let local = try await WatchlistService.localMatch(for: entry, api: api) else {
                    SeerrRequestViewController.present(for: entry, api: api, isOnServer: false, from: grid)
                    return
                }
                HomeMediaActions.openDetail(local, api: api, from: grid?.navigationController)
            } catch {
                grid?.presentSimpleAlert(title: String(localized: "Couldn\u{2019}t Load"), message: error.localizedDescription)
            }
        }
    }

    /// Add to Watchlist or Remove from Watchlist for a title, whichever it is not yet; nil when the title has no guid to save it by or
    /// the account cannot be reached.
    static func toggleAction(for item: PlexMetadata, api: APIClient, host: UIViewController?) async -> UIAction? {
        guard let isListed = await isListed(item, api: api) else { return nil }
        return toggleAction(for: item, isListed: isListed, api: api, host: host)
    }

    /// Whether `item` is on the watchlist; nil when it has no guid to save it by or the account cannot be reached.
    static func isListed(_ item: PlexMetadata, api: APIClient) async -> Bool? {
        guard let guid = WatchlistMenu.target(for: item) else { return nil }
        return await WatchlistBook.shared.contains(guid, token: api.token)
    }

    static func toggleAction(for item: PlexMetadata, isListed: Bool, api: APIClient, host: UIViewController?) -> UIAction? {
        guard let guid = WatchlistMenu.target(for: item) else { return nil }
        return WatchlistMenu.action(guid: guid, isListed: isListed, api: api, host: host, onChange: nil)
    }
}
