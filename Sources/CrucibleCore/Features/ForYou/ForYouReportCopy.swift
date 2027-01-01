import Foundation

/// What a For You order says about itself, in words for the viewer rather than in the numbers it was worked out with.
extension ForYouReport {
    package static let title = String(localized: "About This Order", comment: "Menu item and title of the sheet that explains a library's For You order")

    package struct Section: Equatable, Sendable {
        package let title: String
        package let lines: [String]
    }

    /// The one sentence that says whose order this is.
    package var headline: String {
        guard ordered else {
            return String(localized: "This library has no order yet. One is made when you open it.", comment: "For You order sheet: nothing has been worked out yet")
        }
        guard let learning else {
            return String(localized: "What this order goes by is shown here once the next one is made.", comment: "For You order sheet: the order on screen was made before the app kept its explanation")
        }
        if learning.own {
            return String(localized: "Learned from the last \(learning.picks) titles you picked here.", comment: "For You order sheet: the order is the viewer's own")
        }
        if learning.picks < ForYouLearner.fewest {
            return String(localized: "This is the usual order until you have picked \(ForYouLearner.fewest) titles here. So far: \(learning.picks).", comment: "For You order sheet: too little was watched to learn from")
        }
        return String(localized: "The usual order already fits what you pick here best.", comment: "For You order sheet: an order of the viewer's own would foretell their picks no better")
    }

    package var sections: [Section] {
        var sections = [Section(title: String(localized: "What It Learns From", comment: "Heading on the For You order sheet"), lines: [
            String(localized: "The watch history your server keeps for this library. The order is worked out on this device.", comment: "For You order sheet"),
        ])]
        let leanings = leaningLines
        if !leanings.isEmpty {
            sections.append(Section(title: String(localized: "How Yours Differs", comment: "Heading on the For You order sheet: how the viewer's own order differs from the usual one"), lines: leanings))
        }
        var changes: [String] = []
        if ordered {
            let made = rankedAt.formatted(.relative(presentation: .named))
            changes.append(String(localized: "Last made: \(made).", comment: "For You order sheet: when the order on screen was worked out, such as 'Last made: 2 hours ago.'"))
        }
        changes.append(String(localized: "It holds still while you look. What you watch counts the next time you come back.", comment: "For You order sheet: when the order changes"))
        if passedOver > 0 {
            changes.append(String(localized: "Titles that were at the top and that you passed over: \(passedOver). They move down, and each starts fresh after \(ForYouRecord.forgiven) days.", comment: "For You order sheet: titles shown first again and again but never picked"))
        }
        sections.append(Section(title: String(localized: "When It Changes", comment: "Heading on the For You order sheet"), lines: changes))
        return sections
    }

    /// The whole explanation as one text, for a screen that shows a text.
    package var text: String {
        ([headline] + sections.map { ([$0.title] + $0.lines).joined(separator: "\n") }).joined(separator: "\n\n")
    }

    private var leaningLines: [String] {
        guard learning?.own == true else { return [] }
        let (more, less) = leanings
        var lines: [String] = []
        if !more.isEmpty {
            lines.append(String(localized: "Counts for more: \(Self.listed(more)).", comment: "For You order sheet: a list such as 'genres, studios'"))
        }
        if !less.isEmpty {
            lines.append(String(localized: "Counts for less: \(Self.listed(less)).", comment: "For You order sheet: a list such as 'genres, studios'"))
        }
        return lines
    }

    /// What counts clearly more and clearly less than usual, the clearest first and at most four of each.
    var leanings: (more: [Trait], less: [Trait]) {
        guard weights.count == ForYouSignal.count, usual.count == ForYouSignal.count else { return ([], []) }
        let strays = Trait.allCases.map { trait in
            (trait: trait, by: trait.signals.reduce(0) { $0 + weights[$1.rawValue] - usual[$1.rawValue] })
        }.filter { abs($0.by) >= Self.clearly }.sorted { abs($0.by) > abs($1.by) }
        return (Array(strays.filter { $0.by > 0 }.prefix(4).map(\.trait)), Array(strays.filter { $0.by < 0 }.prefix(4).map(\.trait)))
    }

    /// A weight that moved less than this changes nothing a viewer could see.
    private static let clearly = 0.1

    private static func listed(_ traits: [Trait]) -> String {
        traits.map(\.name).formatted(.list(type: .and, width: .narrow))
    }

    /// What a viewer can tell apart. The same trait over days and over weeks is one to them.
    enum Trait: CaseIterable {
        case genres, people, collections, studios, decades, ratings, stars, added, released, underway, watched, again

        var signals: [ForYouSignal] {
            switch self {
            case .genres: [.genre, .mood]
            case .people: [.person]
            case .collections: [.collection]
            case .studios: [.studio]
            case .decades: [.era]
            case .ratings: [.acclaim]
            case .stars: [.stars]
            case .added: [.fresh, .arrival]
            case .released: [.release]
            case .underway: [.underway]
            case .watched: [.current, .lately]
            case .again: [.seen]
            }
        }

        var name: String {
            switch self {
            case .genres: String(localized: "genres", comment: "For You order sheet, in a list of what counts for more or less")
            case .people: String(localized: "cast and directors", comment: "For You order sheet, in a list of what counts for more or less")
            case .collections: String(localized: "collections", comment: "For You order sheet, in a list of what counts for more or less")
            case .studios: String(localized: "studios", comment: "For You order sheet, in a list of what counts for more or less")
            case .decades: String(localized: "decades", comment: "For You order sheet, in a list of what counts for more or less")
            case .ratings: String(localized: "critics and audiences", comment: "For You order sheet, in a list of what counts for more or less: how well others rate a title")
            case .stars: String(localized: "your own stars", comment: "For You order sheet, in a list of what counts for more or less: the ratings the viewer gave")
            case .added: String(localized: "recently added", comment: "For You order sheet, in a list of what counts for more or less")
            case .released: String(localized: "newly released", comment: "For You order sheet, in a list of what counts for more or less")
            case .underway: String(localized: "already started", comment: "For You order sheet, in a list of what counts for more or less: titles begun and not finished")
            case .watched: String(localized: "watched lately", comment: "For You order sheet, in a list of what counts for more or less")
            case .again: String(localized: "watched before", comment: "For You order sheet, in a list of what counts for more or less")
            }
        }
    }
}
