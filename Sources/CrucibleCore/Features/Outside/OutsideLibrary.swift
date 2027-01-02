import Foundation

/// The library as Siri, a shortcut and a widget see it: no screen is up, and the app may have been started in the background only
/// to answer. Libraries the viewer leaves out of Home stay out here too.
package struct OutsideLibrary: Sendable {
    package typealias Fetch = @Sendable (PlexEndpoint) async throws -> PlexMediaContainer

    private let fetch: Fetch
    private let hubs: @Sendable () async throws -> PlexMediaContainer
    private let excluded: @Sendable () -> Set<Int>

    package init(api: APIClient) {
        fetch = { try await api.requestContainer($0) }
        hubs = { try await EssentialsCenter.hubs(api: api) }
        excluded = { LibraryVisibility.excluded }
    }

    package init(fetch: @escaping Fetch, hubs: @escaping @Sendable () async throws -> PlexMediaContainer, excluded: @escaping @Sendable () -> Set<Int> = { [] }) {
        self.fetch = fetch
        self.hubs = hubs
        self.excluded = excluded
    }

    /// The library of the server this app is signed in to; nil when it is signed in to none.
    package static func current() -> OutsideLibrary? {
        ServerBootstrap.connection().map { OutsideLibrary(api: APIClient(baseURL: $0.serverURI, token: $0.authToken)) }
    }

    /// The rows of Home.
    package func home() async throws -> HomeBuckets {
        HomeBuckets(hubs: try await hubs().Hub).visible(excluding: excluded())
    }

    /// What somebody who says "go on" means: what they stopped last, or what comes next when nothing is under way.
    package func goOn() async throws -> PlexMetadata? {
        let home = try await home()
        return home.continueWatching.first ?? home.onDeck.first
    }

    /// The films and shows `words` name, the likeliest first.
    package func titles(named words: String) async throws -> [PlexMetadata] {
        SpokenTitle.matches(for: words, in: try await found(words))
    }

    /// The one title `words` name; nil when there is none or several are as likely.
    package func title(named words: String) async throws -> PlexMetadata? {
        SpokenTitle.title(for: words, in: try await found(words))
    }

    package func titles(keys: [String]) async throws -> [PlexMetadata] {
        guard !keys.isEmpty else { return [] }
        return LibraryVisibility.shown(try await fetch(.items(ratingKeys: keys)).Metadata ?? [], excluding: excluded())
    }

    private func found(_ words: String) async throws -> [PlexMetadata] {
        let words = SearchQuery.normalized(words)
        guard SearchQuery.isSearchable(words) else { return [] }
        let hubs = try await fetch(.search(query: words)).Hub ?? []
        return LibraryVisibility.shown(hubs.flatMap { $0.Metadata ?? [] }, excluding: excluded())
    }
}
