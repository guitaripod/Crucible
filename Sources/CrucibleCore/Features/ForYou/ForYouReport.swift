import Foundation

/// What one library's kept For You order says of its own learning, for the sheet that explains the order.
package struct ForYouReport: Sendable {
    /// Whether an order has ever been worked out and kept.
    package let ordered: Bool
    /// What the fit of the weights said of itself; nil when the order goes by the usual weights or none is kept.
    package let learning: ForYouLearner.Learning?
    /// The viewer's plays in the library the weights were learned from.
    package let plays: Int
    /// The weights on screen, empty when none are kept.
    package let weights: [Double]
    /// The weights every viewer starts with in this library's kind.
    package let usual: [Double]
    /// How many titles have led the library and been passed over.
    package let passedOver: Int
    /// When the order on screen was worked out.
    package let rankedAt: Date

    package init(record: ForYouRecord, kind: LibraryGridKind) {
        ordered = !record.order.isEmpty
        learning = record.learning
        plays = record.learnedFrom.split(separator: "|").first.flatMap { Int($0) } ?? 0
        weights = record.weights
        usual = (kind == .show ? ForYouVector.usualShows : ForYouVector.usualFilms).values
        passedOver = record.passes.count
        rankedAt = record.rankedAt
    }
}