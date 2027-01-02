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
    private let pro: ProAccess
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
    /// What can find titles from a description, as it last said.
    private var finder: SearchFinder?
    /// The query being worked out now.
    private var findingQuery: String?
    /// The show whose episodes are being looked through for it.
    private var findingShow: String?
    /// A description asked for from outside, worked out as soon as its plain results are in.
    private var askedFor: String?
    /// Why the query on screen was not worked out when the viewer asked.
    private var trouble: HostedBrainError?

    package init(
        loader: SearchLoader,
        recents: SearchRecentsStore = .preferences,
        pro: ProAccess = .shared,
        debounce: Duration = SearchSession.defaultDebounce,
        pause: Duration = SearchSession.defaultPause
    ) {
        self.loader = loader
        self.recentsStore = recents
        self.pro = pro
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
            trouble = nil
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

    /// Runs a description somebody gave to Siri or a shortcut, which is the press for it too.
    package func find(described words: String) {
        askedFor = words
        select(recent: words)
        findWhatWasAsked()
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
                if resultsQuery != query { trouble = nil }
                results = found
                resultsQuery = query
                renderResults()
                findWhatWasAsked()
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

    /// Whether the results on screen leave their query open to being worked out.
    private var isOpen: Bool {
        guard let results, let query = resultsQuery else { return false }
        return results.found == nil && results.leavesUnanswered(query)
    }

    /// Whether the results on screen still wait for what their query means.
    private var awaitsFinding: Bool {
        guard let finder, isOpen else { return false }
        return !finder.waitsToBeAsked || findingQuery == resultsQuery
    }

    /// What the viewer is offered when a query may be a scene and only asking has it worked out.
    private var offer: SceneOffer? {
        guard let finder, finder.waitsToBeAsked, isOpen, findingQuery != resultsQuery, finder.answers(resultsQuery ?? "") else { return nil }
        return SceneOffer(access: pro.tasteAccess(to: .sceneSearch), trouble: trouble)
    }

    /// Asks again what can work descriptions out, as a server can be paired, updated or switched off while the screen is away.
    private func checkFinder() {
        readinessTask?.cancel()
        readinessTask = Task { [weak self, loader] in
            let finder = await loader.finder()
            guard !Task.isCancelled, let self else { return }
            let hasChanged = finder?.waitsToBeAsked != self.finder?.waitsToBeAsked
            self.finder = finder
            guard hasChanged else { return }
            stopFinding()
            if isSearching { renderResults(onlyIfChanged: true) }
            findWhatWasAsked()
        }
    }

    private func stopFinding() {
        findTask?.cancel()
        findingQuery = nil
        findingShow = nil
    }

    /// Has the query on screen understood once the field holds still, unless that is under way.
    private func findIfNeeded() {
        guard let finder, !finder.waitsToBeAsked, awaitsFinding, let query = resultsQuery, query == self.query, findingQuery != query else { return }
        find(query, with: finder, after: pause)
    }

    /// The plain results and what can work a description out come in either order, so each of them asks here.
    private func findWhatWasAsked() {
        guard let askedFor else { return }
        guard askedFor == query else { return self.askedFor = nil }
        guard offer != nil, resultsQuery == askedFor else { return }
        self.askedFor = nil
        workOutDescription()
    }

    /// Has the query on screen worked out because the viewer pressed for it. It is part of Crucible Pro: a viewer without it gets
    /// one answer as a taste, and after that the press opens the paywall.
    package func workOutDescription() {
        guard let finder, let query = resultsQuery, offer != nil else { return }
        switch pro.tasteAccess(to: .sceneSearch) {
        case .whole, .taste:
            trouble = nil
            find(query, with: finder, after: .zero)
            renderResults()
        case .locked:
            pro.requestUnlock(.sceneSearch) { [weak self] unlocked in
                guard unlocked, self?.resultsQuery == query else { return }
                self?.workOutDescription()
            }
        }
    }

    private func find(_ query: String, with finder: SearchFinder, after pause: Duration) {
        stopFinding()
        findingQuery = query
        let progress: @Sendable (String) -> Void = { show in
            Task { @MainActor [weak self] in
                guard let self, findingQuery == query else { return }
                findingShow = show
                if resultsQuery == query { renderResults() }
            }
        }
        findTask = Task { [weak self, loader] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            var found: SearchFound? = SearchFound()
            var trouble: HostedBrainError?
            do {
                found = try await finder.find(query, loader, progress)
            } catch {
                guard !Task.isCancelled else { return }
                MidgarLog.notice("Finding a described title failed: \(error)", category: .networking)
                if finder.waitsToBeAsked {
                    found = nil
                    trouble = error as? HostedBrainError ?? .offline
                }
            }
            let requestable = await Self.requestable(found?.missing ?? [])
            guard !Task.isCancelled, let self, resultsQuery == query else { return }
            findingQuery = nil
            findingShow = nil
            self.trouble = trouble
            results?.found = found
            let known = results?.elsewhere ?? []
            results?.elsewhere = Self.merged(requestable, known)
            if finder.waitsToBeAsked, let found, !found.titles.isEmpty || !found.missing.isEmpty {
                pro.noteTasteGiven(.sceneSearch)
                DemoTour.shared.record(.scene)
            }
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
        parts.lookingThrough = parts.isLooking ? findingShow : nil
        parts.offer = offer
        guard parts.isEmpty else { return .results(query: query, parts: parts) }
        if parts.isLooking { return .looking(query: query, show: findingShow) }
        if scope == .all, let offer = parts.offer { return .offer(query: query, offer: offer) }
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
