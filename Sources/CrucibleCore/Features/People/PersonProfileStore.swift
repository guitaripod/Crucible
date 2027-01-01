import Foundation
import MidgarCore

/// Why a person's profile could not be read at all.
package enum PersonProfileError: Error, Sendable {
    /// No plex.tv account is signed in, so Plex's catalogue cannot be asked.
    case noAccount
}

/// Person records, kept so a person opened twice opens at once: the profile for seven days, the credits and Known For for a day, in
/// memory and on disk, and one request in flight per person and answer however many pages ask. An empty answer is an answer and is
/// kept; a failure or a cancellation is never kept, so the next visit asks again. Plex's catalogue knows the people of a Plex server,
/// with everything they made; a Jellyfin or Emby server keeps its own people, and what they made is what it has of them.
@MainActor
package final class PersonProfileStore {
    package static let shared = PersonProfileStore()
    package nonisolated static let profileLifetime: TimeInterval = 7 * 24 * 60 * 60
    package nonisolated static let creditsLifetime: TimeInterval = 24 * 60 * 60

    private enum Part: String, CaseIterable {
        case profile, credits, knownFor

        var lifetime: TimeInterval { self == .profile ? PersonProfileStore.profileLifetime : PersonProfileStore.creditsLifetime }

        func endpoint(_ key: String) -> PlexEndpoint {
            switch self {
            case .profile: .catalogPerson(key: key)
            case .credits: .catalogPersonCredits(key: key)
            case .knownFor: .catalogPersonKnownFor(key: key)
            }
        }
    }

    /// What one person's record held when it was read, as it is kept on disk.
    private struct Kept<Value: Codable & Sendable>: Codable, Sendable {
        let value: Value
        let at: Date
    }

    private let fetch: @Sendable (PlexEndpoint, String) async throws -> Data
    private let ask: @Sendable (String) async throws -> Data
    private let token: () -> String?
    private let now: () -> Date
    private let directory: URL?
    private var memory: [String: (value: any Sendable, at: Date)] = [:]
    private var running: [String: Task<Data, Error>] = [:]
    /// Bumped whenever everything is forgotten, so an answer on its way for the account before is never kept.
    private var generation = 0

    package init(
        fetch: @escaping @Sendable (PlexEndpoint, String) async throws -> Data = { try await APIClient.plexTVData($0, token: $1) },
        ask: @escaping @Sendable (String) async throws -> Data = { try await ServerFleet.person($0) },
        token: @escaping () -> String? = { ServerBootstrap.plexTVToken },
        now: @escaping () -> Date = Date.init,
        directory: URL? = AppPlatform.cachesDirectory.appendingPathComponent("People", isDirectory: true)
    ) {
        self.fetch = fetch
        self.ask = ask
        self.token = token
        self.now = now
        self.directory = directory
    }

    /// Whether anyone can be asked about `tagKey`: the person's own server, or Plex's catalogue with a Plex account.
    package func canAsk(_ tagKey: String?) -> Bool {
        guard let tagKey else { return false }
        return Self.isServersOwn(tagKey) || token()?.isEmpty == false
    }

    /// Whether `tagKey` is how a Jellyfin or Emby server names a person of its own.
    package nonisolated static func isServersOwn(_ tagKey: String) -> Bool { tagKey.count != catalogueKeyLength && ServerSeat.isTitle(tagKey) }

    private nonisolated static let catalogueKeyLength = 24

    /// The person's profile; nil when nobody knows the id.
    package func profile(_ tagKey: String) async throws -> PlexPersonProfile? {
        try await value(.profile, tagKey) { PlexPersonDecoder.profile(from: $0, tagKey: tagKey) }
    }

    /// The person's credits by department; empty when Plex lists none.
    package func credits(_ tagKey: String) async throws -> [PlexPersonCreditGroup] {
        try await value(.credits, tagKey) { PlexPersonDecoder.creditGroups(from: $0) }
    }

    /// The titles Plex leads the person's page with; empty when it names none.
    package func knownFor(_ tagKey: String) async throws -> [PlexPersonCredit] {
        try await value(.knownFor, tagKey) { PlexPersonDecoder.knownFor(from: $0) }
    }

    /// The profile kept for `tagKey` while it is fresh, without asking; a page draws it before its first frame.
    package func cachedProfile(_ tagKey: String) -> PlexPersonProfile?? {
        fresh(.profile, tagKey)
    }

    /// Starts reading the profile behind a cast bubble the viewer is pressing, so the page it opens shares the request.
    package func prefetch(_ tagKey: String) {
        guard canAsk(tagKey), cachedProfile(tagKey) == nil else { return }
        Task { _ = try? await profile(tagKey) }
    }

    /// Forgets one person, so the next visit reads them again: a pull to refresh.
    package func invalidate(_ tagKey: String) {
        for part in Part.allCases {
            let key = Self.cacheKey(part, tagKey)
            memory[key] = nil
            running[key]?.cancel()
            running[key] = nil
            if let file = file(for: key) { try? FileManager.default.removeItem(at: file) }
        }
    }

    /// Forgets every person, for the account or the server that was connected.
    package func forgetAll() {
        generation += 1
        memory = [:]
        running.values.forEach { $0.cancel() }
        running = [:]
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    private func value<Value: Codable & Sendable>(_ part: Part, _ tagKey: String, decode: @escaping @Sendable (Data) -> Value) async throws -> Value {
        try Task.checkCancellation()
        if let kept: Value = fresh(part, tagKey) { return kept }
        let read = try reader(of: part, tagKey)
        let key = Self.cacheKey(part, tagKey)
        let started = generation
        let task: Task<Data, Error>
        if let inFlight = running[key] {
            task = inFlight
        } else {
            task = Task { try await read() }
            running[key] = task
        }
        let data: Data
        do {
            data = try await task.value
        } catch {
            if running[key] == task { running[key] = nil }
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            MidgarLog.notice("Person \(part.rawValue) \(tagKey) failed: \(error)", category: .networking)
            throw error
        }
        if running[key] == task { running[key] = nil }
        let value = decode(data)
        guard generation == started else { return value }
        let at = now()
        memory[key] = (value, at)
        write(Kept(value: value, at: at), key: key)
        return value
    }

    /// How `part` of a person is read: from their own server, which has only a profile, or from Plex's catalogue.
    private func reader(of part: Part, _ tagKey: String) throws -> @Sendable () async throws -> Data {
        if Self.isServersOwn(tagKey) {
            let ask = ask
            return { part == .profile ? try await ask(tagKey) : Data() }
        }
        guard let token = token(), !token.isEmpty else { throw PersonProfileError.noAccount }
        let fetch = fetch
        let endpoint = part.endpoint(tagKey)
        return { try await fetch(endpoint, token) }
    }

    private func fresh<Value: Codable & Sendable>(_ part: Part, _ tagKey: String) -> Value? {
        let key = Self.cacheKey(part, tagKey)
        if let kept = memory[key], let value = kept.value as? Value {
            if now().timeIntervalSince(kept.at) < part.lifetime { return value }
            memory[key] = nil
        }
        guard let file = file(for: key), let data = try? Data(contentsOf: file),
              let kept = try? JSONDecoder().decode(Kept<Value>.self, from: data),
              now().timeIntervalSince(kept.at) < part.lifetime else { return nil }
        memory[key] = (kept.value, kept.at)
        return kept.value
    }

    private func write<Value: Codable & Sendable>(_ kept: Kept<Value>, key: String) {
        guard let directory, let file = file(for: key), let data = try? JSONEncoder().encode(kept) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    private func file(for key: String) -> URL? {
        directory?.appendingPathComponent(key + ".json")
    }

    /// One person's part as a file name: the catalogue id is hex, and anything else in it is dropped.
    private static func cacheKey(_ part: Part, _ tagKey: String) -> String {
        let safe = String(tagKey.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "-" }.map(Character.init))
        return "\(part.rawValue)-\(safe)"
    }
}
