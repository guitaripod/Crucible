import Foundation

/// How the answers of several servers to one question become one.
enum ServerGathering: Equatable {
    /// One list after the other.
    case lists(String)
    /// One list in the order of a date every row has, newest first, and of it the piece asked for.
    case dated(by: String, start: Int, size: Int)
    /// Rows of titles: those with the same name on both servers become one.
    case rows

    /// How `endpoint`'s answers come together; nil for a question only the first server is asked.
    init?(_ endpoint: PlexEndpoint) {
        switch endpoint {
        case .sections: self = .lists("Directory")
        case .playlists: self = .lists("Metadata")
        case .onDeck: self = .dated(by: "lastViewedAt", start: 0, size: .max)
        case .recentlyAdded(let start, let size): self = .dated(by: "addedAt", start: start, size: size)
        case .hubs, .search: self = .rows
        default: return nil
        }
    }

    /// The question each server gets: a page further on is only known once every server's rows up to its end are.
    func asked(_ endpoint: PlexEndpoint) -> PlexEndpoint {
        if case .recentlyAdded(let start, let size) = endpoint { return .recentlyAdded(start: 0, size: start + size) }
        return endpoint
    }

    /// `answers` in the servers' order, as one. An answer that cannot be read is left out.
    func together(_ answers: [Data]) throws -> Data {
        guard answers.count > 1 || isPage else { return answers.first ?? Data() }
        let containers = answers.compactMap { ((try? JSONSerialization.jsonObject(with: $0)) as? [String: Any])?["MediaContainer"] as? [String: Any] }
        guard var whole = containers.first else { return answers.first ?? Data() }
        switch self {
        case .lists(let name):
            let rows = containers.flatMap { $0[name] as? [Any] ?? [] }
            whole[name] = rows
            whole["size"] = rows.count
        case .dated(let date, let start, let size):
            let rows = Self.newestFirst(containers.flatMap { $0["Metadata"] as? [[String: Any]] ?? [] }, by: date)
            let page = Array(rows.dropFirst(start).prefix(size))
            whole["Metadata"] = page
            whole["size"] = page.count
            whole["offset"] = start
            whole["totalSize"] = containers.reduce(0) { $0 + (Self.number($1["totalSize"]) ?? Self.number($1["size"]) ?? 0) }
        case .rows:
            let hubs = Self.merged(containers.map { $0["Hub"] as? [[String: Any]] ?? [] })
            whole["Hub"] = hubs
            whole["size"] = hubs.count
        }
        return try JSONSerialization.data(withJSONObject: ["MediaContainer": whole], options: [.withoutEscapingSlashes])
    }

    private var isPage: Bool {
        if case .dated(_, let start, _) = self { return start > 0 }
        return false
    }

    /// The first server's rows, each with the other servers' titles of the same row in it, then the rows only the others have.
    private static func merged(_ servers: [[[String: Any]]]) -> [[String: Any]] {
        var hubs = servers.first ?? []
        for hub in servers.dropFirst().joined() {
            guard let name = hub["hubIdentifier"] as? String, let place = hubs.firstIndex(where: { $0["hubIdentifier"] as? String == name }) else {
                hubs.append(hub)
                continue
            }
            var rows = (hubs[place]["Metadata"] as? [[String: Any]] ?? []) + (hub["Metadata"] as? [[String: Any]] ?? [])
            if let date = date(of: name) { rows = newestFirst(rows, by: date) }
            hubs[place]["Metadata"] = rows
            hubs[place]["size"] = rows.count
        }
        return hubs
    }

    /// The date a row of Home is in the order of.
    private static func date(of hub: String) -> String? {
        let name = hub.lowercased()
        if name.contains("continue") || name.contains("ondeck") || name.contains("inprogress") { return "lastViewedAt" }
        return name.contains("recent") ? "addedAt" : nil
    }

    private static func newestFirst(_ rows: [[String: Any]], by date: String) -> [[String: Any]] {
        rows.enumerated()
            .map { (date: number($0.element[date]) ?? 0, place: $0.offset, row: $0.element) }
            .sorted { ($0.date, -$0.place) > ($1.date, -$1.place) }
            .map(\.row)
    }

    private static func number(_ value: Any?) -> Int? { value as? Int ?? (value as? String).flatMap { Int($0) } }
}
