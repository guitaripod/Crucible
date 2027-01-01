import Foundation

/// One of the things a viewer can take along.
package enum Belonging: String, CaseIterable, Sendable, Identifiable {
    case watched, places, stars, playlists, collections

    package var id: String { rawValue }
}

/// What a viewer's new server gets told about one of its titles.
struct HouseChange: Sendable, Equatable {
    let id: String
    /// The show of an episode, on the new server.
    var show: String?
    /// How many times it was watched in all, and how many of them the new server does not know of.
    var views: (all: Int, more: Int)?
    /// Where the viewer stopped, in milliseconds; 0 for a title begun here and finished there.
    var place: Int?
    var stars: Double?
    /// When the viewer last watched it, if that was there and not here.
    var at: Int?

    var isEmpty: Bool { views == nil && place == nil && stars == nil }

    static func == (lhs: HouseChange, rhs: HouseChange) -> Bool {
        lhs.id == rhs.id && lhs.views?.all == rhs.views?.all && lhs.views?.more == rhs.views?.more && lhs.place == rhs.place && lhs.stars == rhs.stars && lhs.at == rhs.at
    }
}

/// What a playlist or a collection on the new server gets.
struct HouseListChange: Sendable, Equatable {
    let kind: HouseList.Kind
    let name: String
    /// The list of the same name that is there already; nil makes a new one.
    let into: String?
    /// The library and the kind of the titles, which a Plex server asks of a new collection.
    let home: Home?
    var titles: [String]

    struct Home: Sendable, Hashable {
        let section: String
        let kind: HouseTitle.Kind
    }
}

