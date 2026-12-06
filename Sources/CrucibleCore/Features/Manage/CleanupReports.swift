import Foundation

/// What an action did to a library, applied to its Clean Up report at once so the screen shows it before the server is read
/// again.
package enum CleanupChange: Sendable, Equatable {
    /// Titles that are gone: deleted, or folded into another by a merge.
    case gone(Set<String>)
    /// Titles now kept in one file.
    case oneVersion(Set<String>)
    /// Files research looks at again, or has let go of.
    case settled(Set<String>)
}

extension LibraryCleanupReport {
    package mutating func apply(_ change: CleanupChange) {
        switch change {
        case .gone(let ids):
            total = max(0, total - ids.count)
            duplicates = duplicates.compactMap { group in
                let rest = group.copies.filter { !ids.contains($0.id) }
                return rest.count > 1 ? DuplicateGroup(copies: rest) : nil
            }
            versions.removeAll { ids.contains($0.id) }
            unmatched.removeAll { ids.contains($0.id) }
            needsLook.removeAll { ids.contains($0.id) }
            refused.removeAll { ids.contains($0.id) }
            short.removeAll { ids.contains($0.id) }
            for id in ids { notes[id] = nil }
        case .oneVersion(let ids):
            versions.removeAll { ids.contains($0.id) }
        case .settled(let ids):
            needsLook.removeAll { ids.contains($0.id) }
            refused.removeAll { ids.contains($0.id) }
            for id in ids { notes[id] = nil }
        }
    }
}

/// The Clean Up reports read this session, by server connection and library. Clean Up opens on the last one at once while a
/// fresh read runs, a library screen the owner opens reads its report ahead so the first Clean Up is instant too, and an
/// action's effect shows before the server is read again. A read already running is joined rather than repeated, and one
/// that started before a change never replaces the report the change made.
@MainActor
package final class CleanupReports {
    package static let shared = CleanupReports()

    private final class Entry {
        weak var api: APIClient?
        var report: LibraryCleanupReport?
        var read: Task<LibraryCleanupReport, any Error>?
        var generation = 0

        init(api: APIClient) {
            self.api = api
        }
    }

    private var entries: [String: Entry] = [:]

    private func entry(_ sectionId: String, api: APIClient) -> Entry {
        let key = "\(ObjectIdentifier(api).hashValue)|\(sectionId)"
        if let found = entries[key], found.api === api { return found }
        let fresh = Entry(api: api)
        entries[key] = fresh
        return fresh
    }

    /// The last report of the library on this connection, if one was read this session.
    package func report(sectionId: String, api: APIClient) -> LibraryCleanupReport? {
        entry(sectionId, api: api).report
    }

    /// Reads the library's report from the server, or joins the read already running, and keeps it.
    package func read(sectionId: String, matchesTitles: Bool, api: APIClient, research: (any SportsSource)?) async throws -> LibraryCleanupReport {
        let entry = entry(sectionId, api: api)
        if let running = entry.read { return try await running.value }
        let generation = entry.generation
        let read = Task.detached(priority: .userInitiated) {
            try await LibraryCleanup.load(sectionId: sectionId, matchesTitles: matchesTitles, api: api, research: research)
        }
        entry.read = read
        defer { if entry.generation == generation { entry.read = nil } }
        let report = try await read.value
        if entry.generation == generation { entry.report = report }
        return entry.report ?? report
    }

    /// Reads the report ahead, at low priority, unless one is kept or being read.
    package func warm(sectionId: String, matchesTitles: Bool, api: APIClient, research: (any SportsSource)?) {
        let entry = entry(sectionId, api: api)
        guard entry.report == nil, entry.read == nil else { return }
        Task(priority: .utility) { _ = try? await self.read(sectionId: sectionId, matchesTitles: matchesTitles, api: api, research: research) }
    }

    /// Something changed the library: `change`, when known, is applied to the kept report, and a read already running is
    /// left out of it, since it may predate the change. Returns the kept report.
    @discardableResult
    package func changed(sectionId: String, api: APIClient, by change: CleanupChange? = nil) -> LibraryCleanupReport? {
        let entry = entry(sectionId, api: api)
        entry.generation += 1
        entry.read = nil
        if let change { entry.report?.apply(change) }
        return entry.report
    }
}

extension LibraryBatchAction {
    /// What running the action on `items` did to the library's Clean Up report, when it changes it.
    package func cleanupChange(for items: [PlexMetadata]) -> CleanupChange? {
        let ids = Set(items.map(\.id))
        switch self {
        case .delete:
            return .gone(ids)
        case .merge:
            let target = DuplicateGroup(copies: items.sorted(by: LibraryDuplicates.outranks)).mergeTarget.id
            return .gone(ids.subtracting([target]))
        case .researchAgain, .takeBack:
            return .settled(ids)
        default:
            return nil
        }
    }
}
