@testable import CrucibleCore
import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Real servers with the same films, told of in the environment as `MoveHouseLiveTests` says, and a viewer's accounts on them.
@MainActor
struct LiveHouses {
    let api = APIClient(baseURL: URL(string: "http://127.0.0.1:9")!, token: "none")

    struct Account {
        let member: ServerMember
        let token: String
        let server: JellyfinServer
    }

    nonisolated static func server(_ kind: ServerKind, _ address: URL, token: String?, user: String = "") -> JellyfinServer {
        JellyfinServer(kind: kind, address: address, token: token, userID: user, deviceID: "move-\(user)") { request in
            let (data, response) = try await APIClient.send(request)
            return (data, response.statusCode)
        }
    }

    /// The account `user` on a server, made if it is not there. Accounts are kept from one run to the next: Jellyfin shows a new account
    /// what it remembers of one that was deleted.
    nonisolated static func account(_ user: String, on name: String, in seat: Int) async throws -> Account {
        struct Entry: Decodable { let accessToken: String }
        let environment = ProcessInfo.processInfo.environment
        let address = try #require(environment["CRUCIBLE_MOVE_\(name)"].flatMap(URL.init(string:)))
        let proof = try String(contentsOfFile: try #require(environment["CRUCIBLE_MOVE_\(name)_TOKEN"]), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let greeting = try #require(await ServerGreeting.from(address))
        let owner = server(greeting.kind, address, token: proof)
        func find() async throws -> JellyfinAccount? { try await owner.ask([JellyfinAccount].self, "/Users").first { $0.name == user } }
        if try await find() == nil { try await owner.send("POST", "/Users/New", body: ["Name": user]) }
        let id = try #require(try await find()).id
        var policy = try #require((try JSONSerialization.jsonObject(with: try await owner.send("GET", "/Users/\(id)")) as? [String: Any])?["policy"] as? [String: Any])
        policy["isAdministrator"] = true
        try await owner.send("POST", "/Users/\(id)/Policy", body: policy)
        let entry = try await server(greeting.kind, address, token: nil, user: user).send("POST", "/Users/AuthenticateByName", body: ["Username": user, "Pw": ""])
        let token = try JellyfinServer.read(Entry.self, from: entry).accessToken
        return Account(
            member: ServerMember(seat: .init(rawValue: seat), kind: greeting.kind, id: "\(name)\(seat)", name: "\(greeting.kind.name) \(seat)", addresses: [address], userID: id),
            token: token, server: server(greeting.kind, address, token: token, user: id)
        )
    }

    func post(_ member: ServerMember, token: String) -> ServerFleet.Post {
        switch member.kind {
        case .plex: .init(member: member, server: APIClient(baseURL: member.addresses[0], token: token, member: member))
        case .jellyfin, .emby: .init(member: member, server: JellyfinPost(member: member, token: token) { _ in })
        }
    }

    func household(_ home: Home) async throws -> Household {
        try await HouseReader(api: api, seat: home.seat).household(lists: [.playlist, .collection]) { _, _ in }
    }

    /// What everyone calls a title, however much its server knows of it.
    func names(_ house: Household) -> [String: String] {
        let shows = Dictionary(uniqueKeysWithValues: house.titles.filter { $0.kind == .show }.map { ($0.id, $0.name) })
        return Dictionary(uniqueKeysWithValues: house.titles.map { title in
            let place = [title.show.flatMap { shows[$0] }, title.season.map { "s\($0)" }, title.number.map { "e\($0)" }].compactMap(\.self)
            return (title.id, title.kind == .episode ? place.joined(separator: " ") : CommonTitle.plain(title.name) + (title.kind == .film ? " \(title.year ?? 0)" : ""))
        })
    }

    func deeds(_ house: Household, withDates: Bool) -> [String: String] {
        let names = names(house)
        return Dictionary(uniqueKeysWithValues: house.titles.filter(\.isTouched).map { title in
            (names[title.id] ?? "", "views \(title.views) place \(title.place / 1000) stars \(title.stars ?? 0)" + (withDates ? " at \(title.viewedAt ?? 0)" : ""))
        })
    }

    func forget(_ home: Home) async throws {
        let house = try await household(home)
        for title in house.titles where title.isTouched {
            try await api.requestOnce(.unscrobble(ratingKey: title.id))
            if title.stars != nil { try await api.requestOnce(.rate(ratingKey: title.id, rating: home.kind == .plex ? -1 : 0)) }
        }
        for list in house.lists where list.name.hasPrefix("Move test") {
            try await api.requestConfirmed(list.kind == .playlist ? .deletePlaylist(ratingKey: list.id) : .deleteItem(ratingKey: list.id))
        }
    }
}
