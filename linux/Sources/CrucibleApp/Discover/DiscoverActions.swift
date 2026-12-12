import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// Every way a Discover title is acted on (the hero, a card, its menu, the title page): opened where it belongs, asked for,
/// kept on the Trakt watchlist, sent to Trakt or to the browser, or dismissed from For You. One home, so a card and a title
/// page cannot drift apart.
@MainActor
enum DiscoverActions {
    /// Opens a title where it belongs: one the library plays goes to Crucible's own page, everything else to its Discover
    /// page. An answer still on its way is asked for first; a cached rating key opens at once.
    static func open(_ item: DiscoveryItem, api: APIClient, from screen: ScreenView, availability: DiscoveryAvailability) {
        if let ratingKey = availability.ratingKey {
            openOnServer(ratingKey, item: item, api: api, from: screen)
            return
        }
        let api = api
        Task { [weak screen] in
            let resolved = availability == .unknown
                ? await DiscoveryAvailabilityBook.shared.availability(for: item, api: api)
                : availability
            guard !Task.isCancelled, let screen else { return }
            if let ratingKey = resolved.ratingKey {
                openOnServer(ratingKey, item: item, api: api, from: screen)
            } else {
                screen.rootView?.push(DiscoverDetailScreen(item, api: api))
            }
        }
    }

    /// A card's hover button: plays a title the server holds (a show at its next episode), asks Seerr for one it can still
    /// get, and opens anything else where it belongs; a title nothing is known about yet is looked up first.
    static func primary(_ item: DiscoveryItem, api: APIClient, from screen: ScreenView, availability: DiscoveryAvailability) {
        if availability != .unknown, DiscoverCards.isRequestable(availability) {
            request(item, api: api, from: screen)
            return
        }
        let api = api
        Task { [weak screen] in
            let resolved = availability.ratingKey == nil ? await DiscoveryAvailabilityBook.shared.availability(for: item, api: api) : availability
            guard !Task.isCancelled, let screen else { return }
            if let ratingKey = resolved.ratingKey {
                playOnServer(ratingKey, item: item, api: api, from: screen)
            } else if DiscoverCards.isRequestable(resolved) {
                request(item, api: api, from: screen)
            } else {
                screen.rootView?.push(DiscoverDetailScreen(item, api: api))
            }
        }
    }

    /// Plays a title the server holds, or opens its page when the server cannot name it after all.
    private static func playOnServer(_ ratingKey: String, item: DiscoveryItem, api: APIClient, from screen: ScreenView) {
        let api = api
        Task { [weak screen] in
            let metadata = try? await api.requestContainer(.metadata(ratingKey: ratingKey)).Metadata?.first
            guard !Task.isCancelled, let screen else { return }
            guard let metadata, StartEpisode.canPlay(metadata) else {
                openOnServer(ratingKey, item: item, api: api, from: screen)
                return
            }
            ItemActions.playTitle(metadata, api: api, in: screen)
        }
    }

    /// The Plex page of a title the server holds, or the Discover page when the server cannot name it after all.
    private static func openOnServer(_ ratingKey: String, item: DiscoveryItem, api: APIClient, from screen: ScreenView) {
        let api = api
        Task { [weak screen] in
            let metadata = try? await api.requestContainer(.metadata(ratingKey: ratingKey)).Metadata?.first
            guard !Task.isCancelled, let screen else { return }
            if let metadata {
                screen.rootView?.push(DetailScreen.make(api: api, item: metadata))
            } else {
                screen.rootView?.push(DiscoverDetailScreen(item, api: api))
            }
        }
    }

