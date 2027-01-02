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
        /// The file that plays and the sound and the subtitle it plays with, which a Plex server knows by itself.
        package let file: ClipStream.File?
        package let subtitle: PlexStream?

        package init(ratingKey: String, mediaIndex: Int, file: ClipStream.File?, duration: Double, download: URL?, hasSubtitles: Bool, subtitle: PlexStream?,
                     playerStart: Double) {
            self.ratingKey = ratingKey
            self.file = file
            self.subtitle = subtitle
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
                let list = ClipPlaylist(String(decoding: try await ClipPieceReader.bytes(download, headers: [:]), as: UTF8.self))
                let reader = try await ClipPieceReader(list, at: download, from: window.lowerBound, clipEnd: window.upperBound, isDownload: true, playerStart: title.playerStart)
                let material = try await join(reader, window: window, into: folder, usable: usable, onPiece: onPiece, onUsable: onUsable)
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
        guard let stream = ClipStream(
            of: title.ratingKey, mediaIndex: title.mediaIndex, file: title.file, from: window.lowerBound, carriesSubtitles: title.hasSubtitles, book: book
        ) else { throw ClipSourceError.unreadable }
        defer {
            let api = api
            Task { try? await api.requestVoid(.stopTranscode(session: stream.session)) }
        }
        try await stream.settle()
        let master = String(decoding: try await ClipPieceReader.bytes(stream.url, headers: stream.headers), as: UTF8.self)
        let reader = try await ClipPieceReader(stream, answering: master, from: window.lowerBound, clipEnd: min(usable, window.upperBound), playerStart: title.playerStart)
        let material = try await join(reader, window: window, into: folder, usable: usable, onPiece: onPiece, onUsable: onUsable)
        note("stream", window, since: started)
        guard title.hasSubtitles else { return Scene(material: material, cues: []) }
        let cues: [ClipCue] = if stream.pieces == .listed {
            await cues(listedIn: master, of: stream, in: window, shift: reader.list.beginsMidway ? 0 : title.playerStart)
        } else {
            await cues(inFileFrom: book, in: window)
        }
        return Scene(material: material, cues: cues)
    }

    // MARK: - Joining

    private func join(
        _ reader: ClipPieceReader, window: ClosedRange<Double>, into folder: URL, usable: Double,
        onPiece: @escaping @Sendable (Arrival) async -> Void, onUsable: @escaping @Sendable (ClipMaterial) async -> Void
    ) async throws -> ClipMaterial {
        var reader = reader
        var joints: [ClipJoint] = []
        defer { joints.forEach { $0.close() } }
        var hasHandedOver = false
        var reach = -Double.infinity
        while reach < window.upperBound {
            try Task.checkCancellation()
            let piece: ClipPieceReader.Piece?
            do {
                piece = try await reader.next()
            } catch {
                guard !joints.isEmpty, !Task.isCancelled else { throw error }
                MidgarLog.notice("Clip: a piece after \(Int(reach)) s did not come, \(error.localizedDescription); ending at what is here", category: .playback)
                break
            }
            guard let piece else { break }
            guard let start = piece.start else {
                if joints.isEmpty { continue }
                break
            }
            if joints.last?.header != piece.header {
                joints.last?.close()
                let times = PieceTimes(opening: piece.opening, first: start, lead: reader.lead(of: start, listed: piece.listed), shift: reader.shift)
                joints.append(try ClipJoint(header: piece.header, times: times, at: folder.appendingPathComponent("whole-\(joints.count).mp4")))
            }
            guard let joint = joints.last else { break }
            try joint.add(piece.data)
            reach = joint.times.onTitle(start.picture) + piece.length
            let alone = folder.appendingPathComponent("piece-\(piece.number).mp4")
            try (piece.header + piece.data).write(to: alone)
            let own = PieceTimes(opening: piece.opening, first: start, lead: joint.times.lead, shift: joint.times.shift)
            if let material = try? await own.open(alone, withSound: false) {
                await onPiece(Arrival(piece: material, file: alone, reach: reach))
            }
            if !hasHandedOver, reach >= usable, reach < window.upperBound {
                hasHandedOver = true
                if let material = try? await material(of: joints, asOfNow: folder.appendingPathComponent("early.mp4")) { await onUsable(material) }
            }
        }
        guard let material = try await material(of: joints) else { throw ClipSourceError.unreadable }
        return material
    }

    /// What `joints` hold. `copy` is where the last of them, which is still written to, is copied for it.
    private func material(of joints: [ClipJoint], asOfNow copy: URL? = nil) async throws -> ClipMaterial? {
        var stretches: [ClipMaterial] = []
        for joint in joints {
            try joint.settle()
            var file = joint.file
            if let copy, joint === joints.last {
                try FileManager.default.copyItem(at: file, to: copy)
                file = copy
            }
            stretches.append(try await joint.times.open(file))
        }
        return try ClipMaterial.joined(stretches)
    }

    // MARK: - Subtitles

    /// The lines of the subtitle a Plex server sends beside the picture, in short files of their own.
    private func cues(listedIn master: String, of stream: ClipStream, in window: ClosedRange<Double>, shift: Double) async -> [ClipCue] {
        guard let address = ClipPlaylist.subtitleList(in: master).flatMap({ URL(string: $0, relativeTo: stream.url)?.absoluteURL }),
              let data = try? await ClipPieceReader.bytes(address, headers: stream.headers) else { return [] }
        let list = ClipPlaylist(String(decoding: data, as: UTF8.self))
        let from = max(list.index(at: window.lowerBound - shift) - 1, 0)
        let to = min(list.index(at: window.upperBound - shift) + 1, list.pieces.count - 1)
        guard from <= to else { return [] }
        var cues: [ClipCue] = []
        for piece in list.pieces[from...to] {
            guard let url = URL(string: piece.name, relativeTo: address)?.absoluteURL, let data = try? await ClipPieceReader.bytes(url, headers: stream.headers) else { continue }
            cues += ClipSubtitles.cues(in: String(decoding: data, as: UTF8.self), shift: shift)
        }
        return Self.cues(cues, in: window)
    }

    /// The lines of the subtitle in the file a server that hands them out whole has of it.
    private func cues(inFileFrom book: ServerAddressBook, in window: ClosedRange<Double>) async -> [ClipCue] {
        guard let subtitle = title.subtitle, let url = book.words(of: subtitle, in: title.file?.key),
              let data = try? await ClipPieceReader.bytes(url, headers: ServerAddressBook.headers(for: url, token: book.token)) else { return [] }
        return Self.cues(ClipSubtitles.cues(in: String(decoding: data, as: UTF8.self)), in: window)
    }

    private static func cues(_ cues: [ClipCue], in window: ClosedRange<Double>) -> [ClipCue] {
        ClipSubtitles.joined(cues).filter { $0.end > window.lowerBound && $0.start < window.upperBound }
    }

    private func note(_ kind: String, _ window: ClosedRange<Double>, since: ContinuousClock.Instant) {
        MidgarLog.notice("Clip: \(kind) of ratingKey=\(title.ratingKey) from \(Int(window.lowerBound)) to \(Int(window.upperBound)) s here in \((ContinuousClock.now - since).milliseconds) ms", category: .playback)
    }
}
