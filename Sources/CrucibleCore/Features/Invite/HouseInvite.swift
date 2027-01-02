import Foundation

/// A link a viewer sends to the people who watch on their server: it opens Crucible at that server's sign-in. What it says stands after
/// the `#`, which a browser keeps to itself, so the site whose page carries the link never learns of the server.
///
/// ```swift
/// let link = HouseInvite.offered().first?.url
/// let invite = link.flatMap(HouseInvite.init(url:))
/// ```
package struct HouseInvite: Equatable, Hashable, Sendable {
    /// How an invite is taken by a device that has the app already.
    package enum Welcome: Equatable, Sendable {
        /// The server is in the app.
        case here
        /// Nobody is signed in, or only to the demo.
        case first
        /// The server would stand beside those that are here.
        case beside
    }

    private static let path = "join"
    private static let longestName = 60
    private static let mostAddresses = 3

    package let kind: ServerKind
    /// What the server calls itself among all servers, so nobody else who answers at one of the addresses is taken for it.
    package let id: String?
    package let name: String
    /// Where the server answers, those that answer from anywhere first. None for Plex, whose servers plex.tv tells of.
    package let addresses: [URL]

    /// Nil for a server of Jellyfin or Emby that nobody but this device can reach.
    package init?(kind: ServerKind, id: String?, name: String, addresses: [URL]) {
        let name = name.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(Self.longestName)
        self.kind = kind
        self.id = id.flatMap { $0.isEmpty ? nil : $0 }
        self.name = name.isEmpty ? kind.name : String(name)
        self.addresses = kind == .plex ? [] : Self.shareable(addresses)
        if kind != .plex, self.addresses.isEmpty { return nil }
    }

    package init?(url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false), let said = components.percentEncodedFragment else { return nil }
        let place = switch components.scheme?.lowercased() {
        case "https", "http": components.host?.lowercased() == SharedLink.host ? components.path.split(separator: "/").map(String.init) : []
        case DeepLink.scheme: [components.host?.lowercased() ?? ""]
        default: [String]()
        }
        guard place == [Self.path] else { return nil }
        var reader = URLComponents()
        reader.percentEncodedQuery = said
        let items = reader.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        guard let kind = value("k").flatMap(ServerKind.init(rawValue:)) else { return nil }
        self.init(kind: kind, id: value("i"), name: value("n") ?? "", addresses: items.filter { $0.name == "a" }.compactMap { $0.value.flatMap(URL.init(string:)) })
    }

    /// The page that opens Crucible, or says where to get it.
    package var url: URL {
        var writer = URLComponents()
        writer.queryItems = [URLQueryItem(name: "k", value: kind.rawValue), URLQueryItem(name: "n", value: name)]
            + (id.map { [URLQueryItem(name: "i", value: $0)] } ?? [])
            + addresses.map { URLQueryItem(name: "a", value: $0.absoluteString) }
        var page = URLComponents()
        page.scheme = "https"
        page.host = SharedLink.host
        page.path = "/" + Self.path
        page.percentEncodedFragment = writer.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return page.url ?? SharedLink.site
    }

    /// Where the server is asked first, as whoever takes the invite reads it.
    package var host: String? { addresses.first?.host }

    /// Whether the server answers only on a network of its own, at home or on a tailnet.
    package var isForHomeOnly: Bool { kind != .plex && !addresses.contains { ConnectionRoute.kind(of: $0) == .remote } }

    /// The servers of this viewer somebody can be invited to. A Plex server takes only the accounts its owner shares it with, so for
    /// those the viewer has to be the owner.
    @MainActor
    package static func offered(first: PlexConnection? = ServerBootstrap.connection(), beside: [ServerMember] = ServerRoster().members) -> [HouseInvite] {
        guard !UserDefaults.standard.bool(forKey: DemoMode.activeKey) else { return [] }
        return ([first?.asMember].compactMap(\.self) + beside.filter { !$0.isGuest })
            .filter { $0.kind != .plex || ServerOwnership.isOwner(machineIdentifier: $0.id) }
            .compactMap { HouseInvite(kind: $0.kind, id: $0.id, name: $0.name, addresses: $0.addresses) }
    }

    package func welcome(first: PlexConnection? = ServerBootstrap.connection(), beside: [ServerMember] = ServerRoster().members) -> Welcome {
        guard let first, !UserDefaults.standard.bool(forKey: DemoMode.activeKey) else { return .first }
        let isHere = ([first.asMember] + beside.filter { !$0.isGuest }).contains { $0.kind == kind && $0.id == id }
        return isHere ? .here : .beside
    }

    /// The addresses somebody else can use, without a name, a password or anything else that was typed with them.
    private static func shareable(_ addresses: [URL]) -> [URL] {
        let clean = addresses.compactMap { address -> URL? in
            guard var parts = URLComponents(url: address, resolvingAgainstBaseURL: false), ["http", "https"].contains(parts.scheme?.lowercased()),
                  let host = parts.host?.lowercased(), !host.isEmpty, !isThisDevice(host), !ConnectionRoute.isContainerBridge(address) else { return nil }
            (parts.user, parts.password, parts.query, parts.fragment) = (nil, nil, nil, nil)
            return parts.url
        }
        var seen = Set<URL>()
        let places: [ConnectionKind] = [.remote, .tailscale, .local]
        return Array(places.flatMap { place in clean.filter { ConnectionRoute.kind(of: $0) == place } }.filter { seen.insert($0).inserted }.prefix(mostAddresses))
    }

    private static func isThisDevice(_ host: String) -> Bool { host == "localhost" || host.hasPrefix("127.") || host == "::1" || host == "[::1]" }
}

