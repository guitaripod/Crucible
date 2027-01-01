import Foundation

package struct GenreSource: Hashable, Sendable {
    package let sectionId: String
    package let key: String

    package init(sectionId: String, key: String) {
        self.sectionId = sectionId
        self.key = key
    }
}

package struct SearchGenre: Hashable, Sendable {
    package let title: String
    package let sources: [GenreSource]

    package init(title: String, sources: [GenreSource]) {
        self.title = title
        self.sources = sources
    }
}

package enum SearchItem: Hashable, Sendable {
    case recent(String)
    case genre(SearchGenre)
    case recentlyAdded(PlexMetadata)
    case top(PlexMetadata)
    case movie(PlexMetadata)
    case show(PlexMetadata)
    case episode(PlexMetadata)
    /// Shown while what a description means is being worked out.
    case looking(show: String?)
    /// The way to have it worked out, when it waits to be asked.
    case offer(SceneOffer)
    /// Another title the description may mean, with why.
    case found(FoundTitle)
    /// A title like the one found.
    case similar(PlexMetadata)
    /// A title only Seerr found, to request.
    case elsewhere(SeerrSearchHit)

    package var metadata: PlexMetadata? {
        switch self {
        case .recent, .genre, .elsewhere, .looking, .offer: return nil
        case .found(let title): return title.item
        case .recentlyAdded(let m), .top(let m), .movie(let m), .show(let m), .episode(let m), .similar(let m): return m
        }
    }

    package var isSearchResult: Bool {
        switch self {
        case .top, .movie, .show, .episode, .elsewhere, .found, .similar: return true
        case .recent, .genre, .recentlyAdded, .looking, .offer: return false
        }
    }
}

package struct SearchResults: Sendable {
    package let ordered: [PlexMetadata]
    /// What Seerr found that the server does not have, when Seerr is connected.
    package var elsewhere: [SeerrSearchHit] = []
    /// What Crucible Server or the model made of the words, once it was asked and answered.
    package var found: SearchFound?

    package init(hubs: [PlexHub], excluding excluded: Set<Int> = []) {
        var seen = Set<String>()
        var flat = [PlexMetadata]()
        for hub in hubs {
            for item in LibraryVisibility.shown(hub.Metadata ?? [], excluding: excluded) where Self.supportedTypes.contains(item.mediaType) {
                if seen.insert(item.id).inserted { flat.append(item) }
            }
        }
        ordered = flat
    }

    private static let supportedTypes: Set<String> = ["movie", "show", "episode"]

    package struct Parts: Equatable, Sendable {
        package let top: PlexMetadata?
        package let movies: [PlexMetadata]
        package let shows: [PlexMetadata]
        package let episodes: [PlexMetadata]
        package var elsewhere: [SeerrSearchHit] = []
        /// Why the top result is the one described and where its scene begins, when Crucible Server found it.
        package var topFound: FoundTitle?
        /// The other titles the description may mean, likeliest first.
        package var found: [FoundTitle] = []
        package var similar: [PlexMetadata] = []
        /// Whether what the words mean is still being worked out.
        package var isLooking = false
        /// The show whose episodes are being looked through, once that is known.
        package var lookingThrough: String?
        /// Offered when the words may describe a scene and nothing works them out unasked.
        package var offer: SceneOffer?

        package var isEmpty: Bool { top == nil && elsewhere.isEmpty }

        package static let empty = Parts(top: nil, movies: [], shows: [], episodes: [])
    }

    package func parts(for scope: SearchScope) -> Parts {
        let named = ordered.filter { scope.includes($0.mediaType) }
        let described = (found?.titles ?? []).filter { scope.includes($0.item.mediaType) }
        let similar = (found?.similar ?? []).filter { scope.includes($0.mediaType) }
        let top = described.first { $0.isLikely }?.item ?? named.first ?? described.first?.item
        let shownAbove = Set(described.map(\.item.id) + similar.map(\.id))
        let visible = named.filter { !shownAbove.contains($0.id) }
        return Parts(
            top: top,
            movies: visible.filter { $0.mediaType == "movie" },
            shows: visible.filter { $0.mediaType == "show" },
            episodes: visible.filter { $0.mediaType == "episode" },
            elsewhere: elsewhere.filter { hit in
                switch scope {
                case .all: return true
                case .movies: return hit.kind == .movie
                case .shows: return hit.kind == .tv
                case .episodes: return false
                }
            },
            topFound: described.first { $0.item.id == top?.id },
            found: described.filter { $0.item.id != top?.id },
            similar: similar.filter { $0.id != top?.id }
        )
    }

    private static let shortestDescription = 3
    private static let fewestDescribingWords = 3

    /// Whether `query` reads as a description or a misspelling rather than a name: nothing was found for it, or it is
    /// several words and no title found has them all.
    package func leavesUnanswered(_ query: String) -> Bool {
        guard query.count >= Self.shortestDescription else { return false }
        guard !ordered.isEmpty else { return true }
        let words = Self.plain(query).split { !$0.isLetter && !$0.isNumber }
        guard words.count >= Self.fewestDescribingWords else { return false }
        return !ordered.contains { item in
            let name = Self.plain([item.grandparentTitle, item.title].compactMap { $0 }.joined(separator: " "))
            return words.allSatisfy { name.contains($0) }
        }
    }

    private static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).filter { $0 != "'" && $0 != "\u{2019}" }
    }
}

/// The offer to work out what a description means, for when the words leave the device to do it. It says what is sent, what
/// it costs this viewer, and what went wrong when it was asked and gave no answer.
package struct SceneOffer: Hashable, Sendable {
    package let access: ProTasteAccess
    package let trouble: HostedBrainError?

    package init(access: ProTasteAccess, trouble: HostedBrainError? = nil) {
        self.access = access
        self.trouble = trouble
    }
}

package struct SearchIdleContent: Equatable, Sendable {
    package let recents: [String]
    package let genres: [SearchGenre]
    package let recentlyAdded: [PlexMetadata]

    package var isEmpty: Bool { recents.isEmpty && genres.isEmpty && recentlyAdded.isEmpty }
}

package enum SearchState: Equatable, Sendable {
    case idle(SearchIdleContent)
    case loading
    case results(query: String, parts: SearchResults.Parts)
    case empty(query: String, scope: SearchScope)
    /// Nothing was found by name, and what the words mean can be worked out if the viewer asks.
    case offer(query: String, offer: SceneOffer)
    /// Nothing was found by name and what the words mean is being worked out.
    case looking(query: String, show: String? = nil)
    /// What the words mean is known, and it is not on the server.
    case missing(query: String, title: MissingTitle)
    case failed(query: String, message: String)
}
