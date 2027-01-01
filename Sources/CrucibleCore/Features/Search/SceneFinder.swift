import Foundation
import MidgarCore

/// Finds the scene a viewer remembers without Crucible Server: the model names what the words may mean, the library is asked for
/// it, and for a show the model picks the episode among that show's own. `SceneSearch` holds the rules.
package struct SceneFinder: Sendable {
    package typealias Ask = @Sendable (_ alias: String, _ input: String) async throws(HostedBrainError) -> String

    private let ask: Ask

    package init(ask: @escaping Ask = { alias, input async throws(HostedBrainError) in try await HostedBrain.ask(alias: alias, input: input) }) {
        self.ask = ask
    }

    /// `progress` hears the name of the show whose episodes are looked through.
    package func find(_ query: String, in library: SearchLoader, progress: @Sendable (String) -> Void = { _ in }) async throws -> SearchFound {
        let asked = ContinuousClock.now
        guard let named = SceneSearch.guesses(from: try await ask(SceneSearch.nameAlias, SceneSearch.nameInput(query))) else { throw HostedBrainError.failed }
        guard !named.guesses.isEmpty else { return SearchFound() }
        let answered = ContinuousClock.now
        let held = try await titles(named.guesses, in: library)
        try Task.checkCancellation()
        let shows = held.flatMap(\.titles).filter { $0.mediaType == "show" }
        if let show = shows.first { progress(show.title) }
        let picks = try await picks(query, named: named, shows: shows, in: library)
        try Task.checkCancellation()
        let found = Self.found(held, picks: picks)
        MidgarLog.info(
            "Scene search named \(named.guesses.count), held \(shows.count) shows and found \(found.titles.count) titles: names \(answered - asked), the rest \(ContinuousClock.now - answered)",
            category: .networking)
        return found
    }

    /// A guess with the titles of the library that carry its name.
    private struct Held: Sendable {
        let guess: SceneGuess
        let titles: [PlexMetadata]
    }

    private func titles(_ guesses: [SceneGuess], in library: SearchLoader) async throws -> [Held] {
        try await withThrowingTaskGroup(of: (Int, Held).self) { group in
            for (place, guess) in guesses.enumerated() {
                group.addTask { (place, Held(guess: guess, titles: try await Self.titles(guess, in: library))) }
            }
            return try await group.reduce(into: []) { $0.append($1) }.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    private static func titles(_ guess: SceneGuess, in library: SearchLoader) async throws -> [PlexMetadata] {
        for name in guess.names {
            let found = SceneSearch.named(guess, among: try await library.search(query: name).ordered)
            if !found.isEmpty { return found }
        }
        return []
    }

    /// The episodes of `shows` the words describe, none when there is no show to look in. Where the model gives no answer, the
    /// episode it first thought of stands, when the show has one of that name.
    private func picks(_ query: String, named: (guesses: [SceneGuess], words: [String]), shows: [PlexMetadata], in library: SearchLoader) async throws -> [ScenePick] {
        var seen = Set<String>()
        let keys = shows.compactMap(\.ratingKey).filter { seen.insert($0).inserted }.prefix(SceneSearch.mostShows)
        guard !keys.isEmpty else { return [] }
        var episodes: [PlexMetadata] = []
        for key in keys { episodes += try await library.episodes(ofShow: key) }
        guard !episodes.isEmpty else { return [] }
        let listed = SceneSearch.episodeInput(query, guesses: named.guesses, words: named.words, episodes: episodes)
        do {
            if let picks = SceneSearch.picks(from: try await ask(SceneSearch.episodeAlias, listed.message), offered: listed.offered) { return picks }
        } catch {
            MidgarLog.notice("Scene search could not choose an episode: \(error)", category: .networking)
        }
        return named.guesses.compactMap { guess in
            let name = CommonTitle.plain(guess.episode)
            guard !name.isEmpty, let episode = episodes.first(where: { CommonTitle.plain($0.title) == name }) else { return nil }
            return ScenePick(episode: episode, sureness: .maybe, reason: guess.reason)
        }
    }

    /// The answer, likeliest first. The episodes stand where the first show stood among the guesses, and in place of their shows;
    /// a show is an answer itself only when no episode is. What no server has is named when the model was not only guessing.
    private static func found(_ held: [Held], picks: [ScenePick]) -> SearchFound {
        var titles: [FoundTitle] = []
        var seen = Set<String>()
        func add(_ item: PlexMetadata, _ reason: String, _ sureness: SceneGuess.Sureness) {
            guard seen.insert(item.id).inserted else { return }
            titles.append(FoundTitle(item: item, reason: reason.isEmpty ? nil : reason, isLikely: titles.isEmpty || sureness != .maybe))
        }
        for one in held where !one.titles.isEmpty {
            if one.guess.isShow, !picks.isEmpty {
                for pick in picks { add(pick.episode, pick.reason, pick.sureness) }
            } else {
                for title in one.titles { add(title, one.guess.episode.isEmpty ? one.guess.reason : "", one.guess.sureness) }
            }
        }
        let missing = held.enumerated().filter { place, one in one.titles.isEmpty && (place == 0 || one.guess.sureness != .maybe) }
            .map { MissingTitle(title: $1.guess.title, year: $1.guess.year, isShow: $1.guess.isShow) }
        return SearchFound(titles: titles, missing: Array(missing.prefix(SceneSearch.mostMissing)))
    }
}
