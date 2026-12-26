import Foundation

package struct SearchLoader: Sendable {
    package typealias Fetch = @Sendable (PlexEndpoint) async throws -> PlexMediaContainer

    package static let maxGenres = 8
    private static let pageSize = 100
    private static let maxItemsPerSource = 2000

    private let fetch: Fetch
    private let excludedLibraries: @Sendable () -> Set<Int>
    private let finder: SearchFinder?

    package init(api: APIClient) {
        finder = .current
        fetch = { try await api.requestContainer($0) }
        excludedLibraries = { LibraryVisibility.excluded }
    }

    /// `excludedLibraries` are the libraries whose titles search leaves out, as `LibraryVisibility` keeps them in the app.
    package init(fetch: @escaping Fetch, excludedLibraries: @escaping @Sendable () -> Set<Int> = { [] }, finder: SearchFinder? = nil) {
        self.finder = finder
        self.fetch = fetch
        self.excludedLibraries = excludedLibraries
    }

    package func search(query: String) async throws -> SearchResults {
        let container = try await fetch(.search(query: query))
        return SearchResults(hubs: container.Hub ?? [], excluding: excludedLibraries())
    }

    /// Whether something can find titles from a description now.
    package func canFind() async -> Bool {
        await finder?.isAvailable() ?? false
    }

    /// What `query` describes, with the titles as Plex has them.
    package func find(query: String) async throws -> SearchFound {
        guard let finder else { return SearchFound() }
        let answer = try await finder.find(query, excludedLibraries())
        return SearchFound(answer, items: try await items(ratingKeys: answer.matches.map(\.ratingKey) + answer.similar.map(\.ratingKey)))
    }

    /// `found` with what Plex says of its titles now, or as it was when Plex does not answer.
    package func refreshed(_ found: SearchFound) async -> SearchFound {
        guard let items = try? await items(ratingKeys: found.ratingKeys) else { return found }
        return found.refreshed(with: items)
    }

    private func items(ratingKeys: [String]) async throws -> [PlexMetadata] {
        guard !ratingKeys.isEmpty else { return [] }
        return LibraryVisibility.shown(try await fetch(.items(ratingKeys: ratingKeys)).Metadata ?? [], excluding: excludedLibraries())
    }

    package func genres() async -> [SearchGenre] {
        guard let sections = try? await fetch(.sections) else { return [] }
        let excluded = excludedLibraries()
        let sectionIds = (sections.Directory ?? [])
            .filter { ($0.type == "movie" || $0.type == "show") && LibraryVisibility.shows(section: $0.key.flatMap { Int($0) }, excluding: excluded) }
            .compactMap(\.key)

        var order = [String]()
        var titles = [String: String]()
        var sources = [String: [GenreSource]]()
        for sectionId in sectionIds {
            guard let container = try? await fetch(.sectionGenres(sectionId: sectionId)) else { continue }
            for directory in container.Directory ?? [] {
                guard let key = directory.key, let title = directory.title else { continue }
                let merged = title.lowercased()
                if titles[merged] == nil {
                    titles[merged] = title
                    order.append(merged)
                }
                sources[merged, default: []].append(GenreSource(sectionId: sectionId, key: key))
            }
        }
        return order.prefix(Self.maxGenres).compactMap { merged in
            guard let title = titles[merged], let genreSources = sources[merged] else { return nil }
            return SearchGenre(title: title, sources: genreSources)
        }
    }

    package func recentlyAdded() async -> [PlexMetadata] {
        guard let container = try? await fetch(.recentlyAdded(start: 0, size: 30)) else { return [] }
        var seen = Set<String>()
        let items = LibraryVisibility.shown(container.Metadata ?? [], excluding: excludedLibraries()).filter {
            ["movie", "show", "season", "episode"].contains($0.mediaType) && seen.insert($0.id).inserted
        }
        return Preferences.mergesDuplicateTitles ? LibraryDuplicates.folded(items) : items
    }

    /// Every title tagged with the genre across all of its library sections, de-duplicated and sorted by title.
    package func items(genre: SearchGenre) async throws -> [PlexMetadata] {
        let batches = try await withThrowingTaskGroup(of: [PlexMetadata].self) { group in
            for source in genre.sources {
                group.addTask { try await allItems(source: source) }
            }
            var collected = [[PlexMetadata]]()
            for try await batch in group { collected.append(batch) }
            return collected
        }
        var seen = Set<String>()
        let unique = batches.flatMap { $0 }.filter { seen.insert($0.id).inserted }
        return (Preferences.mergesDuplicateTitles ? LibraryDuplicates.folded(unique) : unique)
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// One page of a genre's titles in one library section, in the order the server keeps for `sort`, with the
    /// section's total for that genre.
    package func genrePage(source: GenreSource, start: Int, size: Int, sort: ListSort = ListSort(.title)) async throws -> (items: [PlexMetadata], total: Int?) {
        let container = try await fetch(
            .sectionItems(sectionId: source.sectionId, sort: sort.serverKey ?? LibraryGridOptions.titleAscending, genre: source.key, start: start, size: size)
        )
        return (container.Metadata ?? [], container.totalSize)
    }

    private func allItems(source: GenreSource) async throws -> [PlexMetadata] {
        var collected = [PlexMetadata]()
        var start = 0
        while start < Self.maxItemsPerSource {
            try Task.checkCancellation()
            let page = try await genrePage(source: source, start: start, size: Self.pageSize)
            collected.append(contentsOf: page.items)
            let total = page.total ?? 0
            start += Self.pageSize
            if page.items.count < Self.pageSize || (total > 0 && start >= total) { break }
        }
        return collected
    }
}
