import Foundation

/// What the Home sections show, derived from visible, de-duplicated buckets. The hero is the first
/// Continue Watching item, else the first On Deck item; it is not repeated in the rails below, and
/// Up Next skips anything already in Continue Watching. Under a Tonight I have budget only what can
/// finish inside it stays, the hero included.
package struct HomeArrangement: Sendable {
    package private(set) var hero: PlexMetadata?
    package private(set) var heroIsContinue = false
    package private(set) var continueRail: [PlexMetadata] = []
    package private(set) var upNext: [PlexMetadata] = []
    package private(set) var recent: [PlexMetadata] = []
    package private(set) var budget = TonightBudget.any
    /// How many titles the budget set aside for needing longer.
    package private(set) var setAside = 0

    package init() {}

    /// `rows` are the rows the viewer keeps on Home: a row turned off contributes nothing, not even the hero. `budget` keeps
    /// only what finishes inside it: what is left of a started title, the whole of the next one.
    package init(buckets: HomeBuckets, rows: Set<HomeRow> = Set(HomeRow.allCases), budget: TonightBudget = .any) {
        self.budget = budget
        var dropped = Set<String>()
        func fitting(_ items: [PlexMetadata], position: (PlexMetadata) -> Double) -> [PlexMetadata] {
            items.filter { item in
                let fits = budget.fits(item, position: position(item))
                if !fits { dropped.insert(item.id) }
                return fits
            }
        }
        recent = rows.contains(.recentlyAdded) ? fitting(buckets.recent) { $0.resumeSecs } : []
        let showsUpNext = rows.contains(.upNext)
        let resumable = rows.contains(.continueWatching) ? fitting(buckets.continueWatching.filter { $0.continueSecs > 0 }) { $0.continueSecs } : []
        let nextOnly = showsUpNext ? fitting(buckets.continueWatching.filter { $0.continueSecs == 0 }) { $0.resumeSecs } : []
        let onDeck = showsUpNext ? fitting(buckets.onDeck) { $0.resumeSecs } : []
        let kept = Set((recent + resumable + nextOnly + onDeck).map(\.id))
        setAside = dropped.subtracting(kept).count
        if let first = resumable.first {
            hero = first
            heroIsContinue = true
            continueRail = Array(resumable.dropFirst())
        } else if let first = onDeck.first {
            hero = first
        }
        var seen = Set(resumable.map(\.id)).union(hero.map { [$0.id] } ?? [])
        upNext = (onDeck + nextOnly).filter { seen.insert($0.id).inserted }
    }

    package var isEmpty: Bool { hero == nil && continueRail.isEmpty && upNext.isEmpty && recent.isEmpty }

    /// Home has titles, shown or set aside by the budget: the Tonight I have choice and the rows that only make sense
    /// beside content stay on screen even when the budget leaves nothing.
    package var hasContent: Bool { !isEmpty || setAside > 0 }

    /// The budget left nothing: Home says so and offers to show everything, rather than calling the server empty.
    package var nothingFits: Bool { isEmpty && setAside > 0 }

    package var heroEyebrow: String {
        heroIsContinue ? String(localized: "Continue Watching") : String(localized: "Up Next")
    }

    package func items(for bucket: HomeBucket) -> [PlexMetadata] {
        switch bucket {
        case .hero: return hero.map { [$0] } ?? []
        case .continueWatching: return continueRail
        case .upNext: return upNext
        case .recentlyAdded: return recent
        }
    }

    /// The cards of a rail when the hero cannot take focus: the hero item stays at the head of the rail
    /// it was lifted from, so every card remains reachable. `.hero` is the hero alone.
    package func shelf(for bucket: HomeBucket) -> [PlexMetadata] {
        switch bucket {
        case .hero: return items(for: .hero)
        case .continueWatching: return (heroIsContinue ? items(for: .hero) : []) + continueRail
        case .upNext: return (heroIsContinue ? [] : items(for: .hero)) + upNext
        case .recentlyAdded: return recent
        }
    }

    /// Section or eyebrow text for a bucket; the hero reads as whichever rail it was lifted from.
    package func title(for bucket: HomeBucket) -> String {
        switch bucket {
        case .hero: return heroEyebrow
        case .continueWatching: return String(localized: "Continue Watching")
        case .upNext: return String(localized: "Up Next")
        case .recentlyAdded: return String(localized: "Recently Added")
        }
    }

    /// The This Week card only shows alongside content, and only once there is watch time to show.
    package func showsWeekCard(hasWeekActivity: Bool) -> Bool {
        hasContent && hasWeekActivity
    }
}
