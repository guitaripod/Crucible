import Foundation

/// What viewers say about their playlists. Jellyfin and Emby let only an owner write on a playlist itself, so it is kept with what each
/// viewer's account remembers for Crucible, where every device they sign in on reads it and nobody else does.
extension JellyfinTranslator {
    private static let place = "/DisplayPreferences/crucible"
    private static let prefix = "about."

    private var whose: [String: String] { ["userId": server.userID, "client": "crucible"] }

    /// What was said, by the playlist.
    func descriptions() async throws -> [String: String] {
        struct Settings: Decodable { let customPrefs: [String: String?]? }
        let kept = try await server.ask(Settings.self, Self.place, whose).customPrefs ?? [:]
        return kept.reduce(into: [:]) { told, entry in
            if entry.key.hasPrefix(Self.prefix) { told[String(entry.key.dropFirst(Self.prefix.count))] = entry.value }
        }
    }

    /// Says `words` about `playlist`, or nothing any more. The server tells nobody of it, so what the viewer's account keeps of the playlist
    /// is written again as it is, which their other devices hear of at once.
    func describe(_ playlist: String, as words: String?) async throws {
        guard var settings = try JSONSerialization.jsonObject(with: try await server.send("GET", Self.place, whose)) as? [String: Any] else { return }
        var kept = settings["customPrefs"] as? [String: Any] ?? [:]
        let name = Self.prefix + playlist
        guard words != nil || kept[name] != nil else { return }
        kept[name] = words
        settings["customPrefs"] = kept
        try await server.send("POST", Self.place, whose, body: settings)
        if words != nil { try? await server.keep(["playbackPositionTicks": 0], of: playlist) }
    }
}
