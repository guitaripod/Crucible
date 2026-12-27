import Foundation

package enum LibraryGridKind: Sendable {
    case movie, show

    package init?(sectionType: String?) {
        switch sectionType {
        case "movie": self = .movie
        case "show": self = .show
        default: return nil
        }
    }

    package var defaultTitle: String {
        switch self {
        case .movie: return String(localized: "Movies", comment: "Media type: films, as a plural")
        case .show: return String(localized: "TV Shows")
        }
    }

    /// The sort options, with the rating sorts named after where the library's ratings come from and an audience-rating sort
    /// when the library has one.
    package func sortOptions(sources: LibraryRatingSources.Sources) -> [LibrarySortOption] {
        sortFields.flatMap { field -> [LibrarySortOption] in
            guard field == .rating else { return [LibrarySortOption(field, title: title(of: field))] }
            var ratings = [LibrarySortOption(.rating, title: sources.critic?.sortTitle ?? field.title, source: sources.critic)]
            if let audience = sources.audience, audience != sources.critic {
                ratings.append(LibrarySortOption(.audienceRating, title: audience.sortTitle, source: audience))
            }
            return ratings
        }
    }

    package var sortOptions: [LibrarySortOption] { sortOptions(sources: .init()) }

    /// What the server can list this kind of library by.
    private var sortFields: [ListSortField] {
        switch self {
        case .movie:
            return [.forYou, .title, .year, .releaseDate, .dateAdded, .lastWatched, .rating, .userRating, .duration, .progress, .plays, .resolution, .bitrate]
        case .show:
            return [.forYou, .title, .year, .releaseDate, .latestEpisode, .dateAdded, .lastWatched, .rating, .userRating, .unwatched]
        }
    }

    private func title(of field: ListSortField) -> String {
        self == .show && field == .title ? String(localized: "Name", comment: "Sort option: by name") : field.title
    }

    package var placeholderIcon: String {
        switch self {
        case .movie: return "film"
        case .show: return "tv"
        }
    }

    package var emptyTitle: String {
        switch self {
        case .movie: return String(localized: "No Movies")
        case .show: return String(localized: "No Shows")
        }
    }

    package var logName: String {
        switch self {
        case .movie: return "MovieGrid"
        case .show: return "ShowGrid"
        }
    }

    /// A show library's history rail collapses to one card per series; a movie library's keys on the film.
    package var groupsHistoryByShow: Bool { self == .show }
}

package struct LibrarySortOption: Equatable, Sendable {
    package let field: ListSortField
    /// The server's name for the order a first choice of the field gives, such as `year:desc`, or `forYou`, which it has none for.
    package let key: String
    package let title: String
    /// The rating source a rating sort follows, so the menu can show its mark.
    package let source: RatingSource?

    package init(_ field: ListSortField, title: String, source: RatingSource? = nil) {
        self.field = field
        key = field == .forYou ? LibraryGridOptions.forYou : ListSort(field).serverKey ?? LibraryGridOptions.titleAscending
        self.title = title
        self.source = source
    }
}

package struct LibraryGenre: Equatable, Sendable {
    package let key: String
    package let title: String

    package init(key: String, title: String) {
        self.key = key
        self.title = title
    }
}

package enum LibraryWatchFilter: String, CaseIterable, Sendable {
    case all, unwatched, inProgress

    package var title: String {
        switch self {
        case .all: return String(localized: "All", comment: "Filter option that shows every item")
        case .unwatched: return String(localized: "Unwatched", comment: "Filter option that shows unwatched items")
        case .inProgress: return String(localized: "In Progress")
        }
    }

    package var symbol: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .unwatched: return "circle"
        case .inProgress: return "circle.lefthalf.filled"
        }
    }
}

/// Where a library grid keeps what the viewer chose for it, one entry per section.
package protocol LibraryOptionsStoring: Sendable {
    func options(forSection sectionId: String) -> LibraryGridOptions?
    func save(_ options: LibraryGridOptions, forSection sectionId: String)
}

/// Keeps each section's choices in `UserDefaults` as a flat string dictionary, so a key this build no longer knows is skipped
/// instead of failing the read.
package struct DefaultsLibraryOptionsStore: LibraryOptionsStoring, @unchecked Sendable {
    private let defaults: UserDefaults

    package init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    package func options(forSection sectionId: String) -> LibraryGridOptions? {
        (defaults.dictionary(forKey: Self.key(sectionId)) as? [String: String]).map(LibraryGridOptions.init(stored:))
    }

    package func save(_ options: LibraryGridOptions, forSection sectionId: String) {
        defaults.set(options.stored, forKey: Self.key(sectionId))
    }

    private static func key(_ sectionId: String) -> String { "library.options.\(sectionId)" }
}

extension LibraryGridOptions {
    private static let facetPrefix = "facet."

    /// Says a kept title sort was chosen. Builds that listed by title unless told otherwise kept that sort with every other
    /// choice, so without this it is not one.
    private static let titleWasChosen = "titleWasChosen"

    /// The options as strings, without the choices that are unset.
    package var stored: [String: String] {
        var values: [String: String] = ["sort": sort, "watch": watch.rawValue]
        if sort == Self.titleAscending { values[Self.titleWasChosen] = "yes" }
        if let genre { values["genre"] = genre }
        for (facet, key) in facets { values[Self.facetPrefix + facet.rawValue] = key }
        return values
    }

