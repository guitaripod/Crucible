import Foundation

extension ForYouTitle {
    /// A title of the library's listing. Cast and director count alike as people, and a year stands for its decade.
    package init?(_ item: PlexMetadata, kind: LibraryGridKind) {
        guard !item.id.isEmpty else { return nil }
        self.init(
            id: item.id,
            name: item.titleSort ?? item.title,
            traits: [
                .genre: item.Genre?.map(\.tag) ?? [],
                .person: (item.Director?.map(\.tag) ?? []) + (item.Role?.compactMap(\.tag) ?? []),
                .collection: item.collectionNames,
                .studio: item.studio.map { [$0] } ?? [],
                .era: item.year.map { [String($0 / 10)] } ?? [],
            ],
            ratings: [item.rating, item.audienceRating].compactMap { $0 }.filter { $0 > 0 },
            stars: item.userRating.flatMap { $0 > 0 ? $0 : nil },
            addedAt: item.addedAt.map(TimeInterval.init),
            releasedAt: Self.day(item.originallyAvailableAt),
            plays: item.viewCount ?? 0,
            lastPlayedAt: item.lastViewedAt.map(TimeInterval.init),
            progress: kind == .show ? item.watchedShare ?? 0 : Self.place(in: item),
            episodes: kind == .show ? item.leafCount ?? 0 : nil
        )
    }

    private static func place(in film: PlexMetadata) -> Double {
        guard let place = film.viewOffset, let duration = film.duration, duration > 0 else { return 0 }
        return min(Double(place) / Double(duration), 1)
    }

    /// `2021-10-22` as seconds, to within a day or two, which is all a release's age needs.
    static func day(_ date: String?) -> TimeInterval? {
        guard let parts = date?.split(separator: "-").compactMap({ Double($0) }), let year = parts.first else { return nil }
        let month = parts.count > 1 ? parts[1] : 1, day = parts.count > 2 ? parts[2] : 1
        return ((year - 1970) * 365.2425 + (month - 1) * 30.44 + day - 1) * ForYouTaste.day
    }
}

extension ForYouPlay {
    /// A row of the server's history: the film, or the show an episode belongs to.
    package init?(_ row: PlexHistoryEntry, kind: LibraryGridKind) {
        guard let id = kind == .show ? row.grandparentRatingKey : row.ratingKey, let at = row.viewedAt else { return nil }
        self.init(id: id, at: TimeInterval(at))
    }
}
