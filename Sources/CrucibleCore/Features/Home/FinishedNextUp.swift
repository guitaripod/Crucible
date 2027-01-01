import Foundation

/// The server keeps a title in Continue Watching while it holds a position for it, even one the viewer already finished:
/// an episode marked watched whose old position the server kept, or one that played to the end while the server missed the
/// last report. Crucible does not resume either, so Home would list the finished episode itself as up next. Each one gives
/// way to the show's next unwatched episode, or leaves when the show has none left; a finished film leaves.
package enum FinishedNextUp {
    package typealias FetchLeaves = @Sendable (_ showRatingKey: String) async throws -> [PlexMetadata]

    /// Whether the server lists `item` only for a position Crucible would not resume from.
    package static func isFinishedLeftover(_ item: PlexMetadata) -> Bool {
        guard ["episode", "movie"].contains(item.mediaType), (item.viewOffset ?? 0) > 0 else { return false }
        return !item.isResumable
    }

    /// The first unwatched episode after `item` in episode order, staying out of the specials unless `item` is one.
    package static func next(after item: PlexMetadata, in episodes: [PlexMetadata]) -> PlexMetadata? {
        let inSpecials = (item.parentIndex ?? 1) == 0
        let ordered = EpisodeOrder.sorted(episodes.filter { $0.mediaType == "episode" && (inSpecials || ($0.parentIndex ?? 1) > 0) })
        guard let index = ordered.firstIndex(where: { $0.id == item.id }) else { return nil }
        return ordered[(index + 1)...].first { !$0.isWatched }
    }

    /// `/hubs` with every finished leftover in Continue Watching and On Deck replaced by what comes after it, unless the
    /// row lists that already. A show whose
    /// episodes cannot be read keeps its card as the server sent it.
    package static func applied(to container: PlexMediaContainer, fetchLeaves: @escaping FetchLeaves) async -> PlexMediaContainer {
        guard var hubs = container.Hub else { return container }
        let leaves = await fetchLeavesConcurrently(in: hubs, fetchLeaves: fetchLeaves)
        var changed = false
        for index in hubs.indices where isNextUpHub(hubs[index]) {
            guard let items = hubs[index].Metadata, items.contains(where: isFinishedLeftover) else { continue }
            var kept: [PlexMetadata] = []
            var listed = Set(items.filter { !isFinishedLeftover($0) }.map(\.id))
            for item in items {
                guard isFinishedLeftover(item) else {
                    kept.append(item)
                    continue
                }
                changed = true
                guard let replacement = successor(of: item, leaves: leaves) else { continue }
                if listed.insert(replacement.id).inserted { kept.append(replacement) }
            }
            hubs[index].Metadata = kept
        }
        guard changed else { return container }
        var adjusted = container
        adjusted.Hub = hubs
        return adjusted
    }

    private static func fetchLeavesConcurrently(in hubs: [PlexHub], fetchLeaves: @escaping FetchLeaves) async -> [String: [PlexMetadata]?] {
        var shows: [String] = []
        var seen = Set<String>()
        for hub in hubs where isNextUpHub(hub) {
            for item in hub.Metadata ?? [] where isFinishedLeftover(item) && item.mediaType == "episode" {
                if let show = item.grandparentRatingKey, seen.insert(show).inserted { shows.append(show) }
            }
        }
        guard !shows.isEmpty else { return [:] }
        return await withTaskGroup(of: (String, [PlexMetadata]?).self) { group in
            for show in shows { group.addTask { (show, try? await fetchLeaves(show)) } }
            var leaves: [String: [PlexMetadata]?] = [:]
            for await (show, episodes) in group { leaves[show] = episodes }
            return leaves
        }
    }

    private static func isNextUpHub(_ hub: PlexHub) -> Bool {
        let id = hub.hubIdentifier?.lowercased() ?? ""
        return id.contains("continue") || id.contains("inprogress") || id.contains("ondeck")
    }

    /// What `item` gives way to: nil for a film or a show with nothing left, `item` itself when the show cannot be read.
    private static func successor(of item: PlexMetadata, leaves: [String: [PlexMetadata]?]) -> PlexMetadata? {
        guard item.mediaType == "episode", let show = item.grandparentRatingKey else { return nil }
        guard let episodes = leaves[show] ?? nil, episodes.contains(where: { $0.id == item.id }) else { return item }
        return next(after: item, in: episodes)
    }
}
