import Foundation

/// A way to read a typed address, and which servers could be there.
struct ServerWays: Equatable, Sendable {
    let url: URL
    let kinds: [ServerKind]

    /// Every way to read `text`, the likeliest first. A port or a scheme that was typed is taken at its word; what was left out is
    /// tried as servers are commonly set up: behind a name with a certificate, or on their own port at home.
    static func of(_ text: String) -> [ServerWays] {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, !typed.contains(where: \.isWhitespace) else { return [] }
        let hasScheme = typed.contains("://")
        guard let parts = URLComponents(string: hasScheme ? typed : "https://" + typed), let scheme = parts.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let host = parts.host, isHost(host), parts.user == nil else { return [] }
        let schemes = hasScheme ? [scheme] : ["https", "http"]
        let path = parts.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        func way(_ scheme: String, _ port: Int?, _ kinds: [ServerKind]) -> ServerWays? {
            var address = URLComponents()
            address.scheme = scheme
            address.host = host
            address.port = port
            address.path = path.isEmpty ? "" : "/" + path
            return address.url.map { ServerWays(url: $0, kinds: kinds) }
        }
        if let port = parts.port {
            guard (1...65535).contains(port) else { return [] }
            return schemes.compactMap { way($0, port, [.jellyfin, .plex]) }
        }
        let named = schemes.map { way($0, nil, [.jellyfin, .plex]) }
        let secureDirect = schemes.contains("https") ? way("https", 8920, [.jellyfin]) : nil
        let direct = schemes.contains("http") ? way("http", ServerKind.jellyfin.port, [.jellyfin]) : nil
        let plex = schemes.map { way($0, ServerKind.plex.port, [.plex]) }
        return (named + [direct, secureDirect] + plex).compactMap { $0 }
    }

    private static func isHost(_ host: String) -> Bool {
        guard !host.isEmpty, host.count <= 253 else { return false }
        if host.hasPrefix("[") || host.contains(":") { return true }
        guard host.allSatisfy({ $0.isNumber || $0 == "." }) else {
            return host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
                !label.isEmpty && label.count <= 63 && !label.hasPrefix("-") && !label.hasSuffix("-") && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
            }
        }
        let numbers = host.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        return numbers.count == 4 && numbers.allSatisfy { $0.map { (0...255).contains($0) } ?? false }
    }
}
