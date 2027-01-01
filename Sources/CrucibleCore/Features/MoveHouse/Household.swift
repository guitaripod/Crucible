import Foundation
#if canImport(os)
import os
#endif

/// A film, a show or an episode as one server has it, with what its viewer did with it there.
struct HouseTitle: Sendable, Equatable, Identifiable {
    enum Kind: String, Sendable { case film, show, episode }

    let id: String
    let kind: Kind
    /// The library it is in.
    let section: String
    let name: String
    /// What it is called where it was made, if that is another name.
    let original: String?
    let year: Int?
    /// What the sites that know the title call it, as in `imdb://tt0116282`.
    let sites: Set<String>
    /// The show an episode belongs to.
    let show: String?
    let season: Int?
    let number: Int?
    /// The last of the episodes in its file, when there is more than this one.
    let last: Int?
    /// The day an episode first aired, as in `2014-04-15`.
    let aired: String?
    /// What its files are called, by themselves and with the folder they are in. A server that was given the disks of another has the
    /// same ones.
    let files: Set<String>
    /// In milliseconds.
    let length: Int?
    var views = 0
    var viewedAt: Int?
    /// Where the viewer stopped, in milliseconds; 0 at the beginning.
    var place = 0
    var stars: Double?

    /// Whether the viewer did anything with it.
    var isTouched: Bool { views > 0 || place > 0 || stars != nil }

    init?(_ row: PlexMetadata, in section: String) {
        guard let id = row.ratingKey, let kind = Self.kind(row.type) else { return nil }
        self.id = id
        self.kind = kind
        self.section = section
        name = row.title
        original = row.originalTitle
        year = row.year ?? CommonTitle.year(in: row.title)
        sites = Self.sites(row)
        show = kind == .episode ? row.grandparentRatingKey : nil
        season = kind == .episode ? row.parentIndex : nil
        number = kind == .episode ? row.index : nil
        last = kind == .episode ? row.lastIndex.flatMap { $0 > row.index ?? .max ? $0 : nil } : nil
        aired = row.originallyAvailableAt
        files = Set((row.Media ?? []).flatMap { $0.Part ?? [] }.compactMap(\.file).flatMap(Self.names(ofFile:)))
        length = row.duration
        views = kind == .show ? 0 : row.viewCount ?? 0
        viewedAt = kind == .show ? nil : row.lastViewedAt
        place = kind == .show ? 0 : row.viewOffset ?? 0
        stars = row.userRating.flatMap { $0 > 0 ? $0 : nil }
    }

    /// Whether a site that knows both knows them as two.
    func isOther(than other: HouseTitle) -> Bool {
        func site(_ name: String) -> Substring { name.prefix { $0 != ":" } }
        return !Set(sites.map(site)).isDisjoint(with: other.sites.map(site)) && sites.isDisjoint(with: other.sites)
    }

    private static func kind(_ type: String?) -> Kind? {
        switch type {
        case "movie": .film
        case "show": .show
        case "episode": .episode
        default: nil
        }
    }

    /// The names of the file at `path`, which another system may write with other slashes, without its ending.
    private static func names(ofFile path: String) -> [String] {
        let parts = path.split { $0 == "/" || $0 == "\\" }.suffix(2).map { $0.lowercased() }
        guard let name = parts.last.map({ ($0 as NSString).deletingPathExtension }) else { return [] }
        return parts.count == 2 ? [name, "\(parts[0])/\(name)"] : [name]
    }

    private static func sites(_ row: PlexMetadata) -> Set<String> {
        let listed = (row.externalGuids ?? []).map(\.id).filter { guid in ["imdb://", "tmdb://", "tvdb://"].contains { guid.hasPrefix($0) } }
        return Set(listed.isEmpty ? [row.guid.flatMap(site)].compactMap(\.self) : listed)
    }

