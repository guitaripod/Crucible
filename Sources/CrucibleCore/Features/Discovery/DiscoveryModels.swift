import Foundation

/// Whether a discovery title is a movie or a show, the one switch the whole feature follows.
package enum DiscoveryKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case movie, show

    package var id: String { rawValue }

    package var seerrKind: SeerrMediaKind { self == .movie ? .movie : .tv }

    package var plexType: String { rawValue }

    package var singularTitle: String { self == .movie ? DiscoveryCopy.movie : DiscoveryCopy.show }

    package var pluralTitle: String { self == .movie ? DiscoveryCopy.movies : DiscoveryCopy.shows }

    /// The path segment Trakt names this kind by, as in `/movies/trending`.
    var pathComponent: String { self == .movie ? "movies" : "shows" }

    /// The path segment search and lookup endpoints take, where a show is `show`, not `shows`.
    var searchComponent: String { rawValue }
}

/// A movie or a show as Trakt describes it with `extended=full,images`: the title, its ids, its facts, its artwork and its
/// score. The kind is not in Trakt's JSON for a title, so it comes from the wrapper that named it or from the endpoint asked.
package struct DiscoveryItem: Decodable, Hashable, Sendable, Identifiable {
    package var kind: DiscoveryKind
    package var ids: TraktIDs
    package var title: String
    package var year: Int?
    package var overview: String?
    package var tagline: String?
    /// How long it runs, in minutes.
    package var runtime: Int?
    package var certification: String?
    package var country: String?
    package var language: String?
    package var status: String?
    package var network: String?
    package var genres: [String]
    package var rating: Double?
    package var votes: Int?
    package var commentCount: Int?
    package var firstAired: Date?
    package var released: Date?
    package var airsDay: String?
    package var airsTime: String?
    package var posterURL: URL?
    package var backdropURL: URL?
    package var logoURL: URL?
    package var thumbURL: URL?
    package var homepage: URL?
    /// Trakt's own YouTube slug for the trailer.
    package var trailer: String?

    package init(
        kind: DiscoveryKind,
        ids: TraktIDs = TraktIDs(),
        title: String,
        year: Int? = nil,
        overview: String? = nil,
        tagline: String? = nil,
        runtime: Int? = nil,
        certification: String? = nil,
        country: String? = nil,
        language: String? = nil,
        status: String? = nil,
        network: String? = nil,
        genres: [String] = [],
        rating: Double? = nil,
        votes: Int? = nil,
        commentCount: Int? = nil,
        firstAired: Date? = nil,
        released: Date? = nil,
        airsDay: String? = nil,
        airsTime: String? = nil,
        posterURL: URL? = nil,
        backdropURL: URL? = nil,
        logoURL: URL? = nil,
        thumbURL: URL? = nil,
        homepage: URL? = nil,
        trailer: String? = nil
    ) {
        self.kind = kind
        self.ids = ids
        self.title = title
        self.year = year
        self.overview = overview
        self.tagline = tagline
        self.runtime = runtime
        self.certification = certification
        self.country = country
        self.language = language
        self.status = status
        self.network = network
        self.genres = genres
        self.rating = rating
        self.votes = votes
        self.commentCount = commentCount
        self.firstAired = firstAired
        self.released = released
        self.airsDay = airsDay
        self.airsTime = airsTime
        self.posterURL = posterURL
        self.backdropURL = backdropURL
        self.logoURL = logoURL
        self.thumbURL = thumbURL
        self.homepage = homepage
        self.trailer = trailer
    }

    /// The same title, named by the kind the endpoint asked for: Trakt's item JSON carries no kind of its own.
    package func withKind(_ kind: DiscoveryKind) -> DiscoveryItem {
        var copy = self
        copy.kind = kind
        return copy
    }

    package var id: String {
        let identifier = ids.trakt.map(String.init) ?? ids.slug ?? ids.tmdb.map(String.init) ?? ids.imdb ?? "\(title).\(year.map(String.init) ?? "")"
        return "\(kind.rawValue).\(identifier)"
    }

    package var seerrKind: SeerrMediaKind { kind.seerrKind }

    /// The path segment Trakt addresses this title by, with the id type Trakt needs when there is no Trakt id or slug.
    package var pathID: String {
        if let trakt = ids.trakt { return String(trakt) }
        if let slug = ids.slug { return slug }
        if let tmdb = ids.tmdb { return "tmdb:\(tmdb)" }
        if let imdb = ids.imdb { return "imdb:\(imdb)" }
        if let tvdb = ids.tvdb { return "tvdb:\(tvdb)" }
        return ""
    }

    /// The title's page on Trakt's website.
    package var webURL: URL {
        URL(string: "https://trakt.tv/\(kind.pathComponent)/\(ids.slug ?? pathID)") ?? URL(string: "https://trakt.tv")!
    }

    /// The title's genres as words, such as "Science Fiction" rather than Trakt's slug.
    package var displayGenres: [String] {
        genres.map { $0.replacingOccurrences(of: "-", with: " ").capitalized }
    }

    /// The line under a poster: year, a movie's length or a show's network, and the first genre.
    package var metaLine: String {
        [year.map(String.init), formatText, displayGenres.first].compactMap { $0 }.joined(separator: " · ")
    }

    /// What a meta line says between the year and the genre: a movie's length, or the network a show airs on, since a show's
    /// runtime is one episode's and reads as the length of a movie beside a year.
    package var formatText: String? {
        switch kind {
        case .movie: return runtimeText
        case .show: return network?.trimmedOrNil
        }
    }

    /// How long it runs, in the words a length is said in, such as "2 h 8 m".
    package var runtimeText: String? {
        guard let runtime, runtime > 0 else { return nil }
        return DetailFormat.runtime(TimeInterval(runtime * 60))
    }

    private enum CodingKeys: String, CodingKey {
        case title, year, ids, overview, tagline, runtime, certification, country, language, status, network, genres
        case rating, votes, released, homepage, trailer, type, images, airs
        case commentCount = "comment_count"
        case firstAired = "first_aired"
    }

    private struct Images: Decodable {
        let poster: DiscoveryImageFile?
        let fanart: DiscoveryImageFile?
        let logo: DiscoveryImageFile?
        let thumb: DiscoveryImageFile?
    }

    private struct Airs: Decodable {
        let day: String?
        let time: String?
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let firstAiredText = try? container.decodeIfPresent(String.self, forKey: .firstAired)
        let releasedText = try? container.decodeIfPresent(String.self, forKey: .released)
        let homepageText = try? container.decodeIfPresent(String.self, forKey: .homepage)
        kind = Self.kind(in: container, firstAired: firstAiredText)
        ids = (try? container.decodeIfPresent(TraktIDs.self, forKey: .ids)) ?? TraktIDs()
        title = (try? container.decodeIfPresent(String.self, forKey: .title)) ?? ""
        year = try? container.decodeIfPresent(Int.self, forKey: .year)
        overview = (try? container.decodeIfPresent(String.self, forKey: .overview))?.trimmedOrNil
        tagline = (try? container.decodeIfPresent(String.self, forKey: .tagline))?.trimmedOrNil
        runtime = try? container.decodeIfPresent(Int.self, forKey: .runtime)
        certification = (try? container.decodeIfPresent(String.self, forKey: .certification))?.trimmedOrNil
        country = try? container.decodeIfPresent(String.self, forKey: .country)
        language = try? container.decodeIfPresent(String.self, forKey: .language)
        status = (try? container.decodeIfPresent(String.self, forKey: .status))?.trimmedOrNil
        network = (try? container.decodeIfPresent(String.self, forKey: .network))?.trimmedOrNil
        genres = (try? container.decodeIfPresent([String].self, forKey: .genres)) ?? []
        rating = try? container.decodeIfPresent(Double.self, forKey: .rating)
        votes = try? container.decodeIfPresent(Int.self, forKey: .votes)
        commentCount = try? container.decodeIfPresent(Int.self, forKey: .commentCount)
        firstAired = TraktDate.parse(firstAiredText)
        released = DiscoveryDate.day(releasedText)
        let airs = try? container.decodeIfPresent(Airs.self, forKey: .airs)
        airsDay = airs?.day?.trimmedOrNil
        airsTime = airs?.time?.trimmedOrNil
        let images = try? container.decodeIfPresent(Images.self, forKey: .images)
        posterURL = images?.poster?.url
        backdropURL = images?.fanart?.url
        logoURL = images?.logo?.url
        thumbURL = images?.thumb?.url
        homepage = homepageText.flatMap(URL.init(string:))
        trailer = (try? container.decodeIfPresent(String.self, forKey: .trailer))?.trimmedOrNil
    }

    private static func kind(in container: KeyedDecodingContainer<CodingKeys>, firstAired: String?) -> DiscoveryKind {
        if let raw = try? container.decodeIfPresent(String.self, forKey: .type), let kind = DiscoveryKind(rawValue: raw) {
            return kind
        }
        return firstAired == nil ? .movie : .show
    }
}

