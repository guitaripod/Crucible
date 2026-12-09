import CrucibleCore
import Foundation

/// A section of the Discover feed: its switch and chips, the featured title, and a shelf or a skeleton of one.
enum DiscoveryFeedSection: Hashable {
    case header
    case hero
    case shelf(String)
    case skeletonHero
    case skeletonShelf(Int)
}

/// One item of the Discover feed, named so a shelf can be redrawn without rebuilding the feed.
enum DiscoveryFeedItem: Hashable {
    case header
    case hero
    case card(DiscoveryCardKey)
    case skeletonHero
    case skeleton(Int)
}

/// A card's place: the shelf it belongs to and the title it shows.
struct DiscoveryCardKey: Hashable {
    let shelf: String
    let item: String
}

/// A feed kept for a kind and the filters it was built with.
struct DiscoveryCachedFeed {
    let feed: DiscoveryFeed
    let filters: DiscoveryFilters
    let at: Date
}

/// The counts the feed uses while it loads and resolves availability.
enum DiscoveryFeedTuning {
    static let skeletonShelves = 2
    static let skeletonCards = 6
    static let availabilityShelfCount = 6
    static let availabilityCardCount = 8
    static let feedLifetime: TimeInterval = 5 * 60
    static let featuredGenres = [
        "drama", "comedy", "action", "thriller", "science-fiction",
        "horror", "romance", "documentary", "animation", "crime",
    ]
}
