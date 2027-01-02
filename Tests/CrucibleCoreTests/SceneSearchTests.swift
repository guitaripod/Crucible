import Foundation
import Testing
@testable import CrucibleCore

/// Scenes found by a model that names what the words mean, without Crucible Server.
@MainActor
struct SceneSearchTests {
    private static let names = """
    {"guesses":[{"title":"The Office","local":"","year":2005,"kind":"show","episode":"Product Recall","sure":"likely","reason":"Jim dresses up as Dwight."},
    {"title":"Dodgeball","local":"Dodgeball: Täysosuma","year":2004,"kind":"movie","episode":"","sure":"maybe","reason":"Someone throws a wrench."}],"words":["jim","dwight","disguise"]}
    """

    private nonisolated static func office(_ key: String = "5", year: Int = 2005) -> PlexMetadata {
        try! SearchFixtures.item(key, "show", "The Office", ["year": year])
    }

    private nonisolated static func episode(_ key: String, _ season: Int, _ number: Int, _ title: String, _ summary: String = "") -> PlexMetadata {
        try! SearchFixtures.item(key, "episode", title, ["grandparentTitle": "The Office", "parentIndex": season, "index": number, "summary": summary])
    }

    private nonisolated static let episodes = [
        episode("51", 2, 10, "Christmas Party", "Michael spoils the Secret Santa."),
        episode("52", 3, 20, "Product Recall", "Jim arrives in a disguise and talks about bears."),
        episode("53", 4, 9, "Dinner Party", "Jan and Michael have guests."),
    ]

    private actor Model {
        private(set) var asked: [(alias: String, input: String)] = []
        private var answers: [String: Result<String, HostedBrainError>]

        init(_ answers: [String: Result<String, HostedBrainError>]) { self.answers = answers }

        func answer(_ alias: String, _ input: String) async -> Result<String, HostedBrainError> {
            asked.append((alias, input))
            if alias == SceneSearch.episodeAlias { try? await Task.sleep(for: .milliseconds(40)) }
            return answers[alias] ?? .failure(.failed)
        }

        func set(_ alias: String, _ answer: Result<String, HostedBrainError>) { answers[alias] = answer }
    }

    private func finder(_ model: Model) -> SceneFinder {
        SceneFinder { alias, input async throws(HostedBrainError) in try await model.answer(alias, input).get() }
    }

    /// A library that answers a search with what of `titles` has the words, and a show's leaves with `episodes`.
    private nonisolated static func library(_ titles: [PlexMetadata], episodes: [PlexMetadata] = SceneSearchTests.episodes, finders: [SearchFinder] = []) -> SearchLoader {
        SearchLoader(fetch: { endpoint in
            switch endpoint {
            case .search(let query):
                var hub = try JSONDecoder().decode(PlexHub.self, from: Data("{}".utf8))
                hub.Metadata = titles.filter { $0.title.localizedCaseInsensitiveContains(query) || query.localizedCaseInsensitiveContains($0.title) }
                var container = try SearchFixtures.container([:])
                container.Hub = [hub]
                return container
            case .folderPath(let path):
                #expect(path.hasSuffix("/allLeaves"))
                return try SearchFixtures.container(["Metadata": episodes.map { episode in
                    ["ratingKey": episode.id, "type": "episode", "title": episode.title, "grandparentTitle": "The Office", "summary": episode.summary ?? "",
                     "parentIndex": episode.parentIndex ?? 0, "index": episode.index ?? 0] as [String: Any]
                }])
            default: return try SearchFixtures.container([:])
            }
        }, finders: finders)
    }

