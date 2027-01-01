import Foundation

/// A channel made from the viewer's own library. It says only what belongs on the channel; what airs when is worked out from
/// that and the clock (`LibraryChannelSchedule`), so every device shows the same programme and nothing has to keep it going.
package struct LibraryChannel: Hashable, Codable, Sendable, Identifiable {
    package enum Reel: Hashable, Codable, Sendable {
        /// Every film of one library.
        case films(section: String)
        /// The films of ten years, by the year they begin with.
        case decade(Int)
        case filmGenre(String)
        case showGenre(String)
        /// One show, in the order of its episodes.
        case show(ratingKey: String)
        /// What a collection holds.
        case collection(ratingKey: String)
    }

    package let reel: Reel
    package let title: String

    package init(reel: Reel, title: String) {
        self.reel = reel
        self.title = title
    }

    /// The channel's name within its server, the same on every device.
    package var id: String {
        switch reel {
        case .films(let section): "films.\(section)"
        case .decade(let year): "decade.\(year)"
        case .filmGenre(let genre): "filmgenre.\(genre.lowercased())"
        case .showGenre(let genre): "showgenre.\(genre.lowercased())"
        case .show(let key): "show.\(key)"
        case .collection(let key): "collection.\(key)"
        }
    }
}

/// What a channel made from the library wears where other channels carry their logo.
package enum LibraryChannelMark: Hashable, Sendable {
    case symbol(String)
    /// Short lettering, as a decade's.
    case text(String)
}

extension LibraryChannel {
    package var mark: LibraryChannelMark {
        switch reel {
        case .films: .symbol("film")
        case .decade(let year): .text(LibraryChannelCopy.decade(year))
        case .filmGenre: .symbol("popcorn")
        case .showGenre: .symbol("sparkles.tv")
        case .show: .symbol("tv")
        case .collection: .symbol("rectangle.stack")
        }
    }

    /// The mark as a symbol, for a place too small for lettering or one that has the channel's name beside it.
    package var symbol: String {
        guard case .symbol(let name) = mark else { return "film" }
        return name
    }

    /// Where the server keeps the show's own lettering, which not every show has.
    package var logoPath: String? {
        guard case .show(let key) = reel else { return nil }
        return "/library/metadata/\(key)/clearLogo"
    }
}

/// What a channel needs to know of a title in the library.
package struct LibraryChannelTitle: Sendable, Equatable {
    package let ratingKey: String
    package let section: String
    package let kind: LibraryGridKind
    package let title: String
    /// How long a film runs, or one of a show's episodes usually does, in seconds.
    package let length: Double
    package let year: Int?
    package let genres: [String]
    package let contentRating: String?
    package let rating: Double
    /// A show's episodes, and how many of them the viewer has seen.
    package let episodes: Int
    package let seenEpisodes: Int

    package init(ratingKey: String, section: String, kind: LibraryGridKind, title: String, length: Double, year: Int? = nil, genres: [String] = [],
                 contentRating: String? = nil, rating: Double = 0, episodes: Int = 0, seenEpisodes: Int = 0) {
        self.ratingKey = ratingKey
        self.section = section
        self.kind = kind
        self.title = title
        self.length = length
        self.year = year
        self.genres = genres
        self.contentRating = contentRating
        self.rating = rating
        self.episodes = episodes
        self.seenEpisodes = seenEpisodes
    }

    init?(_ item: PlexMetadata, section: String, kind: LibraryGridKind) {
        guard let key = item.ratingKey else { return nil }
        self.init(ratingKey: key, section: section, kind: kind, title: item.title, length: Double(item.duration ?? 0) / 1000, year: item.year,
                  genres: (item.Genre ?? []).map(\.tag), contentRating: item.contentRating, rating: item.audienceRating ?? item.rating ?? 0,
                  episodes: item.leafCount ?? 0, seenEpisodes: item.viewedLeafCount ?? 0)
    }
}

