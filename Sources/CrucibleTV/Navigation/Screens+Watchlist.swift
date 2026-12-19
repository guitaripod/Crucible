import CrucibleCore
import UIKit

extension TVScreens {
    /// The viewer's Plex watchlist: a title the server has opens, one it does not says so.
    static func watchlist(_ env: TVAppEnvironment) -> UIViewController {
        let token = env.api.token
        let book = SeerrStateBook()
        let releases = WatchlistReleaseWatcher()
        let grid = TVMediaGridViewController(
            title: WatchlistService.title,
            empty: .init(symbol: "bookmark", title: WatchlistService.emptyTitle, message: WatchlistService.emptyText),
            card: { item in
                var card = titleCard(item)
                let state = book.states[item.entryID]
                let news = releases.card(
                    for: item, seerr: state, seerrLabel: book.cardSubtitle(for: item, fallback: nil), fallback: card.subtitle
                )
                card.subtitle = news.subtitle
                card.badgeText = news.badge?.localizedUppercase
                if let state, !Self.isOnServer(state) {
                    let requestable = state.canRequest(with: SeerrAccount.shared.permissions)
                    card.quickActionSymbol = requestable ? "plus" : "info.circle"
                    card.quickActionLabel = requestable ? SeerrCopy.request : SeerrCopy.cardLabel(state.availability)
                }
                return card
            },
            load: { try await WatchlistService.items(token: token) }
        )
        releases.changed = { [weak grid] ids in grid?.reconfigure(ids) }
        grid.onLoaded = { [weak grid] items in
            book.load(items) { ids in grid?.reconfigure(ids) }
            releases.loaded(items, api: env.api)
        }
        grid.onSelect = { [weak grid] entry in
            guard let grid else { return }
            open(entry, env: env, from: grid)
        }
        grid.onPlayPause = { [weak grid] entry in
            guard let grid else { return false }
            open(entry, env: env, from: grid)
            return true
        }
        grid.contextMenu = { [weak grid] entry in
            guard let guid = entry.guid, let grid else { return nil }
            var children: [UIMenuElement] = []
            if SeerrAccount.shared.isConnected {
                let state = book.states[entry.entryID]
                if state?.availability != .available, state?.availability != .partiallyAvailable {
                    children.append(UIAction(title: SeerrCopy.request, image: UIImage(systemName: "plus.circle")) { [weak grid] _ in
                        guard let grid else { return }
                        TVSeerrQuickRequest.send(entry, env: env, isOnServer: false, from: grid)
                    })
                }
            }
            children.append(UIAction(title: WatchlistService.remove, image: UIImage(systemName: "bookmark.slash"), attributes: .destructive) { _ in
                Task { @MainActor in
                    do {
                        try await WatchlistService.remove(guid: guid, token: token)
                        grid.reload()
                    } catch {
                        grid.presentAlert(title: String(localized: "Couldn\u{2019}t Update"), message: error.localizedDescription)
                    }
                }
            })
            return UIMenu(children: children)
        }
        return grid
    }

    private static func open(_ entry: PlexMetadata, env: TVAppEnvironment, from screen: UIViewController) {
        Task { @MainActor [weak screen] in
            do {
                guard let local = try await WatchlistService.localMatch(for: entry, api: env.api) else {
                    guard let screen else { return }
                    TVSeerrQuickRequest.send(entry, env: env, isOnServer: false, from: screen)
                    return
                }
                guard let screen else { return }
                TVHomeActions(env: env, onChange: {}).openDetail(local, from: screen)
            } catch {
                screen?.presentAlert(title: String(localized: "Couldn\u{2019}t Load"), message: error.localizedDescription)
            }
        }
    }

    /// Whether Seerr says the server has the title, in full or in part, so it opens its page rather than a request.
    private static func isOnServer(_ state: SeerrTitleState) -> Bool {
        state.availability == .available || state.availability == .partiallyAvailable
    }
}
