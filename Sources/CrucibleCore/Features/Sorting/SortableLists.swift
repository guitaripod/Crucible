import Foundation

/// Every list the app sorts on the device, each with its own remembered order.
extension SortableList {
    private static let titleFields: [ListSortField] = [
        .title, .show, .year, .releaseDate, .dateAdded, .lastWatched, .rating, .audienceRating, .userRating, .progress, .plays,
        .duration, .unwatched, .size, .resolution, .bitrate, .contentRating,
    ]

    private static func titles(scope: String, standard: Standard, without: Set<ListSortField> = []) -> SortableList {
        SortableList(scope: scope, fields: [.standard] + titleFields.filter { !without.contains($0) }, standard: standard)
    }

    package static let collections = SortableList(scope: "collections", fields: [.title, .itemCount, .dateAdded])

    package static func collection(_ ratingKey: String) -> SortableList {
        titles(scope: "collection.\(ratingKey)", standard: .named(String(localized: "Collection Order", comment: "Sort option: the order the collection itself keeps")))
    }

    package static let playlists = SortableList(
        scope: "playlists",
        fields: [.standard, .title, .itemCount, .duration, .dateAdded, .lastWatched, .plays]
    )

    package static func playlist(_ ratingKey: String) -> SortableList {
        titles(scope: "playlist.\(ratingKey)", standard: .named(String(localized: "Playlist Order", comment: "Sort option: the order the playlist itself keeps")))
    }

    package static let watchlist = titles(
        scope: "watchlist",
        standard: .newestFirst(ListSortField.dateAdded.title),
        without: [.dateAdded, .size, .resolution, .bitrate, .plays, .progress, .lastWatched, .unwatched]
    )

    /// A Home row opened in full. Recently Added and Continue Watching already come newest first, by the date they are named after.
    package static func homeRow(_ bucket: HomeBucket) -> SortableList {
        switch bucket {
        case .recentlyAdded:
            return titles(scope: "home.\(bucket.rawValue)", standard: .newestFirst(ListSortField.dateAdded.title), without: [.dateAdded])
        case .continueWatching:
            return titles(scope: "home.\(bucket.rawValue)", standard: .newestFirst(ListSortField.lastWatched.title), without: [.lastWatched])
        default:
            return titles(scope: "home.\(bucket.rawValue)", standard: .named(ListSortField.standard.title))
        }
    }

    package static func recentlyWatched(section: String) -> SortableList {
        titles(scope: "recentlyWatched.\(section)", standard: .newestFirst(ListSortField.lastWatched.title), without: [.lastWatched])
    }

    /// The titles of a folder; its sub-folders stay on top and follow a sort by title.
    package static func folders(section: String) -> SortableList {
        titles(scope: "folders.\(section)", standard: .named(String(localized: "Folder Order", comment: "Sort option: the order the server lists a folder in")))
    }

    /// A genre's titles, which the server sorts where they are read page by page, so only fields it can sort by are offered.
    package static let genre = SortableList(
        scope: "genre",
        fields: [.title, .year, .releaseDate, .dateAdded, .lastWatched, .rating, .audienceRating, .userRating, .duration]
    )

    package static let rateWatched = SortableList(
        scope: "rateWatched",
        fields: [.standard, .title],
        standard: .newestFirst(ListSortField.lastWatched.title)
    )

    package static let sharedList = SortableList(
        scope: "sharedList",
        fields: [.standard, .title, .year],
        standard: .named(String(localized: "List Order", comment: "Sort option: the order the list was made in"))
    )

    package static let downloads = SortableList(
        scope: "downloads",
        fields: [.title, .dateAdded, .year, .size, .duration, .progress, .itemCount]
    )

    package static let downloadedShow = SortableList(
        scope: "downloadedShow",
        fields: [.episode, .title, .dateAdded, .size, .duration, .progress]
    )

    package static let liveChannels = SortableList(
        scope: "liveChannels",
        fields: [.standard, .channel, .title],
        standard: .named(String(localized: "Guide Order", comment: "Sort option: the order the TV guide lists its channels in"))
    )

    package static let recordings = SortableList(scope: "recordings", fields: [.airDate, .title])

    package static let cleanup = SortableList(
        scope: "cleanup",
        fields: [.standard, .title, .year, .releaseDate, .dateAdded, .lastWatched, .plays, .duration, .size, .resolution, .bitrate]
    )

    package static let requests = SortableList(
        scope: "requests",
        fields: [.standard, .title, .year],
        standard: .newestFirst(String(localized: "Date Requested", comment: "Sort option: by when the title was asked for"))
    )

    package static let incompatibleTitles = SortableList(scope: "incompatibleTitles", fields: [.standard, .title], standard: .newestFirst(ListSortField.dateAdded.title))

    package static let titleRules = SortableList(
        scope: "titleRules",
        fields: [.standard, .title],
        standard: .newestFirst(String(localized: "Last Changed", comment: "Sort option: by when the title's playback rules were last changed"))
    )

    package static let filmography = SortableList(
        scope: "filmography",
        fields: [.standard, .title, .rating, .userRating],
        standard: .newestFirst(ListSortField.releaseDate.title)
    )

    /// The watch history, read page by page from the server, which lists it in either direction.
    package static let history = SortableList(
        scope: "history",
        fields: [.standard],
        standard: .newestFirst(ListSortField.lastWatched.title)
    )
}
