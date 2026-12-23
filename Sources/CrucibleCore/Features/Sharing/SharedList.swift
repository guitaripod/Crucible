import Foundation

/// Titles sent together: a collection, a playlist, a watchlist or a top ten. Mirrors `list.ts` of the site (midgar
/// `services/crucible-link`): base64url, without padding, of `1<kind>\t<name>` and one `\n<m|s><tmdb>\t<year>\t<title>` per title.
package struct SharedList: Equatable, Hashable, Sendable {
    package enum Kind: String, CaseIterable, Sendable {
        case collection = "c", playlist = "p", watchlist = "w", top = "t", picks = "k"
    }

    package struct Entry: Equatable, Hashable, Sendable {
        package let kind: DiscoveryKind
        package let tmdb: Int
        package let title: String
        package let year: Int?

        package init(kind: DiscoveryKind, tmdb: Int, title: String, year: Int?) {
            self.kind = kind
            self.tmdb = tmdb
            self.title = title
            self.year = year
        }

        /// The entry as a Discover title, with its poster from the site, which looks it up by the same number.
        package var discovery: DiscoveryItem {
            DiscoveryItem(
                kind: kind,
                ids: TraktIDs(tmdb: tmdb),
                title: title,
                year: year,
                posterURL: URL(string: "https://\(SharedLink.host)/poster/\(kind.rawValue)/\(tmdb).webp")
            )
        }
    }

    package static let maxEntries = 50
    static let maxName = 80
    static let maxCode = 6000

    package let kind: Kind
    package let name: String
    package let entries: [Entry]

    /// Nil when nothing is left to send. The first fifty titles go, one line for each, whatever their names hold.
    package init?(kind: Kind, name: String, entries: [Entry]) {
        var seen = Set<String>()
        let kept = entries.compactMap { entry -> Entry? in
            guard entry.tmdb > 0, seen.insert("\(entry.kind.rawValue)\(entry.tmdb)").inserted, let title = Self.sendable(entry.title) else { return nil }
            return Entry(kind: entry.kind, tmdb: entry.tmdb, title: title, year: entry.year.flatMap { (0...9999).contains($0) ? $0 : nil })
        }
        guard let name = Self.sendable(name), !kept.isEmpty else { return nil }
        self.kind = kind
        self.name = name
        self.entries = Array(kept.prefix(Self.maxEntries))
    }

    package init?(code: String) {
        guard code.utf8.count <= Self.maxCode, code.utf8.count % 4 != 1 else { return nil }
        let base64 = code.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let padded = base64 + String(repeating: "=", count: (4 - base64.utf8.count % 4) % 4)
        guard let data = Data(base64Encoded: padded), let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: "\n")
        let header = lines[0].components(separatedBy: "\t")
        guard header.count == 2, header[0].count == 2, header[0].first == "1", let kind = header[0].last.flatMap({ Kind(rawValue: String($0)) }),
              (2...Self.maxEntries + 1).contains(lines.count) else { return nil }
        var entries: [Entry] = []
        for line in lines.dropFirst() {
            let fields = line.components(separatedBy: "\t")
            guard fields.count == 3, let mark = fields[0].first, mark == "m" || mark == "s", let tmdb = Int(fields[0].dropFirst()) else { return nil }
            entries.append(Entry(kind: mark == "m" ? .movie : .show, tmdb: tmdb, title: fields[2], year: Int(fields[1])))
        }
        self.init(kind: kind, name: header[1], entries: entries)
    }

    /// The whole list written out, short enough for an address: a list too long for one loses its last titles.
    package var code: String {
        var count = entries.count
        while true {
            let lines = ["1\(kind.rawValue)\t\(name)"] + entries.prefix(count).map { entry in
                "\(entry.kind == .movie ? "m" : "s")\(entry.tmdb)\t\(entry.year.map(String.init) ?? "")\t\(entry.title)"
            }
            let code = Data(lines.joined(separator: "\n").utf8).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
            if code.utf8.count <= Self.maxCode || count <= 1 { return code }
            count -= 1
        }
    }

    /// Whether `text` can stand after `/list/`: an eight-character id, or a code.
    static func isAddress(_ text: String) -> Bool {
        isShortID(text) || ((12...maxCode).contains(text.utf8.count) && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
    }

    static func isShortID(_ text: String) -> Bool {
        text.utf8.count == 8 && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    /// Words the site prints in a list: one line of at most eighty characters, with the parts of an address broken up, since
    /// the site refuses a list that carries a link.
    private static func sendable(_ text: String) -> String? {
        let line = SharedText.visible(text)
            .replacingOccurrences(of: "://", with: " ")
            .replacingOccurrences(of: "www.", with: "www ", options: .caseInsensitive)
        var kept = String.UnicodeScalarView()
        for scalar in line.unicodeScalars.prefix(maxName) { kept.append(scalar) }
        let cut = String(kept).trimmingCharacters(in: .whitespaces)
        return cut.isEmpty ? nil : cut
    }
}
