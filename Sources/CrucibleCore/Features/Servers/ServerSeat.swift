import Foundation

/// Which of the viewer's servers something is on, written into its id.
///
/// What the first server names stays as that server names it, so nothing kept from the days of a single server has to change.
/// What another server names carries its seat: an id as `2~42`, a number as 42 more than 2 × 10¹⁶, a path as
/// `/2~/library/metadata/42/thumb/7`. The screens, rules and caches pass these on without knowing; only what talks to a server
/// reads the seat and takes it off again.
package struct ServerSeat: RawRepresentable, Hashable, Comparable, Codable, Sendable {
    package let rawValue: Int

    package init(rawValue: Int) {
        self.rawValue = rawValue
    }

    package static let first = ServerSeat(rawValue: 1)
    static let last = ServerSeat(rawValue: 99)

    package static func < (lhs: ServerSeat, rhs: ServerSeat) -> Bool { lhs.rawValue < rhs.rawValue }

    /// Past every number a server gives: Plex counts up from 1, and a Jellyfin id is cut to 52 bits.
    private static let span = 10_000_000_000_000_000
    private static let mark: Character = "~"

    package func marked(id: String) -> String { self == .first || id.isEmpty ? id : "\(rawValue)\(Self.mark)\(id)" }

    package func marked(number: Int) -> Int { self == .first || number <= 0 || number >= Self.span ? number : rawValue * Self.span + number }

    package func marked(path: String) -> String { self == .first || !path.hasPrefix("/") ? path : "/\(rawValue)\(Self.mark)\(path)" }

    /// The seat `text` carries: an id, a list of ids, a number, a path or a query's value. What carries none is the first server's.
    package static func of(_ text: String) -> ServerSeat {
        guard isMarked(text) else { return .first }
        for word in text.split(whereSeparator: isBreak) {
            if let seat = split(word).seat { return seat }
        }
        return .first
    }

    package static func of(number: Int) -> ServerSeat {
        number >= span ? ServerSeat(rawValue: number / span) : .first
    }

    /// `text` as its own server names it.
    package static func bare(_ text: String) -> String {
        guard isMarked(text) else { return text }
        var bare = ""
        var word = text.startIndex
        var index = text.startIndex
        func take(upTo end: String.Index, then separator: Character?) {
            let (seat, rest) = split(text[word..<end])
            if seat != nil, rest.isEmpty, bare.last == "/", separator == "/" { return }
            bare += rest
            if let separator { bare.append(separator) }
        }
        while index < text.endIndex {
            let character = text[index]
            let next = text.index(after: index)
            if isBreak(character) {
                take(upTo: index, then: character)
                word = next
            }
            index = next
        }
        take(upTo: text.endIndex, then: nil)
        return bare
    }

    /// Whether `text` is how a server names a title of its own: a Plex or Emby number or a Jellyfin id, with its seat or without.
    /// What plex.tv's catalogue knows a title by is none of them.
    package static func isTitle(_ text: String) -> Bool {
        let name = split(text[...]).rest
        return !name.isEmpty && (name.allSatisfy { $0.isASCII && $0.isNumber } || name.count == 32 && name.allSatisfy { $0.isASCII && $0.isHexDigit })
    }

    /// `ids` by the server each is on, in the order the servers come up.
    package static func sorted(_ ids: [String]) -> [(seat: ServerSeat, ids: [String])] {
        ids.reduce(into: []) { groups, id in
            let seat = of(id)
            if let place = groups.firstIndex(where: { $0.seat == seat }) { groups[place].ids.append(id) } else { groups.append((seat, [id])) }
        }
    }

    private static func isBreak(_ character: Character) -> Bool {
        switch character {
        case "/", ",", "?", "&", "=": true
        default: false
        }
    }

    /// Whether `text` can carry a seat at all: nearly everything asked is the first server's and stops here.
    private static func isMarked(_ text: String) -> Bool {
        var digits = 0
        for byte in text.utf8 {
            if byte == 0x7E { return true }
            digits = (0x30...0x39).contains(byte) ? digits + 1 : 0
            if digits > 16 { return true }
        }
        return false
    }

    /// One word with no break in it: the seat it carries and what is left without it.
    private static func split(_ word: Substring) -> (seat: ServerSeat?, rest: Substring) {
        if let place = word.firstIndex(of: mark), let number = Int(word[..<place]), (2...last.rawValue).contains(number) {
            return (ServerSeat(rawValue: number), word[word.index(after: place)...])
        }
        if word.utf8.count > 16, let number = Int(word), number >= 2 * span, number / span <= last.rawValue {
            return (ServerSeat(rawValue: number / span), Substring(String(number % span)))
        }
        return (nil, word)
    }
}
