import Foundation

/// The software a server runs.
package enum ServerKind: String, Codable, Sendable, CaseIterable {
    case plex, jellyfin, emby

    /// What the software calls itself, the same in every language.
    package var name: String {
        switch self {
        case .plex: "Plex"
        case .jellyfin: "Jellyfin"
        case .emby: "Emby"
        }
    }

    /// The server program itself, as its owner knows it.
    package var software: String {
        self == .plex ? String(localized: "Plex Media Server", comment: "Server dashboard row showing the server version") : name
    }

    /// Where a server listens unless its owner chose otherwise.
    package var port: Int { self == .plex ? ConnectionRoute.defaultPort : 8096 }

    /// The software of the server the app opens with.
    package static var ofFirst: ServerKind { ServerBootstrap.kind }

    /// The software of every server the viewer has, without those that are only theirs as a guest.
    package static var ofAll: Set<ServerKind> { Set([ofFirst] + ServerRoster().members.filter { !$0.isGuest }.map(\.kind)) }

    /// Whether any of the viewer's servers can be reached through a relay, which only Plex runs.
    package static var anyHasRelay: Bool { ofFirst == .plex || ServerRoster().members.contains { $0.kind == .plex && !$0.isGuest } }

    /// Where a server says who it is to anyone who asks.
    var greetingPath: String { self == .plex ? "identity" : "System/Info/Public" }
}

/// Who a server says it is, before any sign-in.
package struct ServerGreeting: Sendable, Hashable {
    package let kind: ServerKind
    package let id: String
    package let name: String?
    package let version: String?

    /// Whether `name` is only the id Docker gave the machine, which is what a server in a container is called until its owner names it.
    private static func isContainerID(_ name: String) -> Bool {
        name.count == containerIDLength && name.allSatisfy { $0.isASCII && ($0.isNumber || ("a"..."f").contains($0)) }
    }

    private static let containerIDLength = 12

    /// What `data` says, in answer to the question for a server of `asked` kind. Jellyfin and Emby answer the same question, and only
    /// Jellyfin names itself.
    init?(_ data: Data, asked: ServerKind) {
        if asked == .plex {
            guard let identity = (try? JSONDecoder().decode(PlexIdentity.self, from: data))?.MediaContainer, let id = identity.machineIdentifier else { return nil }
            self.init(kind: .plex, id: id, name: nil, version: identity.version)
        } else {
            guard let said = try? JellyfinServer.read(JellyfinSystem.self, from: data), let id = said.id, !id.isEmpty else { return nil }
            let kind = said.productName?.contains("Jellyfin") == true ? ServerKind.jellyfin : .emby
            self.init(kind: kind, id: id, name: said.serverName.map { Self.isContainerID($0) ? kind.name : $0 }, version: said.version)
        }
    }

    init(kind: ServerKind, id: String, name: String?, version: String?) {
        self.kind = kind
        self.id = id
        self.name = name
        self.version = version
    }

    /// Asks whoever is at `address` who they are, as each of `kinds` is asked.
    package static func from(_ address: URL, as kinds: [ServerKind] = [.plex, .jellyfin], timeout: TimeInterval = 4) async -> ServerGreeting? {
        for kind in kinds {
            if let greeting = await ConnectionProber.probe(baseURL: address, token: "", kind: kind, timeout: timeout)?.greeting { return greeting }
        }
        return nil
    }
}
