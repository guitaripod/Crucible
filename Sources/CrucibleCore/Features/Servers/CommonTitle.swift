import Foundation

/// What a title is, whichever server has it: the same film on two servers is one film.
///
/// Servers name titles by numbers of their own, and a row of Home says no more of a title than its words, so these are compared: the
/// kind, the name and the year, and for an episode its show, its place in it and the year it aired. A title that leaves one of them
/// out is like no other, since showing one twice is a smaller mistake than hiding one.
struct CommonTitle: Hashable, Sendable {
    private let words: [String]

    private init?(_ kind: String, _ name: String?, _ rest: [Int?]) {
        let name = Self.plain(name)
        let numbers = rest.compactMap(\.self)
        guard !name.isEmpty, numbers.count == rest.count else { return nil }
        words = [kind, name] + numbers.map(String.init)
    }

    /// The identity of a title as a server writes it. `asShow` takes an episode for its show, without a year, which a row does not say.
    init?(_ title: [String: Any], asShow: Bool = false) {
        func number(_ name: String) -> Int? { title[name] as? Int ?? (title[name] as? String).flatMap { Int($0) } }
        let aired = (title["originallyAvailableAt"] as? String).flatMap { Int($0.prefix(4)) } ?? number("year")
        switch title["type"] as? String {
        case "movie"?: self.init("movie", title["title"] as? String, [number("year")])
        case "show"?: self.init("show", title["title"] as? String, asShow ? [] : [number("year")])
        case "season"?: self.init("season", title["parentTitle"] as? String, [number("index")])
        case "episode"? where asShow: self.init("show", title["grandparentTitle"] as? String, [])
        case "episode"?: self.init("episode", title["grandparentTitle"] as? String, [number("parentIndex"), number("index"), aired])
        default: return nil
        }
    }

    init?(_ title: PlexMetadata) {
        switch title.mediaType {
        case "movie", "show": self.init(title.mediaType, title.title, [title.year])
        default: return nil
        }
    }

    /// A name without what servers write differently: case, accents, punctuation and a year in brackets after it.
    static func plain(_ name: String?) -> String {
        guard var name else { return "" }
        if let bracket = bracket(in: name) { name.removeSubrange(bracket) }
        return name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "&", with: " and ")
            .split { !($0.isLetter || $0.isNumber) }
            .joined(separator: " ")
    }
    /// The year in brackets after a name, which is all a server says of it when nobody told it more than a file's name.
    static func year(in name: String) -> Int? { bracket(in: name).flatMap { Int(name[$0].filter(\.isNumber)) } }

    private static func bracket(in name: String) -> Range<String.Index>? { name.range(of: #"\s*\((19|20)\d\d\)\s*$"#, options: .regularExpression) }
}
