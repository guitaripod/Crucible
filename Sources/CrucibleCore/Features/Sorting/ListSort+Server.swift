import Foundation

/// The orders the Plex server can list a library in, and the names it has for them.
extension ListSort {
    private static let serverNames: [ListSortField: String] = [
        .title: "titleSort", .year: "year", .releaseDate: "originallyAvailableAt", .latestEpisode: "episode.addedAt", .dateAdded: "addedAt",
        .lastWatched: "lastViewedAt", .rating: "rating", .audienceRating: "audienceRating", .userRating: "userRating",
        .progress: "viewOffset", .plays: "viewCount", .duration: "duration", .unwatched: "unviewedLeafCount",
        .resolution: "mediaHeight", .bitrate: "mediaBitrate",
    ]

    /// The `sort` a section request takes, such as `addedAt:desc`; nil for an order only a list on the device has.
    package var serverKey: String? {
        Self.serverNames[field].map { "\($0):\(ascending ? "asc" : "desc")" }
    }

    package init?(serverKey: String) {
        let parts = serverKey.split(separator: ":", maxSplits: 1).map(String.init)
        guard let name = parts.first, let field = Self.serverNames.first(where: { $0.value == name })?.key else { return nil }
        self.init(field, ascending: parts.count < 2 || parts[1] != "desc")
    }

    /// Whether the server would list `first` before `second`. It counts a title without a value as the lowest, which is what
    /// merging two sections it has sorted has to follow.
    package func serverPlaces<Item: ListSortable>(_ first: Item, before second: Item) -> Bool {
        switch (first.sortValue(field), second.sortValue(field)) {
        case let (left?, right?): return ascending ? left < right : right < left
        case (nil, _?): return ascending
        case (_?, nil): return !ascending
        case (nil, nil): return false
        }
    }
}
