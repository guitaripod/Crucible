import Foundation
import MidgarCore

/// The viewer's watchlist: titles saved to watch later. A Plex viewer's is kept on the account rather than on any one server; a server
/// with accounts of its own keeps one of its titles, its favourites.
package enum WatchlistService {
    private static let pageSize = 100

    /// Everything on the watchlist, newest first as the account lists it, then what the servers keep on theirs.
    package static func items(token: String) async throws -> [PlexMetadata] {
        async let kept = ServerFleet.current?.watchlists() ?? []
        let token = accountToken(token)
        guard !token.isEmpty else { return await kept }
        return together(try await accountItems(token), await kept)
    }

    static func together(_ account: [PlexMetadata], _ kept: [PlexMetadata]) -> [PlexMetadata] {
        let known = Set(account.compactMap { CommonTitle($0) })
        return account + kept.filter { CommonTitle($0).map(known.contains) != true }
    }

    private static func accountItems(_ token: String) async throws -> [PlexMetadata] {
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
        try await change(guid, listed: true, token: token)
        await WatchlistBook.shared.setListed(true, guid: guid)
        await announceChange(guid: guid, added: true)
    }

    package static func remove(guid: String, token: String) async throws {
        try await change(guid, listed: false, token: token)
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

    /// The plex.tv token whose watchlist a screen holding `token` reads and writes: the watchlist belongs to whoever is
    /// watching, and it lives behind their plex.tv token, not the token a shared server or a Home profile's server takes, which
    /// screens hold.
    package static func accountToken(_ token: String) -> String {
        ServerBootstrap.plexTVToken(or: token)
    }

    private static func change(_ guid: String, listed: Bool, token: String) async throws {
        do {
            if let key = ownKey(fromGuid: guid) {
                guard let fleet = ServerFleet.current else { throw APIError.noServerConfigured }
                return try await fleet.setListed(listed, key)
            }
            try await APIClient.plexTVRequestVoid(listed ? .addToWatchlist(guid: guid) : .removeFromWatchlist(guid: guid), token: accountToken(token))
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

    /// The name a title has on a server that keeps a watchlist itself: the last part of its `jellyfin://movie/<key>` guid.
    package static func ownKey(fromGuid guid: String) -> String? {
        guard guid.hasPrefix("jellyfin://") || guid.hasPrefix("emby://") else { return nil }
        return guid.split(separator: "/").last.map(String.init)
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
    package static let emptyText = String(localized: "Titles you add to your watchlist appear here.", comment: "Message of the watchlist when nothing is saved")
    package static let add = String(localized: "Add to Watchlist", comment: "Menu item that saves a title to the watchlist")
    package static let remove = String(localized: "Remove from Watchlist", comment: "Menu item that takes a title off the watchlist")
    package static let notInLibraryTitle = String(localized: "Not in Your Library", comment: "Title of the message shown when a watchlist title is not on the viewer's server")
    package static let notInLibraryText = String(localized: "This title is on your watchlist, but your server does not have it.", comment: "Message shown when a watchlist title is not on the viewer's server")
}

/// Which titles are on the watchlist, kept for a couple of minutes so every menu that opens does not ask the account again,
/// and corrected the moment a title goes on or comes off it. What is kept belongs to the account that asked: a Home profile
/// switch or a sign-in as someone else asks again rather than showing the last viewer's list.
package actor WatchlistBook {
    package static let shared = WatchlistBook()

    private var owner: String?
    private var guids: Set<String>?
    private var loadedAt = Date.distantPast
    private var loading: (owner: String, task: Task<Set<String>?, Never>)?
    /// Changes made while a read was on its way, laid over its answer, which the account may have given before them.
    private var edits: [String: Bool] = [:]
    private let lifetime: TimeInterval = 120
    private let load: @Sendable (String) async -> Set<String>?

    package init(load: @escaping @Sendable (String) async -> Set<String>? = WatchlistBook.listed(token:)) {
        self.load = load
    }

    /// Whether `guid` is on the watchlist; nil while the account cannot be reached.
    package func contains(_ guid: String, token: String) async -> Bool? {
        guard let guids = await all(token: token) else { return nil }
        return guids.contains(guid)
    }

    /// Every title on the watchlist, asked once while screens ask together and kept for `lifetime`.
    package func all(token: String) async -> Set<String>? {
        let account = WatchlistService.accountToken(token)
        let owner = account.isEmpty ? token : account
        adopt(owner)
        if let guids, Date().timeIntervalSince(loadedAt) < lifetime { return guids }
        let task: Task<Set<String>?, Never>
        if let loading, loading.owner == owner {
            task = loading.task
        } else {
            let load = load
            task = Task { await load(token) }
            loading = (owner, task)
            edits = [:]
        }
        let loaded = await task.value
        if loading?.task == task {
            loading = nil
            if let loaded, self.owner == owner {
                guids = applyingEdits(to: loaded)
                loadedAt = Date()
            }
            edits = [:]
        }
        guard self.owner == owner else { return loaded }
        return guids ?? loaded
    }

    /// What a change just made, so a menu opened next already knows.
    package func setListed(_ listed: Bool, guid: String) {
        if loading != nil { edits[guid] = listed }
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

    /// Forgets the list kept for another account.
    private func adopt(_ owner: String) {
        guard owner != self.owner else { return }
        self.owner = owner
        guids = nil
        loadedAt = .distantPast
        edits = [:]
    }

    private func applyingEdits(to loaded: Set<String>) -> Set<String> {
        var result = loaded
        for (guid, listed) in edits {
            if listed { result.insert(guid) } else { result.remove(guid) }
        }
        return result
    }

    /// The account's watchlist as guids, or nil when it cannot be read.
    @Sendable
    package static func listed(token: String) async -> Set<String>? {
        guard let items = try? await WatchlistService.items(token: token) else { return nil }
        return Set(items.compactMap(\.guid))
    }
}

extension Notification.Name {
    /// Posted on the main thread when the viewer put a title on their watchlist or took one off it.
    package static let watchlistChanged = Notification.Name("crucible.watchlistChanged")
}
