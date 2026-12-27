import Foundation

/// A title of a library as the For You order sees it: what it is made of, how good people say it is, and what the viewer has
/// done with it so far.
package struct ForYouTitle: Equatable, Sendable {
    /// What two titles can have in common. A viewer's pull towards each is learned apart, since someone may follow a director
    /// whatever the genre, or a genre whoever made it.
    package enum Trait: Int, CaseIterable, Sendable {
        case genre, person, collection, studio, era
    }

    package var id: String
    package var name: String
    package var traits: [Trait: [String]]
    /// What critics and audiences give it, each out of ten.
    package var ratings: [Double]
    /// The viewer's own stars, out of ten.
    package var stars: Double?
    package var addedAt: TimeInterval?
    package var releasedAt: TimeInterval?
    package var plays: Int
    package var lastPlayedAt: TimeInterval?
    /// How much of it is watched: the place in a film, the share of a show's episodes.
    package var progress: Double
    /// How many episodes a show has; nil for a film.
    package var episodes: Int?

    package init(
        id: String,
        name: String = "",
        traits: [Trait: [String]] = [:],
        ratings: [Double] = [],
        stars: Double? = nil,
        addedAt: TimeInterval? = nil,
        releasedAt: TimeInterval? = nil,
        plays: Int = 0,
        lastPlayedAt: TimeInterval? = nil,
        progress: Double = 0,
        episodes: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.traits = traits
        self.ratings = ratings
        self.stars = stars
        self.addedAt = addedAt
        self.releasedAt = releasedAt
        self.plays = plays
        self.lastPlayedAt = lastPlayedAt
        self.progress = progress
        self.episodes = episodes
    }
}

/// The viewer watching a title: once, or `count` times in a day once a history is folded into days.
package struct ForYouPlay: Equatable, Sendable {
    package let id: String
    package let at: TimeInterval
    package var count: Int

    package init(id: String, at: TimeInterval, count: Int = 1) {
        self.id = id
        self.at = at
        self.count = count
    }
}
