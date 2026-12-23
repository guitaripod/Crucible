import Foundation

/// What the sender says about a title they share, carried in the open in the link's own query: `r` their rating in half
/// stars, `e` episodes watched and how many there are, `d` the days that took, `x` how many times a movie was seen, and `n`
/// their own words. Mirrors `take.ts` of the site (midgar `services/crucible-link`), which reads the same letters.
package struct SharedTake: Equatable, Hashable, Sendable {
    package struct Watched: Equatable, Hashable, Sendable {
        package let seen: Int
        package let total: Int

        package init?(seen: Int, total: Int) {
            guard seen >= 1, total >= seen, total <= SharedTake.maxEpisodes else { return nil }
            self.seen = seen
            self.total = total
        }

        package var isComplete: Bool { seen >= total }
    }

    static let maxDays = 14
    static let maxTimes = 99
    static let maxEpisodes = 9999

    package let rating: UserRating?
    package let watched: Watched?
    package let days: Int?
    package let times: Int?
    package let note: String?

    /// Nil when there is nothing to say. The days only count for something watched to its end, and words the site would not
    /// print are left out, so a link never promises more than its page shows.
    package init?(rating: UserRating? = nil, watched: Watched? = nil, days: Int? = nil, times: Int? = nil, note: String? = nil) {
        self.rating = rating
        self.watched = watched
        self.days = watched?.isComplete == true ? days.flatMap { (1...Self.maxDays).contains($0) ? $0 : nil } : nil
        self.times = times.flatMap { (2...Self.maxTimes).contains($0) ? $0 : nil }
        self.note = Self.printable(note)
        if self.rating == nil, self.watched == nil, self.times == nil, self.note == nil { return nil }
    }

    init?(query items: [URLQueryItem]) {
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        func whole(_ name: String) -> Int? {
            value(name).flatMap { (1...4).contains($0.count) && $0.allSatisfy { $0.isASCII && $0.isNumber } ? Int($0) : nil }
        }
        let episodes = value("e")?.split(separator: "-", omittingEmptySubsequences: false).map { Int($0) } ?? []
        let watched: Watched? = episodes.count == 2 ? episodes[0].flatMap { seen in episodes[1].flatMap { Watched(seen: seen, total: $0) } } : nil
        self.init(
            rating: whole("r").flatMap(UserRating.init(halfStars:)),
            watched: watched,
            days: whole("d"),
            times: whole("x"),
            note: value("n")
        )
    }

    /// The query in its one order, so the same take is always the same address.
    var queryItems: [URLQueryItem] {
        [
            rating.map { URLQueryItem(name: "r", value: String($0.halfStars)) },
            watched.map { URLQueryItem(name: "e", value: "\($0.seen)-\($0.total)") },
            days.map { URLQueryItem(name: "d", value: String($0)) },
            times.map { URLQueryItem(name: "x", value: String($0)) },
            note.map { URLQueryItem(name: "n", value: $0) },
        ].compactMap { $0 }
    }

    /// The words as the page prints them: one line, and none at all when they hold a link, an address, a handle or a phone
    /// number, which the site leaves out because anyone can write a link.
    package static func printable(_ note: String?) -> String? {
        guard let note = WatchCardTake.clean(note.map(SharedText.visible)) else { return nil }
        let pattern = #"://|www\.|@|\b[\p{L}\p{N}-]{2,}\.[a-z]{2,}(?:/|\b)|\d[\d\s().-]{6,}\d"#
        return note.range(of: pattern, options: [.regularExpression, .caseInsensitive]) == nil ? note : nil
    }
}

/// Words that travel inside a link, where a stray character could turn a line around or hide something in it.
enum SharedText {
    private static let unseen: Set<Unicode.Scalar> = ["\u{061C}", "\u{200B}", "\u{200E}", "\u{200F}", "\u{FEFF}"]

    /// `text` on one line without control and direction characters. The joiner inside family emoji stays.
    static func visible(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars { scalars.append(isUnseen(scalar) ? " " : scalar) }
        return String(scalars).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func isUnseen(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator: return true
        default: return unseen.contains(scalar) || (0x202A...0x202E).contains(scalar.value) || (0x2060...0x2069).contains(scalar.value)
        }
    }

    /// The words of a title as an address carries them, "dune-part-two". Only the number before them decides which title it is.
    static func slug(_ title: String) -> String {
        let plain = title.decomposedStringWithCompatibilityMapping.unicodeScalars.filter { !(0x0300...0x036F).contains($0.value) }
        let words = String(String.UnicodeScalarView(plain)).lowercased()
            .replacingOccurrences(of: "&", with: " and ")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "\u{2019}", with: "")
            .split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
            .joined(separator: "-")
        return String(words.prefix(60)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
}
