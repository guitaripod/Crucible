import Foundation
import MidgarCore

/// A title Crucible Server found from what the viewer remembers of it.
package struct FoundTitle: Hashable, Sendable {
    package let item: PlexMetadata
    /// What in it matches their words, in one sentence.
    package let reason: String?
    /// Seconds into it where the scene they describe begins.
    package let sceneStart: Double?
    /// False for a guess, which goes below what the words themselves found.
    package let isLikely: Bool

    package init(item: PlexMetadata, reason: String?, sceneStart: Double? = nil, isLikely: Bool = true) {
        self.item = item
        self.reason = reason
        self.sceneStart = sceneStart
        self.isLikely = isLikely
    }
}

/// A film or show a search means that the server does not have.
package struct MissingTitle: Hashable, Sendable {
    package let title: String
    package let year: Int?
    package let isShow: Bool

    package init(title: String, year: Int?, isShow: Bool) {
        self.title = title
        self.year = year
        self.isShow = isShow
    }

    /// "Inception (2010)", or the title alone when its year is not known.
    package var name: String { year.map { "\(title) (\($0))" } ?? title }
}

/// What Crucible Server made of a search, with the titles as Plex has them now.
package struct SearchFound: Equatable, Sendable {
    package var titles: [FoundTitle]
    /// Others someone after these would enjoy.
    package var similar: [PlexMetadata]
    package var missing: [MissingTitle]

    package init(titles: [FoundTitle] = [], similar: [PlexMetadata] = [], missing: [MissingTitle] = []) {
        self.titles = titles
        self.similar = similar
        self.missing = missing
    }

    /// The answer with each title read from `items`; one that Plex does not show this person, or not here, is left out.
    package init(_ answer: CompanionFound, items: [PlexMetadata]) {
        let byKey = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        titles = answer.matches.compactMap { match in
            byKey[match.ratingKey].map {
                FoundTitle(item: $0, reason: match.reason.isEmpty ? nil : match.reason, sceneStart: match.moment.map { Double($0.startMs) / 1000 }, isLikely: match.sure != "maybe")
            }
        }
        similar = answer.similar.compactMap { byKey[$0.ratingKey] }
        missing = answer.outside.map { MissingTitle(title: $0.title, year: $0.year, isShow: $0.kind == "show") }
    }

    var ratingKeys: [String] { (titles.map(\.item) + similar).compactMap(\.ratingKey) }

    /// The same answer with what Plex says of its titles now: watched state and progress.
    func refreshed(with items: [PlexMetadata]) -> SearchFound {
        let byKey = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var copy = self
        copy.titles = titles.map { FoundTitle(item: byKey[$0.item.id] ?? $0.item, reason: $0.reason, sceneStart: $0.sceneStart, isLikely: $0.isLikely) }
        copy.similar = similar.map { byKey[$0.id] ?? $0 }
        return copy
    }
}

