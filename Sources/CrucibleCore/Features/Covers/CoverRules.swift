import Foundation

/// One kind of thing Crucible can cover until the viewer wants it.
package enum CoverTopic: String, CaseIterable, Hashable, Sendable {
    /// What critics and audiences score a title: Plex's own ratings, IMDb, Rotten Tomatoes, TMDB, Trakt.
    case scores
    /// How Trakt's votes spread, and how a title stands among others.
    case votes
    /// The viewer's own stars.
    case stars
    /// What people love and dislike about a title.
    case sentiments
    case comments
    /// The synopsis of a movie or a show.
    case synopses
    case episodeTitles
    case episodeSynopses
    case episodePictures

    package enum Group: CaseIterable, Sendable {
        case ratings, community, story, episodes

        package var topics: [CoverTopic] {
            switch self {
            case .ratings: [.scores, .votes, .stars]
            case .community: [.sentiments, .comments]
            case .story: [.synopses]
            case .episodes: [.episodeTitles, .episodeSynopses, .episodePictures]
            }
        }
    }

    /// What tells a viewer about an episode before they have seen it: what Spoiler Shield covers.
    package static let episodeDetails: Set<CoverTopic> = [.episodeTitles, .episodeSynopses, .episodePictures]

    /// The rules a topic can follow. The viewer's own stars are given after watching, so waiting for that would cover nothing.
    package var rules: [CoverRule] {
        self == .stars ? [.shown, .always] : CoverRule.allCases
    }

    var name: String { "cover.\(rawValue)" }
}

/// When a kind of thing is covered.
package enum CoverRule: String, CaseIterable, Hashable, Sendable {
    case shown
    case untilWatched
    case always
}

/// What a show or movie does instead of following the settings.
package enum CoverException: String, CaseIterable, Hashable, Sendable {
    /// Its episodes' titles, synopses and pictures stay covered until watched.
    case shield
    /// Everything about it is covered until watched.
    case covered
    /// Nothing about it is covered.
    case open
}

/// Rules for every topic at once, for someone who wants one answer.
package enum CoverPreset: String, CaseIterable, Hashable, Sendable {
    case everythingShown
    case noSpoilers
    case ownOpinion
    case everythingCovered

    package func rule(for topic: CoverTopic) -> CoverRule {
        switch self {
        case .everythingShown:
            return .shown
        case .noSpoilers:
            return CoverTopic.episodeDetails.contains(topic) || topic == .comments ? .untilWatched : .shown
        case .ownOpinion:
            return [.scores, .votes, .sentiments, .comments].contains(topic) ? .untilWatched : .shown
        case .everythingCovered:
            return topic.rules.contains(.untilWatched) ? .untilWatched : .shown
        }
    }
}

/// A title as the rules see it: what is on the page, which show or movie it belongs to, and whether it has been watched.
package struct CoverSubject: Hashable, Sendable {
    package enum Kind: Hashable, Sendable {
        case movie
        /// A show or one of its seasons, whose page lists episodes too.
        case show
        case episode

        /// What there is to cover about such a title.
        package var topics: [CoverTopic] {
            switch self {
            case .movie: CoverTopic.allCases.filter { !CoverTopic.episodeDetails.contains($0) }
            case .show: CoverTopic.allCases
            case .episode: CoverTopic.allCases.filter { $0 != .synopses }
            }
        }
    }

    /// The movie, show, season or episode itself.
    package let id: String
    /// The show or movie an exception is made for, the same for all of a show's episodes.
    package let title: String
    package let kind: Kind
    package let isWatched: Bool

    package init(id: String, title: String? = nil, kind: Kind = .show, isWatched: Bool) {
        self.id = id
        self.title = title ?? id
        self.kind = kind
        self.isWatched = isWatched
    }

    /// The same title once the viewer has watched it.
    package var watched: CoverSubject { CoverSubject(id: id, title: title, kind: kind, isWatched: true) }

    /// The topic the title's own synopsis falls under.
    package var synopsisTopic: CoverTopic { kind == .episode ? .episodeSynopses : .synopses }

    package init(_ item: PlexMetadata) {
        let (show, kind): (String?, Kind) = switch item.mediaType {
        case "episode": (item.grandparentRatingKey, .episode)
        case "season": (item.parentRatingKey, .show)
        case "show": (nil, .show)
        default: (nil, .movie)
        }
        self.init(id: Self.plex(item.id), title: Self.plex(show ?? item.id), kind: kind, isWatched: Self.isWatched(item))
    }

    /// A movie of the server Crucible is connected to, or an episode of the show `showKey`.
    package init(plexKey: String, showKey: String? = nil, isWatched: Bool) {
        self.init(id: Self.plex(plexKey), title: Self.plex(showKey ?? plexKey), kind: showKey == nil ? .movie : .episode, isWatched: isWatched)
    }

    /// An episode the server lacks, which nobody has watched here.
    package init(_ missing: MissingEpisode, showKey: String) {
        self.init(id: "\(Self.plex(showKey))/s\(missing.season)e\(missing.episode)", title: Self.plex(showKey), kind: .episode, isWatched: false)
    }

    package init(_ item: DiscoveryItem) {
        self.init(id: "trakt/\(item.id)", kind: item.kind == .movie ? .movie : .show, isWatched: false)
    }

    package init(_ subject: TraktCommunitySubject) {
        switch subject {
        case .movie(let id, _): self.init(id: "trakt/movie.\(id)", kind: .movie, isWatched: false)
        case .show(let id, _): self.init(id: "trakt/show.\(id)", isWatched: false)
        case .episode(let show, _, _, _, let id): self.init(id: "trakt/episode.\(id)", title: "trakt/show.\(show)", kind: .episode, isWatched: false)
        }
    }

    private static func plex(_ ratingKey: String) -> String {
        "\(ServerBootstrap.savedMachineIdentifier ?? "plex")/\(ratingKey)"
    }

    /// A show or a season is watched once every episode is; one whose episodes the server did not count is not.
    private static func isWatched(_ item: PlexMetadata) -> Bool {
        guard item.mediaType == "show" || item.mediaType == "season" else { return item.isWatched }
        guard let episodes = item.leafCount, episodes > 0 else { return false }
        return (item.viewedLeafCount ?? 0) >= episodes
    }
}