/// The words of inviting somebody to a server and of being invited.
package enum InviteCopy {
    package static let symbol = "person.badge.plus"
    package static let title = String(localized: "Invite Someone", comment: "Button: makes a link that brings another person to the sign-in of the viewer's server")
    package static let detail = String(localized: "A link that opens Crucible at your server’s sign-in", comment: "Under Invite Someone")
    package static let which = String(localized: "Invite to Which Server?", comment: "Title over the viewer's servers, one of which somebody is invited to")
    package static let scan = String(
        localized: "Point your phone’s camera at the code, then send the link to the people who watch with you.",
        comment: "Text on the Apple TV screen with a QR code for the link that invites somebody to the viewer's server"
    )
    package static let share = String(localized: "Share Link", comment: "Button: hands the link that invites somebody to the system's share sheet")
    package static let sharePlexFirst = String(
        localized: "Share your library with their Plex account at plex.tv first. The link opens Crucible where they sign in with it.",
        comment: "Shown before a link to a Plex server is shared; plex.tv is Plex's site"
    )

    package static func homeOnly(_ host: String) -> String {
        String(localized: "Crucible reaches this server at \(host), which answers only on your own network. Someone who lives elsewhere can’t use this link.", comment: "Shown before a link to a server is shared; the placeholder is the server's address")
    }

    /// What the sender should know before the link goes out; nil when it works for everyone.
    package static func note(_ invite: HouseInvite) -> String? {
        if invite.kind == .plex { return sharePlexFirst }
        return invite.isForHomeOnly ? invite.host.map(homeOnly) : nil
    }

    package static func question(_ invite: HouseInvite) -> String {
        String(localized: "Sign In to \(invite.name)?", comment: "Question after opening a link that invites to a server; the placeholder is the server's name")
    }

    package static func questionBody(_ invite: HouseInvite) -> String {
        guard let host = invite.host else {
            return String(localized: "It’s a Plex server. Sign in with the Plex account it is shared with.", comment: "Under the question whether to sign in to a server somebody invited the viewer to")
        }
        return String(
            localized: "This link leads to the \(invite.kind.name) server at \(host). Go on only if you know who sent it, and use the name and password you have there.",
            comment: "Under the question whether to sign in to a server somebody invited the viewer to; the placeholders are Jellyfin or Emby and the server's address"
        )
    }

    package static func here(_ invite: HouseInvite) -> String {
        String(
            localized: "\(invite.name) is already in Crucible on this device. You can pass the link on to someone who watches with you.",
            comment: "Shown after opening a link that invites to a server the app has already; the placeholder is the server's name"
        )
    }
}
