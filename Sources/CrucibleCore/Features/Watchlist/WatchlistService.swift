import Foundation
import MidgarCore

/// The viewer's Plex watchlist: titles saved to watch later, kept on the account rather than on any one server.
package enum WatchlistService {
    private static let pageSize = 100

    /// Everything on the watchlist, newest first as the account lists it.
    package static func items(token: String) async throws -> [PlexMetadata] {
        let token = plexTV(token)
        var all: [PlexMetadata] = []
        var start = 0
        while true {
            let response: PlexResponse = try await APIClient.plexTVRequest(.watchlist(start: start, size: pageSize), token: token)
            try Task.checkCancellation()
            let page = response.MediaContainer.Metadata ?? []
            all.append(contentsOf: page)
            start += page.count
            let total = response.MediaContainer.totalSize ?? response.MediaContainer.size ?? start
            guard !page.isEmpty, start < total else { return all }
        }
    }

    package static func add(guid: String, token: String) async throws {
        try await change(.addToWatchlist(guid: guid), token: token)
        await WatchlistBook.shared.setListed(true, guid: guid)
        await announceChange(guid: guid, added: true)
    }

    package static func remove(guid: String, token: String) async throws {
        try await change(.removeFromWatchlist(guid: guid), token: token)
        await WatchlistBook.shared.setListed(false, guid: guid)
        await announceChange(guid: guid, added: false)
    }

    /// Tells the screens that show what the watchlist holds, on the main thread, which title went on or came off it.
    @MainActor
    private static func announceChange(guid: String, added: Bool) {
        NotificationCenter.default.post(name: .watchlistChanged, object: nil, userInfo: [changedGuidKey: guid, changedAddedKey: added])
    }

    package static let changedGuidKey = "guid"
    package static let changedAddedKey = "added"

    /// The watchlist belongs to whoever is watching: a Home profile's lives behind its own plex.tv token, not the server token
    /// screens hold.
    private static func plexTV(_ token: String) -> String {
        HomeProfiles.activePlexTVToken ?? token
    }

    private static func change(_ endpoint: PlexEndpoint, token: String) async throws {
        do {
            try await APIClient.plexTVRequestVoid(endpoint, token: plexTV(token))
        } catch {
            MidgarLog.error("Watchlist change failed: \(error.localizedDescription)", category: .networking)
            throw error
        }
    }

    /// The key plex.tv knows a title by: the last part of its `plex://movie/<key>` guid.
    package static func discoverKey(fromGuid guid: String) -> String? {
        guard guid.hasPrefix("plex://") else { return nil }
        let parts = guid.dropFirst("plex://".count).split(separator: "/")
        guard parts.count >= 2, let last = parts.last else { return nil }
        return String(last)
    }

    package static func contains(guid: String?, in watchlist: [PlexMetadata]) -> Bool {
        guard let guid else { return false }
        return watchlist.contains { $0.guid == guid }
    }

    /// The title on the viewer's server that a watchlist entry is, found by guid in a search for its name, or nil when the server does not have it.
    package static func localMatch(for entry: PlexMetadata, api: APIClient) async throws -> PlexMetadata? {
        let container = try await api.requestContainer(.search(query: entry.title))
        return match(for: entry, among: (container.Hub ?? []).flatMap { $0.Metadata ?? [] })
    }

    /// The candidate with the entry's own guid, or else one of the same kind, name and year that a legacy or local agent
    /// matched and so carries no Plex guid to compare.
    static func match(for entry: PlexMetadata, among candidates: [PlexMetadata]) -> PlexMetadata? {
        let titles = candidates.filter { ["movie", "show"].contains($0.mediaType) }
        if let guid = entry.guid, let exact = titles.first(where: { $0.guid == guid }) { return exact }
        return titles.first {
            $0.guid?.hasPrefix("plex://") != true && $0.mediaType == entry.mediaType
                && $0.title.lowercased() == entry.title.lowercased() && $0.year == entry.year
        }
    }

    package static let title = String(localized: "Watchlist", comment: "Name of the list of titles saved to watch later")
    package static let emptyTitle = String(localized: "Your Watchlist Is Empty", comment: "Title of the watchlist when nothing is saved")
    package static let emptyText = String(localized: "Titles you add to your Plex watchlist appear here.", comment: "Message of the watchlist when nothing is saved")
    package static let add = String(localized: "Add to Watchlist", comment: "Menu item that saves a title to the Plex watchlist")
    package static let remove = String(localized: "Remove from Watchlist", comment: "Menu item that takes a title off the Plex watchlist")
    package static let notInLibraryTitle = String(localized: "Not in Your Library", comment: "Title of the message shown when a watchlist title is not on the viewer's server")
    package static let notInLibraryText = String(localized: "This title is on your watchlist, but your server does not have it.", comment: "Message shown when a watchlist title is not on the viewer's server")
}

/// Which titles are on the watchlist, kept for a couple of minutes so every menu that opens does not ask the account again,
/// and corrected the moment a title goes on or comes off it.
package actor WatchlistBook {
    package static let shared = WatchlistBook()

    private var guids: Set<String>?
    private var loadedAt = Date.distantPast
    private var loading: Task<Set<String>?, Never>?
    private let lifetime: TimeInterval = 120

    /// Whether `guid` is on the watchlist; nil while the account cannot be reached.
    package func contains(_ guid: String, token: String) async -> Bool? {
        guard let guids = await all(token: token) else { return nil }
        return guids.contains(guid)
    }

    /// Every title on the watchlist, asked once while screens ask together and kept for `lifetime`.
    package func all(token: String) async -> Set<String>? {
        if let guids, Date().timeIntervalSince(loadedAt) < lifetime { return guids }
        if let loading { return await loading.value }
        let task = Task<Set<String>?, Never> {
            let items = try? await WatchlistService.items(token: token)
            return items.map { Set($0.compactMap(\.guid)) }
        }
        loading = task
        let loaded = await task.value
        loading = nil
        if let loaded {
            guids = loaded
            loadedAt = Date()
        }
        return loaded ?? guids
    }

    /// What a change just made, so a menu opened next already knows.
    package func setListed(_ listed: Bool, guid: String) {
        guard var guids else { return }
        if listed {
            guids.insert(guid)
        } else {
            guids.remove(guid)
        }
        self.guids = guids
    }

    /// Drops what is kept, so the next menu asks the account again.
    package func invalidate() {
        guids = nil
        loadedAt = .distantPast
    }
}

extension Notification.Name {
    /// Posted on the main thread when the viewer put a title on their watchlist or took one off it.
    package static let watchlistChanged = Notification.Name("crucible.watchlistChanged")
}