/// What Trakt credits a person with on one kind of title (`/people/:id/movies` or `/shows`): the parts they played, then
/// the work they did behind the camera, directing and writing first. Trakt lists them newest first, announced titles
/// included, so `entries` puts what most people rated first: the work a person is known for.
package struct DiscoveryCredits: Decodable, Sendable {
    package let cast: [DiscoveryEntry]
    package let crew: [String: [DiscoveryEntry]]

    private static let leadingDepartments = ["directing", "writing", "created by", "production"]

    private enum CodingKeys: String, CodingKey {
        case cast, crew
    }

    package init(from decoder: Decoder) throws {
        if let list = try? decoder.singleValueContainer().decode([DiscoveryEntry].self) {
            cast = list
            crew = [:]
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        cast = try container.decodeIfPresent([DiscoveryEntry].self, forKey: .cast) ?? []
        crew = try container.decodeIfPresent([String: [DiscoveryEntry]].self, forKey: .crew) ?? [:]
    }

    /// Every credited title once, the most rated first; among titles rated alike, parts played come before each department,
    /// directing and writing ahead of the rest.
    package var entries: [DiscoveryEntry] {
        let departments = Self.leadingDepartments.filter { crew[$0] != nil } + crew.keys.filter { !Self.leadingDepartments.contains($0) }.sorted()
        var seen = Set<String>()
        let listed = (cast + departments.flatMap { crew[$0] ?? [] }).filter { seen.insert($0.id).inserted }
        return listed.enumerated().sorted { lhs, rhs in
            let left = lhs.element.item.votes ?? 0
            let right = rhs.element.item.votes ?? 0
            return left == right ? lhs.offset < rhs.offset : left > right
        }.map(\.element)
    }
}

/// One title of a chart, a search, a watchlist or a person's credits: the title with what Trakt says about its place and its
/// numbers. Trakt wraps it in its kind and the counts the chart adds, and search hits are read the same way.
package struct DiscoveryEntry: Decodable, Hashable, Sendable, Identifiable {
    package let item: DiscoveryItem
    package let rank: Int?
    package let delta: Int?
    package let watchers: Int?
    package let watcherCount: Int?
    package let playCount: Int?
    package let collectorCount: Int?
    package let listCount: Int?
    package let revenue: Int?

    package init(
        item: DiscoveryItem,
        rank: Int? = nil,
        delta: Int? = nil,
        watchers: Int? = nil,
        watcherCount: Int? = nil,
        playCount: Int? = nil,
        collectorCount: Int? = nil,
        listCount: Int? = nil,
        revenue: Int? = nil
    ) {
        self.item = item
        self.rank = rank
        self.delta = delta
        self.watchers = watchers
        self.watcherCount = watcherCount
        self.playCount = playCount
        self.collectorCount = collectorCount
        self.listCount = listCount
        self.revenue = revenue
    }

    package var id: String { item.id }

    private enum CodingKeys: String, CodingKey {
        case rank, delta, watchers, revenue, movie, show, type, score
        case watcherCount = "watcher_count"
        case playCount = "play_count"
        case collectorCount = "collector_count"
        case listCount = "list_count"
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.movie) {
            item = try container.decode(DiscoveryItem.self, forKey: .movie).withKind(.movie)
        } else if container.contains(.show) {
            item = try container.decode(DiscoveryItem.self, forKey: .show).withKind(.show)
        } else {
            item = try DiscoveryItem(from: decoder)
        }
        rank = try? container.decodeIfPresent(Int.self, forKey: .rank)
        delta = try? container.decodeIfPresent(Int.self, forKey: .delta)
        watchers = try? container.decodeIfPresent(Int.self, forKey: .watchers)
        watcherCount = try? container.decodeIfPresent(Int.self, forKey: .watcherCount)
        playCount = try? container.decodeIfPresent(Int.self, forKey: .playCount)
        collectorCount = try? container.decodeIfPresent(Int.self, forKey: .collectorCount)
        listCount = try? container.decodeIfPresent(Int.self, forKey: .listCount)
        revenue = try? container.decodeIfPresent(Int.self, forKey: .revenue)
    }
}

