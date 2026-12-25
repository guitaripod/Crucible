import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// The viewer's Plex watchlist (`TVScreens.watchlist`): a grid of what they saved, each card saying what Seerr knows of it
/// and what came out that the server lacks. A title the server has opens its page, one it does not opens the request
/// sheet, and the menu copies its link or the whole watchlist's, or takes it off the watchlist.
@MainActor
enum WatchlistScreens {
    static func watchlist(api: APIClient) -> TitleGridScreen {
        let token = api.token
        let book = SeerrStateBook()
        let releases = WatchlistReleaseWatcher()
        let grid = TitleGridScreen(api: api, title: WatchlistService.title,
                                   empty: .init(symbol: "bookmark", title: WatchlistService.emptyTitle, message: WatchlistService.emptyText)) {
            try await WatchlistService.items(token: token)
        }
        grid.card = { item in
            var card = TitleCards.card(item)
            let news = releases.card(for: item, seerr: book.states[item.entryID], seerrLabel: book.cardSubtitle(for: item, fallback: nil),
                                     fallback: card.subtitle)
            card.subtitle = news.subtitle
            card.badgeText = news.badge?.localizedUppercase
            if let state = book.states[item.entryID], !isOnServer(state) {
                let requestable = state.canRequest(with: SeerrAccount.shared.permissions)
                card.primarySymbol = requestable ? "plus" : "info.circle"
                card.primaryName = requestable ? SeerrCopy.request : SeerrCopy.cardLabel(state.availability)
                card.canToggleWatched = false
            }
            return card
        }
        releases.changed = { [weak grid] _ in grid?.refreshCards() }
        let listed = Listed()
        grid.onLoaded = { [weak grid] items in
            listed.items = items
            book.load(items) { [weak grid] _ in grid?.refreshCards() }
            releases.loaded(items, api: api)
        }
        grid.onSelect = { [weak grid] entry in
            guard let grid else { return }
            open(entry, api: api, from: grid)
        }
        grid.onPlay = { [weak grid] entry in
            guard let grid else { return false }
            play(entry, api: api, from: grid)
            return true
        }
        grid.onMenu = { [weak grid] entry, point in
            guard let grid, let window = grid.window, let guid = entry.guid else { return }
            let frame = window.focusedView?.frameInWindow ?? grid.frameInWindow
            var items: [MenuView.Item] = []
            if SeerrAccount.shared.isConnected, book.states[entry.entryID].map({ !isOnServer($0) }) ?? true {
                items.append(MenuView.Item(id: "request", title: SeerrCopy.request, symbol: "plus.circle"))
            }
            if SharedTitles.isAvailable { items += [ShareLinks.item, ShareLinks.listItem] }
            items.append(MenuView.Item(id: "remove", title: WatchlistService.remove, symbol: "bookmark.slash", isDestructive: true,
                                       shortcut: String(localized: "Delete")))
            let menu = MenuView(title: entry.title, items: items, anchor: Rect(x: point?.x ?? frame.minX, y: point?.y ?? frame.maxY, width: 1, height: 1))
            menu.onSelect = { [weak grid] chosen in
                guard let grid else { return }
                switch chosen.id {
                case "request":
                    open(entry, api: api, from: grid)
                case ShareLinks.item.id:
                    ShareLinks.copy(watchlisted: entry, from: grid)
                case ShareLinks.listItem.id:
                    ShareLinks.copyList(.watchlist, name: SharingCopy.watchlistName, api: nil, from: grid) { listed.items }
                default:
                    remove(guid: guid, token: token, from: grid)
                }
            }
            menu.present(in: window)
        }
        grid.onKey = { [weak grid] entry, event in
            guard let grid, let window = grid.window, event.key == .delete, event.modifiers.isEmpty, let guid = entry.guid else { return false }
            AlertView.confirm(title: WatchlistService.remove, message: entry.title, confirm: String(localized: "Remove", comment: "Button that confirms removing something"),
                              in: window) { [weak grid] in
                if let grid { remove(guid: guid, token: token, from: grid) }
            }
            return true
        }
        grid.sortable = .watchlist
        return grid
    }

    /// The titles the screen last loaded, for sharing them all.
    private final class Listed {
        var items: [PlexMetadata] = []
    }

    /// Whether Seerr says the server has the title, in full or in part, so it opens its page rather than a request.
    private static func isOnServer(_ state: SeerrTitleState) -> Bool {
        state.availability == .available || state.availability == .partiallyAvailable
    }

    /// Takes a title off the watchlist and loads the grid again, or says what went wrong.
    private static func remove(guid: String, token: String, from grid: TitleGridScreen) {
        Task { @MainActor [weak grid] in
            do {
                try await WatchlistService.remove(guid: guid, token: token)
                grid?.reload()
            } catch {
                guard let window = grid?.window else { return }
                AlertView.notice(title: String(localized: "Couldn’t Update"), message: error.localizedDescription, in: window)
            }
        }
    }

    /// Opens the server's copy of a watchlist title, or requests it from Seerr when the server has none.
    private static func open(_ entry: PlexMetadata, api: APIClient, from screen: TitleGridScreen) {
        withLocalMatch(entry, api: api, from: screen) { local, screen in
            screen.rootView?.push(DetailScreen.make(api: api, item: local))
        }
    }

    /// The card's play button: plays the server's copy, a show at its next episode, or offers a request for a title the
    /// server lacks.
    private static func play(_ entry: PlexMetadata, api: APIClient, from screen: TitleGridScreen) {
        withLocalMatch(entry, api: api, from: screen) { local, screen in
            guard StartEpisode.canPlay(local) else {
                screen.rootView?.push(DetailScreen.make(api: api, item: local))
                return
            }
            ItemActions.playTitle(local, api: api, in: screen)
        }
    }

    /// Finds the server’s copy of a watchlist title and hands it to `found`; a title the server lacks is requested at once
    /// from Seerr, and a failed lookup says what went wrong.
    private static func withLocalMatch(_ entry: PlexMetadata, api: APIClient, from screen: TitleGridScreen,
                                       found: @escaping @MainActor (PlexMetadata, TitleGridScreen) -> Void) {
        Task { @MainActor [weak screen] in
            do {
                let local = try await WatchlistService.localMatch(for: entry, api: api)
                guard let screen else { return }
                guard let local else {
                    SeerrQuickRequest.send(entry, api: api, isOnServer: false, from: screen)
                    return
                }
                found(local, screen)
            } catch {
                guard let window = screen?.window else { return }
                AlertView.notice(title: String(localized: "Couldn’t Load"), message: ConnectionError.message(for: error), in: window)
            }
        }
    }
}
