import Foundation

/// What a list can be put in order by. Every list offers the ones its titles differ in.
package enum ListSortField: String, CaseIterable, Sendable {
    /// The order the list came in, which each list names itself: a playlist's own order, the newest first.
    case standard
    /// What the viewer is most likely to want next, learned from what they watch (`ForYouRanker`). Only a library has it.
    case forYou
    case title
    case show
    case episode
    case channel
    case airDate
    case year
    case releaseDate
    case latestEpisode
    case dateAdded
    case lastWatched
    case rating
    case audienceRating
    case userRating
    case popularity
    case progress
    case plays
    case duration
    case itemCount
    case unwatched
    case size
    case resolution
    case bitrate
    case contentRating

    package var title: String {
        switch self {
        case .standard: return String(localized: "Default Order", comment: "Sort option: the order the list came in")
        case .forYou: return String(localized: "For You", comment: "Discover shelf of titles Trakt recommends to the viewer")
        case .title: return String(localized: "Title", comment: "Sort option: by title")
        case .show: return String(localized: "Show")
        case .episode: return String(localized: "Episode")
        case .channel: return String(localized: "Channel Number", comment: "Sort option: by the number of the TV channel")
        case .airDate: return String(localized: "Air Date", comment: "Sort option: by when a recording airs")
        case .year: return String(localized: "Year", comment: "Sort option: by release year")
        case .releaseDate: return String(localized: "Release Date", comment: "Sort option: by the date the title came out")
        case .latestEpisode: return String(localized: "Latest Episode", comment: "Sort option: by when a show's newest episode was added")
        case .dateAdded: return String(localized: "Date Added", comment: "Sort option: by when the title was added")
        case .lastWatched: return String(localized: "Last Watched", comment: "Sort option: by when the viewer last watched it")
        case .rating: return String(localized: "Rating", comment: "Sort option: by rating")
        case .audienceRating: return String(localized: "Audience Rating", comment: "Sort option: by audience rating")
        case .userRating: return UserRatingCopy.title
        case .popularity: return String(localized: "Popularity", comment: "Sort option: by how many people watch or vote for it")
        case .progress: return String(localized: "Progress", comment: "Sort option: by how much of the title has been watched")
        case .plays: return String(localized: "Plays")
        case .duration: return String(localized: "Duration", comment: "Sort option: by how long the title runs")
        case .itemCount: return String(localized: "Number of Titles", comment: "Sort option: by how many titles a collection or playlist holds")
        case .unwatched: return String(localized: "Unwatched Episodes", comment: "Sort option: by how many episodes are left to watch")
        case .size: return String(localized: "Size")
        case .resolution: return String(localized: "Resolution")
        case .bitrate: return String(localized: "Bitrate")
        case .contentRating: return String(localized: "Age Rating", comment: "Sort option: by the age the title is rated for")
        }
    }

    /// The direction a first choice of this field takes: names from A and numbers in order, everything else the most first.
    package var startsAscending: Bool {
        switch self {
        case .standard, .title, .show, .episode, .channel, .airDate, .contentRating: return true
        default: return false
        }
    }

    /// The name of one direction in the words that fit the field, so a menu says Newest First and never Descending.
    package func directionTitle(ascending: Bool) -> String {
        switch self {
        case .forYou:
            return ""
        case .title, .show:
            return ascending
                ? String(localized: "A to Z", comment: "Sort direction for names")
                : String(localized: "Z to A", comment: "Sort direction for names, backwards")
        case .year, .releaseDate, .latestEpisode, .dateAdded, .lastWatched:
            return ascending
                ? String(localized: "Oldest First", comment: "Sort direction for dates")
                : String(localized: "Newest First", comment: "Sort direction for dates")
        case .airDate:
            return ascending
                ? String(localized: "Soonest First", comment: "Sort direction for when recordings air")
                : String(localized: "Latest First", comment: "Sort direction for when recordings air")
        case .duration:
            return ascending
                ? String(localized: "Shortest First", comment: "Sort direction for running times")
                : String(localized: "Longest First", comment: "Sort direction for running times")
        case .size:
            return ascending
                ? String(localized: "Smallest First", comment: "Sort direction for file sizes")
                : String(localized: "Largest First", comment: "Sort direction for file sizes")
        case .standard, .episode, .channel:
            return ascending
                ? String(localized: "In Order", comment: "Sort direction: the list's own order, first to last")
                : String(localized: "Reversed", comment: "Sort direction: the list's own order, last to first")
        case .rating, .audienceRating, .userRating, .resolution, .bitrate, .contentRating:
            return ascending
                ? String(localized: "Lowest First", comment: "Sort direction for ratings and other numbers")
                : String(localized: "Highest First", comment: "Sort direction for ratings and other numbers")
        case .popularity, .progress, .plays, .itemCount, .unwatched:
            return ascending
                ? String(localized: "Least First", comment: "Sort direction for counts, such as how often something was watched")
                : String(localized: "Most First", comment: "Sort direction for counts, such as how often something was watched")
        }
    }
}

package enum ListSortValue: Comparable, Sendable {
    case number(Double)
    case text(String)

    package static func < (lhs: ListSortValue, rhs: ListSortValue) -> Bool {
        switch (lhs, rhs) {
        case let (.number(first), .number(second)): return first < second
        case let (.text(first), .text(second)): return first.localizedStandardCompare(second) == .orderedAscending
        case (.number, .text): return true
        case (.text, .number): return false
        }
    }

    package static func date(_ date: Date?) -> ListSortValue? {
        date.map { .number($0.timeIntervalSince1970) }
    }

    package static func count(_ count: Int?) -> ListSortValue? {
        count.map { .number(Double($0)) }
    }

    package static func name(_ name: String?) -> ListSortValue? {
        guard let name, !name.isEmpty else { return nil }
        return .text(name)
    }
}

/// Something a list can put in order. A field it has nothing for returns nil and lands behind everything that has.
package protocol ListSortable {
    func sortValue(_ field: ListSortField) -> ListSortValue?
}

/// A field and its direction, kept as `field:asc` or `field:desc`.
package struct ListSort: Hashable, Sendable {
    package let field: ListSortField
    package let ascending: Bool

    package init(_ field: ListSortField, ascending: Bool? = nil) {
        self.field = field
        self.ascending = ascending ?? field.startsAscending
    }

    package init?(key: String) {
        let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let field = ListSortField(rawValue: parts[0]), ["asc", "desc"].contains(parts[1]) else { return nil }
        self.init(field, ascending: parts[1] == "asc")
    }

    package var key: String { "\(field.rawValue):\(ascending ? "asc" : "desc")" }

    /// `items` in this order. Titles that are equal keep the order they came in, a show's episodes stay in episode order, and
    /// what has no value goes last in either direction.
    package func sorted<Item: ListSortable>(_ items: [Item]) -> [Item] {
        guard field != .standard else { return ascending ? items : items.reversed() }
        let keyed = items.enumerated().map { offset, item in
            (offset: offset, item: item, value: item.sortValue(field), episode: field == .show ? item.sortValue(.episode) : nil)
        }
        return keyed.sorted { first, second in
            switch (first.value, second.value) {
            case let (left?, right?):
                if left < right { return ascending }
                if right < left { return !ascending }
                if let left = first.episode, let right = second.episode, left != right { return left < right }
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): break
            }
            return first.offset < second.offset
        }.map(\.item)
    }
}
