import Foundation
import MidgarCore

/// Something done to every title selected in a library at once.
package enum LibraryBatchAction: String, CaseIterable, Sendable {
    case markWatched
    case markUnwatched
    case addToPlaylist
    case merge
    case refresh
    case analyze
    case researchAgain
    case takeBack
    case delete

    package var title: String {
        switch self {
        case .markWatched: String(localized: "Mark Watched")
        case .markUnwatched: String(localized: "Mark Unwatched")
        case .addToPlaylist: PlaylistFormat.addToPlaylist
        case .merge: String(localized: "Merge into One Title", comment: "Selection action: fold the selected copies of one title into one title with several versions")
        case .refresh: ManageCopy.refreshMetadata
        case .analyze: ManageCopy.analyze
        case .researchAgain: String(localized: "Research Again", comment: "Selection action: have Library Research look at the selected files again from scratch")
        case .takeBack: String(localized: "Take Back Research", comment: "Selection action: return the selected files to what Plex showed before Library Research")
        case .delete: ManageCopy.delete
        }
    }

    package var symbol: String {
        switch self {
        case .markWatched: "checkmark.circle"
        case .markUnwatched: "eye.slash"
        case .addToPlaylist: "text.badge.plus"
        case .merge: "arrow.triangle.merge"
        case .refresh: "arrow.clockwise"
        case .analyze: "waveform.badge.magnifyingglass"
        case .researchAgain: "sparkle.magnifyingglass"
        case .takeBack: "arrow.uturn.backward"
        case .delete: "trash"
        }
    }

    package var isDestructive: Bool { self == .delete }

    /// What the action needs the server to allow its owner; nil for what every viewer may do.
    private var tool: OwnerTool? {
        switch self {
        case .markWatched, .markUnwatched, .addToPlaylist: nil
        case .merge: .versions
        case .refresh: .refresh
        case .analyze: .analyze
        case .researchAgain, .takeBack: .crucibleServer
        case .delete: .delete
        }
    }

    /// Whether the action changes the server for everyone, so only its owner may.
    package var isOwnerTool: Bool { tool != nil }

    /// What a selection offers on the servers its titles are on.
    @MainActor
    package static func offered(for items: [PlexMetadata], hasResearch: Bool) -> [LibraryBatchAction] {
        let tools = items.reduce(Set(OwnerTool.allCases)) { $0.intersection(ServerOwnership.tools(on: $1.id)) }
        return offered(for: items, tools: tools, hasResearch: hasResearch)
    }

    /// What a selection offers: marking watched or unwatched only when it would change one of the titles, the owner's tools
    /// only as far as they go, research only beside a paired Crucible Server, a merge only for two or more films or videos.
    package static func offered(for items: [PlexMetadata], tools: Set<OwnerTool>, hasResearch: Bool) -> [LibraryBatchAction] {
        guard !items.isEmpty else { return [] }
        return allCases.filter { action in
            guard action.tool.map(tools.contains) ?? true else { return false }
            return switch action {
            case .markWatched: items.contains { !isFullyWatched($0) }
            case .markUnwatched: items.contains(where: hasBeenWatched)
            case .addToPlaylist: PlaylistService.canHold(items.filter(\.isPlaylistable).map(\.id))
            case .merge: items.count > 1 && items.allSatisfy { ["movie", "clip", "video"].contains($0.mediaType) }
            case .researchAgain, .takeBack: hasResearch
            case .refresh, .analyze, .delete: true
            }
        }
    }

    /// Whether nothing of `item` is left to watch: every episode of a show or season, else the title itself.
    private static func isFullyWatched(_ item: PlexMetadata) -> Bool {
        guard let leaves = item.leafCount, ["show", "season"].contains(item.mediaType) else { return item.isWatched }
        return leaves > 0 && (item.viewedLeafCount ?? 0) >= leaves
    }

    /// Whether any of `item` was watched or started, so marking it unwatched would change something.
    private static func hasBeenWatched(_ item: PlexMetadata) -> Bool {
        item.isWatched || (item.viewOffset ?? 0) > 0 || (item.viewedLeafCount ?? 0) > 0
    }

    /// The question asked before a destructive action, or nil for one that goes ahead at once.
    package func confirmation(for items: [PlexMetadata]) -> (title: String, message: String)? {
        switch self {
        case .delete:
            let bytes = items.reduce(Int64(0)) { $0 + LibraryCleanup.bytes(of: $1) }
            return (String(localized: "Delete \(items.count) Titles?", comment: "Title of the confirmation for deleting the selected titles from the server"),
                    String(localized: "This deletes the files of \(items.count) titles (\(CleanupCopy.bytesText(bytes))) from your server's disk. It cannot be undone, and the server only allows it when Allow Media Deletion is on in its settings.", comment: "Confirmation message for deleting the selected titles from the server"))
        case .takeBack:
            return (title, String(localized: "Each of the \(items.count) files returns to what Plex showed before research, and research leaves it alone until you ask again. What you changed yourself stays.", comment: "Confirmation message for taking research back from the selected files"))
        case .merge:
            return (title, String(localized: "The \(items.count) titles become one title whose files are its versions. Nothing is deleted, and Split Versions undoes it.", comment: "Confirmation message for merging the selected titles"))
        default:
            return nil
        }
    }
}