/// One of Trakt's charts, as the feed and the see-all screen name and page it.
package enum DiscoveryChart: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case trending, popular, anticipated, hot, boxOffice, streaming, watched, played, collected, favorited

    package var id: String { rawValue }

    /// Whether Trakt keeps this chart for `kind`; the box office is films only.
    package func supports(_ kind: DiscoveryKind) -> Bool {
        self != .boxOffice || kind == .movie
    }

    package var title: String { DiscoveryCopy.chartTitle(self) }

    package var subtitle: String? { DiscoveryCopy.chartSubtitle(self) }

    /// Whether the chart sends where each title moved since the last one, which a card draws beside its rank.
    package var showsRankMovement: Bool { self == .streaming }
}

/// One rail of the feed: the personal shelf, a chart, or what Trakt relates to a title the viewer watched.
package struct DiscoveryShelf: Identifiable, Hashable, Sendable {
    package enum Kind: Hashable, Sendable {
        case recommendations
        case chart(DiscoveryChart)
        case related(source: DiscoveryItem)
    }

    package let kind: Kind
    package let title: String
    package let subtitle: String?
    package let entries: [DiscoveryEntry]

    package init(kind: Kind, title: String, subtitle: String?, entries: [DiscoveryEntry]) {
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.entries = entries
    }

    package var id: String {
        switch kind {
        case .recommendations: return "recommendations"
        case .chart(let chart): return chart.rawValue
        case .related(let source): return "related.\(source.id)"
        }
    }
}