    @Test func theWordsGoAloneAndTheShowsEpisodesDecide() async throws {
        let model = Model([
            SceneSearch.nameAlias: .success(Self.names),
            SceneSearch.episodeAlias: .success(#"{"matches":[{"number":2,"sure":"likely","reason":"Jim comes dressed as Dwight."},{"number":9,"sure":"yes","reason":""},{"number":2,"sure":"yes","reason":""}]}"#),
        ])
        let found = try await finder(model).find("jim\nimpersonates | dwight", in: Self.library([Self.office()]))
        let asked = await model.asked
        #expect(asked.map(\.alias) == [SceneSearch.nameAlias, SceneSearch.episodeAlias])
        #expect(asked.first?.input == "They remember: jim impersonates   dwight")
        #expect(asked.last?.input == """
        They remember: jim impersonates   dwight
        First thought, from memory and perhaps wrong: Product Recall
        Episodes:
        1. The Office 2x10 Christmas Party
        2. The Office 3x20 Product Recall: Jim arrives in a disguise and talks about bears.
        3. The Office 4x9 Dinner Party
        """)
        #expect(found.titles.map(\.item.id) == ["52"])
        #expect(found.titles.first?.reason == "Jim comes dressed as Dwight.")
        #expect(found.titles.first?.isLikely == true)
        #expect(found.missing.isEmpty, "A guess it is not sure of is not said to be missing")
    }

    @Test func aFilmNeedsNoSecondQuestionAndIsKnownByItsLocalNameToo() async throws {
        let model = Model([SceneSearch.nameAlias: .success(Self.names.replacingOccurrences(of: "The Office", with: "Nowhere Show"))])
        let film = try SearchFixtures.item("7", "movie", "Dodgeball: Täysosuma", ["year": 2004])
        let found = try await finder(model).find("wrench", in: Self.library([film]))
        #expect(await model.asked.count == 1)
        #expect(found.titles.map(\.item.id) == ["7"])
        #expect(found.titles.first?.reason == "Someone throws a wrench.")
        #expect(found.titles.first?.isLikely == true, "The best answer to a question asked goes first even when it is a guess")
        #expect(found.missing == [MissingTitle(title: "Nowhere Show", year: 2005, isShow: true)])
    }

    @Test func theEpisodeFirstThoughtOfStandsWhenTheSecondAnswerFails() async throws {
        let model = Model([SceneSearch.nameAlias: .success(Self.names), SceneSearch.episodeAlias: .failure(.busy)])
        let found = try await finder(model).find("jim as dwight", in: Self.library([Self.office()]))
        #expect(found.titles.map(\.item.id) == ["52"])
        #expect(found.titles.first?.reason == "Jim dresses up as Dwight.")
    }

    @Test func aWholeShowIsTheAnswerWhenNoEpisodeIs() async throws {
        let whole = #"{"guesses":[{"title":"The Office","local":"","year":2005,"kind":"show","episode":"","sure":"yes","reason":"It follows a paper company."}],"words":[]}"#
        let model = Model([SceneSearch.nameAlias: .success(whole), SceneSearch.episodeAlias: .success(#"{"matches":[]}"#)])
        let found = try await finder(model).find("the paper company show", in: Self.library([Self.office("4", year: 2001), Self.office()]))
        #expect(found.titles.map(\.item.id) == ["5"], "The one of that year")
        #expect(found.titles.first?.reason == "It follows a paper company.")
    }

    @Test func aReplyThatIsNotOneAndARefusalAreErrors() async {
        for (answer, expected) in [(Result<String, HostedBrainError>.success("sorry"), HostedBrainError.failed), (.failure(.offline), .offline)] {
            let model = Model([SceneSearch.nameAlias: answer])
            await #expect(throws: expected) { try await finder(model).find("anything at all", in: Self.library([])) }
        }
    }

    @Test func aNameMatchesAcrossSpellingsAndALongerTitle() throws {
        let titles = [
            try SearchFixtures.item("1", "show", "Dragon Ball Z Kai", ["year": 2009]), try SearchFixtures.item("2", "show", "Pokémon", ["year": 1997]),
            try SearchFixtures.item("3", "movie", "Pokemon"), try SearchFixtures.item("4", "show", "Dragon Ball", ["year": 1986]),
        ]
        func keys(_ title: String, _ year: Int?) -> [String] { SceneSearch.named(SceneGuess(title: title, year: year, isShow: true), among: titles).map(\.id) }
        #expect(keys("Pokemon", 1998) == ["2"])
        #expect(keys("Dragon Ball Z", 1989) == ["1", "4"])
        #expect(keys("Dragon Ball", 1986) == ["4"])
        #expect(keys("Dragonfly", nil).isEmpty)
    }

    @Test func aLongShowStaysWithinTheMessageAndKeepsWhatFits() {
        let many = (1...3_000).map { Self.episode(String($0), 1, $0, "Part \($0) of a very long running show", $0 == 2_900 ? "A punchline about a lighthouse." : "Nothing much.") }
        let listed = SceneSearch.episodeInput("the lighthouse punches", guesses: [], words: [], episodes: many)
        #expect(listed.message.count <= SceneSearch.inputBudget)
        #expect(listed.offered.count > 500)
        #expect(listed.offered.contains { $0.id == "2900" }, "The one whose synopsis has the words is never left out")
        #expect(listed.message.contains("\(listed.offered.count). The Office 1x2900"), "Numbers follow what was offered")
    }

    // MARK: - On the screen

    private func access(_ status: ProStatus, tastes: ProTasteStore = .ephemeral()) async -> ProAccess {
        let access = ProAccess(provider: ScriptedProAccess(status: status, delay: .milliseconds(1)), tasteStore: tastes)
        access.start()
        for _ in 0..<300 where access.status != status { try? await Task.sleep(for: .milliseconds(10)) }
        return access
    }

    @Test func theShowIsNamedWhileItsEpisodesAreLookedThrough() async throws {
        let model = Model([SceneSearch.nameAlias: .success(Self.names), SceneSearch.episodeAlias: .success(#"{"matches":[{"number":2,"sure":"yes","reason":""}]}"#)])
        let (session, state) = await screen(model, [Self.office()], pro: await access(.pro(.included)))
        session.update(query: Self.query, scope: .all)
        await searchWaitUntil { if case .offer = state() { true } else { false } }
        var heard: [SearchState] = []
        session.onChange = { heard.append($0) }
        session.workOutDescription()
        await searchWaitUntil { if case .results = state() { true } else { false } }
        #expect(heard.first == .looking(query: Self.query))
        #expect(heard.contains(.looking(query: Self.query, show: "The Office")))
    }

    private func screen(_ model: Model, _ titles: [PlexMetadata], pro: ProAccess, others: [SearchFinder] = []) async -> (SearchSession, () -> SearchState?) {
        let scene = finder(model)
        let asking = SearchFinder(waitsToBeAsked: true, isAvailable: { true }, find: { query, library, progress in try await scene.find(query, in: library, progress: progress) })
        let session = SearchSession(loader: Self.library(titles, finders: others + [asking]), recents: SearchMemoryRecents().store, pro: pro, debounce: .milliseconds(5), pause: .milliseconds(20))
        session.start()
        try? await Task.sleep(for: .milliseconds(30))
        return (session, { session.state })
    }

    nonisolated private static let query = "jim impersonates dwight bears beets"

    /// The demo holds one answer: other words are not offered a press that could only fail.
    @Test func wordsWithoutAPreparedAnswerGetNoOffer() async {
        let prepared = SearchFinder(waitsToBeAsked: true, isAvailable: { true }, answers: { $0 == Self.query }, find: { _, _, _ in SearchFound() })
        let session = SearchSession(loader: Self.library([Self.office()], finders: [prepared]), recents: SearchMemoryRecents().store, pro: await access(.free), debounce: .milliseconds(5), pause: .milliseconds(20))
        session.start()
        session.update(query: Self.query, scope: .all)
        await searchWaitUntil { session.state == .offer(query: Self.query, offer: SceneOffer(access: .taste)) }
        session.update(query: Self.query + " again", scope: .all)
        await searchWaitUntil { session.state == .empty(query: Self.query + " again", scope: .all) }
        #expect(session.state == .empty(query: Self.query + " again", scope: .all))
    }

    @Test func nothingIsSentBeforeThePressAndTheTasteIsUsedByTheAnswer() async {
        let model = Model([SceneSearch.nameAlias: .success(Self.names), SceneSearch.episodeAlias: .success(#"{"matches":[{"number":2,"sure":"likely","reason":""}]}"#)])
        let pro = await access(.free)
        let (session, state) = await screen(model, [Self.office()], pro: pro)
        session.update(query: Self.query, scope: .all)
        await searchWaitUntil { state() == .offer(query: Self.query, offer: SceneOffer(access: .taste)) }
        try? await Task.sleep(for: .milliseconds(60))
        #expect(state() == .offer(query: Self.query, offer: SceneOffer(access: .taste)))
        #expect(await model.asked.isEmpty)

        session.workOutDescription()
        #expect(state() == .looking(query: Self.query))
        await searchWaitUntil { if case .results = state() { true } else { false } }
        guard case .results(_, let parts) = state() else { Issue.record("no results"); return }
        #expect(parts.top?.id == "52" && parts.offer == nil && !parts.isLooking)
        #expect(pro.tasteAccess(to: .sceneSearch) == .locked)

        session.update(query: Self.query + " again", scope: .all)
        await searchWaitUntil { state() == .offer(query: Self.query + " again", offer: SceneOffer(access: .locked)) }
        #expect(state() == .offer(query: Self.query + " again", offer: SceneOffer(access: .locked)))
    }

    @Test func aFailureSaysWhyAndKeepsTheOfferAndTheTaste() async {
        let model = Model([SceneSearch.nameAlias: .failure(.busy)])
        let pro = await access(.free)
        let (session, state) = await screen(model, [Self.office()], pro: pro)
        session.update(query: Self.query, scope: .all)
        await searchWaitUntil { if case .offer = state() { true } else { false } }
        session.workOutDescription()
        let failed = SearchState.offer(query: Self.query, offer: SceneOffer(access: .taste, trouble: .busy))
        await searchWaitUntil { state() == failed }
        #expect(state() == failed)

        await model.set(SceneSearch.nameAlias, .success(#"{"guesses":[],"words":[]}"#))
        session.workOutDescription()
        await searchWaitUntil { if case .empty = state() { true } else { false } }
        #expect(state() == .empty(query: Self.query, scope: .all))
        #expect(pro.tasteAccess(to: .sceneSearch) == .taste, "Nothing found uses nothing")
    }

    @Test func wordsThatFindTitlesKeepThemBesideTheOfferAndNamesGetNone() async {
        let model = Model([:])
        let (session, state) = await screen(model, [Self.office()], pro: await access(.pro(.included)))
        session.update(query: "the office", scope: .all)
        await searchWaitUntil { if case .results = state() { true } else { false } }
        guard case .results(_, let named) = state() else { Issue.record("no results"); return }
        #expect(named.offer == nil)

        session.update(query: "the office where jim is dwight", scope: .all)
        await searchWaitUntil { session.resultsQuery == "the office where jim is dwight" }
        guard case .results(_, let described) = state() else { Issue.record("no results"); return }
        #expect(described.top?.id == "5")
        #expect(described.offer == SceneOffer(access: .whole))
        #expect(await model.asked.isEmpty)
    }

    @Test func aPairedServerAnswersUnaskedAndTheModelIsNotOffered() async {
        let model = Model([:])
        let server = SearchFinder(isAvailable: { true }, find: { _, _, _ in SearchFound(titles: [FoundTitle(item: Self.episodes[1], reason: nil)]) })
        let (session, state) = await screen(model, [], pro: await access(.free), others: [server])
        session.update(query: Self.query, scope: .all)
        await searchWaitUntil { if case .results = state() { true } else { false } }
        guard case .results(_, let parts) = state() else { Issue.record("no results"); return }
        #expect(parts.top?.id == "52" && parts.offer == nil)
        #expect(await model.asked.isEmpty)
    }
}
