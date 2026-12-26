import Foundation
import MidgarCore

@MainActor
package final class SearchSession {
    package nonisolated static let defaultDebounce = Duration.milliseconds(300)
    /// How long the field has to hold still after the results are in before a description is sent to be understood.
    package nonisolated static let defaultPause = Duration.milliseconds(600)

    package var onChange: ((SearchState) -> Void)?
    package private(set) var state: SearchState = .idle(SearchIdleContent(recents: [], genres: [], recentlyAdded: []))
    package private(set) var resultsQuery: String?

    private let loader: SearchLoader
    private let recentsStore: SearchRecentsStore
    private let debounce: Duration
    private let pause: Duration
    private var query = ""
    private var scope: SearchScope = .all
    private var activeQuery: String?
    private var results: SearchResults?
    private var genres: [SearchGenre] = []
    private var recentlyAdded: [PlexMetadata] = []
    private var searchTask: Task<Void, Never>?
    private var idleTask: Task<Void, Never>?
    private var findTask: Task<Void, Never>?
    private var readinessTask: Task<Void, Never>?
    /// Whether Crucible Server can find titles from a description, as it last said.
    private var canFind = false
    /// The query being worked out now.
    private var findingQuery: String?

    package init(
        loader: SearchLoader,
        recents: SearchRecentsStore = .preferences,
        debounce: Duration = SearchSession.defaultDebounce,
        pause: Duration = SearchSession.defaultPause
    ) {
        self.loader = loader
        self.recentsStore = recents
        self.debounce = debounce
        self.pause = pause
    }

    deinit {
        searchTask?.cancel()
        idleTask?.cancel()
        findTask?.cancel()
        readinessTask?.cancel()
    }

    private var isSearching: Bool {
        SearchQuery.isSearchable(query)
    }

    /// Shows the idle content and loads the genres and recently added titles behind it.
    package func start() {
        checkFinder()
        showIdle()
        loadIdle()
    }

    /// Refreshes the idle content when the screen comes back. A query still in the field is restored instead: a search that
    /// `suspend()` interrupted runs again, and results that changed in the meantime are rendered again.
    package func resume() {
        checkFinder()
        guard !isSearching else {
            restoreSearch()
            return
        }
        showIdle()
        loadIdle()
    }

    /// Runs the search on screen again in place, without a loading state, after the server changed what its titles show:
    /// watched state, progress, a title arriving or leaving. With no search in the field, the idle content loads again.
    package func refresh() {
        guard isSearching else {
            loadIdle()
            return
        }
        guard query == resultsQuery, activeQuery == query || activeQuery == nil else { return }
        performSearch(query: query, debounce: false, keepsResultsOnFailure: true)
    }

    /// Cancels in-flight work when the screen goes away. A query that never produced results is forgotten so it can run again.
    package func suspend() {
        searchTask?.cancel()
        idleTask?.cancel()
        stopFinding()
        if activeQuery != resultsQuery { activeQuery = nil }
    }

    /// Feeds the search field's text and scope. Queries shorter than the minimum return to idle; a query that already has
    /// results (a scope change, for instance) re-renders from them; a new query runs after the debounce.
    package func update(query raw: String?, scope: SearchScope) {
        self.scope = scope
        let query = SearchQuery.normalized(raw)
        self.query = query
        guard SearchQuery.isSearchable(query) else {
            searchTask?.cancel()
            stopFinding()
            activeQuery = nil
            results = nil
            resultsQuery = nil
            showIdle()
            return
        }
        if query == resultsQuery {
            cancelSearchInFlight(unlessFor: query)
            renderResults()
        } else if query != activeQuery {
            performSearch(query: query, debounce: true)
        }
    }

    /// Backspacing to the query whose results are on screen leaves the newer search running; its answer would replace results that
    /// match the field again, so it is dropped.
    private func cancelSearchInFlight(unlessFor query: String) {
        guard activeQuery != query else { return }
        searchTask?.cancel()
        activeQuery = query
    }

    /// Runs a recent search straight away, with the scope reset to All.
    package func select(recent recentQuery: String) {
        query = recentQuery
        scope = .all
        if recentQuery == resultsQuery {
            searchTask?.cancel()
            activeQuery = recentQuery
            renderResults()
        } else {
            performSearch(query: recentQuery, debounce: false)
        }
    }

    /// Runs the failed query again, but only while it is still what the search field holds.
    package func retry(_ failedQuery: String) {
        guard query == failedQuery else { return }
        performSearch(query: failedQuery, debounce: false)
    }

    /// Records the current query in the recent searches. Call it when a search result is opened.
    package func rememberCurrentQuery() {
        recentsStore.update { $0.remember(query) }
    }

    package func clearRecents() {
        recentsStore.update { $0.clear() }
        showIdle()
    }

    package func removeRecent(_ recentQuery: String) {
        recentsStore.update { $0.remove(recentQuery) }
        showIdle()
    }

    private func emit(_ newState: SearchState) {
        state = newState
        onChange?(newState)
    }

    private func showIdle() {
        emit(.idle(SearchIdleContent(recents: recentsStore.load(), genres: genres, recentlyAdded: recentlyAdded)))
    }

    private func loadIdle() {
        idleTask?.cancel()
        idleTask = Task { [weak self, loader] in
            async let loadedGenres = loader.genres()
            async let loadedRecent = loader.recentlyAdded()
            let (newGenres, newRecent) = await (loadedGenres, loadedRecent)
            guard !Task.isCancelled, let self else { return }
            genres = newGenres
            recentlyAdded = newRecent
            if !isSearching { showIdle() }
        }
    }

    /// `keepsResultsOnFailure` is for a search run again behind results already on screen: a failure leaves them there.
    private func performSearch(query: String, debounce: Bool, keepsResultsOnFailure: Bool = false) {
        searchTask?.cancel()
        if query != findingQuery { stopFinding() }
        activeQuery = query
        if resultsQuery == nil { emit(.loading) }
        searchTask = Task { [weak self, loader, delay = self.debounce] in
            if debounce {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled, let self else { return }
            let keptElsewhere = keepsResultsOnFailure && resultsQuery == query ? results?.elsewhere : nil
            let keptFound = keepsResultsOnFailure && resultsQuery == query ? results?.found : nil
            let seerrTask: Task<[SeerrSearchHit], Never>? = SeerrAccount.shared.isConnected && keptElsewhere == nil ? Task { await SeerrTitles.shared.search(query) } : nil
            do {
                var found = try await loader.search(query: query)
                guard !Task.isCancelled else { return }
                let settled = await settleSeerr(seerrTask)
                guard !Task.isCancelled else { return }
                found.elsewhere = keptElsewhere ?? settled ?? []
                if let keptFound { found.found = await loader.refreshed(keptFound) }
                guard !Task.isCancelled else { return }
                results = found
                resultsQuery = query
                renderResults()
                if settled == nil, let seerrTask {
                    let late = await seerrTask.value
                    guard !Task.isCancelled, resultsQuery == query, !late.isEmpty else { return }
                    let known = results?.elsewhere ?? []
                    results?.elsewhere = Self.merged(known, late)
                    renderResults()
                }
            } catch {
                guard !Task.isCancelled, (error as? URLError)?.code != .cancelled else { return }
                MidgarLog.error("Search failed query=\(query): \(error.localizedDescription)", category: .networking)
                guard !keepsResultsOnFailure || resultsQuery != query else { return }
                activeQuery = nil
                results = nil
                resultsQuery = nil
                emit(.failed(query: query, message: error.localizedDescription))
            }
        }
    }

    /// Seerr's results when they come in step with the server's, so both appear together; nil when they are still on the way.
    private func settleSeerr(_ task: Task<[SeerrSearchHit], Never>?) async -> [SeerrSearchHit]? {
        guard let task else { return [] }
        return await Settle.value(of: task, within: .milliseconds(400))
    }

    private func restoreSearch() {
        if query == resultsQuery {
            renderResults(onlyIfChanged: true)
        } else if query != activeQuery {
            performSearch(query: query, debounce: false)
        }
    }

    /// Whether the results on screen still wait for what their query means.
    private var awaitsFinding: Bool {
        guard canFind, let results, let query = resultsQuery else { return false }
        return results.found == nil && results.leavesUnanswered(query)
    }

    /// Asks again whether descriptions can be understood, as a server can be paired, updated or switched off while the
    /// screen is away.
    private func checkFinder() {
        readinessTask?.cancel()
        readinessTask = Task { [weak self, loader] in
            let canFind = await loader.canFind()
            guard !Task.isCancelled, let self, canFind != self.canFind else { return }
            self.canFind = canFind
            if !canFind { stopFinding() }
            if isSearching { renderResults(onlyIfChanged: true) }
        }
    }

    private func stopFinding() {
        findTask?.cancel()
        findingQuery = nil
    }

    /// Has the query on screen understood once the field holds still, unless that is under way.
    private func findIfNeeded() {
        guard awaitsFinding, let query = resultsQuery, query == self.query, findingQuery != query else { return }
        findTask?.cancel()
        findingQuery = query
        findTask = Task { [weak self, loader, pause] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            var found = SearchFound()
            do {
                found = try await loader.find(query: query)
            } catch {
                guard !Task.isCancelled else { return }
                MidgarLog.notice("Finding a described title failed: \(error)", category: .networking)
            }
            let requestable = await Self.requestable(found.missing)
            guard !Task.isCancelled, let self, resultsQuery == query else { return }
            findingQuery = nil
            results?.found = found
            let known = results?.elsewhere ?? []
            results?.elsewhere = Self.merged(requestable, known)
            renderResults()
        }
    }

    /// The missing titles as Seerr knows them, to request, when it is connected.
    private static func requestable(_ missing: [MissingTitle]) async -> [SeerrSearchHit] {
        guard SeerrAccount.shared.isConnected else { return [] }
        var hits = [SeerrSearchHit]()
        for title in missing {
            let found = await SeerrTitles.shared.search(title.title).first { hit in
                (hit.kind == .tv) == title.isShow && Self.isSameYear(title.year, hit.year)
            }
            if let found { hits.append(found) }
        }
        return hits
    }

    /// Whether two release years can be one title's: catalogs differ by a year at times, or do not say.
    private static func isSameYear(_ one: Int?, _ other: Int?) -> Bool {
        guard let one, let other else { return true }
        return abs(one - other) <= 1
    }

    private static func merged(_ first: [SeerrSearchHit], _ rest: [SeerrSearchHit]) -> [SeerrSearchHit] {
        first + rest.filter { hit in !first.contains { $0.kind == hit.kind && $0.tmdbID == hit.tmdbID } }
    }

    private func rendering(of results: SearchResults, for query: String) -> SearchState {
        var parts = results.parts(for: scope)
        parts.isLooking = awaitsFinding
        guard parts.isEmpty else { return .results(query: query, parts: parts) }
        if parts.isLooking { return .looking(query: query) }
        if scope == .all, let title = results.found?.missing.first { return .missing(query: query, title: title) }
        return .empty(query: query, scope: scope)
    }

    private func renderResults(onlyIfChanged: Bool = false) {
        guard let results, let query = resultsQuery else { return }
        defer { findIfNeeded() }
        let rendered = rendering(of: results, for: query)
        guard !onlyIfChanged || rendered != state else { return }
        emit(rendered)
    }
}