/// The finished feed of one kind: its shelves in their order, when it was built, and the title its hero shows.
package struct DiscoveryFeed: Sendable {
    package let kind: DiscoveryKind
    package let shelves: [DiscoveryShelf]
    package let generatedAt: Date

    package init(kind: DiscoveryKind, shelves: [DiscoveryShelf], generatedAt: Date = Date()) {
        self.kind = kind
        self.shelves = shelves
        self.generatedAt = generatedAt
    }

    package var hero: DiscoveryEntry? {
        let trending = shelves.first { shelf in
            if case .chart(.trending) = shelf.kind { return true }
            return false
        }
        return trending?.entries.first ?? shelves.first?.entries.first
    }

    package var isEmpty: Bool { shelves.isEmpty }

    /// The feed as Not Interested leaves it: `item` gone from the For You shelf, and the shelf itself gone once fewer than
    /// `minimum` titles are left to fill a rail. The charts keep the title, since hiding a recommendation does not touch them.
    package func dismissing(_ item: DiscoveryItem, minimum: Int = DiscoveryStore.shelfMinimum) -> DiscoveryFeed {
        let kept = shelves.compactMap { shelf -> DiscoveryShelf? in
            guard shelf.kind == .recommendations else { return shelf }
            let entries = shelf.entries.filter { $0.item.id != item.id }
            guard entries.count >= minimum else { return nil }
            return DiscoveryShelf(kind: shelf.kind, title: shelf.title, subtitle: shelf.subtitle, entries: entries)
        }
        return DiscoveryFeed(kind: kind, shelves: kept, generatedAt: generatedAt)
    }
}

/// One person in a title's cast, with the headshot Trakt carries for them.
package struct DiscoveryCastMember: Identifiable, Hashable, Sendable, Decodable {
    package let id: Int
    package let name: String
    package let character: String?
    package let headshotURL: URL?
    package let biography: String?

    package init(id: Int, name: String, character: String? = nil, headshotURL: URL? = nil, biography: String? = nil) {
        self.id = id
        self.name = name
        self.character = character
        self.headshotURL = headshotURL
        self.biography = biography
    }

    private enum CodingKeys: String, CodingKey {
        case character, person
    }

    private struct Person: Decodable {
        let name: String?
        let ids: TraktIDs?
        let biography: String?
        let images: Images?

        struct Images: Decodable { let headshot: DiscoveryImageFile? }
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let person = try? container.decodeIfPresent(Person.self, forKey: .person)
        id = person?.ids?.trakt ?? 0
        name = person?.name ?? ""
        character = (try? container.decodeIfPresent(String.self, forKey: .character))?.trimmedOrNil
        headshotURL = person?.images?.headshot?.url
        biography = person?.biography?.trimmedOrNil
    }
}

