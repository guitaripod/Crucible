import Foundation

/// Learns from what the viewer picked. Every past pick is a question with a known answer: of everything in the library that
/// day, why this one? The weights are moved from the usual ones only as far as the picks ask for it, and only when that would
/// have foretold the latest picks better, so a viewer with few plays gets a sensible order and one with many gets their own.
package struct ForYouLearner: Sendable {
    /// One pick: the signals of what was picked, then of some of what was left.
    struct Pick: Sendable {
        let at: TimeInterval
        let options: [ForYouVector]
    }

    /// The latest picks are the ones learned from, at most this many.
    private static let memory = 400
    private static let othersPerPick = 24
    /// Fewer picks than this say nothing the usual weights do not.
    package static let fewest = 20
    /// A pick counts half after this long.
    private static let halfLife = 540 * ForYouTaste.day
    /// How strongly the usual weights hold, from loosely to nearly fast.
    private static let holds = [1.0, 4, 16]

    private let catalog: ForYouCatalog
    private let plays: [ForYouPlay]

    package init(catalog: ForYouCatalog, plays: [ForYouPlay]) {
        self.catalog = catalog
        self.plays = Self.picks(plays, in: catalog)
    }

    /// The plays that were a choice: the first of a title on a day, carrying the rest of that day's, so an evening of one show
    /// is one pick.
    static func picks(_ plays: [ForYouPlay], in catalog: ForYouCatalog) -> [ForYouPlay] {
        var places: [String: Int] = [:]
        var picks: [ForYouPlay] = []
        for play in plays.filter({ catalog.index[$0.id] != nil }).sorted(by: { ($0.at, $0.id) < ($1.at, $1.id) }) {
            let key = "\(play.id)|\(Int((play.at / ForYouTaste.day).rounded(.down)))"
            if let place = places[key] {
                picks[place].count += play.count
            } else {
                places[key] = picks.count
                picks.append(play)
            }
        }
        return picks
    }

    /// The weights that foretell the viewer's picks best, and what they were learned from. The usual ones stay when there are
    /// too few picks for a fit, or when no fit foretells them better.
    package func learn() -> (weights: ForYouVector, learning: Learning) {
        let picks = examples()
        guard picks.count >= Self.fewest, let hold = Self.bestHold(picks, usual: catalog.usual) else {
            return (catalog.usual, Learning(picks: picks.count, own: false))
        }
        return (Self.fit(picks, from: catalog.usual, hold: hold), Learning(picks: picks.count, own: true))
    }

    /// The hold whose fit foretells the stretches best, or nothing when the usual weights do.
    private static func bestHold(_ picks: [Pick], usual: ForYouVector) -> Double? {
        let stretches = stretches(picks)
        var best: (hold: Double?, loss: Double) = (nil, stretches.reduce(0) { $0 + loss($1.next, usual) })
        for hold in holds {
            let loss = stretches.reduce(0) { $0 + loss($1.next, fit($1.before, from: usual, hold: hold)) }
            if loss < best.loss { best = (hold, loss) }
        }
        return best.hold
    }

    /// What the weights of one library were learned from.
    package struct Learning: Codable, Equatable, Sendable {
        package let picks: Int
        /// Whether the weights are the viewer's own rather than the usual ones.
        package let own: Bool
    }

    /// The later two thirds of the picks in stretches, each beside every pick before it: how well the weights foretell is judged
    /// over all of them, so a few whims in the last weeks do not undo what was learned.
    private static func stretches(_ picks: [Pick]) -> [(before: [Pick], next: [Pick])] {
        let first = picks.count / 3, count = 3
        return (0..<count).map { number in
            let from = first + (picks.count - first) * number / count, to = first + (picks.count - first) * (number + 1) / count
            return (Array(picks[..<from]), Array(picks[from..<to]))
        }
    }

    /// The picks with what was known when each was made.
    private func examples() -> [Pick] {
        guard let first = plays.first else { return [] }
        var taste = ForYouTaste(catalog: catalog, from: first.at)
        var examples: [Pick] = []
        var chance = SeededChance(seed: UInt64(plays.count) &* 0x9E37_79B9_7F4A_7C15 | 1)
        for (offset, play) in plays.enumerated() {
            guard let picked = catalog.index[play.id] else { continue }
            if plays.count - offset <= Self.memory {
                var options = [taste.signals(of: picked, at: play.at, progress: taste.progress(of: picked))]
                for _ in 0..<min(Self.othersPerPick * 3, catalog.titles.count * 3) where options.count <= Self.othersPerPick {
                    let other = Int(chance.next() % UInt64(catalog.titles.count))
                    guard other != picked, (catalog.titles[other].addedAt ?? 0) <= play.at else { continue }
                    options.append(taste.signals(of: other, at: play.at, progress: taste.progress(of: other)))
                }
                if options.count > 1 { examples.append(Pick(at: play.at, options: options)) }
            }
            taste.take(picked, at: play.at, count: play.count)
        }
        return examples
    }

    /// How surprising the picks are to `weights`, on average: the lower, the better they foretell them.
    static func loss(_ picks: [Pick], _ weights: ForYouVector) -> Double {
        guard !picks.isEmpty else { return 0 }
        return picks.reduce(0) { $0 - log(max(chances($1.options, weights)[0], 1e-12)) } / Double(picks.count)
    }

    private static func chances(_ options: [ForYouVector], _ weights: ForYouVector) -> [Double] {
        let scores = options.map { $0.dot(weights) }
        let top = scores.max() ?? 0
        let sizes = scores.map { exp($0 - top) }
        let total = sizes.reduce(0, +)
        return sizes.map { $0 / total }
    }

    /// The weights under which the picks are least surprising while straying from the usual ones costs `hold` for each step.
    /// Newton's method on a bowl-shaped cost, so it always ends in the same place.
    static func fit(_ picks: [Pick], from usual: ForYouVector, hold: Double) -> ForYouVector {
        guard let latest = picks.map(\.at).max() else { return usual }
        let size = ForYouSignal.count
        var weights = usual
        for _ in 0..<12 {
            var slope = (0..<size).map { hold * (weights.values[$0] - usual.values[$0]) }
            var curve = Array(repeating: 0.0, count: size * size)
            for index in 0..<size { curve[index * size + index] = hold }
            for pick in picks {
                let worth = pow(0.5, (latest - pick.at) / halfLife)
                let chances = chances(pick.options, weights)
                var mean = Array(repeating: 0.0, count: size)
                for (option, chance) in zip(pick.options, chances) {
                    for index in 0..<size { mean[index] += chance * option.values[index] }
                }
                for index in 0..<size { slope[index] += worth * (mean[index] - pick.options[0].values[index]) }
                for (option, chance) in zip(pick.options, chances) {
                    let away = (0..<size).map { option.values[$0] - mean[$0] }
                    for row in 0..<size {
                        let part = worth * chance * away[row]
                        guard part != 0 else { continue }
                        for column in 0..<size { curve[row * size + column] += part * away[column] }
                    }
                }
            }
            let step = solve(curve, slope)
            for index in 0..<size { weights.values[index] -= min(max(step[index], -1), 1) }
            if step.allSatisfy({ abs($0) < 1e-6 }) { break }
        }
        return weights
    }

    /// Solves `matrix · x = vector` for a matrix, kept row after row, that is symmetric with a heavy diagonal.
    private static func solve(_ matrix: [Double], _ vector: [Double]) -> [Double] {
        var matrix = matrix, vector = vector
        let size = vector.count
        for pivot in 0..<size {
            for row in (pivot + 1)..<max(size, pivot + 1) {
                let share = matrix[row * size + pivot] / matrix[pivot * size + pivot]
                guard share != 0 else { continue }
                for column in pivot..<size { matrix[row * size + column] -= share * matrix[pivot * size + column] }
                vector[row] -= share * vector[pivot]
            }
        }
        for row in stride(from: size - 1, through: 0, by: -1) {
            for column in (row + 1)..<max(size, row + 1) { vector[row] -= matrix[row * size + column] * vector[column] }
            vector[row] /= matrix[row * size + row]
        }
        return vector
    }
}

/// Chance that falls the same way every time, so one library and history always give one order on every device.
struct SeededChance: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}