/// Finds titles from a description: the paired Crucible Server by itself, or a model once the viewer asks for it.
package struct SearchFinder: Sendable {
    /// Whether the viewer asks for each answer, because their words leave the device for it or it counts against something.
    package let waitsToBeAsked: Bool
    package let isAvailable: @Sendable () async -> Bool
    /// Whether it has an answer for these words, which only the demo's prepared ones may lack.
    package let answers: @Sendable (_ query: String) -> Bool
    /// `progress` hears the name of the show whose episodes are being looked through.
    package let find: @Sendable (_ query: String, _ library: SearchLoader, _ progress: @escaping @Sendable (String) -> Void) async throws -> SearchFound

    package init(
        waitsToBeAsked: Bool = false,
        isAvailable: @escaping @Sendable () async -> Bool,
        answers: @escaping @Sendable (_ query: String) -> Bool = { _ in true },
        find: @escaping @Sendable (_ query: String, _ library: SearchLoader, _ progress: @escaping @Sendable (String) -> Void) async throws -> SearchFound
    ) {
        self.waitsToBeAsked = waitsToBeAsked
        self.isAvailable = isAvailable
        self.answers = answers
        self.find = find
    }

    /// The finders of the app, the best first, or the scripted one of a debug session that asks for it.
    static var current: [SearchFinder] {
        #if DEBUG
        if let scripted = scripted(environment: ProcessInfo.processInfo.environment) { return [scripted] }
        #endif
        return [companion, model]
    }

    /// The paired Crucible Server, which reads the whole library and what is said in it on the viewer's own computer.
    package static let companion = SearchFinder(
        isAvailable: {
            guard let client = CompanionClient.paired(), let hello = try? await client.hello() else { return false }
            return hello.find == true
        },
        find: { query, library, _ in
            guard let client = CompanionClient.paired() else { throw CompanionError.notPaired }
            return try await library.found { try await client.find(query, hidden: $0) }
        }
    )

    /// Crucible's AI, or the viewer's own model on Linux. The demo answers the scene its tour types and no other.
    package static let model = SearchFinder(
        waitsToBeAsked: true,
        isAvailable: { HostedBrain.isAvailable },
        answers: { HostedBrain.takesAnyRequest || HostedBrain.canAnswer(alias: SceneSearch.nameAlias, input: SceneSearch.nameInput($0)) },
        find: { query, library, progress in try await SceneFinder().find(query, in: library, progress: progress) }
    )
}

#if DEBUG
extension SearchFinder {
    /// A finder that answers from the environment with titles of the mock server, for UI tests and captures.
    ///
    /// - `CRUCIBLE_FIND`: `ok` finds an episode with a scene, a guess and similar titles; `missing` names a film the
    ///   library does not have; `fail` gives no answer; `picture` finds the same episode with a reason that suits its still,
    ///   for "map hidden in a lighthouse" in the marketing captures.
    /// - `CRUCIBLE_FIND_DELAY_MS`: how long an answer takes, 1500 by default.
    static func scripted(environment: [String: String]) -> SearchFinder? {
        guard let behavior = environment["CRUCIBLE_FIND"], !behavior.isEmpty else { return nil }
        let delay = Duration.milliseconds(environment["CRUCIBLE_FIND_DELAY_MS"].flatMap(Int.init) ?? 1500)
        return SearchFinder(isAvailable: { true }, find: { _, library, _ in
            try await Task.sleep(for: delay)
            return try await library.found { _ in try scriptedAnswer(behavior) }
        })
    }

    private static func scriptedAnswer(_ behavior: String) throws -> CompanionFound {
        switch behavior {
        case "missing":
            return CompanionFound(matches: [], similar: [], outside: [CompanionFound.Outside(title: "Inception", year: 2010, kind: "movie")])
        case "fail":
            throw CompanionError.notPaired
        case "picture":
            return CompanionFound(
                matches: [
                    CompanionFound.Match(ratingKey: "4003", sure: "yes", reason: "The crew climbs the dark lighthouse and finds a map of every wreck hidden behind the lamp.", moment: CompanionFound.Moment(startMs: 1_142_000)),
                    CompanionFound.Match(ratingKey: "1001", sure: "maybe", reason: "A salvage pilot finds the charts a lost crew left behind."),
                    CompanionFound.Match(ratingKey: "4010", sure: "maybe", reason: "The keeper asks who has been up the tower at night."),
                ],
                similar: ["2001", "1003", "4012", "1004", "2002", "1005"].map(CompanionFound.Similar.init),
                outside: []
            )
        default:
            return CompanionFound(
                matches: [
                    CompanionFound.Match(ratingKey: "4003", sure: "yes", reason: "At the Christmas party a candle sets her hair on fire while everyone is watching the dance, and nobody in the room notices until she is out of the door.", moment: CompanionFound.Moment(startMs: 565_000)),
                    CompanionFound.Match(ratingKey: "1002", sure: "maybe", reason: "A party at sea ends in a fire below deck."),
                    CompanionFound.Match(ratingKey: "4010", sure: "maybe", reason: "The holiday dinner goes wrong from the first toast."),
                ],
                similar: ["2001", "1003", "4012", "1004", "2002", "1005"].map(CompanionFound.Similar.init),
                outside: []
            )
        }
    }
}
#endif
