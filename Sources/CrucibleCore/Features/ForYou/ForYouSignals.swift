import Foundation

/// What speaks for or against a title at one moment, each on a scale of about one, so a weight says how much it counts.
package enum ForYouSignal: Int, CaseIterable, Sendable {
    /// How much more of the title's genres the viewer watches than the library holds of them, over about a year.
    case genre
    /// The same over the last weeks: the mood they are in.
    case mood
    case person, collection, studio, era
    /// How well critics and audiences rate it beside the rest of the library.
    case acclaim
    /// The viewer's own stars.
    case stars
    /// Added to the library in the last days.
    case fresh
    /// Added to the library in the last weeks.
    case arrival
    /// Newly released.
    case release
    /// Begun and not finished, and not long ago.
    case underway
    /// Watched in the last days: an evening's show, or a film just finished.
    case current
    /// Watched in the last weeks.
    case lately
    /// Watched before, the more often the more.
    case seen

    package static let count = allCases.count
}

/// One number for every signal: a title's signals, or the weights they are added up with.
package struct ForYouVector: Equatable, Sendable {
    package var values: [Double]

    package init() { values = Array(repeating: 0, count: ForYouSignal.count) }

    package init(_ named: [ForYouSignal: Double]) {
        self.init()
        for (signal, value) in named { self[signal] = value }
    }

    package subscript(_ signal: ForYouSignal) -> Double {
        get { values[signal.rawValue] }
        set { values[signal.rawValue] = newValue }
    }

    package func dot(_ other: ForYouVector) -> Double {
        var sum = 0.0
        for index in values.indices { sum += values[index] * other.values[index] }
        return sum
    }

    /// The weights every viewer starts with in a library of films, before their own plays say otherwise.
    package static let usualFilms = ForYouVector([
        .genre: 1.2, .mood: 0.6, .person: 0.8, .collection: 1.0, .studio: 0.3, .era: 0.3, .acclaim: 0.8, .stars: 0.4,
        .fresh: 1.0, .arrival: 1.0, .release: 0.5, .underway: 3.0, .current: -1.0, .lately: -1.0, .seen: -1.5,
    ])
    /// The same for shows, where what was on last night is what is on tonight.
    package static let usualShows = ForYouVector([
        .genre: 1.0, .mood: 0.6, .person: 0.8, .collection: 1.0, .studio: 0.5, .era: 0.3, .acclaim: 0.8, .stars: 0.4,
        .fresh: 1.0, .arrival: 1.0, .release: 0.5, .underway: 2.0, .current: 3.0, .lately: 1.5, .seen: -0.5,
    ])
}