/// One trailer or clip Trakt has for a title.
package struct DiscoveryVideo: Identifiable, Hashable, Sendable, Decodable {
    package let id: String
    package let title: String
    package let url: URL
    package let site: String?
    package let kind: String?
    package let isOfficial: Bool

    package init(id: String, title: String, url: URL, site: String? = nil, kind: String? = nil, isOfficial: Bool = false) {
        self.id = id
        self.title = title
        self.url = url
        self.site = site
        self.kind = kind
        self.isOfficial = isOfficial
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, url, site, official
        case kind = "type"
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let link = try? container.decodeIfPresent(String.self, forKey: .url)
        guard let link, let url = URL(string: link) else {
            throw DecodingError.dataCorruptedError(forKey: .url, in: container, debugDescription: "Trakt video without a URL")
        }
        self.url = url
        title = (try? container.decodeIfPresent(String.self, forKey: .title)) ?? ""
        id = (try? container.decodeIfPresent(String.self, forKey: .id)) ?? link
        site = try? container.decodeIfPresent(String.self, forKey: .site)
        kind = try? container.decodeIfPresent(String.self, forKey: .kind)
        isOfficial = (try? container.decodeIfPresent(Bool.self, forKey: .official)) ?? false
    }
}

/// One service a title streams on, for the viewer's country, with where to watch it.
package struct DiscoveryWatch: Identifiable, Hashable, Sendable, Decodable {
    package let id: String
    package let source: String
    package let url: URL?
    package let logoURL: URL?

    package init(id: String, source: String, url: URL? = nil, logoURL: URL? = nil) {
        self.id = id
        self.source = source
        self.url = url
        self.logoURL = logoURL
    }

    private enum CodingKeys: String, CodingKey {
        case source, link
    }

    private struct Named: Decodable {
        let name: String?
        let web: String?
        let url: String?
        let logo: DiscoveryImageFile?

        private enum CodingKeys: String, CodingKey { case name, web, url, logo }

        init(from decoder: Decoder) throws {
            if let single = try? decoder.singleValueContainer(), let text = try? single.decode(String.self) {
                name = text
                web = nil
                url = nil
                logo = nil
                return
            }
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = try container.decodeIfPresent(String.self, forKey: .name)
            web = try container.decodeIfPresent(String.self, forKey: .web)
            url = try container.decodeIfPresent(String.self, forKey: .url)
            logo = try container.decodeIfPresent(DiscoveryImageFile.self, forKey: .logo)
        }
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let source = try? container.decodeIfPresent(Named.self, forKey: .source)
        let link = try? container.decodeIfPresent(Named.self, forKey: .link)
        let name = source?.name?.trimmedOrNil ?? ""
        self.source = name.isEmpty ? "Trakt" : name
        url = (link?.web ?? link?.url).flatMap(URL.init(string:))
        logoURL = source?.logo?.url
        id = "\(self.source).\(url?.absoluteString ?? "")"
    }
}

/// A person and their filmography, for the page a cast member opens.
package struct DiscoveryPerson: Sendable, Decodable {
    package let id: Int
    package let name: String
    package let biography: String?
    package let headshotURL: URL?
    package let birthday: Date?
    package let birthplace: String?
    package let movies: [DiscoveryItem]
    package let shows: [DiscoveryItem]

    package init(
        id: Int,
        name: String,
        biography: String? = nil,
        headshotURL: URL? = nil,
        birthday: Date? = nil,
        birthplace: String? = nil,
        movies: [DiscoveryItem] = [],
        shows: [DiscoveryItem] = []
    ) {
        self.id = id
        self.name = name
        self.biography = biography
        self.headshotURL = headshotURL
        self.birthday = birthday
        self.birthplace = birthplace
        self.movies = movies
        self.shows = shows
    }

    private enum CodingKeys: String, CodingKey {
        case name, ids, biography, birthday, birthplace, images
    }

    private struct Images: Decodable { let headshot: DiscoveryImageFile? }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? ""
        id = (try? container.decodeIfPresent(TraktIDs.self, forKey: .ids))?.trakt ?? 0
        biography = (try? container.decodeIfPresent(String.self, forKey: .biography))?.trimmedOrNil
        headshotURL = (try? container.decodeIfPresent(Images.self, forKey: .images))?.headshot?.url
        birthday = DiscoveryDate.day(try? container.decodeIfPresent(String.self, forKey: .birthday))
        birthplace = (try? container.decodeIfPresent(String.self, forKey: .birthplace))?.trimmedOrNil
        movies = []
        shows = []
    }

    /// The line under the person's name: "Born April 3, 1982 · Johannesburg, South Africa", or "Born In Johannesburg, South Africa"
    /// when Trakt knows only the place.
    package var bornLine: String? {
        guard let birthday else { return birthplace.map { "\(DiscoveryCopy.birthplace) \($0)" } }
        let born = "\(DiscoveryCopy.born) \(PersonDates.format(birthday))"
        return [born, birthplace].compactMap { $0 }.joined(separator: " · ")
    }

    /// The person with the filmography their credits endpoints answered.
    package func withCredits(movies: [DiscoveryItem], shows: [DiscoveryItem]) -> DiscoveryPerson {
        DiscoveryPerson(
            id: id, name: name, biography: biography, headshotURL: headshotURL, birthday: birthday,
            birthplace: birthplace, movies: movies, shows: shows
        )
    }
}

