import Foundation

/// The words of the Discover tab: its shelves, its filters, the title page, a person's page, search, and the states that are
/// new to it. The words Trakt, Seerr and the watchlist already have a home for are used from there.
package enum DiscoveryCopy {
    // MARK: - Kinds

    package static let movie = String(localized: "Movie", comment: "Discover kind switch: one movie")
    package static let show = String(localized: "Show", comment: "Discover kind switch: one show")
    package static let movies = String(localized: "Movies", comment: "Discover kind switch: the movies")
    package static let shows = String(localized: "Shows", comment: "Discover kind switch: the shows")

    // MARK: - Shelves

    package static let recommendationsTitle = String(localized: "For You", comment: "Discover shelf of titles Trakt recommends to the viewer")
    package static let recommendationsSubtitle = String(localized: "From what you watch on Trakt", comment: "Subtitle of the For You shelf on Discover")
    package static let heroEyebrow = String(localized: "Trending on Trakt", comment: "Small heading over the featured title at the top of Discover")

    /// The shelf of titles related to one the viewer watched, named after it.
    package static func becauseYouWatched(_ title: String) -> String {
        String(localized: "Because You Watched \(title)", comment: "Heading over titles related to one the viewer watched, naming it")
    }

    package static func chartTitle(_ chart: DiscoveryChart) -> String {
        switch chart {
        case .trending: return String(localized: "Trending This Week", comment: "Discover shelf: what is trending on Trakt this week")
        case .popular: return String(localized: "Popular Now", comment: "Discover shelf: what is popular on Trakt")
        case .anticipated: return String(localized: "Most Anticipated", comment: "Discover shelf: what people are waiting for")
        case .hot: return String(localized: "The Hot List", comment: "Discover shelf: what is gaining heat on Trakt")
        case .boxOffice: return String(localized: "Box Office", comment: "Discover shelf: cinema takings this week")
        case .streaming: return String(localized: "Streaming This Week", comment: "Discover shelf: what is streamed most this week")
        case .watched: return String(localized: "Most Watched This Month", comment: "Discover shelf: what Trakt's viewers watched this month")
        case .played: return String(localized: "Most Played This Week", comment: "Discover shelf: the plays Trakt recorded this week")
        case .collected: return String(localized: "Most Collected", comment: "Discover shelf: what is saved to the most Trakt collections")
        case .favorited: return String(localized: "Most Favorited", comment: "Discover shelf: what Trakt's viewers favorited most this week")
        }
    }

    package static func chartSubtitle(_ chart: DiscoveryChart) -> String? {
        switch chart {
        case .trending: return String(localized: "What Trakt's viewers watch right now", comment: "Subtitle of the Trending This Week shelf")
        case .popular: return String(localized: "The titles people keep coming back to", comment: "Subtitle of the Popular Now shelf")
        case .anticipated: return String(localized: "What is not out yet, and already wanted", comment: "Subtitle of the Most Anticipated shelf")
        case .hot: return String(localized: "Heating up on Trakt right now", comment: "Subtitle of The Hot List shelf")
        case .boxOffice: return String(localized: "This week's cinema takings", comment: "Subtitle of the Box Office shelf")
        case .streaming: return String(localized: "Streamed most this week, with where each title moved", comment: "Subtitle of the Streaming This Week shelf")
        case .watched: return String(localized: "Where Trakt's viewers are this month", comment: "Subtitle of the Most Watched This Month shelf")
        case .played: return String(localized: "The plays Trakt recorded this week", comment: "Subtitle of the Most Played This Week shelf")
        case .collected: return String(localized: "Saved to the most Trakt collections", comment: "Subtitle of the Most Collected shelf")
        case .favorited: return String(localized: "Loved most this week on Trakt", comment: "Subtitle of the Most Favorited shelf")
        }
    }

    // MARK: - Cards

    package static func rank(_ rank: Int) -> String {
        "#\(rank)"
    }

    package static func movementUp(_ count: Int) -> String {
        String(localized: "Up \(count)", comment: "A title's rank movement on a chart, spoken aloud, e.g. Up 2")
    }

    package static func movementDown(_ count: Int) -> String {
        String(localized: "Down \(count)", comment: "A title's rank movement on a chart, spoken aloud, e.g. Down 1")
    }

    package static let movementFlat = String(localized: "No change", comment: "A title that kept its place on a chart")

    package static func rating(_ rating: Double?) -> String? {
        guard let rating, rating > 0 else { return nil }
        return "\(Int((rating * 10).rounded()))%"
    }

    package static func votes(_ count: Int) -> String {
        String(localized: "\(Formatters.compactCount(count)) votes", comment: "Number of votes under a score, e.g. 12K votes")
    }

    package static func watchers(_ count: Int) -> String {
        String(localized: "\(Formatters.compactCount(count)) watching", comment: "How many people are watching a title, e.g. 12K watching")
    }

    package static func plays(_ count: Int) -> String {
        String(localized: "\(Formatters.compactCount(count)) plays", comment: "How many plays a title has, e.g. 12K plays")
    }

    package static func lists(_ count: Int) -> String {
        String(localized: "\(Formatters.compactCount(count)) lists", comment: "How many Trakt lists hold a title, e.g. 12K lists")
    }

    package static func comments(_ count: Int) -> String {
        String(localized: "\(Formatters.compactCount(count)) comments", comment: "How many Trakt comments a title has, e.g. 12K comments")
    }

    // MARK: - Availability

    package static let inCrucible = String(localized: "In Crucible", comment: "Badge on a Discover title the viewer's library already has")
    package static let openInCrucible = String(localized: "Open in Crucible", comment: "Button and menu item that opens a Discover title already in the viewer's library in Crucible's own detail page")
    package static let partial = String(localized: "Partial", comment: "Badge on a Discover show the server has only some seasons of")

    /// What a card's availability badge says, or nil before it is known.
    package static func badge(_ availability: DiscoveryAvailability) -> String? {
        switch availability {
        case .unknown: return nil
        case .onServer: return inCrucible
        case .notAvailable: return nil
        case .inSeerr(.notRequested): return nil
        case .inSeerr(.pending): return String(localized: "Requested", comment: "Badge on a Discover title someone asked Seerr for, waiting for approval")
        case .inSeerr(.approved): return SeerrCopy.label(.approved)
        case .inSeerr(.downloading(let progress, _, let transfer)):
            if let transfer, transfer.phase != .moving { return SeerrCopy.label(.downloading(progress: progress, eta: nil, transfer: transfer)) }
            guard let progress else { return String(localized: "Downloading", comment: "Badge on a Discover title whose download size is not known yet") }
            return "\(Int((progress * 100).rounded()))%"
        case .inSeerr(.partiallyAvailable): return partial
        case .inSeerr(.available): return inCrucible
        case .inSeerr(let state): return SeerrCopy.label(state)
        }
    }

    // MARK: - Actions

    package static let notInterested = String(localized: "Not Interested", comment: "Menu item that hides a title from the viewer's For You shelf")
    package static let openOnTrakt = String(localized: "Open on Trakt", comment: "Menu item that opens a title's page on Trakt")
    package static let share = String(localized: "Share", comment: "Menu item that shares a title")
    package static let trailer = String(localized: "Trailer", comment: "Action that plays a title's trailer")
    package static let seeAll = String(localized: "See All", comment: "Button that opens a whole shelf of titles")
    package static let requestFailed = String(localized: "Couldn't Request", comment: "Title of the alert when asking Seerr for a title failed")

    package static let addToTraktWatchlist = String(localized: "Add to Trakt Watchlist", comment: "Switch in the request sheet that also saves the title to the Trakt watchlist")
    package static let traktWatchlistNote = String(localized: "When the request goes through, the title also joins your Trakt watchlist.", comment: "Explanation under the Add to Trakt Watchlist switch")
    package static let traktWatchlistAdded = String(localized: "Added to your Trakt watchlist", comment: "Confirmation after a title was saved to the Trakt watchlist")
    package static let traktWatchlistRemoved = String(localized: "Removed from your Trakt watchlist", comment: "Confirmation after a title left the Trakt watchlist")
    package static let noTraktWatchlist = String(localized: "Connect Trakt to keep a watchlist here.", comment: "Shown where the Trakt watchlist needs an account")

    // MARK: - Filters

    package static let filters = String(localized: "Filters", comment: "Button that opens the Discover filter sheet")
    package static let apply = String(localized: "Apply", comment: "Button that applies the chosen filters")
    package static let reset = String(localized: "Reset", comment: "Button that clears every filter")
    package static let any = String(localized: "Any", comment: "A filter left open")
    package static let genres = String(localized: "Genres", comment: "Filter section: genres")
    package static let allGenres = String(localized: "All", comment: "Genre chip that shows every genre")
    package static let decade = String(localized: "Decade", comment: "Filter section: the decade a title was released in")
    package static let minimumRating = String(localized: "Minimum Rating", comment: "Filter section: the lowest Trakt rating a title may have")
    package static let runtime = String(localized: "Runtime", comment: "Filter section and a title's length")
    package static let language = String(localized: "Language", comment: "Filter section: a title's language")
    package static let country = String(localized: "Country", comment: "Filter section and a title's country")
    package static let network = String(localized: "Network", comment: "Filter section and a show's network")
    package static let certification = String(localized: "Certification", comment: "A title's age rating, such as PG-13")

    package static func decadeTitle(_ decade: DiscoveryDecade) -> String {
        switch decade {
        case .any: return String(localized: "Any decade", comment: "Decade filter left open")
        case .twenties: return String(localized: "2020s", comment: "Decade filter: the 2020s")
        case .tens: return String(localized: "2010s", comment: "Decade filter: the 2010s")
        case .noughties: return String(localized: "2000s", comment: "Decade filter: the 2000s")
        case .nineties: return String(localized: "1990s", comment: "Decade filter: the 1990s")
        case .older: return String(localized: "Before 1990", comment: "Decade filter: before the 1990s")
        }
    }

    package static func runtimeTitle(_ runtime: DiscoveryRuntimeFilter) -> String {
        switch runtime {
        case .any: return String(localized: "Any length", comment: "Runtime filter left open")
        case .short: return String(localized: "Under 90 minutes", comment: "Runtime filter: short titles")
        case .standard: return String(localized: "90 to 120 minutes", comment: "Runtime filter: ordinary feature length")
        case .long: return String(localized: "Over 2 hours", comment: "Runtime filter: long titles")
        }
    }

    package static func ratingOptionTitle(_ value: Int) -> String {
        guard value > 0 else { return String(localized: "Any rating", comment: "Rating filter left open") }
        return String(localized: "\(value)% and up", comment: "Rating filter: the lowest Trakt rating, e.g. 70% and up")
    }

    // MARK: - Search

    package static let searchPlaceholder = String(localized: "Search Trakt", comment: "Placeholder of the Discover search field")
    package static let searchTitle = String(localized: "Search", comment: "Title of the Discover search screen")
    package static let both = String(localized: "Both", comment: "Search scope: movies and shows")
    package static let recentSearches = String(localized: "Recent Searches", comment: "Section title of the searches kept on the device")
    package static let clear = String(localized: "Clear", comment: "Button that clears the recent searches")
    package static let noResultsTitle = String(localized: "No Results", comment: "Title of the search screen when nothing was found")
    package static let searchHint = String(localized: "Search Trakt for a movie or a show.", comment: "Hint on the search screen before a query is typed")

    package static func noResultsText(_ query: String) -> String {
        String(localized: "Trakt found nothing for “\(query)”.", comment: "Search screen text when a query found nothing, naming it")
    }

    // MARK: - Title page

    package static let overview = String(localized: "Overview", comment: "Section title: what a title is about")
    package static let details = String(localized: "Details", comment: "Section title: a title's facts")
    package static let ratings = String(localized: "Ratings", comment: "Section title: the scores of every site for a title")
    package static let community = String(localized: "Community", comment: "Section title: what Trakt's members say about a title")
    package static let cast = String(localized: "Cast", comment: "Section title: the people in a title")
    package static let whereToWatch = String(localized: "Where to Watch", comment: "Section title: the services streaming a title")
    package static let relatedOnTrakt = String(localized: "Related on Trakt", comment: "Section title: titles Trakt relates")
    package static let firstAired = String(localized: "First Aired", comment: "A show's fact: when it first aired")
    package static let released = String(localized: "Released", comment: "A movie's fact: when it was released")
    package static let status = String(localized: "Status", comment: "A title's fact: whether it is out, returning or ended")
    package static let studios = String(localized: "Studios", comment: "Section title: the studios behind a title")
    package static let alsoKnownAs = String(localized: "Also Known As", comment: "Section title: a title's other names")
    package static let inYourLanguage = String(localized: "In Your Language", comment: "Section title: the title and overview in the viewer's language")
    package static let airs = String(localized: "Airs", comment: "A show's fact: the day and time it airs")
    package static let seasonCount = String(localized: "Seasons", comment: "A show's fact: how many seasons it has")
    package static let noCast = String(localized: "Trakt has no cast for this title.", comment: "Shown in the cast section when Trakt lists nobody")

    // MARK: - Person

    package static let biography = String(localized: "Biography", comment: "Section title: a person's life and work")
    package static let born = String(localized: "Born", comment: "A person's fact: when they were born")
    package static let birthplace = String(localized: "Born In", comment: "A person's fact: where they were born")
    package static let knownFor = String(localized: "Known For", comment: "Section title: the movies and shows a person is known for")

    // MARK: - States

    package static let emptyTitle = String(localized: "Nothing to Show", comment: "Discover feed title when the filters leave nothing")
    package static let emptyText = String(localized: "These filters leave nothing. Try another kind or fewer filters.", comment: "Discover feed text when the filters leave nothing")
    package static let offlineRefresh = String(localized: "Couldn't refresh. Showing the last feed.", comment: "Slim line over the last Discover feed when a refresh failed")
    package static let loadFailed = String(localized: "Discovery couldn't load.", comment: "Discover feed text when the first load failed and Trakt said nothing more useful")
    package static let connectTitle = String(localized: "Discover what to watch next", comment: "Headline of the Discover screen while Trakt is not connected")
    package static let connectStory = String(localized: "Trakt's charts, scores and your own history, one tap from a request.", comment: "Story under the Discover headline while Trakt is not connected")

    /// The strip under the media switch naming how many of the viewer's requests are on their way.
    package static func requestsOnTheirWay(_ count: Int) -> String {
        count == 1
            ? String(localized: "1 request on its way", comment: "Discover strip when one Seerr request is pending")
            : String(localized: "\(count) requests on their way", comment: "Discover strip naming how many Seerr requests are pending")
    }
}