/// A library made ready for ranking: every trait numbered, how common each is, and how the ratings spread.
package struct ForYouCatalog: Sendable {
    package let titles: [ForYouTitle]
    let index: [String: Int]
    /// The numbers of each title's traits, by title and kind of trait. One that only a single title has is left out: it says
    /// nothing about any other.
    let traits: [[[Int]]]
    /// The share of the library that has each trait.
    let commonness: [Double]
    let acclaim: [Double]
    /// The weights a viewer starts with here.
    package let usual: ForYouVector

    package init(_ titles: [ForYouTitle]) {
        self.titles = titles
        index = Dictionary(titles.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        var numbers: [String: Int] = [:]
        var counts: [Int] = []
        let numbered = titles.map { title in
            ForYouTitle.Trait.allCases.map { kind in
                Set(title.traits[kind] ?? []).map { name in
                    let key = "\(kind.rawValue)|\(name)"
                    let number = numbers[key] ?? counts.count
                    if number == counts.count {
                        numbers[key] = number
                        counts.append(0)
                    }
                    counts[number] += 1
                    return number
                }.sorted()
            }
        }
        traits = numbered.map { $0.map { $0.filter { counts[$0] > 1 } } }
        commonness = counts.map { Double($0) / Double(max(titles.count, 1)) }
        acclaim = Self.acclaim(titles)
        usual = titles.contains { $0.episodes != nil } ? .usualShows : .usualFilms
    }

    /// Each title's rating as its distance from the library's usual one, from -1 to 1; nothing for a title without a rating.
    private static func acclaim(_ titles: [ForYouTitle]) -> [Double] {
        let means = titles.map { $0.ratings.isEmpty ? nil : $0.ratings.reduce(0, +) / Double($0.ratings.count) }
        let known = means.compactMap { $0 }
        guard known.count > 1 else { return means.map { _ in 0 } }
        let mean = known.reduce(0, +) / Double(known.count)
        let spread = (known.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(known.count)).squareRoot()
        guard spread > 0.01 else { return means.map { _ in 0 } }
        return means.map { $0.map { min(max(($0 - mean) / spread / 2, -1), 1) } ?? 0 }
    }
}

/// What the viewer's plays up to a moment say about them. Plays are taken in one after another, so the same code answers for
/// now and for any day in the past, which is how the order is learned and how it is checked.
struct ForYouTaste {
    static let day: TimeInterval = 86_400
    /// A play counts half after this long.
    static let tasteHalfLife = 365 * day
    static let moodHalfLife = 21 * day
    /// How many plays' worth of doubt a trait starts with: until there are more, the viewer is taken to watch what there is.
    private static let doubt = 3.0
    private static let strongest = 3.0

    private let catalog: ForYouCatalog
    private let origin: TimeInterval
    private var taste: Pull
    private var mood: Pull
    /// On how many days each title was watched.
    private(set) var plays: [Int]
    /// How many plays that was, each episode of a show counted.
    private(set) var episodes: [Int]
    private(set) var lastPlayedAt: [TimeInterval?]

    /// Plays added up by trait, each worth less the longer ago it was. A later play is written larger instead of every earlier
    /// one being made smaller, and the sums are scaled back when they are read.
    private struct Pull {
        let halfLife: TimeInterval
        var byTrait: [Double]
        var total = 0.0

        func size(at age: TimeInterval) -> Double { pow(2, age / halfLife) }
    }

    init(catalog: ForYouCatalog, from origin: TimeInterval) {
        self.catalog = catalog
        self.origin = origin
        taste = Pull(halfLife: Self.tasteHalfLife, byTrait: Array(repeating: 0, count: catalog.commonness.count))
        mood = Pull(halfLife: Self.moodHalfLife, byTrait: taste.byTrait)
        plays = Array(repeating: 0, count: catalog.titles.count)
        episodes = plays
        lastPlayedAt = Array(repeating: nil, count: catalog.titles.count)
    }

    /// Takes in a day's `count` plays of a title. `weight` is less for one only known from a watched mark, and what the viewer gave the title in stars
    /// turns it up, down or, at the lowest, against what the title is made of.
    mutating func take(_ title: Int, at time: TimeInterval, count: Int = 1, weight: Double = 1) {
        plays[title] += 1
        episodes[title] += count
        lastPlayedAt[title] = max(lastPlayedAt[title] ?? 0, time)
        let liking = catalog.titles[title].stars.map { ($0 - 3) / 3.5 } ?? 1
        let worth = weight * liking
        let tasteSize = worth * taste.size(at: time - origin), moodSize = worth * mood.size(at: time - origin)
        for number in catalog.traits[title].joined() {
            taste.byTrait[number] += tasteSize
            mood.byTrait[number] += moodSize
        }
        taste.total += abs(tasteSize)
        mood.total += abs(moodSize)
    }

    /// How much of a show was watched as far as the plays tell. A film's place is only known for now, from the server.
    func progress(of title: Int) -> Double {
        guard let all = catalog.titles[title].episodes, all > 0 else { return 0 }
        return min(Double(episodes[title]) / Double(all), 1)
    }

    /// Everything that speaks for `title` at `time`, as far as these plays tell. `progress` is how much of it is watched.
    func signals(of title: Int, at time: TimeInterval, progress: Double) -> ForYouVector {
        let item = catalog.titles[title]
        let traits = catalog.traits[title]
        var signals = ForYouVector()
        let tasteScale = 1 / taste.size(at: time - origin), moodScale = 1 / mood.size(at: time - origin)
        signals[.genre] = average(traits[ForYouTitle.Trait.genre.rawValue], taste, tasteScale)
        signals[.mood] = average(traits[ForYouTitle.Trait.genre.rawValue], mood, moodScale)
        signals[.person] = strongest(traits[ForYouTitle.Trait.person.rawValue], taste, tasteScale)
        signals[.collection] = strongest(traits[ForYouTitle.Trait.collection.rawValue], taste, tasteScale)
        signals[.studio] = average(traits[ForYouTitle.Trait.studio.rawValue], taste, tasteScale)
        signals[.era] = average(traits[ForYouTitle.Trait.era.rawValue], taste, tasteScale)
        signals[.acclaim] = catalog.acclaim[title]
        signals[.fresh] = item.addedAt.map { Self.fading(time - $0, over: 3 * Self.day) } ?? 0
        signals[.arrival] = item.addedAt.map { Self.fading(time - $0, over: 21 * Self.day) } ?? 0
        signals[.release] = item.releasedAt.map { Self.fading(time - $0, over: 365 * Self.day) } ?? 0
        let count = plays[title]
        guard count > 0 || progress > 0 else { return signals }
        let since = time - (lastPlayedAt[title] ?? 0)
        if progress > 0.02, progress < 0.95 { signals[.underway] = Self.fading(since, over: 21 * Self.day) }
        guard count > 0 else { return signals }
        signals[.stars] = item.stars.map { ($0 - 6) / 4 } ?? 0
        signals[.current] = Self.fading(since, over: 2 * Self.day)
        signals[.lately] = Self.fading(since, over: 30 * Self.day)
        signals[.seen] = min(log2(1 + Double(count)) / 3, 1)
        return signals
    }

    private static func fading(_ age: TimeInterval, over halfLife: TimeInterval) -> Double {
        pow(0.5, max(age, 0) / halfLife)
    }

    /// How much more, or less, of a trait the viewer watches than the library holds, from -1 to 1 and nothing without plays.
    private func pull(_ number: Int, _ pull: Pull, _ scale: Double) -> Double {
        let common = catalog.commonness[number]
        let watched = max(pull.byTrait[number] * scale, 0)
        let lift = log((watched + Self.doubt * common) / ((pull.total * scale + Self.doubt) * common))
        return min(max(lift, -Self.strongest), Self.strongest) / Self.strongest
    }

    private func average(_ numbers: [Int], _ source: Pull, _ scale: Double) -> Double {
        numbers.isEmpty ? 0 : numbers.reduce(0) { $0 + pull($1, source, scale) } / Double(numbers.count)
    }

    private func strongest(_ numbers: [Int], _ source: Pull, _ scale: Double) -> Double {
        max(numbers.map { pull($0, source, scale) }.max() ?? 0, 0)
    }
}