/// One of Trakt's image files: a full picture, sometimes a medium or square cut, and often with no scheme.
private struct DiscoveryImageFile: Decodable {
    let full: String?
    let medium: String?
    let thumb: String?

    private enum CodingKeys: String, CodingKey { case full, medium, thumb }

    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer() {
            if let text = try? single.decode(String.self) {
                full = text
                medium = nil
                thumb = nil
                return
            }
            if let list = try? single.decode([String].self) {
                full = list.last { $0.contains("/full/") } ?? list.last
                medium = nil
                thumb = nil
                return
            }
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        full = try? container.decodeIfPresent(String.self, forKey: .full)
        medium = try? container.decodeIfPresent(String.self, forKey: .medium)
        thumb = try? container.decodeIfPresent(String.self, forKey: .thumb)
    }

    var url: URL? { TraktImage.url(full ?? medium ?? thumb) }
}

/// A title's name, overview or tagline in one language, as Trakt's translations endpoint sends it.
package struct DiscoveryTranslation: Sendable, Decodable {
    package let language: String
    package let title: String?
    package let overview: String?
    package let tagline: String?

    package init(language: String, title: String? = nil, overview: String? = nil, tagline: String? = nil) {
        self.language = language
        self.title = title
        self.overview = overview
        self.tagline = tagline
    }

    private enum CodingKeys: String, CodingKey {
        case language, title, overview, tagline
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        language = (try? container.decodeIfPresent(String.self, forKey: .language))?.lowercased() ?? ""
        title = (try? container.decodeIfPresent(String.self, forKey: .title))?.trimmedOrNil
        overview = (try? container.decodeIfPresent(String.self, forKey: .overview))?.trimmedOrNil
        tagline = (try? container.decodeIfPresent(String.self, forKey: .tagline))?.trimmedOrNil
    }
}

/// A studio behind a title.
package struct DiscoveryStudio: Hashable, Sendable, Decodable {
    package let name: String
    package let country: String?

    package init(name: String, country: String? = nil) {
        self.name = name
        self.country = country
    }

    private enum CodingKeys: String, CodingKey { case name, country }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? container.decodeIfPresent(String.self, forKey: .name))?.trimmedOrNil ?? ""
        country = try? container.decodeIfPresent(String.self, forKey: .country)
    }
}

/// Another name a title is known by, and where it is used.
package struct DiscoveryAlias: Hashable, Sendable, Decodable {
    package let title: String
    package let country: String?
    package let language: String?

    package init(title: String, country: String? = nil, language: String? = nil) {
        self.title = title
        self.country = country
        self.language = language
    }

    private enum CodingKeys: String, CodingKey { case title, country, language }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = (try? container.decodeIfPresent(String.self, forKey: .title))?.trimmedOrNil ?? ""
        country = try? container.decodeIfPresent(String.self, forKey: .country)
        language = try? container.decodeIfPresent(String.self, forKey: .language)
    }
}

