import Foundation
import XCTest

/// Somebody else on the same Jellyfin server who watches along, as its own apps do: a pretended player that gets ready, runs and waits when
/// the group does, and remembers what the group was told. An actor of its own, since a UI test keeps the main one while it waits for the screen.
actor FellowViewer {
    enum Word: Equatable, Sendable {
        case came(String), went(String), titles, runs, holds, moves
    }

    nonisolated let name: String
    private let address: String
    private var token: String?
    private var socket: URLSessionWebSocketTask?
    private var listening: Task<Void, Never>?
    /// The group's own number for what it watches now.
    private var entry = ""
    private var watched = ""
    private var place = 0.0
    private var runningSince: Date?
    private var heard: [Word] = []

    init(signingInTo address: String, name: String, password: String) async throws {
        (self.address, self.name) = (address, name)
        let account = try await object("POST", "/Users/AuthenticateByName", ["Username": name, "Pw": password])
        token = try XCTUnwrap(account["AccessToken"] as? String)
        try await listen()
    }

    deinit {
        listening?.cancel()
        socket?.cancel()
    }

    /// Where the group is now.
    var groupPlace: Double { place + (runningSince.map { max(0, Date().timeIntervalSince($0)) } ?? 0) }

    // MARK: What this viewer does

    /// Starts a group that watches the film or episode named `film` from `place`.
    func starts(_ film: String, at place: Double) async throws {
        let found = try await title(named: film)
        _ = try await send("POST", "/SyncPlay/New", ["GroupName": film])
        _ = try await send("POST", "/SyncPlay/SetNewQueue", ["PlayingQueue": [found], "PlayingItemPosition": 0, "StartPositionTicks": Self.ticks(place)])
    }

    /// Joins the first group there is, and returns its name; nil when none came in time.
    func joins(timeout: TimeInterval = 20) async throws -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let groups = try JSONSerialization.jsonObject(with: try await send("GET", "/SyncPlay/List")) as? [[String: Any]] ?? []
            if let group = groups.first, let id = group["GroupId"] as? String {
                _ = try await send("POST", "/SyncPlay/Join", ["GroupId": id])
                return group["GroupName"] as? String
            }
            try await Task.sleep(for: .milliseconds(500))
        }
        return nil
    }

    func pauses() async throws { _ = try await send("POST", "/SyncPlay/Pause") }
    func plays() async throws { _ = try await send("POST", "/SyncPlay/Unpause") }
    func jumps(to place: Double) async throws { _ = try await send("POST", "/SyncPlay/Seek", ["PositionTicks": Self.ticks(place)]) }
    func leaves() async throws { _ = try await send("POST", "/SyncPlay/Leave") }

    // MARK: What the group does

    func forgets() { heard = [] }

    /// Waits until the group was told `word`, since the last `forgets`; returns whether it was.
    func hears(_ word: Word, timeout: TimeInterval = 15) async throws -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if heard.contains(word) { return true }
            try await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    /// The name of what the group watches now.
    func title() async throws -> String {
        let found = try await object("GET", "/Items?ids=\(watched)")["Items"] as? [[String: Any]]
        return found?.first?["Name"] as? String ?? ""
    }

    private func listen() async throws {
        var request = URLRequest(url: try XCTUnwrap(URL(string: address.replacingOccurrences(of: "http", with: "ws") + "/socket?deviceId=\(device)")))
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        let socket = URLSession.shared.webSocketTask(with: request)
        self.socket = socket
        socket.resume()
        listening = Task { [weak self] in
            while !Task.isCancelled, let message = try? await socket.receive() {
                guard case .string(let text) = message else { continue }
                await self?.take(text)
            }
        }
        try await socket.send(.string(#"{"MessageType":"KeepAlive"}"#))
    }

    private func take(_ text: String) async {
        guard let message = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], let kind = message["MessageType"] as? String else { return }
        let data = message["Data"] as? [String: Any] ?? [:]
        switch kind {
        case "ForceKeepAlive": keepAlive()
        case "SyncPlayCommand": await obey(data)
        case "SyncPlayGroupUpdate": await learn(data["Type"] as? String ?? "", data["Data"])
        default: break
        }
    }

    private func keepAlive() {
        Task { [weak self] in
            while let socket = await self?.socket, (try? await socket.send(.string(#"{"MessageType":"KeepAlive"}"#))) != nil {
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }

    private func obey(_ command: [String: Any]) async {
        let place = Double((command["PositionTicks"] as? NSNumber)?.int64Value ?? 0) / 1e7
        switch command["Command"] as? String {
        case "Unpause":
            (self.place, runningSince) = (place, Self.date(command["When"] as? String))
            heard.append(.runs)
        case "Pause":
            (self.place, runningSince) = (place, nil)
            heard.append(.holds)
        case "Seek":
            (self.place, runningSince) = (place, nil)
            heard.append(.moves)
            await getReady()
        default: break
        }
    }

    private func learn(_ kind: String, _ news: Any?) async {
        switch kind {
        case "UserJoined": heard.append(.came(news as? String ?? ""))
        case "UserLeft": heard.append(.went(news as? String ?? ""))
        case "PlayQueue":
            guard let queue = news as? [String: Any], let list = queue["Playlist"] as? [[String: Any]], let index = queue["PlayingItemIndex"] as? Int, list.indices.contains(index) else { return }
            entry = list[index]["PlaylistItemId"] as? String ?? ""
            watched = list[index]["ItemId"] as? String ?? ""
            (place, runningSince) = (Double((queue["StartPositionTicks"] as? NSNumber)?.int64Value ?? 0) / 1e7, nil)
            heard.append(.titles)
            await getReady()
        default: break
        }
    }

    /// Tells the group that this player has loaded enough to run, which takes a real one a moment too.
    private func getReady() async {
        try? await Task.sleep(for: .milliseconds(400))
        _ = try? await send("POST", "/SyncPlay/Ready", ["When": Date().ISO8601Format(.iso8601(timeZone: .gmt, includingFractionalSeconds: true)), "PositionTicks": Self.ticks(place), "IsPlaying": false, "PlaylistItemId": entry])
    }

    // MARK: The server

    private var device: String { "fellow-\(name.lowercased())" }
    private var authorization: String { "MediaBrowser Client=\"Test\", Device=\"Test\", DeviceId=\"\(device)\", Version=\"1\"" + (token.map { ", Token=\"\($0)\"" } ?? "") }

    private func title(named film: String) async throws -> String {
        let name = film.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? film
        let found = try await object("GET", "/Items?recursive=true&includeItemTypes=Movie,Episode&searchTerm=\(name)")["Items"] as? [[String: Any]]
        return try XCTUnwrap(found?.first { $0["Name"] as? String == film }?["Id"] as? String, "the server has no \(film)")
    }

    private func object(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> [String: Any] {
        let answer = try await send(method, path, body)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: answer) as? [String: Any])
    }

    private func send(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> Data {
        var request = URLRequest(url: try XCTUnwrap(URL(string: address + path)))
        request.httpMethod = method
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        XCTAssertTrue((200..<300).contains(status), "\(method) \(path) answered \(status)")
        return data
    }

    private static func ticks(_ place: Double) -> Int64 { Int64(place * 1e7) }

    /// The server writes seven digits after the second, one of which no formatter here reads.
    private static func date(_ text: String?) -> Date? {
        guard let text, let dot = text.firstIndex(of: ".") else { return nil }
        let fraction = Double("0" + text[dot...].filter { $0.isNumber || $0 == "." }) ?? 0
        return try? Date(String(text[..<dot]) + "Z", strategy: .iso8601).addingTimeInterval(fraction)
    }
}
