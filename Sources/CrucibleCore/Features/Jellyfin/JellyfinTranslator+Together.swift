import Foundation

/// Watching together, which Jellyfin calls SyncPlay and keeps itself. Plex has no words for it, so these are Crucible's own.
extension JellyfinTranslator {
    func together(_ word: String, _ question: JellyfinQuestion) async throws -> JellyfinAnswer {
        switch word {
        case "together": return .json(try JSONEncoder().encode(try await server.ask([JellyfinGroup].self, "/SyncPlay/List").map(\.asTold)))
        case "clock": return .json(try await server.send("GET", "/GetUtcTime"))
        case "new": try await server.send("POST", "/SyncPlay/New", body: ["GroupName": question.query["name"] ?? ""])
        case "join": try await server.send("POST", "/SyncPlay/Join", body: ["GroupId": question.query["group"] ?? ""])
        case "leave": try await server.send("POST", "/SyncPlay/Leave")
        case "show":
            try await server.send("POST", "/SyncPlay/SetNewQueue", body: [
                "PlayingQueue": [question.query["ratingKey"] ?? ""], "PlayingItemPosition": 0, "StartPositionTicks": ticks(question),
            ])
        case "run": try await server.send("POST", "/SyncPlay/Unpause")
        case "hold": try await server.send("POST", "/SyncPlay/Pause")
        case "move": try await server.send("POST", "/SyncPlay/Seek", body: ["PositionTicks": ticks(question)])
        case "ready", "waiting":
            try await server.send("POST", word == "ready" ? "/SyncPlay/Ready" : "/SyncPlay/Buffering", body: [
                "When": JellyfinTime.date(Double(question.int("when") ?? 0) / 1000), "PositionTicks": ticks(question), "IsPlaying": false,
                "PlaylistItemId": question.query["entry"] ?? "",
            ])
        case "ping": try await server.send("POST", "/SyncPlay/Ping", body: ["Ping": question.int("ms") ?? 0])
        default: return .unavailable
        }
        return .done
    }

    private func ticks(_ question: JellyfinQuestion) -> Int64 { JellyfinTime.ticks(milliseconds: question.int("place") ?? 0) }
}

struct JellyfinGroup: Decodable {
    let groupId: String
    let groupName: String?
    let participants: [String]?

    var asTold: TogetherGroup { TogetherGroup(id: groupId, name: groupName ?? "", people: participants ?? []) }
}

/// What a Jellyfin server says to a group and to those who were in one.
package enum SyncPlayNews: Sendable, Equatable {
    package enum Command: String, Sendable { case run = "Unpause", hold = "Pause", stop = "Stop", gather = "Seek" }

    case joined(TogetherGroup)
    /// This device is in no group any more, or never came into the one it asked for.
    case out(TogetherEnd)
    case person(String, isHere: Bool)
    /// The group turned to another title, whose `entry` names it in everything said of it; nil for a group that watches nothing.
    case title(ratingKey: String, entry: String, place: Double)
    /// What everyone does, at a time on the server's clock.
    case command(Command, entry: String, place: Double, when: Double)

    static func read(_ message: [String: Any], name: (String) -> String) -> SyncPlayNews? {
        let data = message["Data"] as? [String: Any] ?? [:]
        func place(_ key: String, in fields: [String: Any]) -> Double { Double((fields[key] as? NSNumber)?.int64Value ?? 0) / 10_000_000 }
        if message["MessageType"] as? String == "SyncPlayCommand" {
            guard let command = (data["Command"] as? String).flatMap(Command.init), let when = JellyfinTime.seconds(data["When"] as? String) else { return nil }
            return .command(command, entry: data["PlaylistItemId"] as? String ?? "", place: place("PositionTicks", in: data), when: when)
        }
        let what = data["Data"] as? [String: Any] ?? [:]
        switch data["Type"] as? String {
        case "GroupJoined":
            guard let id = what["GroupId"] as? String else { return nil }
            return .joined(TogetherGroup(id: id, name: what["GroupName"] as? String ?? "", people: what["Participants"] as? [String] ?? []))
        case "UserJoined": return (data["Data"] as? String).map { .person($0, isHere: true) }
        case "UserLeft": return (data["Data"] as? String).map { .person($0, isHere: false) }
        case "GroupLeft", "NotInGroup": return .out(.left)
        case "GroupDoesNotExist": return .out(.gone)
        case "LibraryAccessDenied": return .out(.denied)
        case "PlayQueue":
            let index = what["PlayingItemIndex"] as? Int ?? -1
            guard let queue = what["Playlist"] as? [[String: Any]], queue.indices.contains(index), let title = queue[index]["ItemId"] as? String else { return nil }
            return .title(ratingKey: name(title), entry: queue[index]["PlaylistItemId"] as? String ?? "", place: place("StartPositionTicks", in: what))
        default: return nil
        }
    }

    func marked(for seat: ServerSeat) -> SyncPlayNews {
        switch self {
        case .joined(let group): .joined(group.marked(for: seat))
        case .title(let ratingKey, let entry, let place): .title(ratingKey: seat.marked(id: ratingKey), entry: entry, place: place)
        case .out, .person, .command: self
        }
    }
}