/// Everything a move would do, known before anything is done.
package struct MovePlan: Sendable {
    /// Something that stays behind, or that is only believed to be found.
    package struct Note: Sendable, Equatable, Identifiable {
        package enum Reason: Sendable, Equatable {
            /// The new server does not have the film, or that many watched episodes of the show.
            case absent(episodes: Int?)
            /// The new server lacks that many of the list's titles.
            case short(Int)
            /// The server fills the list by a rule, which cannot be taken along.
            case smart
        }

        package let id: String
        package let name: String
        package let year: Int?
        package let reason: Reason
    }

    /// A film or a show found by its name alone.
    package struct Guess: Sendable, Equatable, Identifiable {
        package let id: String
        package let name: String
        package let year: Int?
        package let foundName: String
        package let foundYear: Int?
    }

    private(set) var changes: [HouseChange] = []
    private(set) var lists: [HouseListChange] = []
    /// The shows the new server will hear of episodes of, each with its name on the old one.
    private(set) var shows: [String: String] = [:]
    package private(set) var missing: [Note] = []
    package private(set) var guesses: [Guess] = []
    /// The titles by themselves that the new server does not have.
    private(set) var absent: [String] = []
    /// How many titles the viewer did something with that are on both servers.
    package private(set) var shared = 0
    /// Whether collections were not looked at, since only the new server's owner can make some there.
    package internal(set) var leavesCollections = false

    package var isEmpty: Bool { size == 0 }
    /// How many steps there are, for a bar that fills.
    package var size: Int { changes.count + lists.count }

    /// How many of `belonging` there are to take along.
    package func count(of belonging: Belonging) -> Int {
        switch belonging {
        case .watched: changes.count { $0.views != nil }
        case .places: changes.count { ($0.place ?? 0) > 0 }
        case .stars: changes.count { $0.stars != nil }
        case .playlists: lists.count { $0.kind == .playlist }
        case .collections: lists.count { $0.kind == .collection }
        }
    }

    private static let leastPlexPlace = 60_000

    /// The plan that makes `new` know what `old` knows. What the new server knows better is left alone: nothing watched there is
    /// unwatched, its own stars stay, and of two places the one from the later day counts. A Plex server, which `new` is when `isPlex`,
    /// keeps no place in the first minute, and its collections are each of one library and one kind of title. `isLater` tells of a title
    /// on the old server and the same on the new whether the viewer was at the first one last.
    init(
        from old: Household, to new: Household, isPlex: Bool = false,
        isLater: (_ title: HouseTitle, _ twin: HouseTitle) -> Bool = { ($0.viewedAt ?? 0) > ($1.viewedAt ?? 0) }
    ) {
        var search = Search(from: old, to: new)
        gatherChanges(old, &search, leastPlace: isPlex ? Self.leastPlexPlace : 1, isLater)
        gatherLists(old, new, &search, collectionsPerLibrary: isPlex)
        missing = (missing + search.missed).sorted { ($0.rank, CommonTitle.plain($0.name)) < ($1.rank, CommonTitle.plain($1.name)) }
        guesses = search.guesses.values.sorted { CommonTitle.plain($0.name) < CommonTitle.plain($1.name) }
    }

    /// The plan with no more in it than the viewer takes along.
    func taking(_ chosen: Set<Belonging>) -> MovePlan {
        var plan = self
        plan.changes = changes.compactMap { change in
            var change = change
            if !chosen.contains(.watched) { change.views = nil }
            if !chosen.contains(.places) { change.place = nil }
            if !chosen.contains(.stars) { change.stars = nil }
            return change.isEmpty ? nil : change
        }
        plan.lists = lists.filter { chosen.contains($0.kind == .playlist ? .playlists : .collections) }
        return plan
    }

    /// The plan for a server that hears of everything as it happens: a title finished again counts once more, and one the viewer is in
    /// the middle of again only has a new place.
    var asItHappens: MovePlan {
        var plan = self
        plan.lists = []
        plan.changes = changes.compactMap { change in
            var change = change
            change.stars = nil
            if let views = change.views { change.views = (change.place ?? 0) > 0 && views.all > views.more ? nil : (views.all, 1) }
            return change.isEmpty ? nil : change
        }
        return plan
    }

    /// What the new server calls everything the plan changes there.
    var titles: Set<String> { Set(changes.map(\.id)) }

    private mutating func gatherChanges(_ old: Household, _ search: inout Search, leastPlace: Int, _ isLater: (HouseTitle, HouseTitle) -> Bool) {
        var gathered: [String: HouseChange] = [:]
        var order: [String] = []
        for var title in old.titles where title.isTouched {
            if title.place < leastPlace { title.place = 0 }
            guard let here = search.find(title) else {
                search.miss(title)
                absent.append(title.id)
                continue
            }
            shared += 1
            for known in here {
                let change = HouseChange(from: title, to: known, isLater: isLater(title, known)).merged(with: gathered[known.id])
                guard !change.isEmpty else { continue }
                if let show = known.show { shows[show] = title.show }
                if gathered.updateValue(change, forKey: known.id) == nil { order.append(known.id) }
            }
        }
        changes = order.compactMap { gathered[$0] }.sorted { ($0.at ?? 0) < ($1.at ?? 0) }
    }

    private mutating func gatherLists(_ old: Household, _ new: Household, _ search: inout Search, collectionsPerLibrary: Bool) {
        struct Place: Hashable {
            let kind: HouseList.Kind
            let name: String
            let home: HouseListChange.Home?
        }
        var gathered: [Place: HouseListChange] = [:]
        var order: [Place] = []
        for list in old.lists {
            guard !list.isSmart else {
                missing.append(Note(id: list.id, name: list.name, year: nil, reason: .smart))
                continue
            }
            let titles = list.titles.compactMap { search.find($0)?.first }
            if titles.count < list.titles.count { missing.append(Note(id: list.id, name: list.name, year: nil, reason: .short(list.titles.count - titles.count))) }
            for title in titles {
                let home = list.kind == .collection && collectionsPerLibrary ? HouseListChange.Home(section: title.section, kind: title.kind) : nil
                let place = Place(kind: list.kind, name: CommonTitle.plain(list.name), home: home)
                if gathered[place] == nil {
                    let twin = new.lists.first { $0.isOpen(to: list, in: home) }
                    gathered[place] = HouseListChange(kind: list.kind, name: list.name, into: twin?.id, home: home, titles: [])
                    order.append(place)
                }
                gathered[place]?.titles.append(title.id)
            }
        }
        let kept = Dictionary(new.lists.map { ($0.id, Set($0.titles)) }) { first, _ in first }
        lists = order.compactMap { gathered[$0] }.compactMap { list in
            var list = list
            var there = list.into.flatMap { kept[$0] } ?? []
            if list.kind == .collection || list.into != nil { list.titles = list.titles.filter { there.insert($0).inserted } }
            return list.titles.isEmpty ? nil : list
        }
    }
}