/// Everything a title's page shows, each part loaded beside the rest and left out when Trakt has nothing for it.
package struct DiscoveryDetail: Sendable {
    package var item: DiscoveryItem
    package var scores: [TraktScore]
    package var distribution: TraktRatingDistribution?
    package var stats: TraktTitleStats?
    package var sentiments: TraktSentiments?
    package var watching: [TraktUser]
    package var comments: [TraktComment]
    package var commentCount: Int
    package var cast: [DiscoveryCastMember]
    package var videos: [DiscoveryVideo]
    package var related: [DiscoveryItem]
    package var whereToWatch: [DiscoveryWatch]
    package var translation: DiscoveryTranslation?
    package var studios: [DiscoveryStudio]
    package var aliases: [DiscoveryAlias]
    package var subject: TraktCommunitySubject?

    package init(
        item: DiscoveryItem,
        scores: [TraktScore] = [],
        distribution: TraktRatingDistribution? = nil,
        stats: TraktTitleStats? = nil,
        sentiments: TraktSentiments? = nil,
        watching: [TraktUser] = [],
        comments: [TraktComment] = [],
        commentCount: Int = 0,
        cast: [DiscoveryCastMember] = [],
        videos: [DiscoveryVideo] = [],
        related: [DiscoveryItem] = [],
        whereToWatch: [DiscoveryWatch] = [],
        translation: DiscoveryTranslation? = nil,
        studios: [DiscoveryStudio] = [],
        aliases: [DiscoveryAlias] = [],
        subject: TraktCommunitySubject? = nil
    ) {
        self.item = item
        self.scores = scores
        self.distribution = distribution
        self.stats = stats
        self.sentiments = sentiments
        self.watching = watching
        self.comments = comments
        self.commentCount = commentCount
        self.cast = cast
        self.videos = videos
        self.related = related
        self.whereToWatch = whereToWatch
        self.translation = translation
        self.studios = studios
        self.aliases = aliases
        self.subject = subject
    }
}

/// One choice of a filter: a genre, a language, a country or a network, by the slug Trakt filters on.
package struct DiscoveryOption: Identifiable, Hashable, Codable, Sendable {
    package let slug: String
    package let name: String

    package init(slug: String, name: String) {
        self.slug = slug
        self.name = name
    }

    package var id: String { slug }

    private enum CodingKeys: String, CodingKey { case slug, name, code, ids }

    private struct IDs: Codable { let slug: String? }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let direct = try? container.decodeIfPresent(String.self, forKey: .slug)
        let code = try? container.decodeIfPresent(String.self, forKey: .code)
        let nested = (try? container.decodeIfPresent(IDs.self, forKey: .ids))?.slug
        let name = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? ""
        slug = direct ?? code ?? nested ?? name.lowercased()
        self.name = name.isEmpty ? slug : name
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(slug, forKey: .slug)
        try container.encode(name, forKey: .name)
    }
}

/// The choices a filter sheet offers for one kind, read once a day.
package struct DiscoveryOptions: Sendable {
    package var genres: [DiscoveryOption]
    package var languages: [DiscoveryOption]
    package var countries: [DiscoveryOption]
    package var networks: [DiscoveryOption]

    package init(
        genres: [DiscoveryOption] = [],
        languages: [DiscoveryOption] = [],
        countries: [DiscoveryOption] = [],
        networks: [DiscoveryOption] = []
    ) {
        self.genres = genres
        self.languages = languages
        self.countries = countries
        self.networks = networks
    }
}

/// The decades a filter narrows a feed to.
package enum DiscoveryDecade: String, CaseIterable, Codable, Sendable {
    case any, twenties, tens, noughties, nineties, older

    package var title: String { DiscoveryCopy.decadeTitle(self) }

    /// The years it covers; nil for any decade.
    package var years: ClosedRange<Int>? {
        switch self {
        case .any: return nil
        case .twenties: return 2020...2029
        case .tens: return 2010...2019
        case .noughties: return 2000...2009
        case .nineties: return 1990...1999
        case .older: return 1900...1989
        }
    }

    /// The years as Trakt's `years` query item writes them.
    var searchValue: String? {
        guard let years else { return nil }
        return "\(years.lowerBound)-\(years.upperBound)"
    }
}

/// How long a filter lets a title run.
package enum DiscoveryRuntimeFilter: String, CaseIterable, Codable, Sendable {
    case any, short, standard, long

    package var title: String { DiscoveryCopy.runtimeTitle(self) }

    /// The minutes it covers; nil for any length.
    package var range: ClosedRange<Int>? {
        switch self {
        case .any: return nil
        case .short: return 0...89
        case .standard: return 90...120
        case .long: return 120...600
        }
    }

    /// The range as Trakt's `runtime` query item writes it.
    var searchValue: String? {
        guard let range else { return nil }
        return "\(range.lowerBound)-\(range.upperBound)"
    }
}

