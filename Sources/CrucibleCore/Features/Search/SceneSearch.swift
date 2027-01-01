import Foundation

/// A film, show or episode the model thinks a description means, named from what it knows and not from the library.
package struct SceneGuess: Equatable, Sendable {
    package enum Sureness: String, Sendable {
        case yes, likely, maybe
    }

    package let title: String
    /// The title in the viewer's language, when it is another.
    package let localTitle: String
    package let year: Int?
    package let isShow: Bool
    /// The name of the episode they describe, empty for a film or a whole show.
    package let episode: String
    package let sureness: Sureness
    package let reason: String

    package init(title: String, localTitle: String = "", year: Int? = nil, isShow: Bool, episode: String = "", sureness: Sureness = .likely, reason: String = "") {
        self.title = title
        self.localTitle = localTitle
        self.year = year
        self.isShow = isShow
        self.episode = episode
        self.sureness = sureness
        self.reason = reason
    }

    package var names: [String] { [title, localTitle].filter { !$0.isEmpty } }
}

/// An episode the model picked among the ones it was shown, with what in it fits.
package struct ScenePick: Equatable, Sendable {
    package let episode: PlexMetadata
    package let sureness: SceneGuess.Sureness
    package let reason: String
}

/// The rules of finding a scene without Crucible Server: what is sent, what may come back, and what code decides instead of
/// the model. The viewer's words go first and alone, and the model names what they may mean. The library is asked for those
/// names here. Only when one is a show it has do that show's episodes go to the model, which picks by their numbers.
package enum SceneSearch {
    package static let nameAlias = "scene.name.v1"
    package static let episodeAlias = "scene.episode.v1"
    package static let aliases = [nameAlias, episodeAlias]

    package static let mostGuesses = 4
    package static let mostPicks = 4
    package static let mostShows = 2
    package static let mostMissing = 2
    /// Episodes sent with what happens in them; the others go by their names.
    package static let mostSynopses = 40
    /// Characters of the message that lists episodes: past this an answer only gets slower.
    package static let inputBudget = 40_000
    private static let longestSynopsis = 420
    private static let longestReason = 240
    private static let longestName = 120
    private static let fewestLettersAlike = 5
    private static let wordStem = 6

    package static func nameInput(_ query: String) -> String {
        "They remember: \(WatchPicker.cleaned(query))"
    }

    /// The guesses of a reply, likeliest first, and the words a synopsis of the right title would hold; nil when the reply is
    /// not one.
    package static func guesses(from reply: String) -> (guesses: [SceneGuess], words: [String])? {
        guard let data = reply.data(using: .utf8), let wire = try? JSONDecoder().decode(NameWire.self, from: data) else { return nil }
        let guesses = wire.guesses.compactMap { guess -> SceneGuess? in
            let title = oneLine(guess.title, limit: longestName)
            guard !title.isEmpty else { return nil }
            return SceneGuess(
                title: title, localTitle: oneLine(guess.local ?? "", limit: longestName), year: guess.year.flatMap { (1880...2100).contains($0) ? $0 : nil },
                isShow: guess.kind == "show", episode: oneLine(guess.episode ?? "", limit: longestName),
                sureness: SceneGuess.Sureness(rawValue: guess.sure ?? "") ?? .maybe, reason: oneLine(guess.reason ?? "", limit: longestReason))
        }
        return (Array(guesses.prefix(mostGuesses)), wire.words ?? [])
    }

    /// The titles of `items` that `guess` names: of its kind and under its name, those of its year alone when there are any. Where
    /// none has the name, one whose name begins with it or the other way round, such as Dragon Ball Z Kai for Dragon Ball Z.
    package static func named(_ guess: SceneGuess, among items: [PlexMetadata]) -> [PlexMetadata] {
        let kind = items.filter { $0.mediaType == (guess.isShow ? "show" : "movie") }
        let wanted = Set(guess.names.map(CommonTitle.plain).filter { !$0.isEmpty })
        let exact = kind.filter { !wanted.isDisjoint(with: names(of: $0)) }
        let close = exact.isEmpty ? kind.filter { item in
            names(of: item).contains { name in wanted.contains { isBeginning(of: name, $0) || isBeginning(of: $0, name) } }
        } : exact
        let sameYear = close.filter { item in
            guard let year = guess.year, let other = item.year ?? CommonTitle.year(in: item.title) else { return false }
            return abs(year - other) <= 1
        }
        return sameYear.isEmpty ? close : sameYear
    }

    private static func names(of item: PlexMetadata) -> [String] {
        [item.title, item.originalTitle].compactMap { $0 }.map(CommonTitle.plain).filter { !$0.isEmpty }
    }

    private static func isBeginning(of name: String, _ start: String) -> Bool {
        start.count >= fewestLettersAlike && name.hasPrefix(start + " ")
    }

    /// The message that lists the episodes of `shows` by number, and the episodes in the order of those numbers. Each goes by its
    /// show, season, number and name; the ones that share most of the rarest words with the search go with what happens in them.
    package static func episodeInput(_ query: String, guesses: [SceneGuess], words: [String], episodes: [PlexMetadata]) -> (message: String, offered: [PlexMetadata]) {
        let scores = scores(of: episodes, for: terms(query: query, words: words))
        let telling = Set(episodes.indices.filter { scores[$0] > 0 }.sorted { (scores[$0], $1) > (scores[$1], $0) }.prefix(mostSynopses))
        var message = nameInput(query) + "\n"
        let thoughts = guesses.map(\.episode).filter { !$0.isEmpty }
        if !thoughts.isEmpty { message += "First thought, from memory and perhaps wrong: \(thoughts.joined(separator: "; "))\n" }
        message += "Episodes:"
        let names = episodes.map { "\($0.grandparentTitle ?? "") \($0.parentIndex ?? 0)x\($0.index ?? 0) \($0.title)" }.map { oneLine($0, limit: longestName * 2) }
        let synopses = telling.reduce(into: [Int: String]()) { $0[$1] = oneLine(episodes[$1].summary ?? "", limit: longestSynopsis) }
        let numbered = String(episodes.count).count + 3
        var room = inputBudget - message.count - synopses.reduce(0) { $0 + numbered + names[$1.key].count + 2 + $1.value.count }
        var offered: [PlexMetadata] = []
        for index in episodes.indices {
            let synopsis = synopses[index]
            if synopsis == nil {
                room -= numbered + names[index].count
                guard room >= 0 else { continue }
            }
            message += "\n\(offered.count + 1). \(names[index])" + (synopsis.map { ": \($0)" } ?? "")
            offered.append(episodes[index])
        }
        return (message, offered)
    }

    /// The picks of a reply, likeliest first, or nil when it is not one. A number that was not offered and an episode picked
    /// twice are dropped.
    package static func picks(from reply: String, offered: [PlexMetadata]) -> [ScenePick]? {
        guard let data = reply.data(using: .utf8), let wire = try? JSONDecoder().decode(EpisodeWire.self, from: data) else { return nil }
        var chosen = Set<Int>()
        let picks = wire.matches.compactMap { match -> ScenePick? in
            guard offered.indices.contains(match.number - 1), chosen.insert(match.number).inserted else { return nil }
            return ScenePick(
                episode: offered[match.number - 1], sureness: SceneGuess.Sureness(rawValue: match.sure ?? "") ?? .maybe,
                reason: oneLine(match.reason ?? "", limit: longestReason))
        }
        return Array(picks.prefix(mostPicks))
    }

    /// The beginnings of the words worth looking for, so that "punches" finds "punched".
    private static func terms(query: String, words: [String]) -> Set<String> {
        let typed = pieces(of: query).filter { $0.count > 2 }
        let expected = pieces(of: words.prefix(40).joined(separator: " ")).filter { $0.count > 1 }
        return Set((typed + expected).map { String($0.prefix(wordStem)) })
    }

    private static func pieces(of text: String) -> [Substring] {
        folded(text).split { character in !character.isLetter && !character.isNumber }
    }

    /// How well each episode's name and synopsis hold the terms, a rare one counting for more than one most of them have.
    private static func scores(of episodes: [PlexMetadata], for terms: Set<String>) -> [Double] {
        let texts = episodes.map { Array(folded($0.title + " " + ($0.summary ?? "")).utf8) }
        var scores = [Double](repeating: 0, count: episodes.count)
        for term in terms {
            let bytes = Array(term.utf8)
            let holding = texts.indices.filter { holds(texts[$0], bytes) }
            guard !holding.isEmpty else { continue }
            let weight = log(1 + Double(episodes.count) / Double(holding.count))
            for index in holding { scores[index] += weight }
        }
        return scores
    }

    /// Whether `term` stands in `text` at the beginning of a word, or anywhere in a script that writes without spaces.
    private static func holds(_ text: [UInt8], _ term: [UInt8]) -> Bool {
        guard let first = term.first, text.count >= term.count else { return false }
        let isSpaced = first < 0x80
        for start in 0...(text.count - term.count) where text[start] == first {
            if isSpaced, start > 0, isWordByte(text[start - 1]) { continue }
            if text[start..<(start + term.count)].elementsEqual(term) { return true }
        }
        return false
    }

    private static func isWordByte(_ byte: UInt8) -> Bool {
        (0x61...0x7A).contains(byte) || (0x30...0x39).contains(byte)
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
    }

    private static func oneLine(_ text: String, limit: Int) -> String {
        String(text.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces).prefix(limit))
    }

    private struct NameWire: Decodable {
        struct Guess: Decodable {
            let title: String
            let local: String?
            let year: Int?
            let kind: String?
            let episode: String?
            let sure: String?
            let reason: String?
        }

        let guesses: [Guess]
        let words: [String]?
    }

    private struct EpisodeWire: Decodable {
        struct Match: Decodable {
            let number: Int
            let sure: String?
            let reason: String?
        }

        let matches: [Match]
    }
}
