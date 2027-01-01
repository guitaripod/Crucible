import Foundation

/// Emby's side of the language it shares with Jellyfin, which began as a copy of it. Every question is written for Jellyfin; here it
/// gets the path and the names Emby has for it, and the answer's names come back written as Jellyfin writes them.
enum EmbyDialect {
    struct Question {
        let method: String
        var path: String
        var query: [String: String]
        var body: [String: Any]?
    }

    /// What Jellyfin says of a title unasked and Emby only when asked.
    private static let unasked = ["CommunityRating", "CriticRating", "OfficialRating", "ProductionYear", "PremiereDate", "EndDate", "UserDataPlayCount", "UserDataLastPlayedDate"]

    static func of(_ question: Question) -> Question {
        var question = question
        if question.method == "GET", question.query["userId"] != nil {
            let asked = question.query["fields"].map { $0.split(separator: ",").map(String.init) } ?? []
            let versions = asked.contains("MediaSources") ? ["AlternateMediaSources"] : []
            question.query["fields"] = (asked + unasked + versions).joined(separator: ",")
        }
        if let user = question.query["userId"], let path = path(question.path, method: question.method, under: user) {
            question.path = path
            question.query["userId"] = nil
        }
        if let body = question.body, takesNoBody(question.path) {
            question.query.merge(inQuery(body)) { $1 }
            question.body = nil
        }
        return question
    }

    /// Where Emby keeps what is a viewer's own: under the viewer. Nil for what both servers keep in the same place.
    private static func path(_ path: String, method: String, under user: String) -> String? {
        let parts = path.split(separator: "/").map(String.init)
        let rest = parts.dropFirst().map { "/" + $0 }.joined()
        switch parts.first {
        case "UserViews": return "/Users/\(user)/Views"
        case "UserItems": return "/Users/\(user)/Items" + rest
        case "UserFavoriteItems": return "/Users/\(user)/FavoriteItems" + rest
        case "UserPlayedItems": return "/Users/\(user)/PlayedItems" + rest
        case "UserImage": return "/Users/\(user)/Images/Primary"
        case "Items" where method == "GET" && (parts.count < 3 || ["SpecialFeatures", "LocalTrailers"].contains(parts[2])): return "/Users/\(user)" + path
        default: return nil
        }
    }

    private static func takesNoBody(_ path: String) -> Bool { path == "/Playlists" || path.hasSuffix("/Message") }

    private static func inQuery(_ body: [String: Any]) -> [String: String] {
        body.mapValues { value in (value as? [String])?.joined(separator: ",") ?? "\(value)" }
    }

    /// `json` with the names in it begun with a small letter. What Emby keeps under names of someone else's making stays: a picture's
    /// kind and a catalogue's name are values that happen to stand where names do.
    static func lowered(_ json: Data) -> Data {
        var json = json
        json.withUnsafeMutableBytes { bytes in
            let quote = UInt8(ascii: "\""), escape = UInt8(ascii: "\\")
            var place = 0
            var isForeign = false
            func next(_ from: Int) -> Int {
                var place = from
                while place < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[place]) { place += 1 }
                return place
            }
            while place < bytes.count {
                guard bytes[place] == quote else {
                    if bytes[place] == UInt8(ascii: "}") { isForeign = false }
                    place += 1
                    continue
                }
                let start = place + 1
                place = start
                while place < bytes.count, bytes[place] != quote { place += bytes[place] == escape ? 2 : 1 }
                let end = min(place, bytes.count)
                place = next(end + 1)
                guard place < bytes.count, bytes[place] == UInt8(ascii: ":"), !isForeign, start < end else { continue }
                let value = next(place + 1)
                isForeign = value < bytes.count && bytes[value] == UInt8(ascii: "{") && foreign.contains { $0.elementsEqual(bytes[start..<end]) }
                if (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(bytes[start]) { bytes[start] |= 0x20 }
            }
        }
        return json
    }

    private static let foreign = ["ImageTags", "ProviderIds"].map { Array($0.utf8) }
}

/// What Emby keeps in other shapes than Jellyfin, read into Jellyfin's.
extension JellyfinServer {
    /// What `section`'s titles of `types` can be filtered by. Jellyfin tells all of it at once, Emby only what is `named`.
    func facets(_ named: String, of section: String, types: String) async throws -> JellyfinFacets {
        let asked = ["userId": userID, "parentId": section, "includeItemTypes": types]
        guard kind == .emby else { return try await ask(JellyfinFacets.self, "/Items/Filters", asked) }
        struct Words: Decodable { let items: [JellyfinName] }
        func words(_ path: String) async throws -> [String] {
            try await ask(Words.self, path, asked.merging(["recursive": "true"]) { $1 }).items.compactMap(\.name)
        }
        switch named {
        case "genre": return JellyfinFacets(genres: try await words("/Genres"))
        case "decade": return JellyfinFacets(years: try await words("/Years").compactMap { Int($0) })
        case "contentRating": return JellyfinFacets(officialRatings: try await words("/OfficialRatings"))
        case "label": return JellyfinFacets(tags: try await words("/Tags"))
        default: return JellyfinFacets()
        }
    }

    /// Changes what the viewer's account keeps of a title. Emby takes that only whole, and what is not in it is forgotten.
    func keep(_ changes: [String: Any], of title: String) async throws {
        var kept: [String: Any] = [:]
        if kind == .emby {
            let item = try JSONSerialization.jsonObject(with: try await send("GET", "/Items/\(title)", ["userId": userID])) as? [String: Any]
            kept = item?["userData"] as? [String: Any] ?? [:]
        }
        try await send("POST", "/UserItems/\(title)/UserData", ["userId": userID], body: kept.merging(changes) { $1 })
    }
}
