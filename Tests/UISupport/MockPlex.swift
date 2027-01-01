import Foundation

/// The mock Plex server behind the app under test: what it was asked, and what happens on it without the app.
struct MockPlex: Sendable {
    private let address: String

    init?() {
        let environment = ProcessInfo.processInfo.environment
        guard let address = environment["CRUCIBLE_PHONE_MOCK"] ?? environment["CRUCIBLE_MOCK"] else { return nil }
        self.address = address
    }

    /// Forgets what earlier tests watched and asked for.
    func startsAnew() async throws { _ = try await ask("/mock/reset") }

    /// Somebody watches a title in another app, and the server announces it.
    func watches(_ ratingKey: String) async throws {
        _ = try await ask("/:/scrobble?identifier=com.plexapp.plugins.library&key=\(ratingKey)")
        _ = try await ask("/mock/event?kind=stopped&item=\(ratingKey)")
    }

    /// Somebody stops a film early on in another app. Every film of the mock is the same two and a half minutes of picture.
    func stops(_ ratingKey: String, after seconds: Int) async throws {
        _ = try await ask("/:/timeline?ratingKey=\(ratingKey)&key=/library/metadata/\(ratingKey)&state=stopped&time=\(seconds * 1000)&duration=7500000")
    }

    /// Waits until the app has asked for something that holds every one of `parts`; returns whether it did.
    func waits(untilAsked parts: String..., timeout: TimeInterval = 60) async throws -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if try await asked(parts[0]).contains(where: { line in parts.allSatisfy(line.contains) }) { return true }
            try await Task.sleep(for: .seconds(1))
        }
        return false
    }

    /// Everything the app asked for that holds `part`.
    func asked(_ part: String) async throws -> [String] { try JSONDecoder().decode([String].self, from: try await ask("/mock/log?q=\(part)")).filter { !$0.contains("/mock/log") } }

    private func ask(_ path: String) async throws -> Data {
        guard let url = URL(string: address + path) else { throw URLError(.badURL) }
        return try await URLSession.shared.data(from: url).0
    }
}
