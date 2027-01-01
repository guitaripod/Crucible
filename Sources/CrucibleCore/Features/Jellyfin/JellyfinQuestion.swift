import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A request of Crucible's as it would go to a Plex server, before `JellyfinTranslator` asks a Jellyfin server the same thing.
package struct JellyfinQuestion: Sendable {
    package let method: String
    package let path: String
    package let query: [String: String]

    package init(method: String = "GET", path: String, query: [String: String] = [:]) {
        let halves = path.split(separator: "?", maxSplits: 1).map(String.init)
        let inPath = halves.count > 1 ? URLComponents(string: "?" + halves[1])?.queryItems ?? [] : []
        self.method = method
        self.path = halves.first ?? path
        self.query = query.merging(inPath.map { ($0.name, $0.value ?? "") }) { asked, _ in asked }
    }

    var parts: [String] { path.split(separator: "/").map(String.init) }

    func int(_ name: String) -> Int? { query[name].flatMap { Int($0) } }

    func flag(_ name: String) -> Bool { query[name] == "1" }

    func list(_ name: String) -> [String] { (query[name] ?? "").split(separator: ",").map(String.init) }

    /// Every label a title is to carry from now on, in order, or nil when its labels are left as they are.
    var labels: [String]? {
        guard query["label.locked"] != nil else { return nil }
        return (0..<query.count).lazy.map { query["label[\($0)].tag.tag"] }.prefix { $0 != nil }.compactMap { $0 }
    }
}

/// What came of a question: an answer in Plex's words, a file to read straight from the Jellyfin server, or nothing Jellyfin has.
package enum JellyfinAnswer: Sendable {
    case json(Data)
    case file(String)
    case done
    case unavailable

    static func container(_ fields: [String: Any]) -> JellyfinAnswer {
        guard let data = try? JSONSerialization.data(withJSONObject: ["MediaContainer": fields], options: [.withoutEscapingSlashes]) else {
            return .unavailable
        }
        return .json(data)
    }
}

private struct SpokenKey: CodingKey {
    let stringValue: String
    let intValue: Int? = nil

    init(_ name: String) { stringValue = name }
    init?(stringValue: String) { self.init(stringValue) }
    init?(intValue: Int) { nil }
}

/// A Jellyfin server and the account on it, or an Emby one, which is asked the same things in its own dialect (`EmbyDialect`).
package struct JellyfinServer: Sendable {
    package typealias Transport = @Sendable (URLRequest) async throws -> (Data, Int)

    package enum Failure: Error { case status(Int), address }

    package let kind: ServerKind
    package let address: URL
    /// Nil before there is one.
    package let token: String?
    package let userID: String
    package let deviceID: String
    private let transport: Transport

    package init(kind: ServerKind = .jellyfin, address: URL, token: String?, userID: String, deviceID: String, transport: @escaping Transport) {
        self.kind = kind
        self.address = address
        self.token = token
        self.userID = userID
        self.deviceID = deviceID
        self.transport = transport
    }

    package func ask<T: Decodable>(_ type: T.Type, _ path: String, _ query: [String: String] = [:]) async throws -> T {
        try JSONDecoder().decode(type, from: try await send("GET", path, query))
    }

    /// Reads an answer whose names begin with a small letter, as asked for, or with a capital, as a server sends that was not listening.
    static func read<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .custom { path in
            let name = path[path.count - 1].stringValue
            return SpokenKey(name.prefix(1).lowercased() + name.dropFirst())
        }
        return try decoder.decode(type, from: data)
    }

    @discardableResult
    package func send(_ method: String, _ path: String, _ query: [String: String] = [:], body: [String: Any]? = nil) async throws -> Data {
        var question = EmbyDialect.Question(method: method, path: path, query: query, body: body)
        if kind == .emby { question = EmbyDialect.of(question) }
        guard let url = Self.url(address, question.path, question.query) else { throw Failure.address }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        request.setValue("application/json; profile=\"CamelCase\"", forHTTPHeaderField: "Accept")
        if let body = question.body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, status) = try await transport(request)
        guard (200..<300).contains(status) else { throw Failure.status(status) }
        return kind == .emby ? EmbyDialect.lowered(data) : data
    }

    package var authorization: String { Self.authorization(token: token, deviceID: deviceID) }

    /// Who asks, as Jellyfin wants it said; without a token before there is one.
    static func authorization(token: String?, deviceID: String) -> String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "3.0"
        let device = AppPlatform.deviceName.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? AppPlatform.fallbackDeviceName
        return "MediaBrowser Client=\"Crucible\", Device=\"\(device)\", DeviceId=\"\(deviceID)\", Version=\"\(version)\""
            + (token.map { ", Token=\"\($0)\"" } ?? "")
    }

    static func url(_ base: URL, _ path: String, _ query: [String: String]) -> URL? {
        guard var components = URLComponents(string: base.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path) else { return nil }
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        return components.url
    }
}