    /// The site in a guid of the agents Plex had before 2019 (`com.plexapp.agents.thetvdb://73141?lang=en`). On an episode that names
    /// the show and not the episode, so it says nothing there.
    private static func site(_ guid: String) -> String? {
        let agents = ["com.plexapp.agents.imdb://": "imdb://", "com.plexapp.agents.themoviedb://": "tmdb://", "com.plexapp.agents.thetvdb://": "tvdb://"]
        guard let agent = agents.first(where: { guid.hasPrefix($0.key) }) else { return nil }
        let name = guid.dropFirst(agent.key.count).prefix { $0 != "?" }
        return name.isEmpty || name.contains("/") ? nil : agent.value + name
    }
}

/// A playlist or a collection, and the titles in it in their order.
struct HouseList: Sendable, Equatable, Identifiable {
    enum Kind: String, Sendable { case playlist, collection }

    let id: String
    let kind: Kind
    let name: String
    /// The library a collection is in.
    var section: String?
    let titles: [String]
    /// Whether the server fills it by a rule.
    var isSmart = false
}

/// Everything a viewer has on one server.
struct Household: Sendable {
    var titles: [HouseTitle] = []
    var lists: [HouseList] = []
}

/// Reads a viewer's household from a server, asking as few questions as a server allows and never changing anything.
struct HouseReader: Sendable {
    private static let pageSize = 1000
    private static let atOnce = 4
    private static let showType = 2, episodeType = 4

    let api: APIClient
    let seat: ServerSeat

    private struct Page: Sendable {
        let section: String
        let type: Int?
        let start: Int
    }

    private struct Answer: Sendable {
        let titles: [HouseTitle]
        let total: Int
    }

    /// `told` hears how many titles have been read so far, and of how many known to be there.
    func household(lists kinds: Set<HouseList.Kind>, told: @escaping @Sendable (_ read: Int, _ all: Int) -> Void) async throws -> Household {
        let sections = try await sections()
        guard !sections.isEmpty else { throw MoveHouseError.silent }
        let firsts = sections.flatMap { section in
            (section.isFilms ? [nil] : [Self.showType, Self.episodeType]).map { Page(section: section.key, type: $0, start: 0) }
        }
        var count = 0
        let beginnings = try await Self.each(firsts, atOnce: Self.atOnce, { try await read($0) }) { answer in
            count += answer.titles.count
            told(count, count)
        }
        let all = max(count, beginnings.reduce(0) { $0 + $1.total })
        let rests = zip(firsts, beginnings).flatMap { first, answer in
            stride(from: Self.pageSize, to: answer.total, by: Self.pageSize).map { Page(section: first.section, type: first.type, start: $0) }
        }
        let others = try await Self.each(rests, atOnce: Self.atOnce, { try await read($0) }) { answer in
            count += answer.titles.count
            told(count, max(count, all))
        }
        let lists = try await (kinds.contains(.playlist) ? playlists() : []) + (kinds.contains(.collection) ? collections(in: sections.map(\.key)) : [])
        return Household(titles: (beginnings + others).flatMap(\.titles), lists: lists)
    }

    /// A library of films or shows.
    struct Section: Sendable {
        let key: String
        let isFilms: Bool
    }

    /// The libraries of films and shows, whoever asks for them.
    func sections() async throws -> [Section] {
        let all = try await api.requestContainer(.sections, of: seat).Directory ?? []
        return all.compactMap { section in
            guard let key = section.key, section.type == "movie" || section.type == "show" else { return nil }
            return Section(key: key, isFilms: section.type == "movie")
        }
    }

    private func read(_ page: Page) async throws -> Answer {
        let answer = try await api.requestContainer(.belongings(sectionId: page.section, type: page.type, start: page.start, size: Self.pageSize), of: seat)
        let rows = answer.Metadata ?? []
        return Answer(titles: rows.compactMap { HouseTitle($0, in: page.section) }, total: answer.totalSize ?? rows.count)
    }