/// Which channels a library is enough for.
package enum LibraryChannelPicker {
    /// The fewest films a channel is made of: a day and more without seeing one again.
    package static let fewestFilms = 12
    /// The fewest episodes a show's channel is made of.
    package static let fewestEpisodes = 20
    private static let fewestShows = 3
    private static let filmGenres = 8
    private static let showGenres = 5
    private static let decades = 6
    private static let shows = 20

    /// The channels of a library, in the order the guide lists them: its film libraries whole, the decades, the kinds of film,
    /// the kinds of show, then the shows themselves. Of shows, those the viewer has watched come before the best rated. The
    /// decades and kinds are made of the libraries an agent matches: a library of fights or home videos is a channel of its
    /// own and no part of 2020s Movies.
    package static func channels(libraries: [(section: LibrarySection, titles: [LibraryChannelTitle])]) -> [LibraryChannel] {
        let films = matchedFilms(libraries)
        let series = libraries.flatMap { $0.section.kind == .show ? $0.titles : [] }.filter { $0.episodes > 0 }
        var channels: [LibraryChannel] = []
        for library in libraries where library.section.kind == .movie && playable(library.titles).count >= fewestFilms {
            channels.append(LibraryChannel(reel: .films(section: library.section.id), title: library.section.title))
        }
        channels += largest(films.compactMap { film in film.year.map { $0 / 10 * 10 } }, atLeast: fewestFilms, limit: decades)
            .sorted().map { LibraryChannel(reel: .decade($0), title: LibraryChannelCopy.films(ofDecade: $0)) }
        channels += largest(films.flatMap { Set($0.genres) }, atLeast: fewestFilms, limit: filmGenres)
            .sorted().map { LibraryChannel(reel: .filmGenre($0), title: LibraryChannelCopy.films(ofGenre: $0)) }
        channels += largest(series.flatMap { Set($0.genres) }, atLeast: fewestShows, limit: showGenres)
            .sorted().map { LibraryChannel(reel: .showGenre($0), title: LibraryChannelCopy.shows(ofGenre: $0)) }
        channels += series.filter { $0.episodes >= fewestEpisodes }
            .sorted { preference($0) > preference($1) }.prefix(shows)
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            .map { LibraryChannel(reel: .show(ratingKey: $0.ratingKey), title: $0.title) }
        return channels
    }

    /// The films a channel of a decade or a kind is made of.
    static func matchedFilms(_ libraries: [(section: LibrarySection, titles: [LibraryChannelTitle])]) -> [LibraryChannelTitle] {
        playable(libraries.flatMap { $0.section.kind == .movie && $0.section.matchesTitles ? $0.titles : [] })
    }

    /// The films that can be put on a timetable, each once however many libraries or versions hold it.
    static func playable(_ titles: [LibraryChannelTitle]) -> [LibraryChannelTitle] {
        var seen = Set<String>()
        return titles.filter { $0.length >= LibraryChannelSchedule.shortest && $0.length <= LibraryChannelSchedule.longest }
            .filter { seen.insert("\($0.title.lowercased())|\($0.year ?? 0)").inserted }
    }

    private static func preference(_ show: LibraryChannelTitle) -> (Int, Double, Int, String) {
        (show.seenEpisodes > 0 ? 1 : 0, show.rating, show.episodes, show.ratingKey)
    }

    /// The values that come up most, of those that come up often enough.
    private static func largest<Value: Hashable & Comparable>(_ values: [Value], atLeast fewest: Int, limit: Int) -> [Value] {
        let counts = Dictionary(values.map { ($0, 1) }, uniquingKeysWith: +).filter { $0.value >= fewest }
        return counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(limit).map(\.key)
    }
}

