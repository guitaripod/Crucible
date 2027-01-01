import Foundation
import XCTest

/// Another of the viewer's devices: signed in to the same Jellyfin server, it sees which players listen there and tells one what to do.
struct AnotherDevice: Sendable {
    struct Title: Decodable, Sendable {
        let Id: String
        let Name: String
    }

    private struct SignedIn: Decodable { let AccessToken: String }
    private struct Timers: Decodable { let Items: [Timer] }
    private struct Timer: Decodable { let Id: String }
    private struct Titles: Decodable { let Items: [Title] }
    private struct Session: Decodable {
        let Id: String
        let Client: String?
        let DeviceId: String?
        let DeviceName: String?
        let SupportsRemoteControl: Bool
        let NowPlayingItem: Title?
        let PlayState: State?

        struct State: Decodable { let IsPaused: Bool? }
    }

    private let address: URL
    private let token: String?
    /// What the player under test calls its device.
    private let platform: String

    init(signingInTo address: String, name: String = "Marcus", password: String, controls platform: String) async throws {
        self.address = try XCTUnwrap(URL(string: address))
        self.platform = platform
        token = try await Self(address: self.address, token: nil, platform: platform)
            .ask(SignedIn.self, "POST", "/Users/AuthenticateByName", body: ["Username": name, "Pw": password]).AccessToken
    }

    private init(address: URL, token: String?, platform: String) {
        self.address = address
        self.token = token
        self.platform = platform
    }

    func film() async throws -> Title {
        let titles = try await ask(Titles.self, "GET", "/Items?recursive=true&includeItemTypes=Movie&sortBy=SortName&limit=1").Items
        return try XCTUnwrap(titles.first)
    }

    func play(_ title: Title) async throws { try await order("Playing?playCommand=PlayNow&itemIds=\(title.Id)") }
    func stop() async throws { try await order("Playing/Stop") }

    /// Skips a test of the server's own television where it lists no channel: an Emby server lists none until its owner has Emby Premiere.
    func requireTelevision() async throws {
        let channels = try await ask(Titles.self, "GET", "/LiveTv/Channels?limit=1").Items
        try XCTSkipIf(channels.isEmpty, "the server at \(address) lists no channels")
    }

    /// Takes back every recording the server was asked for, and returns how many there were.
    func cancelRecordings() async throws -> Int {
        let timers = try await ask(Timers.self, "GET", "/LiveTv/Timers").Items
        for timer in timers { _ = try await send("DELETE", "/LiveTv/Timers/\(timer.Id)") }
        return timers.count
    }

    /// Somebody new on the server who has watched nothing yet, without a password and among the accounts it shows. The one of the last
    /// run goes only now: Jellyfin gives a new account the number of the last one deleted, and with it what it remembers of that one.
    func newcomer() async throws -> Title {
        let kind = "Mover \(platform)"
        let older = try await ask([Title].self, "GET", "/Users").filter { $0.Name.hasPrefix(kind) }
        let account = try await ask(Title.self, "POST", "/Users/New", body: ["Name": "\(kind) \(UUID().uuidString.prefix(4))"])
        for user in older { _ = try await send("DELETE", "/Users/\(user.Id)") }
        let user = try JSONSerialization.jsonObject(with: try await send("GET", "/Users/\(account.Id)")) as? [String: Any]
        var policy = try XCTUnwrap(user?["Policy"] as? [String: Any])
        policy["IsHidden"] = false
        _ = try await send("POST", "/Users/\(account.Id)/Policy", json: try JSONSerialization.data(withJSONObject: policy))
        return account
    }

    /// How many films and episodes the account has watched.
    func watched(by account: Title) async throws -> Int {
        try await ask(Titles.self, "GET", "/Users/\(account.Id)/Items?recursive=true&isPlayed=true&includeItemTypes=Movie,Episode").Items.count
    }

    /// Watches a film elsewhere, signed in as `account`.
    func watches(_ film: String, as account: Title) async throws {
        let name = film.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? film
        let found = try await ask(Titles.self, "GET", "/Items?recursive=true&includeItemTypes=Movie&searchTerm=\(name)").Items.first { $0.Name == film }
        _ = try await send("POST", "/Users/\(account.Id)/PlayedItems/\(XCTUnwrap(found, "the server has no \(film)").Id)")
    }

    /// Waits until `account` has watched this many films and episodes; returns whether it got there.
    func waits(untilWatched count: Int, by account: Title, timeout: TimeInterval = 60) async throws -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if try await watched(by: account) >= count { return true }
            try await Task.sleep(for: .seconds(1))
        }
        return false
    }

    /// Takes the player's access away, as the server's owner can in its dashboard: its saved sign-in is refused from now on.
    func turnThePlayerOut() async throws {
        let player = try await ask([Session].self, "GET", "/Sessions").first { $0.Client == "Crucible" && $0.DeviceName == platform }
        let id = try XCTUnwrap(player?.DeviceId, "the server knows no such player")
        var query = URLComponents()
        query.queryItems = [URLQueryItem(name: "id", value: id)]
        _ = try await send("DELETE", "/Devices?\(query.percentEncodedQuery ?? "")")
    }

    /// Waits until the player under test plays what `matches`, nil for nothing; returns whether it did.
    func waits(until matches: @Sendable (String?) -> Bool, timeout: TimeInterval = 30) async throws -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let session = try await session(), matches(session.NowPlayingItem?.Name) { return true }
            try await Task.sleep(for: .milliseconds(500))
        }
        return false
    }

    /// Waits until the player under test says that it is paused, or that it runs; returns whether it did.
    func waits(untilPaused isPaused: Bool, timeout: TimeInterval = 20) async throws -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let session = try await session(), session.NowPlayingItem != nil, session.PlayState?.IsPaused == isPaused { return true }
            try await Task.sleep(for: .milliseconds(500))
        }
        return false
    }

    private func session() async throws -> Session? {
        try await ask([Session].self, "GET", "/Sessions").first { $0.Client == "Crucible" && $0.DeviceName == platform && $0.SupportsRemoteControl }
    }

    private func order(_ command: String) async throws {
        let session = try await session()
        _ = try await send("POST", "/Sessions/\(XCTUnwrap(session, "no player listens for orders").Id)/\(command)")
    }

    private func ask<T: Decodable>(_ type: T.Type, _ method: String, _ path: String, body: [String: String]? = nil) async throws -> T {
        try JSONDecoder().decode(type, from: try await send(method, path, body: body))
    }

    private func send(_ method: String, _ path: String, body: [String: String]? = nil) async throws -> Data {
        try await send(method, path, json: try body.map { try JSONEncoder().encode($0) })
    }

    private func send(_ method: String, _ path: String, json: Data?) async throws -> Data {
        var request = URLRequest(url: try XCTUnwrap(URL(string: address.absoluteString + path)))
        request.httpMethod = method
        request.setValue("MediaBrowser Client=\"Test\", Device=\"Test\", DeviceId=\"another-device-\(platform.filter(\.isLetter))\", Version=\"1\"" + (token.map { ", Token=\"\($0)\"" } ?? ""), forHTTPHeaderField: "Authorization")
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = json
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        XCTAssertTrue((200..<300).contains(status), "\(method) \(path) answered \(status)")
        return data
    }
}
