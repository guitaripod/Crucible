import Foundation
import MidgarCore

/// Two servers of one viewer, each of which is told what happened on the other.
struct StepPair: Hashable, Sendable {
    let one: Home
    let other: Home
    /// Who is watching on them. Two people with the same servers are two pairs.
    let viewer: String

    /// The same whichever of the two comes first.
    var name: String { ([one.id, other.id].sorted() + [viewer]).joined(separator: "-") }

    func opposite(_ home: Home) -> Home { home == one ? other : one }
}

/// Tells each of two servers what the viewer did on the other.
///
/// The first time both are read whole and each learns what the other knows. From then on only what was watched since the last time is
/// asked for, which is a small question for every library, and a title that moves while the app is open is carried over by itself. Of
/// two different words about a title the later one counts; only what the viewer does in the app takes anything back.
actor StepKeeper {
    private static let atOnce = 4
    private static let pageSize = 200
    private static let titlesAtOnce = 60
    private static let found = 200
    private static let films = 1, shows = 2, episodes = 4

    nonisolated let pair: StepPair
    private let api: APIClient
    private let shelf: StepShelf
    /// How long after each refusal a step is tried again.
    private let patience: [Duration]
    private var book: StepBook?
    private var libraries: [ServerSeat: [HouseReader.Section]] = [:]

    init(_ pair: StepPair, api: APIClient, shelf: StepShelf = StepShelf(), patience: [Duration] = [.seconds(1)]) {
        self.pair = pair
        self.api = api
        self.shelf = shelf
        self.patience = patience
        book = shelf.book(pair.name)
    }

    /// Brings both servers to where the other is. `told` hears how far it is the first time, when everything is read. Returns what was
    /// changed.
    func round(told: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Set<String> {
        guard book != nil else { return try await begin(told) }
        try await payDebts()
        return try await whole { keeper in
            async let here = keeper.watchedLately(on: keeper.pair.one)
            async let there = keeper.watchedLately(on: keeper.pair.other)
            let found = [keeper.pair.one: try await here, keeper.pair.other: try await there]
            return try await keeper.exchange(found, waiting: true)
        }
    }

    /// Something happened to the titles `ids`, on whichever of the two servers they are.
    func follow(_ ids: [String]) async throws -> Set<String> {
        guard book != nil else { return [] }
        return try await whole { keeper in
            var found: [Home: [HouseTitle]] = [:]
            for home in [keeper.pair.one, keeper.pair.other] {
                let own = ids.filter { ServerSeat.of($0) == home.seat }
                if !own.isEmpty { found[home] = try await keeper.titles(behind: own, on: home) }
            }
            return try await keeper.exchange(found, waiting: false)
        }
    }

    /// What `work` learns counts only when all of it was said: what a server did not take is found again the next time.
    private func whole(_ work: (isolated StepKeeper) async throws -> Set<String>) async throws -> Set<String> {
        let before = book
        do {
            let changed = try await work(self)
            keep()
            return changed
        } catch {
            book = before
            throw error
        }
    }

    /// Tells each server what was found on the other. `waiting` is what it did not have until now.
    private func exchange(_ found: [Home: [HouseTitle]], waiting: Bool) async throws -> Set<String> {
        let marks = book?.marks ?? [:]
        for (home, titles) in found { book?.marks[home.id, default: .init()].note(titles) }
        var changed: Set<String> = []
        for (home, titles) in found.sorted(by: { $0.key.seat < $1.key.seat }) {
            var news = titles.filter { marks[home.id]?.knows($0) != true }
            if waiting { news += try await read((book?.waiting(on: home.id) ?? []).map(home.seat.marked(id:)), on: home) }
            changed.formUnion(try await tell(pair.opposite(home), of: news, on: home, marks: marks))
        }
        return changed
    }

    /// The viewer did something in the app that the other server cannot find out by itself. What it does not hear now it hears next time.
    func pass(on deed: StepDeed, of ids: [String]) async throws {
        guard book != nil else { return }
        for id in ids {
            guard let home = [pair.one, pair.other].first(where: { $0.seat == ServerSeat.of(id) }) else { continue }
            book?.owe(deed, for: name(id, on: home))
        }
        keep()
        try await payDebts()
        keep()
    }

    private func name(_ id: String, on home: Home) -> StepBook.Name { .init(server: home.id, title: ServerSeat.bare(id)) }

    private func keep() {
        if let book { shelf.keep(book, as: pair.name) }
    }

    // MARK: The first time

    private func begin(_ told: @escaping @Sendable (Double) -> Void) async throws -> Set<String> {
        let (here, there) = try await HouseReader.both(pair.one, pair.other, lists: [], api: api) { told($0 / 2) }
        var book = StepBook()
        for (home, house, others) in [(pair.one, here, there), (pair.other, there, here)] {
            let wanted = house.titles.filter { $0.kind != .episode }
            let matcher = HouseMatcher(others.titles.filter { $0.kind != .episode }, for: wanted)
            for title in wanted {
                guard let found = matcher.find(title) else { continue }
                book.join(name(title.id, on: home), found.ids.map(ServerSeat.bare))
            }
        }
        var changed: Set<String> = []
        for (place, (from, to, old, new)) in [(pair.one, pair.other, here, there), (pair.other, pair.one, there, here)].enumerated() {
            let plan = MovePlan(from: old, to: new, isPlex: to.kind == .plex)
            let refused = try await HouseMove(old: from, new: to, api: api).carry(out: plan) { told((2 + Double(place) + $0) / 4) }
            guard refused == 0 else { throw MoveHouseError.stopped }
            let absent = Set(plan.absent.map { name($0, on: from) })
            book.wait(for: absent, of: absent)
            changed.formUnion(plan.titles)
        }
        for home in [pair.one, pair.other] { book.marks[home.id, default: .init()].begin(at: try await newest(on: home)) }
        self.book = book
        keep()
        return changed
    }

    // MARK: What is new

    /// What was watched on `home` since it was last asked.
    private func watchedLately(on home: Home) async throws -> [HouseTitle] {
        let since = (book?.marks[home.id] ?? .init()).since
        return try await HouseReader.each(try await sections(of: home), atOnce: Self.atOnce) { [self] section in
            var all: [HouseTitle] = []
            while true {
                let page = try await watched(in: section, on: home, since: since, start: all.count, size: Self.pageSize)
                all += page
                guard page.count == Self.pageSize, page.allSatisfy({ ($0.viewedAt ?? -1) >= since }) else { break }
            }
            return all.filter { ($0.viewedAt ?? -1) >= since }
        }.flatMap(\.self)
    }

    /// The last thing watched in every library. A Plex server dates what it was just told today.
    private func newest(on home: Home) async throws -> [HouseTitle] {
        try await HouseReader.each(try await sections(of: home), atOnce: Self.atOnce) { [self] in
            try await watched(in: $0, on: home, since: 0, start: 0, size: 1)
        }.flatMap(\.self)
    }

    /// What was watched in a library, the last first.
    private nonisolated func watched(in section: HouseReader.Section, on home: Home, since: Int, start: Int, size: Int) async throws -> [HouseTitle] {
        try await ask(
            .belongings(
                sectionId: section.key, type: section.isFilms ? Self.films : Self.episodes,
                filters: [URLQueryItem(name: "sort", value: "lastViewedAt:desc"), URLQueryItem(name: "lastViewedAt>", value: String(since))], start: start, size: size
            ), of: home
        ).compactMap { HouseTitle($0, in: section.key) }
    }

    private func sections(of home: Home) async throws -> [HouseReader.Section] {
        if let known = libraries[home.seat] { return known }
        let sections = try await HouseReader(api: api, seat: home.seat).sections()
        libraries[home.seat] = sections
        return sections
    }

    // MARK: Telling

    /// Tells `home` what the viewer did with `titles`, which are on the other server. Returns what changed there. `marks` is how both
    /// servers were left: what moved since on one and not on the other is the later word, whatever the dates say.
    private func tell(_ home: Home, of titles: [HouseTitle], on source: Home, marks: [String: StepBook.Mark]) async throws -> Set<String> {
        let touched = titles.filter { $0.isTouched && $0.kind != .show }
        guard !touched.isEmpty else { return [] }
        let (old, new) = try await twins(of: touched, on: source, at: home)
        let (there, here) = (marks[source.id] ?? .init(), marks[home.id] ?? .init())
        let plan = MovePlan(from: old, to: new, isPlex: home.kind == .plex) { title, twin in
            switch (there.isNews(title), here.isNews(twin)) {
            case (true, false): true
            case (false, true): false
            default: (title.viewedAt ?? 0) > (twin.viewedAt ?? 0)
            }
        }
        book?.wait(for: Set(plan.absent.map { name($0, on: source) }), of: Set(touched.map { name($0.id, on: source) }))
        let news = plan.asItHappens
        guard !news.isEmpty else { return [] }
        let refused = try await HouseMover(api: api, kind: home.kind, patience: patience).carry(out: news) { _ in }
        guard refused == 0 else { throw MoveHouseError.stopped }
        book?.marks[home.id, default: .init()].note(try await read(news.titles.sorted(), on: home))
        return news.titles
    }

    /// `titles` with their shows, and what may be the same at `home`: every film and show that is, and the episodes of those shows.
    private func twins(of titles: [HouseTitle], on source: Home, at home: Home) async throws -> (Household, Household) {
        let own = Set(titles.map(\.id))
        let shows = Set(titles.compactMap(\.show))
        let wanted = titles.filter { $0.kind != .episode } + (try await read(shows.subtracting(own).sorted(), on: source))
        let known = wanted.flatMap { book?.twins(of: name($0.id, on: source)) ?? [] }.map(home.seat.marked(id:))
        var found = try await read(known, on: home)
        var matcher = HouseMatcher(found, for: wanted)
        for title in wanted where matcher.find(title) == nil {
            let more = try await search(for: title, at: home)
            guard !more.isEmpty else { continue }
            book?.join(name(title.id, on: source), more.map { ServerSeat.bare($0.id) })
            found += more
        }
        matcher = HouseMatcher(found, for: wanted)
        let homes = Set(wanted.filter { shows.contains($0.id) }.flatMap { matcher.find($0)?.ids ?? [] })
        let episodes = try await HouseReader.each(homes.sorted(), atOnce: Self.atOnce) { [self] in try await self.episodes(of: $0, on: home) }
        return (Household(titles: titles + wanted.filter { !own.contains($0.id) }), Household(titles: found + episodes.flatMap(\.self)))
    }

    /// Looks a title up by its name, by the one it was made under, and then by its longest word, since two sites rarely agree on
    /// the dots and dashes between them.
    private func search(for title: HouseTitle, at home: Home) async throws -> [HouseTitle] {
        let names = [title.name, title.original].compactMap(\.self).map(Self.searched)
        let words = names.compactMap(Self.longestWord)
        var asked: Set<String> = []
        for name in names + words where !name.isEmpty && asked.insert(name).inserted {
            let hits = try await HouseReader.each(try await sections(of: home).filter { $0.isFilms == (title.kind == .film) }, atOnce: Self.atOnce) { [self] section in
                try await ask(
                    .belongings(sectionId: section.key, type: section.isFilms ? Self.films : Self.shows, filters: [URLQueryItem(name: "title", value: name)], size: Self.found), of: home
                ).compactMap { HouseTitle($0, in: section.key) }
            }.flatMap(\.self)
            if let found = HouseMatcher(hits, for: [title]).find(title) { return hits.filter { found.ids.contains($0.id) } }
        }
        return []
    }

    /// A name without the year some servers write after it.
    private static func searched(_ name: String) -> String {
        name.replacingOccurrences(of: #"\s*\((19|20)\d\d\)\s*$"#, with: "", options: .regularExpression)
    }

    private static func longestWord(of name: String) -> String? {
        let words = name.split { character in !character.isLetter && !character.isNumber && character != "'" && character != "’" }
        return words.max { $0.count < $1.count }.map(String.init)
    }

    private nonisolated func episodes(of show: String, on home: Home) async throws -> [HouseTitle] {
        let sections = try await sections(of: home).filter { !$0.isFilms }
        for section in sections {
            var all: [PlexMetadata] = []
            while true {
                let page = try await ask(.belongings(sectionId: section.key, type: Self.episodes, filters: [URLQueryItem(name: "show.id", value: show)], start: all.count), of: home)
                all += page.filter { row in !all.contains { $0.ratingKey == row.ratingKey } }
                guard page.count == 1000 else { break }
            }
            if !all.isEmpty { return all.compactMap { HouseTitle($0, in: section.key) } }
        }
        return []
    }

    // MARK: Reading

    /// The films and episodes behind names that may be a show's or a season's. A show named beside one of its episodes says no more
    /// than the episode does.
    private func titles(behind ids: [String], on home: Home) async throws -> [HouseTitle] {
        let rows = try await rows(ids, on: home)
        let titles = rows.compactMap { HouseTitle($0, in: "") }.filter { $0.kind != .show }
        let told = Set(titles.compactMap(\.show))
        var all = titles
        for row in rows {
            guard let id = row.ratingKey else { continue }
            switch row.type {
            case "show" where !told.contains(id): all += try await episodes(of: id, on: home)
            case "season":
                guard let show = row.parentRatingKey, !told.contains(show) else { continue }
                all += try await episodes(of: show, on: home).filter { $0.season == row.index }
            default: continue
            }
        }
        return all
    }

    private func read(_ ids: [String], on home: Home) async throws -> [HouseTitle] { try await rows(ids, on: home).compactMap { HouseTitle($0, in: "") } }

    /// What `home` says of the titles `ids`. One that is gone is left out.
    private func rows(_ ids: [String], on home: Home) async throws -> [PlexMetadata] {
        let parts = stride(from: 0, to: ids.count, by: Self.titlesAtOnce).map { Array(ids[$0..<min($0 + Self.titlesAtOnce, ids.count)]) }
        return try await HouseReader.each(parts, atOnce: Self.atOnce) { [self] part in
            do {
                return try await ask(.belongingsOf(ratingKeys: part), of: home)
            } catch APIError.httpError(let status, _) where status == 404 || status == 400 {
                return []
            }
        }.flatMap(\.self)
    }

    private nonisolated func ask(_ endpoint: PlexEndpoint, of home: Home) async throws -> [PlexMetadata] {
        try await api.requestContainer(endpoint, of: home.seat).Metadata ?? []
    }

    // MARK: What no date tells

    /// Says what is owed. A server that is away is told another time.
    private func payDebts() async throws {
        for (name, deed) in book?.owed ?? [] {
            guard let source = [pair.one, pair.other].first(where: { $0.id == name.server }) else { continue }
            try await pay(deed, for: source.seat.marked(id: name.title), on: source)
            book?.settle(deed, for: name)
        }
    }

    private func pay(_ deed: StepDeed, for id: String, on source: Home) async throws {
        let home = pair.opposite(source)
        let itself = try await read([id], on: source).filter { $0.kind == .show }
        let found = if case .rated = deed, !itself.isEmpty { itself } else { try await titles(behind: [id], on: source) }
        let titles = found.filter { deed != .unwatched || !($0.views > 0 || $0.place > 0) }
        guard !titles.isEmpty else { return }
        let (old, new) = try await twins(of: titles, on: source, at: home)
        let matcher = HouseMatcher(new.titles, for: old.titles)
        let shows = Dictionary(uniqueKeysWithValues: old.titles.filter { $0.kind == .show }.map { ($0.id, matcher.find($0)) })
        let there = Dictionary(new.titles.map { ($0.id, $0) }) { first, _ in first }
        let twins = Set(titles.flatMap { matcher.find($0, show: $0.show.flatMap { shows[$0] ?? nil })?.ids ?? [] }).compactMap { there[$0] }
        let steps = twins.compactMap { Self.step(deed, for: $0) }
        guard !steps.isEmpty else { return }
        for step in steps { try await api.requestOnce(step) }
        book?.marks[home.id, default: .init()].note(try await read(twins.map(\.id), on: home))
    }

    /// What `twin` has to hear; nil when it is so already.
    private static func step(_ deed: StepDeed, for twin: HouseTitle) -> PlexEndpoint? {
        switch deed {
        case .unwatched: twin.views > 0 || twin.place > 0 ? .unscrobble(ratingKey: twin.id) : nil
        case .rated(let stars): (twin.stars.map { Int($0.rounded()) }) == stars ? nil : .rate(ratingKey: twin.id, rating: stars ?? UserRating.clearValue)
        case .leftContinueWatching: .removeFromContinueWatching(ratingKey: twin.id)
        }
    }
}