/// What narrows the feed on the device and the search on Trakt: genres, a decade, a lowest score, a length and one language,
/// country and network each.
package struct DiscoveryFilters: Equatable, Codable, Sendable {
    package var genres: Set<String>
    package var decade: DiscoveryDecade
    /// The lowest Trakt score a title may have, from 0 to 100, where 0 leaves the filter open.
    package var minimumRating: Int
    package var runtime: DiscoveryRuntimeFilter
    package var language: String?
    package var country: String?
    package var network: String?

    package init(
        genres: Set<String> = [],
        decade: DiscoveryDecade = .any,
        minimumRating: Int = 0,
        runtime: DiscoveryRuntimeFilter = .any,
        language: String? = nil,
        country: String? = nil,
        network: String? = nil
    ) {
        self.genres = genres
        self.decade = decade
        self.minimumRating = minimumRating
        self.runtime = runtime
        self.language = language
        self.country = country
        self.network = network
    }

    /// The scores the rating filter offers.
    package static let ratingOptions: [Int] = [0, 50, 60, 70, 80, 90]

    /// The highest score a title can be filtered on.
    package static let maximumRating = 100

    /// Whether any filter narrows anything, which lights the filter button's dot.
    package var isActive: Bool {
        !genres.isEmpty || decade != .any || minimumRating > 0 || runtime != .any
            || language?.isEmpty == false || country?.isEmpty == false || network?.isEmpty == false
    }

    /// Whether `item` passes every filter, as the feed narrows its shelves on the device.
    package func matches(_ item: DiscoveryItem) -> Bool {
        matchesGenres(item) && matchesDecade(item) && matchesRating(item) && matchesRuntime(item)
            && matchesLanguage(item) && matchesCountry(item) && matchesNetwork(item)
    }

    /// The filter items Trakt takes on a search, beside its query.
    package func searchQueryItems() -> [URLQueryItem] {
        var items: [URLQueryItem] = []
        if !genres.isEmpty {
            items.append(URLQueryItem(name: "genres", value: genres.sorted().joined(separator: ",")))
        }
        if let years = decade.searchValue {
            items.append(URLQueryItem(name: "years", value: years))
        }
        if minimumRating > 0 {
            items.append(URLQueryItem(name: "ratings", value: "\(minimumRating)-100"))
        }
        if let range = runtime.searchValue {
            items.append(URLQueryItem(name: "runtime", value: range))
        }
        if let language = clean(language) { items.append(URLQueryItem(name: "languages", value: language)) }
        if let country = clean(country) { items.append(URLQueryItem(name: "countries", value: country)) }
        if let network = clean(network) { items.append(URLQueryItem(name: "networks", value: network)) }
        return items
    }

    private func matchesGenres(_ item: DiscoveryItem) -> Bool {
        guard !genres.isEmpty else { return true }
        let wanted = Set(genres.map { $0.lowercased() })
        return item.genres.contains { wanted.contains($0.lowercased()) }
    }

    private func matchesDecade(_ item: DiscoveryItem) -> Bool {
        guard let years = decade.years else { return true }
        guard let year = item.year else { return false }
        return years.contains(year)
    }

    private func matchesRating(_ item: DiscoveryItem) -> Bool {
        guard minimumRating > 0 else { return true }
        guard let rating = item.rating else { return false }
        return (rating * 10).rounded() >= Double(minimumRating)
    }

    private func matchesRuntime(_ item: DiscoveryItem) -> Bool {
        guard let range = runtime.range else { return true }
        guard let minutes = item.runtime else { return false }
        return range.contains(minutes)
    }

    private func matchesLanguage(_ item: DiscoveryItem) -> Bool {
        guard let language = clean(language) else { return true }
        return item.language?.lowercased() == language
    }

    private func matchesCountry(_ item: DiscoveryItem) -> Bool {
        guard let country = clean(country) else { return true }
        return item.country?.lowercased() == country
    }

    private func matchesNetwork(_ item: DiscoveryItem) -> Bool {
        guard let network = clean(network) else { return true }
        return item.network?.lowercased() == network
    }

    private func clean(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

/// The dates Trakt sends as a day alone, such as a release date or a birthday, which its timestamps do not cover. A day alone
/// starts at the reader's own midnight, so it reads as that day wherever they are.
package enum DiscoveryDate {
    package static func day(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        return TraktDate.parse(text) ?? PersonDates.date(text)
    }
}
