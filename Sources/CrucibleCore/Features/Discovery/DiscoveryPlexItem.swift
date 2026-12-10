import Foundation

extension PlexMetadata {
    /// The Plex shape a discovery title is shown through, so the shared detail page can hold it in the same model as a
    /// server title. The name, year, words, genres and external ids come from Trakt; everything Plex alone has, its own
    /// artwork paths, its scores and watch state, its media parts and its people, stays empty.
    package static func discovery(_ item: DiscoveryItem) -> PlexMetadata {
        let guids = [
            item.ids.tmdb.map { "tmdb://\($0)" },
            item.ids.imdb.map { "imdb://\($0)" },
            item.ids.tvdb.map { "tvdb://\($0)" },
        ].compactMap { $0 }
        return PlexMetadata(
            ratingKey: "discover.\(item.id)",
            key: nil,
            type: item.kind.plexType,
            title: item.title,
            grandparentTitle: nil,
            grandparentRatingKey: nil,
            grandparentThumb: nil,
            grandparentArt: nil,
            parentTitle: nil,
            parentRatingKey: nil,
            parentThumb: nil,
            parentIndex: nil,
            index: nil,
            year: item.year,
            summary: item.overview,
            tagline: item.tagline,
            contentRating: item.certification,
            studio: item.network,
            rating: nil,
            audienceRating: nil,
            duration: item.runtime.map { $0 * 60_000 },
            viewOffset: nil,
            viewCount: nil,
            lastViewedAt: nil,
            viewedAt: nil,
            accountID: nil,
            deviceID: nil,
            addedAt: nil,
            originallyAvailableAt: nil,
            thumb: nil,
            art: nil,
            leafCount: nil,
            viewedLeafCount: nil,
            childCount: nil,
            librarySectionID: nil,
            librarySectionTitle: nil,
            Genre: item.displayGenres.map { PlexTag(tag: $0) },
            Role: nil,
            Director: nil,
            Writer: nil,
            Media: nil,
            Marker: nil,
            Related: nil,
            guid: nil,
            externalGuids: guids.isEmpty ? nil : guids.map { PlexGuid(id: $0) }
        )
    }
}
