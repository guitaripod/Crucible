import AVFoundation
import CrucibleCore
import Foundation
import MidgarCore

/// Why a stretch of a title could not be brought to the device.
package enum ClipSourceError: Error, LocalizedError {
    /// A download made before its pieces could be opened on their own.
    case olderDownload
    case unreadable

    package var errorDescription: String? {
        switch self {
        case .olderDownload: ClipStudioCopy.olderDownload
        case .unreadable: ClipStudioCopy.loadFailed
        }
    }
}

/// Brings a stretch of what plays to the device to cut a clip from: a download from its own pieces, anything else as a stream of
/// its own beside the paused one (`ClipStream`), copied from the title's file at the quality it is watched in.
///
/// The pieces are joined into one file as they come. Each also goes on its own to whoever scrubs (`onPiece`), so the part that
/// is here can be moved through before the rest has arrived.
package final class ClipSource: Sendable {
    package struct Title: Sendable {
        package let ratingKey: String
        package let mediaIndex: Int
        package let duration: Double
        /// The list of a download's pieces on the device.
        package let download: URL?
        /// Whether the viewer watches with a subtitle that can be written on a clip.
        package let hasSubtitles: Bool
        /// Where the stream on the player begins, for a server whose streams do not say.
        package let playerStart: Double

        package init(ratingKey: String, mediaIndex: Int, duration: Double, download: URL?, hasSubtitles: Bool, playerStart: Double) {
            self.ratingKey = ratingKey
            self.mediaIndex = mediaIndex
            self.duration = duration
            self.download = download
            self.hasSubtitles = hasSubtitles
            self.playerStart = playerStart
        }
    }

    /// One piece that arrived, a film of its own, and the whole as far as it has come.
    package struct Arrival: Sendable {
        package let piece: ClipMaterial
        /// The piece's own file, which whoever is done with it may delete.
        package let file: URL
        /// How far into the title the joined file reaches.
        package let reach: Double
    }

    private let title: Title
    private let api: APIClient

    package init(title: Title, api: APIClient) {
        self.title = title
        self.api = api
    }

    /// What a load brought back.
    package struct Scene: Sendable {
        package let material: ClipMaterial
        package let cues: [ClipCue]
    }

    /// Fetches `window` of the title into `folder`. `usable` is how far the file has to reach to be worked with, which is handed to `onUsable` as soon
    /// as it does, while the rest is still on its way.
    package func load(
        _ window: ClosedRange<Double>,
        into folder: URL,
        usableFrom usable: Double,
        onPiece: @escaping @Sendable (Arrival) async -> Void,
        onUsable: @escaping @Sendable (ClipMaterial) async -> Void
    ) async throws -> Scene {
        let started = ContinuousClock.now
        if let download = title.download {
            do {
                let list = try await read(list: download, headers: [:])
                let material = try await join(list, from: download, headers: [:], window: window, into: folder, usable: usable, onPiece: onPiece, onUsable: onUsable)
                note("download", window, since: started)
                return Scene(material: material, cues: [])
            } catch ClipSourceError.olderDownload {
                MidgarLog.notice("Clip: the download of \(title.ratingKey) is MPEG-TS, asking the server instead", category: .playback)
                do {
                    return try await stream(window, into: folder, usable: usable, started: started, onPiece: onPiece, onUsable: onUsable)
                } catch {
                    if Task.isCancelled { throw error }
                    throw ClipSourceError.olderDownload
                }
            }
        }
        return try await stream(window, into: folder, usable: usable, started: started, onPiece: onPiece, onUsable: onUsable)
    }

    private func stream(
        _ window: ClosedRange<Double>, into folder: URL, usable: Double, started: ContinuousClock.Instant,
        onPiece: @escaping @Sendable (Arrival) async -> Void, onUsable: @escaping @Sendable (ClipMaterial) async -> Void
    ) async throws -> Scene {
        let book = await api.addresses
        guard let stream = ClipStream(of: title.ratingKey, mediaIndex: title.mediaIndex, from: window.lowerBound, carriesSubtitles: title.hasSubtitles, book: book) else {
            throw ClipSourceError.unreadable
        }
        defer {
            let api = api
            Task { try? await api.requestVoid(.stopTranscode(session: stream.session)) }
        }
        try await stream.settle()
        let master = String(decoding: try await bytes(stream.url, headers: stream.headers), as: UTF8.self)
        guard let address = ClipPlaylist.pictureList(in: master), let pictures = URL(string: address, relativeTo: stream.url)?.absoluteURL else {
            throw ClipSourceError.unreadable
        }
        let list = try await read(list: pictures, headers: stream.headers)
        let material = try await join(list, from: pictures, headers: stream.headers, window: window, into: folder, usable: usable, onPiece: onPiece, onUsable: onUsable)
        note("stream", window, since: started)
        let subtitles = title.hasSubtitles ? ClipPlaylist.subtitleList(in: master).flatMap { URL(string: $0, relativeTo: stream.url)?.absoluteURL } : nil
        let cues = await subtitles.asyncMap { await self.cues(from: $0, headers: stream.headers, in: window, shift: list.beginsMidway ? 0 : self.title.playerStart) } ?? []
        return Scene(material: material, cues: cues)
    }

    // MARK: - Joining

    private func join(
        _ list: ClipPlaylist, from address: URL, headers: [String: String], window: ClosedRange<Double>, into folder: URL, usable: Double,
        onPiece: @escaping @Sendable (Arrival) async -> Void, onUsable: @escaping @Sendable (ClipMaterial) async -> Void
    ) async throws -> ClipMaterial {
        guard let head = list.opening, let headURL = URL(string: head, relativeTo: address)?.absoluteURL else { throw ClipSourceError.olderDownload }
        let header = try await bytes(headURL, headers: headers)
        guard let opening = PieceOpening(header) else { throw ClipSourceError.unreadable }
        let isUnplaced = opening.linesUpItself && title.download == nil
        let shift = isUnplaced ? PieceClock.start(ofUnplaced: list.length, playerStart: title.playerStart, clipEnd: min(usable, window.upperBound)) : 0
        let whole = folder.appendingPathComponent("whole.mp4")
        try header.write(to: whole)
        let writer = try FileHandle(forWritingTo: whole)
        defer { try? writer.close() }
        try writer.seekToEnd()

        var index = opening.linesUpItself ? 0 : list.index(at: window.lowerBound - shift)
        if title.download != nil { index = max(index - 1, 0) }
        var times: PieceTimes?
        var hasHandedOver = false
        var reach = -Double.infinity
        while index < list.pieces.count, reach < window.upperBound {
            try Task.checkCancellation()
            let piece = list.pieces[index]
            guard let url = URL(string: piece.name, relativeTo: address)?.absoluteURL else { throw ClipSourceError.unreadable }
            let data: Data
            do {
                data = try await bytes(url, headers: headers)
            } catch {
                guard times != nil, !Task.isCancelled else { throw error }
                MidgarLog.notice("Clip: piece \(index) did not come, \(error.localizedDescription); ending at what is here", category: .playback)
                break
            }
            index += 1
            guard let start = PieceStart(data, opening: opening) else {
                if times == nil { continue }
                break
            }
            let known = times ?? PieceTimes(
                opening: opening, first: start,
                lead: PieceClock.lead(first: start.picture, listed: piece.start, beginsMidway: list.beginsMidway), shift: shift
            )
            times = known
            try writer.write(contentsOf: data)
            reach = known.onTitle(start.picture) + piece.length
            let alone = folder.appendingPathComponent("piece-\(index).mp4")
            try (header + data).write(to: alone)
            let own = PieceTimes(opening: opening, first: start, lead: known.lead, shift: shift)
            if let material = try? await own.open(alone, withSound: false) {
                await onPiece(Arrival(piece: material, file: alone, reach: reach))
            }
            if !hasHandedOver, reach >= usable, reach < window.upperBound {
                hasHandedOver = true
                try writer.synchronize()
                let early = folder.appendingPathComponent("early.mp4")
                try FileManager.default.copyItem(at: whole, to: early)
                if let material = try? await known.open(early) { await onUsable(material) }
            }
        }
        guard let times else { throw ClipSourceError.unreadable }
        try writer.synchronize()
        return try await times.open(whole)
    }

    // MARK: - Subtitles

    private func cues(from address: URL, headers: [String: String], in window: ClosedRange<Double>, shift: Double) async -> [ClipCue] {
        guard let list = try? await read(list: address, headers: headers) else { return [] }
        let from = max(list.index(at: window.lowerBound - shift) - 1, 0)
        let to = min(list.index(at: window.upperBound - shift) + 1, list.pieces.count - 1)
        guard from <= to else { return [] }
        var cues: [ClipCue] = []
        for piece in list.pieces[from...to] {
            guard let url = URL(string: piece.name, relativeTo: address)?.absoluteURL, let data = try? await bytes(url, headers: headers) else { continue }
            cues += ClipSubtitles.cues(in: String(decoding: data, as: UTF8.self), shift: shift)
        }
        return ClipSubtitles.joined(cues).filter { $0.end > window.lowerBound && $0.start < window.upperBound }
    }

    // MARK: - Reading

    private func read(list: URL, headers: [String: String]) async throws -> ClipPlaylist {
        ClipPlaylist(String(decoding: try await bytes(list, headers: headers), as: UTF8.self))
    }

    private func bytes(_ url: URL, headers: [String: String]) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let (data, response) = try await HTTPSession.current.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200...299).contains(status) else { throw ClipSourceError.unreadable }
        return data
    }

    private func note(_ kind: String, _ window: ClosedRange<Double>, since: ContinuousClock.Instant) {
        MidgarLog.notice("Clip: \(kind) of ratingKey=\(title.ratingKey) from \(Int(window.lowerBound)) to \(Int(window.upperBound)) s here in \((ContinuousClock.now - since).milliseconds) ms", category: .playback)
    }
}

private extension Optional where Wrapped: Sendable {
    func asyncMap<Result>(_ transform: (Wrapped) async -> Result) async -> Result? {
        guard let self else { return nil }
        return await transform(self)
    }
}
