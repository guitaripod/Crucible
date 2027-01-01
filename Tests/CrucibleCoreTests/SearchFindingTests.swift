import Foundation
import Testing
@testable import CrucibleCore

/// Searches in the viewer's own words, answered by Crucible Server.
@MainActor
struct SearchFindingTests {
    private struct Unreachable: Error {}

    private actor Asked {
        private(set) var queries: [String] = []
        private(set) var hidden: [Set<Int>] = []

        func record(_ query: String, _ hidden: Set<Int>) {
            queries.append(query)
            self.hidden.append(hidden)
        }
    }

    private nonisolated static func answer(_ json: String) -> CompanionFound {
        try! JSONDecoder().decode(CompanionFound.self, from: Data(json.utf8))
    }

    private nonisolated static let found = answer("""
    {"matches":[{"ratingKey":"10","kind":"episode","sure":"yes","reason":"Meredith's hair catches fire.","moment":{"startMs":565000,"line":"Oh, burning!"}},
    {"ratingKey":"11","kind":"episode","sure":"maybe","reason":""}],"similar":[{"ratingKey":"12","kind":"movie"}],"outside":[]}
    """)

    private func session(
        hits: PlexMediaContainer,
        asked: Asked = Asked(),
        available: Bool = true,
        excluded: Set<Int> = [],
        find: @escaping @Sendable (String) async throws -> CompanionFound = { _ in SearchFindingTests.found }
    ) -> (SearchSession, States) {
        let loader = SearchLoader(
            fetch: { endpoint in
                switch endpoint {
                case .search: return hits
                case .items(let keys):
                    return try SearchFixtures.container(["Metadata": keys.compactMap { key -> [String: Any]? in
                        switch key {
                        case "10": ["ratingKey": "10", "type": "episode", "title": "Moroccan Christmas", "grandparentTitle": "The Office", "parentIndex": 5, "index": 10]
                        case "11": ["ratingKey": "11", "type": "episode", "title": "A Benihana Christmas", "grandparentTitle": "The Office"]
                        case "12": ["ratingKey": "12", "type": "movie", "title": "Krampus"]
                        default: nil
                        }
                    }])
                default: return try SearchFixtures.container([:])
                }
            },
            excludedLibraries: { excluded },
            finders: [SearchFinder(isAvailable: { available }, find: { query, library, _ in
                try await library.found { hidden in
                    await asked.record(query, hidden)
                    return try await find(query)
                }
            })]
        )
        let session = SearchSession(loader: loader, recents: SearchMemoryRecents().store, debounce: .milliseconds(5), pause: .milliseconds(20))
        let states = States()
        session.onChange = { states.all.append($0) }
        return (session, states)
    }

    @MainActor
    private final class States {
        var all: [SearchState] = []

        func wait(_ matches: @escaping (SearchState) -> Bool) async {
            await searchWaitUntil { self.all.last.map(matches) ?? false }
        }

        var parts: SearchResults.Parts? {
            if case .results(_, let parts) = all.last { return parts }
            return nil
        }
    }

    private func ready(_ session: SearchSession) async {
        session.start()
        try? await Task.sleep(for: .milliseconds(30))
    }

    @Test func aDescriptionNothingIsNamedByIsWorkedOutInsteadOfEmpty() async {
        let asked = Asked()
        let (session, states) = session(hits: SearchFixtures.noHits, asked: asked, excluded: [7])
        await ready(session)
        session.update(query: "meredith's hair catches fire", scope: .all)
        await states.wait { $0 == .looking(query: "meredith's hair catches fire") }
        #expect(states.all.last == .looking(query: "meredith's hair catches fire"))
        await states.wait { if case .results = $0 { true } else { false } }

        let parts = states.parts
        #expect(parts?.top?.id == "10")
        #expect(parts?.topFound?.reason == "Meredith's hair catches fire.")
        #expect(parts?.topFound?.sceneStart == 565)
        #expect(parts?.found.map(\.item.id) == ["11"])
        #expect(parts?.found.first?.reason == nil)
        #expect(parts?.similar.map(\.id) == ["12"])
        #expect(parts?.episodes.isEmpty == true && parts?.isLooking == false)
        #expect(await asked.queries == ["meredith's hair catches fire"])
        #expect(await asked.hidden == [[7]])
        #expect(!states.all.contains(.empty(query: "meredith's hair catches fire", scope: .all)))
    }

    @Test func namesAreNeverSentAndDescriptionsAreWhenNoTitleHasTheirWords() {
        let halo = SearchResults(hubs: [PlexHub]())
        #expect(halo.leavesUnanswered("severence"))
        #expect(!halo.leavesUnanswered("ab"))
        let named = SearchResults(hubs: SearchFixtures.allHits.Hub ?? [])
        #expect(!named.leavesUnanswered("halo"))
        #expect(!named.leavesUnanswered("zzz yyy"))
        #expect(!named.leavesUnanswered("halo HALÓ movie"))
        #expect(named.leavesUnanswered("the one with a ring in space"))
    }