    /// Asks Seerr for a title right where it was pressed: a movie, or a show with one season to ask for (or a server that
    /// takes whole shows only), goes in at once and its card turns to Requested. A show with seasons to choose between, a
    /// title Seerr cannot name, or Seerr not set up opens the request sheet instead.
    static func request(_ item: DiscoveryItem, api: APIClient, from screen: ScreenView) {
        guard !requesting.contains(item.id) else { return }
        guard SeerrAccount.shared.isConnected, let tmdb = item.ids.tmdb else {
            DiscoverRequestScreen.open(item: item, api: api, from: screen)
            return
        }
        requesting.insert(item.id)
        Task { [weak screen] in
            defer { requesting.remove(item.id) }
            do {
                let state = try await SeerrTitles.shared.state(tmdbID: tmdb, kind: item.seerrKind, refresh: true)
                guard sendsAtOnce(state) else {
                    if let screen { DiscoverRequestScreen.open(item: item, api: api, from: screen) }
                    return
                }
                _ = try await SeerrTitles.shared.request(state)
                DiscoveryAvailabilityBook.shared.invalidate(item)
            } catch SeerrError.alreadyRequested {
                DiscoveryAvailabilityBook.shared.invalidate(item)
            } catch {
                MidgarLog.error("Seerr request failed: \(error)", category: .seerr)
                guard let window = screen?.window else { return }
                AlertView.notice(title: DiscoveryCopy.requestFailed, message: error.localizedDescription, in: window)
            }
        }
    }

    private static var requesting = Set<String>()

    /// Whether pressing Request leaves nothing to choose: the viewer may ask, and it is a movie, a show missing one season, or
    /// a Seerr that takes whole shows only.
    private static func sendsAtOnce(_ state: SeerrTitleState) -> Bool {
        guard state.canRequest(with: SeerrAccount.shared.permissions) else { return false }
        let partial = SeerrAccount.shared.connection?.partialRequests ?? true
        return state.kind == .movie || state.requestableSeasons.count == 1 || !partial
    }

    /// Puts a title on the viewer's Trakt watchlist or takes it off. `onChange` hears the state the account now holds, the
    /// title's state before the change when it failed.
    static func toggleWatchlist(_ item: DiscoveryItem, api: APIClient, from screen: ScreenView, onChange: @escaping (Bool) -> Void) {
        guard item.ids.trakt != nil, TraktAccount.shared.isConnected else { return }
        Task { [weak screen] in
            let listed = await DiscoveryStore.shared.watchlistContains(item)
            do {
                try await DiscoveryStore.shared.setWatchlist(!listed, for: item)
                guard !Task.isCancelled else { return }
                onChange(!listed)
            } catch {
                guard !Task.isCancelled else { return }
                onChange(listed)
                guard let window = screen?.window else { return }
                AlertView.notice(title: String(localized: "Couldn’t Update", comment: "Title of the alert when a Trakt watchlist change failed"),
                                 message: error.localizedDescription, in: window)
            }
        }
    }

    /// Plays a title's trailer in the desktop's browser; available only when Trakt carries a slug for it.
    static func trailer(_ item: DiscoveryItem) {
        guard let slug = item.trailer, !slug.isEmpty, let url = URL(string: "https://www.youtube.com/watch?v=\(slug)") else { return }
        Browser.open(url)
    }

    /// Opens the title's page on Trakt.
    static func openOnTrakt(_ item: DiscoveryItem) {
        Browser.open(item.webURL)
    }

    /// The desktop's Share: the title's Trakt address, copied.
    static func copyLink(_ item: DiscoveryItem, from screen: ScreenView) {
        screen.window?.copy(item.webURL.absoluteString)
    }

    /// Hides a title from the viewer's For You shelf, after a confirmation, then tells the screen to reload and leaves the
    /// Discover page it was asked for from.
    static func notInterested(_ item: DiscoveryItem, api: APIClient, from screen: ScreenView, after: (() -> Void)? = nil) {
        guard let window = screen.window else { return }
        AlertView.confirm(title: DiscoveryCopy.notInterested, message: nil, confirm: DiscoveryCopy.notInterested, in: window) { [weak screen] in
            Task {
                do {
                    try await DiscoveryStore.shared.notInterested(item)
                    guard !Task.isCancelled, let screen else { return }
                    if screen.navigation?.top is DiscoverDetailScreen { screen.navigation?.pop() }
                    after?()
                } catch {
                    guard let window = screen?.window else { return }
                    AlertView.notice(title: String(localized: "Couldn’t Update", comment: "Title of the alert when hiding a title failed"),
                                     message: error.localizedDescription, in: window)
                }
            }
        }
    }