    package init(stored: [String: String]) {
        self.init()
        if let kept = stored["sort"], kept != Self.titleAscending || stored[Self.titleWasChosen] != nil { sort = kept }
        watch = stored["watch"].flatMap(LibraryWatchFilter.init) ?? .all
        genre = stored["genre"]
        for (name, key) in stored where name.hasPrefix(Self.facetPrefix) {
            if let facet = LibraryFacet(rawValue: String(name.dropFirst(Self.facetPrefix.count))) { facets[facet] = key }
        }
    }
}

/// The single source of truth for what a library grid shows; the chips row and the
/// navigation-bar options menu both read and write this value.
package struct LibraryGridOptions: Equatable, Sendable {
    package static let titleAscending = "titleSort:asc"
    package static let forYou = "forYou"

    /// The server's name for the order, or `forYou` for the one worked out on the device, which a library starts in.
    package var sort = forYou
    package var genre: String?
    package var facets: [LibraryFacet: String] = [:]
    package var watch: LibraryWatchFilter = .all

    package init() {}

    package var isFiltering: Bool { genre != nil || !facets.isEmpty || watch != .all }

    /// The A–Z index counts every item in the section, so it only lines up with the grid when the
    /// grid is the whole section sorted by title.
    package var allowsAlphabetJump: Bool { sort == Self.titleAscending && !isFiltering }

    package var isForYou: Bool { sort == Self.forYou }

    /// What narrows the library, as the server takes it; empty for the whole of it.
    package var filterItems: [URLQueryItem] {
        var items: [URLQueryItem] = []
        if let genre { items.append(URLQueryItem(name: "genre", value: genre)) }
        if watch == .unwatched { items.append(URLQueryItem(name: "unwatched", value: "1")) }
        if watch == .inProgress { items.append(URLQueryItem(name: "inProgress", value: "1")) }
        return items + facets.sorted { $0.key.rawValue < $1.key.rawValue }.map { URLQueryItem(name: $0.key.queryName, value: $0.value) }
    }

    /// The request for a page the server sorts; For You asks for its titles by their ids instead (`ForYouListing`).
    package func endpoint(sectionId: String, start: Int, size: Int) -> PlexEndpoint {
        .sectionItems(
            sectionId: sectionId,
            sort: isForYou ? Self.titleAscending : sort,
            genre: genre,
            start: start,
            size: size,
            unwatched: watch == .unwatched,
            inProgress: watch == .inProgress,
            filters: Dictionary(uniqueKeysWithValues: facets.map { ($0.key.queryName, $0.value) })
        )
    }

    /// "All" clears every filter, so it is only lit when nothing narrows the grid; the other two
    /// toggle the server-side watch filter and leave a chosen genre in place.
    package func isChipSelected(_ filter: LibraryWatchFilter) -> Bool {
        filter == .all ? !isFiltering : watch == filter
    }

    package func selectingChip(_ filter: LibraryWatchFilter) -> LibraryGridOptions {
        var next = self
        next.watch = filter
        if filter == .all {
            next.genre = nil
            next.facets = [:]
        }
        return next
    }

    package func clearingFilters() -> LibraryGridOptions {
        var next = self
        next.genre = nil
        next.facets = [:]
        next.watch = .all
        return next
    }

    package func genreTitle(in genres: [LibraryGenre]) -> String {
        genres.first { $0.key == genre }?.title ?? String(localized: "Genre", comment: "Filter label for the genre menu")
    }

    /// The button label of a facet's menu: the chosen value, or the facet's own name while nothing is chosen.
    package func facetTitle(_ facet: LibraryFacet, in choices: [LibraryFacetChoice]) -> String {
        guard let key = facets[facet] else { return facet.title }
        return choices.first { $0.key == key }.map { facet.display($0.title) } ?? facet.title
    }

    /// The order as a field and a direction. One this build does not know, kept by a later one, reads as the title's.
    package var listSort: ListSort { isForYou ? ListSort(.forYou) : ListSort(serverKey: sort) ?? ListSort(.title) }

    package func sortTitle(for kind: LibraryGridKind, sources: LibraryRatingSources.Sources = .init()) -> String {
        let field = listSort.field
        return kind.sortOptions(sources: sources).first { $0.field == field }?.title ?? field.title
    }

    /// The Sort menu: every field with its own first direction, the chosen one with the direction it has, then both directions,
    /// which For You has none of.
    package func sortMenu(for kind: LibraryGridKind, sources: LibraryRatingSources.Sources = .init()) -> ListSortMenu {
        let current = listSort
        var options = kind.sortOptions(sources: sources)
        if !options.contains(where: { $0.field == current.field }) {
            options.append(LibrarySortOption(current.field, title: current.field.title))
        }
        return ListSortMenu(
            fields: options.map { option in
                let isSelected = option.field == current.field
                return .init(key: isSelected ? sort : option.key, title: option.title, isSelected: isSelected, source: option.source)
            },
            directions: isForYou ? [] : [current.field.startsAscending, !current.field.startsAscending].map { ascending in
                .init(
                    key: ListSort(current.field, ascending: ascending).serverKey ?? sort,
                    title: current.field.directionTitle(ascending: ascending),
                    isSelected: ascending == current.ascending
                )
            }
        )
    }
}