/// Finds the titles of one household in the other, and keeps note of what it did not find.
private struct Search {
    private let matcher: HouseMatcher
    private let there: [String: HouseTitle]
    private let titles: [String: HouseTitle]
    private var shows: [String: HouseMatcher.Found?] = [:]
    private var absent: [String: Int] = [:]
    private var alone: [HouseTitle] = []
    private(set) var guesses: [String: MovePlan.Guess] = [:]

    /// What was missed: every film and show by itself, and the episodes counted under their show.
    var missed: [MovePlan.Note] {
        alone.map { MovePlan.Note(id: $0.id, name: $0.name, year: $0.year, reason: .absent(episodes: nil)) } + absent.map { show, count in
            MovePlan.Note(id: show, name: titles[show]?.name ?? "", year: titles[show]?.year, reason: .absent(episodes: count))
        }
    }

    init(from old: Household, to new: Household) {
        matcher = HouseMatcher(new.titles, for: old.titles)
        there = Dictionary(new.titles.map { ($0.id, $0) }) { first, _ in first }
        titles = Dictionary(old.titles.map { ($0.id, $0) }) { first, _ in first }
    }

    mutating func find(_ id: String) -> [HouseTitle]? { titles[id].flatMap { find($0) } }

    mutating func find(_ title: HouseTitle) -> [HouseTitle]? {
        guard let found = matcher.find(title, show: title.show.flatMap { home(of: $0) }) else { return nil }
        let here = found.ids.compactMap { there[$0] }
        if found.basis == .name, let guessed = title.show.flatMap({ titles[$0] }) ?? (title.kind == .episode ? nil : title) { guess(guessed, here.first) }
        return here.isEmpty ? nil : here
    }

    mutating func miss(_ title: HouseTitle) {
        if let show = title.show { absent[show, default: 0] += 1 } else { alone.append(title) }
    }

    private mutating func home(of show: String) -> HouseMatcher.Found? {
        if let known = shows[show] { return known }
        let found = titles[show].flatMap { matcher.find($0) }
        shows[show] = .some(found)
        return found
    }

    private mutating func guess(_ title: HouseTitle, _ found: HouseTitle?) {
        guard guesses[title.id] == nil, let found, let home = found.show.map({ there[$0] }) ?? found else { return }
        guesses[title.id] = MovePlan.Guess(id: title.id, name: title.name, year: title.year, foundName: home.name, foundYear: home.year)
    }
}

private extension HouseList {
    /// Whether the titles of `other` belong in this list: it has the same name, and no rule fills it.
    func isOpen(to other: HouseList, in home: HouseListChange.Home?) -> Bool {
        kind == other.kind && !isSmart && CommonTitle.plain(name) == CommonTitle.plain(other.name) && (home == nil || section == home?.section)
    }
}

private extension HouseChange {
    init(from old: HouseTitle, to new: HouseTitle, isLater: Bool) {
        self.init(id: new.id, show: new.show)
        let isNew = new.views == 0 && new.place == 0
        if old.views > new.views, new.views == 0 || isLater { views = (old.views, old.views - new.views) }
        if isLater || isNew, old.place != new.place, old.place > 0 || old.views > 0 { place = old.place }
        if place == nil, views != nil, new.place > 0 { place = new.place }
        if let given = old.stars, new.stars == nil { stars = given }
        if isLater || isNew, views != nil || place != nil { at = old.viewedAt }
    }

    /// The old server had the title twice: what was done with either copy counts.
    func merged(with other: HouseChange?) -> HouseChange {
        guard let other else { return self }
        let (later, earlier) = (at ?? 0) > (other.at ?? 0) ? (self, other) : (other, self)
        var change = later
        if let more = earlier.views, more.all > change.views?.all ?? 0 { change.views = more }
        change.place = later.place ?? earlier.place
        change.stars = later.stars ?? earlier.stars
        return change
    }
}

private extension MovePlan.Note {
    /// A film that is missing comes before a show with missing episodes, and both before the lists.
    var rank: Int {
        switch reason {
        case .absent(episodes: nil): 0
        case .absent: 1
        case .short: 2
        case .smart: 3
        }
    }
}