/// What the viewer changed about the channels their library gives: ones they made, ones they took away. Kept on the device, by
/// server.
package struct LibraryChannelChoices: Codable, Equatable, Sendable {
    package private(set) var made: [LibraryChannel] = []
    package private(set) var removed: [String] = []

    private static let storageKey = "liveTVLibraryChannels.v1"
    private static let limit = 100

    package init() {}

    package static func on(server: String, defaults: UserDefaults = .standard) -> LibraryChannelChoices {
        stored(defaults)[server] ?? LibraryChannelChoices()
    }

    package func save(server: String, defaults: UserDefaults = .standard) {
        var all = Self.stored(defaults)
        all[server] = made.isEmpty && removed.isEmpty ? nil : self
        defaults.set(try? JSONEncoder().encode(all), forKey: Self.storageKey)
        Task { @MainActor in NotificationCenter.default.post(name: .liveSourcesChanged, object: LiveChannelChoice.changed) }
    }

    /// Forgets every channel made and removed on every server.
    package static func forgetAll(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: storageKey)
    }

    private static func stored(_ defaults: UserDefaults) -> [String: LibraryChannelChoices] {
        defaults.data(forKey: storageKey).flatMap { try? JSONDecoder().decode([String: LibraryChannelChoices].self, from: $0) } ?? [:]
    }

    /// Puts `channel` in the guide, whether the library gives it by itself or not.
    package mutating func add(_ channel: LibraryChannel) {
        removed.removeAll { $0 == channel.id }
        made.removeAll { $0.id == channel.id }
        made.insert(channel, at: 0)
        made = Array(made.prefix(Self.limit))
    }

    package mutating func remove(_ channel: LibraryChannel) {
        made.removeAll { $0.id == channel.id }
        removed.removeAll { $0 == channel.id }
        removed.insert(channel.id, at: 0)
        removed = Array(removed.prefix(Self.limit))
    }

    /// Brings back every channel the viewer took away.
    package mutating func restore() {
        removed = []
    }

    /// The guide's channels: the ones the viewer made first, then what the library gives by itself without what they removed.
    package func applied(to channels: [LibraryChannel]) -> [LibraryChannel] {
        let own = Set(made.map(\.id)), gone = Set(removed)
        return made + channels.filter { !own.contains($0.id) && !gone.contains($0.id) }
    }
}

/// The words of the channels made from the library, on every client.
package enum LibraryChannelCopy {
    package static let sourceTitle = String(localized: "Your Library", comment: "Live TV source: channels made from the viewer's own films and shows")
    package static let makeChannel = String(localized: "Make a Channel", comment: "Menu item on a show or a collection: adds a Live TV channel that plays it around the clock")
    package static let removeChannel = String(localized: "Remove Channel", comment: "Menu item that takes a channel made from the library out of the TV guide")
    package static let playFromStart = String(localized: "Watch from the Start", comment: "Live TV: plays the title a channel shows from its beginning, outside the channel")
    package static let playNow = String(localized: "Play Now", comment: "Live TV guide: plays a title from the viewer's library that airs later, right away")
    package static let goToTitle = String(localized: "Go to Title", comment: "Live TV guide: opens the page of the film or show that airs")
    package static let setting = String(localized: "Channels from Your Library", comment: "Setting that shows or hides the Live TV channels made from the viewer's own films and shows")
    package static let settingFooter = String(localized: "Your shows, decades and genres as channels that are always on. Watching one changes nothing in what you’ve watched.",
                                              comment: "Footer under the setting for channels made from the viewer's own library")
    package static let restore = String(localized: "Bring Back Removed Channels", comment: "Settings button that returns every library channel the viewer removed from the TV guide")

    package static func added(_ title: String) -> String {
        String(localized: "\(title) is on Live TV now", comment: "Message after a channel was made from a show or a collection, with its name")
    }

    /// A decade as its channel's mark: 80s, 00s.
    static func decade(_ year: Int) -> String {
        let digits = String(String(year).suffix(2))
        return String(localized: "\(digits)s", comment: "Mark of a TV channel that shows films of one decade: its last two digits, e.g. 80s, 00s")
    }

    static func films(ofDecade year: Int) -> String {
        String(localized: "\(String(year))s Movies", comment: "Name of a TV channel that shows films of one decade, e.g. 1980s Movies")
    }

    static func films(ofGenre genre: String) -> String {
        String(localized: "\(genre) Movies", comment: "Name of a TV channel that shows films of one genre; the genre comes from the server, e.g. Comedy Movies")
    }

    static func shows(ofGenre genre: String) -> String {
        String(localized: "\(genre) Shows", comment: "Name of a TV channel that shows series of one genre; the genre comes from the server, e.g. Comedy Shows")
    }
}
