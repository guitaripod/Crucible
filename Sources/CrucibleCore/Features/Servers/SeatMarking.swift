import Foundation

/// Writes a server's seat into an answer of its own, so that every id, number and path in it leads back to that server.
enum SeatMarking {
    private static let titles: Set<String> = ["ratingKey", "parentRatingKey", "grandparentRatingKey", "epgIdentifier", "mediaSubscriptionID"]
    private static let numbers: Set<String> = ["id", "key", "librarySectionID", "playlistItemID", "targetLibrarySectionID"]
    /// What the app asks the server about again by its `id` or `key`, whatever that looks like.
    private static let named: Set<String> = ["Session", "MediaGrabOperation", "MediaSubscription"]
    private static let paths: Set<String> = [
        "key", "indexKey", "parentKey", "grandparentKey", "historyKey", "hubKey", "librarySectionKey", "primaryExtraKey", "url", "composite", "banner",
        "thumb", "parentThumb", "grandparentThumb", "art", "parentArt", "grandparentArt", "theme", "parentTheme", "grandparentTheme",
    ]

    static func marked(_ data: Data, for seat: ServerSeat) throws -> Data {
        guard seat != .first, !data.isEmpty else { return data }
        return try JSONSerialization.data(withJSONObject: marked(try JSONSerialization.jsonObject(with: data), for: seat), options: [.withoutEscapingSlashes])
    }

    static func marked(_ node: Any, for seat: ServerSeat, under parent: String = "") -> Any {
        switch node {
        case let fields as [String: Any]:
            var written = fields
            for (name, value) in fields {
                switch value {
                case is [String: Any], is [Any]: written[name] = marked(value, for: seat, under: name)
                default: if let value = marked(value, named: name, in: parent, for: seat) { written[name] = value }
                }
            }
            return written
        case let list as [Any]: return list.map { marked($0, for: seat, under: parent) }
        default: return node
        }
    }

    /// A value with the seat in it, or nil for one that says nothing of where it is.
    private static func marked(_ value: Any, named name: String, in parent: String, for seat: ServerSeat) -> Any? {
        if titles.contains(name) { return (value as? String ?? (value as? Int).map(String.init)).map(seat.marked(id:)) }
        if let text = value as? String {
            if paths.contains(name), text.hasPrefix("/") { return seat.marked(path: text) }
            if name == "tagKey" { return PersonProfileStore.isServersOwn(text) ? seat.marked(id: text) : nil }
            if name == "guid" { return WatchlistService.ownKey(fromGuid: text).map { text.dropLast($0.count) + seat.marked(id: $0) } }
            if numbers.contains(name), let number = Int(text) { return String(seat.marked(number: number)) }
            return (name == "id" || name == "key") && named.contains(parent) ? seat.marked(id: text) : nil
        }
        return numbers.contains(name) ? (value as? Int).map(seat.marked(number:)) : nil
    }
}