/// How a batch went.
package struct LibraryBatchOutcome: Sendable, Equatable {
    package var done = 0
    package var failed = 0
    package var firstError: String?

    package init(done: Int = 0, failed: Int = 0, firstError: String? = nil) {
        self.done = done
        self.failed = failed
        self.firstError = firstError
    }

    /// The alert's title: what was done, or how many the server refused.
    package var title: String {
        failed == 0
            ? String(localized: "Done for \(done) Titles", comment: "Alert after a selection action went through for every title")
            : String(localized: "\(failed) of \(done + failed) Failed", comment: "Alert after a selection action failed for some titles, e.g. 3 of 40 Failed")
    }
}

/// Runs a selection action on every selected title, a few at a time, then tells every screen the titles changed once.
package enum LibraryBatch {
    private static let parallel = 4

    package static func run(
        _ action: LibraryBatchAction,
        on items: [PlexMetadata],
        api: APIClient,
        research: (any SportsSource)?,
        progress: @escaping @Sendable (Int) async -> Void = { _ in }
    ) async -> LibraryBatchOutcome {
        let keys = items.map(\.id)
        let outcome: LibraryBatchOutcome
        switch action {
        case .merge:
            let group = DuplicateGroup(copies: items.sorted(by: LibraryDuplicates.outranks))
            outcome = await each([group], progress: progress) { try await LibraryCleanup.merge($0, api: api) }
        case .markWatched, .markUnwatched:
            let watched = action == .markWatched
            outcome = await each(keys, progress: progress) { key in
                try await api.requestConfirmed(watched ? .scrobble(ratingKey: key) : .unscrobble(ratingKey: key))
            }
            await MainActor.run {
                for key in keys { Integrations.watchedChanged(key, watched: watched, api: api) }
                if !watched { InStep.shared.did(.unwatched, to: keys) }
            }
        case .refresh:
            outcome = await each(keys, progress: progress) { try await api.requestConfirmed(.refreshItem(ratingKey: $0)) }
        case .analyze:
            outcome = await each(keys, progress: progress) { try await api.requestConfirmed(.analyzeItem(ratingKey: $0)) }
        case .delete:
            outcome = await each(keys, progress: progress) { try await api.requestConfirmed(.deleteItem(ratingKey: $0)) }
        case .researchAgain:
            outcome = await each(keys, progress: progress) { key in
                guard let research else { throw CompanionError.notPaired }
                try await research.redoSports(ratingKey: key)
            }
        case .takeBack:
            outcome = await each(keys, progress: progress) { key in
                guard let research else { throw CompanionError.notPaired }
                try await research.undoSports(ratingKey: key)
            }
        case .addToPlaylist:
            return LibraryBatchOutcome()
        }
        await api.invalidateCache()
        await ServerStateSync.shared.post(.titles(keys))
        if outcome.failed > 0 {
            MidgarLog.error("Selection \(action.rawValue) failed for \(outcome.failed) of \(items.count): \(outcome.firstError ?? "")", category: .networking)
        }
        return outcome
    }

    /// Runs `work` on each of `items`, `parallel` at a time, counting what went through and keeping the first refusal.
    package static func each<Item: Sendable>(
        _ items: [Item],
        progress: @escaping @Sendable (Int) async -> Void = { _ in },
        _ work: @escaping @Sendable (Item) async throws -> Void
    ) async -> LibraryBatchOutcome {
        await withTaskGroup(of: String?.self) { group in
            var outcome = LibraryBatchOutcome()
            var next = 0
            func start() {
                guard next < items.count else { return }
                let item = items[next]
                next += 1
                group.addTask {
                    do {
                        try await work(item)
                        return nil
                    } catch let error as CompanionError {
                        return error.message
                    } catch {
                        return ConnectionError.message(for: error)
                    }
                }
            }
            for _ in 0..<parallel { start() }
            while let failure = await group.next() {
                if let failure {
                    outcome.failed += 1
                    if outcome.firstError == nil { outcome.firstError = failure }
                } else {
                    outcome.done += 1
                }
                await progress(outcome.done + outcome.failed)
                start()
            }
            return outcome
        }
    }
}

/// The words of picking titles in a grid, which every platform shares.
package enum SelectionCopy {
    package static let select = String(localized: "Select")
    /// The symbol of Select, apart from Mark Watched's check.
    package static let symbol = "checklist"
    package static let selectAll = String(localized: "Select All")
    package static let selectNone = String(localized: "Select None", comment: "Button that clears the titles picked in a grid")
    package static let done = String(localized: "Done", comment: "Demo tour step is complete")

    package static func count(_ count: Int) -> String {
        String(localized: "\(count) Selected", comment: "How many titles are picked in a grid, e.g. 12 Selected")
    }

    package static func working(_ done: Int, of total: Int) -> String {
        String(localized: "\(done) of \(total)…", comment: "Progress of an action on the picked titles, e.g. 12 of 40…")
    }
}
