import Foundation

/// The titles that take turns at the top of Home on iPhone and iPad: the one Home leads with, then the next episode, the
/// newest arrivals and one more started title, each under the reason it is there.
package struct HomeStage: Equatable, Sendable {
    package struct Page: Equatable, Sendable {
        package let id: String
        /// The row the title comes from, whose name is the reason it is on the stage.
        package let bucket: HomeBucket
        package let isLead: Bool
    }

    package static let limit = 5

    package private(set) var pages: [Page] = []

    package init() {}

    /// Only a title with a backdrop of its own follows the lead: a home video's frame or a poster stretched across the screen
    /// makes a poor stage. A show stands on it once, whichever of its episodes comes first. A Home with nothing in progress
    /// and nothing next is led by its newest arrival.
    package init(arrangement: HomeArrangement) {
        var seen = Set<String>()
        func add(_ item: PlexMetadata?, _ bucket: HomeBucket, isLead: Bool = false) {
            guard let item, pages.count < Self.limit, seen.insert(Self.title(of: item)).inserted else { return }
            pages.append(Page(id: item.id, bucket: bucket, isLead: isLead))
        }
        func pick(_ items: [PlexMetadata], _ count: Int, _ bucket: HomeBucket) {
            let fresh = items.filter { Self.hasBackdrop($0) && !seen.contains(Self.title(of: $0)) }
            fresh.prefix(count).forEach { add($0, bucket) }
        }
        add(arrangement.hero, arrangement.heroIsContinue ? .continueWatching : .upNext, isLead: true)
        pick(arrangement.upNext, 1, .upNext)
        pick(arrangement.recent.filter { $0.viewCount ?? 0 == 0 }, 2, .recentlyAdded)
        pick(arrangement.continueRail, 1, .continueWatching)
    }

    /// Where the page for `id` is now, for a stage that is redrawn while the viewer is on one of its pages.
    package func index(of id: String?) -> Int { pages.firstIndex { $0.id == id } ?? 0 }

    private static func title(of item: PlexMetadata) -> String {
        switch item.type {
        case "episode": item.grandparentRatingKey ?? item.id
        case "season": item.parentRatingKey ?? item.id
        default: item.id
        }
    }

    private static func hasBackdrop(_ item: PlexMetadata) -> Bool {
        (item.type == "episode" ? item.grandparentArt ?? item.art : item.art) != nil
    }
}