    @Test func wordsKeepTheirResultsWhileTheMeaningIsWorkedOut() async {
        let (session, states) = session(hits: SearchFixtures.allHits)
        await ready(session)
        session.update(query: "the hair fire party", scope: .all)
        await states.wait { if case .results(_, let parts) = $0 { parts.isLooking } else { false } }
        #expect(states.parts?.top?.id == "1")
        await states.wait { if case .results(_, let parts) = $0 { !parts.isLooking } else { false } }
        #expect(states.parts?.top?.id == "10")
        #expect(states.parts?.movies.map(\.id) == ["1"])
    }

    @Test func aGuessStaysUnderWhatTheWordsFound() async {
        let guess = Self.answer(#"{"matches":[{"ratingKey":"11","kind":"episode","sure":"maybe","reason":"It may be."}],"similar":[],"outside":[]}"#)
        let (session, states) = session(hits: SearchFixtures.allHits, find: { _ in guess })
        await ready(session)
        session.update(query: "the hair fire party", scope: .all)
        await states.wait { if case .results(_, let parts) = $0 { !parts.found.isEmpty } else { false } }
        #expect(states.parts?.top?.id == "1")
        #expect(states.parts?.topFound == nil)
        #expect(states.parts?.found.map(\.item.id) == ["11"])
    }

    @Test func aTitleTheServerLacksIsNamed() async {
        let outside = Self.answer(#"{"matches":[],"similar":[],"outside":[{"title":"Inception","year":2010,"kind":"movie"}]}"#)
        let (session, states) = session(hits: SearchFixtures.noHits, find: { _ in outside })
        await ready(session)
        session.update(query: "dream inside a dream", scope: .all)
        await states.wait { if case .missing = $0 { true } else { false } }
        #expect(states.all.last == .missing(query: "dream inside a dream", title: MissingTitle(title: "Inception", year: 2010, isShow: false)))
        session.update(query: "dream inside a dream", scope: .shows)
        #expect(states.all.last == .empty(query: "dream inside a dream", scope: .shows))
    }

    @Test func aServerThatFailsOrCannotFindLeavesTheSearchAsItWas() async {
        let (failing, failed) = session(hits: SearchFixtures.noHits, find: { _ in throw Unreachable() })
        await ready(failing)
        failing.update(query: "hair on fire", scope: .all)
        await failed.wait { $0 == .empty(query: "hair on fire", scope: .all) }
        #expect(failed.all.last == .empty(query: "hair on fire", scope: .all))

        let asked = Asked()
        let (without, states) = session(hits: SearchFixtures.noHits, asked: asked, available: false)
        await ready(without)
        without.update(query: "hair on fire", scope: .all)
        await states.wait { $0 == .empty(query: "hair on fire", scope: .all) }
        try? await Task.sleep(for: .milliseconds(60))
        #expect(!states.all.contains(.looking(query: "hair on fire")))
        #expect(await asked.queries.isEmpty)
    }

    @Test func typingOnDropsTheOldWordsAndComingBackAsksAgain() async {
        let asked = Asked()
        let gate = SearchGate()
        let (session, states) = session(hits: SearchFixtures.noHits, asked: asked, find: { query in
            if query == "hair on" { await gate.wait() }
            try Task.checkCancellation()
            return SearchFindingTests.found
        })
        await ready(session)
        session.update(query: "hair on", scope: .all)
        while await asked.queries.isEmpty { try? await Task.sleep(for: .milliseconds(2)) }
        session.update(query: "hair on fire", scope: .all)
        await gate.open()
        await states.wait { if case .results(let query, _) = $0 { query == "hair on fire" } else { false } }
        #expect(states.parts?.top?.id == "10")
        #expect(await asked.queries == ["hair on", "hair on fire"])

        session.update(query: "bears and beets", scope: .all)
        await states.wait { $0 == .looking(query: "bears and beets") }
        session.suspend()
        session.resume()
        await states.wait { if case .results(let query, _) = $0 { query == "bears and beets" } else { false } }
        #expect(states.parts?.top?.id == "10")
    }

    @Test func aRefreshKeepsWhatWasFoundWithoutAskingAgain() async {
        let asked = Asked()
        let (session, states) = session(hits: SearchFixtures.noHits, asked: asked)
        await ready(session)
        session.update(query: "hair on fire", scope: .all)
        await states.wait { if case .results = $0 { true } else { false } }
        let count = states.all.count
        session.refresh()
        await searchWaitUntil { states.all.count > count }
        #expect(states.parts?.top?.id == "10")
        #expect(await asked.queries == ["hair on fire"])
    }
}