    /// Two servers read at the same time. `told` hears how far it is, from 0 to 1, once that is known.
    static func both(_ one: Home, _ other: Home, lists: Set<HouseList.Kind>, api: APIClient, told: @escaping @Sendable (Double) -> Void) async throws -> (Household, Household) {
        let counts = OSAllocatedUnfairLock(initialState: [ServerSeat: (read: Int, all: Int)]())
        @Sendable func read(_ home: Home) async throws -> Household {
            try await HouseReader(api: api, seat: home.seat).household(lists: lists) { read, all in
                let known = counts.withLock { counts in
                    counts[home.seat] = (read, all)
                    return counts.count == 2 ? counts.values.reduce((0, 0)) { ($0.0 + $1.read, $0.1 + $1.all) } : (0, 0)
                }
                if known.1 > 0 { told(Double(known.0) / Double(known.1)) }
            }
        }
        async let here = read(one)
        async let there = read(other)
        return (try await here, try await there)
    }

    private func playlists() async throws -> [HouseList] {
        let all = try await api.requestContainer(.playlists, of: seat).Metadata ?? []
        return try await lists(all.map { ($0, nil) }, kind: .playlist) { .playlistItems(ratingKey: $0, start: $1, size: $2) }
    }

    private func collections(in sections: [String]) async throws -> [HouseList] {
        var found: [(row: PlexMetadata, section: String?)] = []
        var seen: Set<String> = []
        for section in sections {
            for row in try await rows({ .sectionCollections(sectionId: section, start: $0, size: $1) }) where seen.insert(row.ratingKey ?? "").inserted {
                found.append((row, section))
            }
        }
        return try await lists(found, kind: .collection) { .collectionItems(ratingKey: $0, start: $1, size: $2) }
    }

    private func lists(_ found: [(row: PlexMetadata, section: String?)], kind: HouseList.Kind, _ items: @escaping @Sendable (String, Int, Int) -> PlexEndpoint) async throws -> [HouseList] {
        try await Self.each(found, atOnce: Self.atOnce) { row, section -> HouseList? in
            guard let id = row.ratingKey else { return nil }
            let titles = row.isSmart ? [] : try await rows({ items(id, $0, $1) }).compactMap(\.ratingKey)
            return HouseList(id: id, kind: kind, name: row.title, section: section, titles: titles, isSmart: row.isSmart)
        }.compactMap(\.self)
    }

    private func rows(_ page: @Sendable (_ start: Int, _ size: Int) -> PlexEndpoint) async throws -> [PlexMetadata] {
        var all: [PlexMetadata] = []
        while true {
            let answer = try await api.requestContainer(page(all.count, Self.pageSize), of: seat)
            let rows = answer.Metadata ?? []
            all += rows
            guard !rows.isEmpty, all.count < answer.totalSize ?? 0 else { return all }
        }
    }

    /// The answers to `questions` in their order, asked no more than `atOnce` at a time. `took` hears each as it comes.
    static func each<Question: Sendable, Answer: Sendable>(
        _ questions: [Question], atOnce: Int, _ ask: @escaping @Sendable (Question) async throws -> Answer, took: (Answer) throws -> Void = { _ in }
    ) async throws -> [Answer] {
        try await withThrowingTaskGroup(of: (Int, Answer).self) { group in
            var waiting = questions.enumerated().makeIterator()
            func next() {
                guard let (place, question) = waiting.next() else { return }
                group.addTask { (place, try await ask(question)) }
            }
            for _ in 0..<atOnce { next() }
            var answers: [(Int, Answer)] = []
            while let answer = try await group.next() {
                try took(answer.1)
                answers.append(answer)
                next()
            }
            return answers.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }
}

/// Why a move cannot begin or go on.
package enum MoveHouseError: Error, Equatable {
    /// A server did not say what it has.
    case silent
    /// The new server stopped taking what it was given.
    case stopped
}
