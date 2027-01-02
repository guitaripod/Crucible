import Foundation

/// Finds the title somebody means by what they said. Siri hands over words without capitals or punctuation, so a title is
/// compared by its words alone: "The Lighthouse's Edge" is "lighthouses edge".
package enum SpokenTitle {
    private static let articles: Set<String> = ["the", "a", "an"]
    private static let kinds: Set<String> = ["movie", "show"]

    /// How sure the words name the title.
    package enum Certainty: Int, Comparable, Sendable {
        case contains
        case begins
        case same

        package static func < (one: Certainty, other: Certainty) -> Bool { one.rawValue < other.rawValue }
    }

    /// The one title to play for `words`, or nil when they could mean several and searching is the honest answer.
    /// Of films with the same name the one under way is meant, then the newest.
    package static func title(for words: String, in found: [PlexMetadata]) -> PlexMetadata? {
        let ranked = ranking(for: words, in: found)
        guard let best = ranked.first else { return nil }
        guard best.certainty < .same else {
            return ranked.prefix { $0.certainty == .same }.map(\.item).max { isMeantLess($0, than: $1) }
        }
        let equals = ranked.prefix { $0.certainty == best.certainty }
        return equals.count == 1 ? best.item : nil
    }

    /// The films and shows whose name has the words in it, the surest first and otherwise as the server listed them.
    package static func matches(for words: String, in found: [PlexMetadata]) -> [PlexMetadata] {
        ranking(for: words, in: found).map(\.item)
    }

    private static func ranking(for words: String, in found: [PlexMetadata]) -> [(item: PlexMetadata, certainty: Certainty)] {
        let wanted = plain(words)
        guard !wanted.isEmpty else { return [] }
        return found.enumerated().compactMap { place, item -> (place: Int, item: PlexMetadata, certainty: Certainty)? in
            guard kinds.contains(item.mediaType), let certainty = certainty(that: wanted, names: plain(item.title)) else { return nil }
            return (place, item, certainty)
        }
        .sorted { ($1.certainty, $0.place) < ($0.certainty, $1.place) }
        .map { ($0.item, $0.certainty) }
    }

    private static func certainty(that wanted: [String], names title: [String]) -> Certainty? {
        let (words, name) = (wanted.joined(), title.joined())
        if name == words { return .same }
        if isWrittenWithoutSpaces(words) { return name.hasPrefix(words) ? .begins : name.contains(words) ? .contains : nil }
        if title.starts(with: wanted) { return .begins }
        return Set(wanted).isSubset(of: title) ? .contains : nil
    }

    /// Japanese and Chinese run their words together, so there a part of a title is looked for by its letters.
    private static func isWrittenWithoutSpaces(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x3040...0x9FFF).contains($0.value) }
    }

    private static func isMeantLess(_ one: PlexMetadata, than other: PlexMetadata) -> Bool {
        let started = (one.resumeSecs > 0, other.resumeSecs > 0)
        if started.0 != started.1 { return started.1 }
        return (one.year ?? 0) < (other.year ?? 0)
    }

    private static func plain(_ text: String) -> [String] {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "&", with: " and ")
            .replacingOccurrences(of: "[’'`]", with: "", options: .regularExpression)
        let words = folded.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard let first = words.first, words.count > 1, articles.contains(first) else { return words }
        return Array(words.dropFirst())
    }
}