    /// The card's or the title page's menu, built as it opens from what the title is now: request or its state, Open in
    /// Crucible, the Trakt watchlist, Open on Trakt, the trailer, Copy Link, and Not Interested where the screen offers it.
    static func menu(for item: DiscoveryItem, api: APIClient, from screen: ScreenView, availability: DiscoveryAvailability?,
                     at point: Point?, allowsNotInterested: Bool, onChange: (() -> Void)? = nil) {
        let api = api
        Task { [weak screen] in
            guard let screen else { return }
            let known = availability ?? DiscoveryAvailabilityBook.shared.cached(for: item) ?? .unknown
            let canWatchlist = TraktAccount.shared.isConnected && item.ids.trakt != nil
            let listed = canWatchlist ? await DiscoveryStore.shared.watchlistContains(item) : false
            guard !Task.isCancelled, let window = screen.window else { return }
            var items: [MenuView.Item] = []
            if known.ratingKey != nil {
                items.append(.init(id: "open", title: DiscoveryCopy.openInCrucible, symbol: "play.circle"))
            } else {
                items.append(.init(id: "request", title: requestTitle(known), symbol: requestSymbol(known)))
            }
            if canWatchlist {
                items.append(.init(id: "watchlist", title: listed ? removeWatchlistTitle : DiscoveryCopy.addToTraktWatchlist,
                                   symbol: listed ? "bookmark.fill" : "bookmark", isChecked: listed))
            }
            items.append(.init(id: "trakt", title: DiscoveryCopy.openOnTrakt, symbol: "link"))
            if item.trailer?.isEmpty == false {
                items.append(.init(id: "trailer", title: DiscoveryCopy.trailer, symbol: "play.rectangle"))
            }
            items.append(.init(id: "copy", title: DiscoveryCopy.share, symbol: "square.and.arrow.up"))
            if allowsNotInterested {
                items.append(.init(id: "notInterested", title: DiscoveryCopy.notInterested, symbol: "eye.slash", isDestructive: true))
            }
            let frame = window.focusedView?.frameInWindow ?? screen.frameInWindow
            let anchor = Rect(x: point?.x ?? frame.minX, y: point?.y ?? frame.maxY, width: 1, height: 1)
            let menu = MenuView(title: item.title, items: items, anchor: anchor)
            menu.onSelect = { [weak screen] choice in
                guard let screen else { return }
                switch choice.id {
                case "open": open(item, api: api, from: screen, availability: known)
                case "request": request(item, api: api, from: screen)
                case "watchlist": toggleWatchlist(item, api: api, from: screen) { _ in onChange?() }
                case "trakt": openOnTrakt(item)
                case "trailer": trailer(item)
                case "copy": copyLink(item, from: screen)
                case "notInterested": notInterested(item, api: api, from: screen, after: onChange)
                default: break
                }
            }
            menu.present(in: window)
        }
    }

    private static var removeWatchlistTitle: String {
        String(localized: "Remove from Trakt Watchlist", comment: "Action that takes a Discover title off the viewer's Trakt watchlist")
    }

    /// What the request action says for a title's state: Request when Seerr can be asked, the state's own words otherwise.
    nonisolated static func requestTitle(_ availability: DiscoveryAvailability) -> String {
        switch availability {
        case .onServer: return DiscoveryCopy.openInCrucible
        case .notAvailable, .unknown: return SeerrCopy.request
        case .inSeerr(.notRequested): return SeerrCopy.request
        case .inSeerr(let state): return SeerrCopy.label(state)
        }
    }

    /// The symbol that says where a title stands, shared by the cards' menu and the title page's primary action.
    nonisolated static func requestSymbol(_ availability: DiscoveryAvailability) -> Symbol {
        switch availability {
        case .onServer: return "play.circle"
        case .unknown, .notAvailable: return "plus"
        case .inSeerr(let state):
            switch state {
            case .notRequested: return "plus"
            case .pending: return "hourglass"
            case .approved: return "checkmark.circle"
            case .downloading: return "arrow.down.circle"
            case .partiallyAvailable: return "circle.lefthalf.filled"
            case .available: return "play.circle"
            case .declined: return "xmark.circle"
            case .failed: return "exclamationmark.triangle"
            case .blocklisted: return "nosign"
            }
        }
    }
}
