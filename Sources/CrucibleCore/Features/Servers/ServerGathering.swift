import Foundation

/// How the answers of several servers to one question become one.
enum ServerGathering: Equatable {
    /// One list after the other.
    case lists(String)
    /// The libraries: one list after the other, and a name the first server has already says whose it is.
    case libraries
    /// One list in the order of a date every row has, newest first unless turned round, and of it the piece asked for.
    case dated(by: String, start: Int, size: Int, isOldestFirst: Bool = false)
    /// Rows of titles: those with the same name on both servers become one.
    case rows

    /// How `endpoint`'s answers come together; nil for a question only the first server is asked.
    init?(_ endpoint: PlexEndpoint) {
        switch endpoint {
        case .sections: self = .libraries
        case .playlists, .serverSessions: self = .lists("Metadata")
        case .dvrs: self = .lists("Dvr")
        case .scheduledRecordings: self = .lists("MediaGrabOperation")
        case .recordingRules: self = .lists("MediaSubscription")
        case .onDeck: self = .dated(by: "lastViewedAt", start: 0, size: .max)
        case .recentlyAdded(let start, let size): self = .dated(by: "addedAt", start: start, size: size)
        case .history(let start, let size, let sort): self = .dated(by: Self.played, start: start, size: size, isOldestFirst: sort?.hasSuffix(":asc") == true)
        case .hubs, .search: self = .rows
        default: return nil
        }
    }

    /// The question each server gets: a page further on is only known once every server's rows up to its end are.
    func asked(_ endpoint: PlexEndpoint) -> PlexEndpoint {
        switch endpoint {
        case .recentlyAdded(let start, let size): .recentlyAdded(start: 0, size: start + size)
        case .history(let start, let size, let sort): .history(start: 0, size: start + size, sort: sort)
        default: endpoint
        }
    }

    /// `answers` in the servers' order, as one. An answer that cannot be read is left out. `name` is what a server calls itself.
    func together(_ answers: [Data], name: (ServerSeat) -> String? = { _ in nil }) throws -> Data {
        guard answers.count > 1 || isPage else { return answers.first ?? Data() }
        let containers = answers.compactMap { ((try? JSONSerialization.jsonObject(with: $0)) as? [String: Any])?["MediaContainer"] as? [String: Any] }
        guard var whole = containers.first else { return answers.first ?? Data() }
        switch self {
        case .lists(let name):
            let rows = containers.flatMap { $0[name] as? [Any] ?? [] }
            whole[name] = rows
            whole["size"] = rows.count
        case .libraries:
            let libraries = Self.toldApart(containers.flatMap { $0["Directory"] as? [[String: Any]] ?? [] }, name: name)
            whole["Directory"] = libraries
            whole["size"] = libraries.count
        case .dated(let date, let start, let size, let isOldestFirst):
            var rows = Self.ordered(containers.flatMap { $0["Metadata"] as? [[String: Any]] ?? [] }, by: date, isOldestFirst: isOldestFirst)
            if date != Self.played { rows = Self.once(rows, byShow: date == Self.watched) }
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
        if case .dated(_, let start, _, _) = self { return start > 0 }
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
            let date = date(of: name)
            if let date { rows = ordered(rows, by: date) }
            rows = once(rows, byShow: date == watched)
            hubs[place]["Metadata"] = rows
            hubs[place]["size"] = rows.count
        }
        return hubs
    }

    private static let watched = "lastViewedAt"
    /// When a play in the history was. Every play counts there, on whichever server.
    private static let played = "viewedAt"

    /// The date a row of Home is in the order of.
    private static func date(of hub: String) -> String? {
        let name = hub.lowercased()
        if name.contains("continue") || name.contains("ondeck") || name.contains("inprogress") { return watched }
        return name.contains("recent") ? "addedAt" : nil
    }

    /// `rows` without what another server has further up already. `byShow` takes a show for one title: it goes on where the viewer
    /// watched it last. What a single server says twice is its own business.
    private static func once(_ rows: [[String: Any]], byShow: Bool) -> [[String: Any]] {
        var homes: [CommonTitle: ServerSeat] = [:]
        return rows.filter { row in
            guard let title = CommonTitle(row, asShow: byShow), let key = row["ratingKey"] as? String else { return true }
            let seat = ServerSeat.of(key)
            guard let home = homes[title] else {
                homes[title] = seat
                return true
            }
            return home == seat
        }
    }

    /// The libraries with the server's name after one that is called like a library before it.
    private static func toldApart(_ libraries: [[String: Any]], name: (ServerSeat) -> String?) -> [[String: Any]] {
        var taken: Set<String> = []
        return libraries.map { library in
            guard let title = library["title"] as? String else { return library }
            guard !taken.insert(title.lowercased()).inserted, let key = library["key"] as? String, let server = name(ServerSeat.of(key)) else { return library }
            return library.merging(["title": "\(title) · \(server)"]) { $1 }
        }
    }

    private static func ordered(_ rows: [[String: Any]], by date: String, isOldestFirst: Bool = false) -> [[String: Any]] {
        rows.enumerated()
            .map { (date: (number($0.element[date]) ?? 0) * (isOldestFirst ? 1 : -1), place: $0.offset, row: $0.element) }
            .sorted { ($0.date, $0.place) < ($1.date, $1.place) }
            .map(\.row)
    }

    private static func number(_ value: Any?) -> Int? { value as? Int ?? (value as? String).flatMap { Int($0) } }
}
