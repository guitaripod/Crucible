import Foundation

/// The For You order of a library: what the viewer is most likely to want next comes first. It is worked out on the device from
/// what the server knows of them, so every device of theirs reaches the same one, and each play makes the next order better.
package struct ForYouRanker: Sendable {
    package let catalog: ForYouCatalog
    package let weights: ForYouVector
    /// What the weights were learned from; nil when they were given.
    package let learning: ForYouLearner.Learning?
    private let plays: [ForYouPlay]
    /// On how many days each title led the library and was passed over.
    private let passes: [String: Int]

    /// What a title loses for each doubling of the days it was passed over, and the most it can lose that way.
    private static let passCost = 0.35
    private static let mostPassCost = 1.4
    /// How many titles from the top are kept from being all of one kind, and what each alike one shortly above costs.
    private static let mixed = 60
    private static let nearby = 6
    private static let alikeCost = 0.35

    /// `plays` is the viewer's history in this library. The order does not depend on the one `titles` come in. `weights` is only given to rank with weights already learned.
    package init(titles: [ForYouTitle], plays: [ForYouPlay], passes: [String: Int] = [:], weights: ForYouVector? = nil) {
        let catalog = ForYouCatalog(titles.sorted { $0.id < $1.id })
        self.catalog = catalog
        self.plays = ForYouLearner.picks(plays, in: catalog)
        self.passes = passes
        if let weights {
            (self.weights, learning) = (weights, nil)
        } else {
            let learned = ForYouLearner(catalog: catalog, plays: plays).learn()
            (self.weights, learning) = (learned.weights, learned.learning)
        }
    }

    /// The ids of every title, best first.
    package func order(at now: TimeInterval) -> [String] {
        let scores = scores(at: now)
        let ranked = catalog.titles.indices.sorted { first, second in
            if scores[first] != scores[second] { return scores[first] > scores[second] }
            let names = (catalog.titles[first].name, catalog.titles[second].name)
            return names.0 != names.1 ? names.0 < names.1 : catalog.titles[first].id < catalog.titles[second].id
        }
        return mix(ranked, scores).map { catalog.titles[$0].id }
    }

    private func scores(at now: TimeInterval) -> [Double] {
        let taste = taste(at: now)
        return catalog.titles.enumerated().map { offset, title in
            let score = taste.signals(of: offset, at: now, progress: title.progress).dot(weights)
            return score - min(Self.passCost * log2(1 + Double(passes[title.id] ?? 0)), Self.mostPassCost)
        }
    }

    /// The viewer's taste from their history, and from titles the server has marked watched without a play in it, which say
    /// half as much: they may have been marked, or brought in from elsewhere.
    private func taste(at now: TimeInterval) -> ForYouTaste {
        let known = Set(plays.map(\.id))
        let marked = catalog.titles.compactMap { title -> ForYouPlay? in
            guard title.plays > 0 || title.progress > 0, !known.contains(title.id), let at = title.lastPlayedAt else { return nil }
            return ForYouPlay(id: title.id, at: min(at, now))
        }
        let all = (plays.map { ($0, 1.0) } + marked.map { ($0, 0.5) }).sorted { ($0.0.at, $0.0.id) < ($1.0.at, $1.0.id) }
        var taste = ForYouTaste(catalog: catalog, from: all.first?.0.at ?? now)
        for (play, weight) in all {
            if let title = catalog.index[play.id] { taste.take(title, at: min(play.at, now), count: play.count, weight: weight) }
        }
        return taste
    }

    /// Keeps the top from being one series or one studio after another: each place goes to the best title once those alike just
    /// above it have cost it a little.
    private func mix(_ ranked: [Int], _ scores: [Double]) -> [Int] {
        var pool = Array(ranked.prefix(Self.mixed * 3))
        let rest = ranked.dropFirst(pool.count)
        var top: [Int] = []
        while top.count < Self.mixed, !pool.isEmpty {
            let above = top.suffix(Self.nearby)
            var best = (place: 0, score: -Double.infinity)
            for (place, title) in pool.enumerated() {
                if scores[title] <= best.score { break }
                let score = scores[title] - Self.alikeCost * Double(above.filter { alike($0, title) }.count)
                if score > best.score { best = (place, score) }
            }
            top.append(pool.remove(at: best.place))
        }
        return top + pool + rest
    }

    private func alike(_ first: Int, _ second: Int) -> Bool {
        [ForYouTitle.Trait.collection, .studio].contains { kind in
            catalog.traits[first][kind.rawValue].contains { catalog.traits[second][kind.rawValue].contains($0) }
        }
    }
}
