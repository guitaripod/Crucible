import Foundation
import MidgarCore

/// Keeps the moments marked for a clip on the Plex server itself, as a playlist of the titles they are in, so they reach every
/// device signed in as the same person with nothing else to set up. The playlist goes with its last moment.
package actor ClipMarkDesk {
    package static let shared = ClipMarkDesk()

    private var last: Task<Void, Never>?

    private struct Sheet {
        let playlist: String
        var list: ClipMarkList
    }

    package init() {}

    package func add(_ mark: ClipMark, api: APIClient) async throws {
        try await inTurn {
            guard var sheet = try await Self.sheet(api: api) else {
                return try await Self.begin(with: mark, api: api)
            }
            let before = sheet.list
            sheet.list.add(mark)
            if !before.holds(mark.ratingKey) {
                try await PlaylistService.add([mark.ratingKey], toPlaylist: sheet.playlist, machineIdentifier: try await Self.server(api), api: api)
            }
            try await Self.write(sheet, leaving: before, api: api)
        }
        MidgarLog.notice("Clip mark put down ratingKey=\(mark.ratingKey) at \(Int(mark.seconds)) s", category: .playback)
    }

    /// Takes back a moment whose clip was made, or is not wanted any more.
    package func remove(_ id: ClipMark.ID, api: APIClient) async throws {
        try await inTurn {
            guard var sheet = try await Self.sheet(api: api) else { return }
            let before = sheet.list
            sheet.list.remove(id)
            guard sheet.list != before else { return }
            guard !sheet.list.marks.isEmpty else { return try await PlaylistService.delete(playlist: sheet.playlist, api: api) }
            try await Self.write(sheet, leaving: before, api: api)
        }
    }

    /// What waits to be made, newest first. A moment goes with its title: one that has left the server or the playlist is not shown.
    package func waiting(api: APIClient) async throws -> [WaitingClip] {
        guard let sheet = try await Self.sheet(api: api), !sheet.list.marks.isEmpty else { return [] }
        let items = try await PlaylistsFeed.items(inPlaylist: sheet.playlist, api: api)
        let titles = Dictionary(items.compactMap { item in item.ratingKey.map { ($0, item) } }, uniquingKeysWith: { first, _ in first })
        return sheet.list.marks.compactMap { mark in titles[mark.ratingKey].map { WaitingClip(mark: mark, item: $0) } }
    }

    private static func sheet(api: APIClient) async throws -> Sheet? {
        try await PlaylistsFeed.all(api: api).lazy.compactMap { playlist in
            ClipMarkList(playlist: playlist).map { Sheet(playlist: playlist.id, list: $0) }
        }.first
    }

    /// The name of the very server `api` talks to: one told another's takes the titles without a word and keeps none of them.
    private static func server(_ api: APIClient) async throws -> String? {
        let identity: PlexIdentity = try await api.request(.identity)
        return identity.MediaContainer.machineIdentifier
    }

    /// Makes the playlist for a first moment. One whose list could not be written goes again, since nothing would tell it was ours.
    private static func begin(with mark: ClipMark, api: APIClient) async throws {
        guard let made = try await PlaylistService.create(title: ClipMarkCopy.playlist, adding: [mark.ratingKey], machineIdentifier: try await server(api), api: api) else { throw APIError.serverUnavailable }
        do {
            try await PlaylistService.describe(playlist: made.id, as: ClipMarkList(marks: [mark]).summary, api: api)
        } catch {
            try? await PlaylistService.delete(playlist: made.id, api: api)
            throw error
        }
    }

    /// Writes the list down, and takes the titles out of the playlist that no moment is in any more.
    private static func write(_ sheet: Sheet, leaving before: ClipMarkList, api: APIClient) async throws {
        try await PlaylistService.describe(playlist: sheet.playlist, as: sheet.list.summary, api: api)
        let gone = Set(before.marks.map(\.ratingKey)).filter { !sheet.list.holds($0) }
        guard !gone.isEmpty else { return }
        for item in try await PlaylistsFeed.items(inPlaylist: sheet.playlist, api: api) where item.ratingKey.map(gone.contains) == true {
            guard let entry = item.playlistItemID else { continue }
            try await PlaylistService.remove(playlistItemID: entry, fromPlaylist: sheet.playlist, api: api)
        }
    }

    /// Runs `work` after everything asked for before it, since each change reads the list, alters it and writes it whole.
    private func inTurn(_ work: @escaping @Sendable () async throws -> Void) async throws {
        let before = last
        let task = Task {
            await before?.value
            try await work()
        }
        last = Task { _ = await task.result }
        try await task.value
    }
}
