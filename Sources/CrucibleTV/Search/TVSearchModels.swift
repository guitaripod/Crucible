import CrucibleCore

enum TVSearchSection: Hashable {
    case scopes, recent, browse, recentlyAdded, looking, topResult, found, similar, movies, shows, episodes, elsewhere

    var title: String? {
        switch self {
        case .scopes, .topResult, .looking: return nil
        case .found: return SearchSection.found.title
        case .similar: return SearchSection.similar.title
        case .recent: return String(localized: "Recent Searches")
        case .browse: return String(localized: "Browse Genres")
        case .recentlyAdded: return String(localized: "Recently Added")
        case .movies: return String(localized: "Movies")
        case .shows: return String(localized: "Shows")
        case .episodes: return String(localized: "Episodes")
        case .elsewhere: return SeerrCopy.notConnectedTitle
        }
    }
}

enum TVSearchItem: Hashable {
    case scope(SearchScope)
    case recent(String)
    case clearRecents
    case genre(SearchGenre)
    case recentlyAdded(PlexMetadata)
    case top(PlexMetadata)
    case movie(PlexMetadata)
    case show(PlexMetadata)
    case episode(PlexMetadata)
    case elsewhere(SeerrSearchHit)
    case looking(show: String?)
    case offer(SceneOffer)
    case found(FoundTitle)
    case similar(PlexMetadata)

    var metadata: PlexMetadata? {
        switch self {
        case .scope, .recent, .clearRecents, .genre, .elsewhere, .looking, .offer: return nil
        case .found(let title): return title.item
        case .recentlyAdded(let item), .top(let item), .movie(let item), .show(let item), .episode(let item), .similar(let item): return item
        }
    }

    var isSearchResult: Bool {
        switch self {
        case .top, .movie, .show, .episode, .elsewhere, .found, .similar: return true
        case .scope, .recent, .clearRecents, .genre, .recentlyAdded, .looking, .offer: return false
        }
    }
}
