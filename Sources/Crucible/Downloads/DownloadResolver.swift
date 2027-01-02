import CrucibleCore
import Foundation
import os

enum DownloadResolverError: Error, LocalizedError {
    case noMediaFound
    case noURL
    case refused(String)

    var errorDescription: String? {
        switch self {
        case .noMediaFound: return String(localized: "No downloadable media found")
        case .noURL: return String(localized: "Could not build download URL")
        case .refused(let reason): return reason
        }
    }
}

/// Plans an offline download: the title's own file where this device plays one that is within the quality chosen, so the server only
/// hands it out, and a converted copy otherwise. Plex's universal transcoder only produces HLS (single-file `.mp4` transcode returns
/// HTTP 400), so a converted copy is an HLS stream, its quality controlled by `maxVideoBitrate`; Original keeps source codecs, HDR and
/// surround sound via direct-stream remuxing, under the same client profile as streaming.
enum DownloadResolver {
    private static let log = Logger(subsystem: "com.guitaripod.crucible", category: "downloads")

    enum Source: Sendable {
        /// The title's own file, from the server the book knows.
        case file(DownloadedFile, ServerAddressBook)
        /// A stream the server makes, with what has to be put right in the list of its pieces.
        case converted(URL, PieceFault?)
    }

    struct Plan: Sendable {
        let source: Source
        /// The server's session of a converted copy.
        let sessionID: String?
        let estimatedBytes: Int64
        let durationMs: Int
        let markers: [StoredMarker]
        let initialViewOffsetMs: Int

        let title: String
        let mediaType: String
        let showTitle: String?
        let grandparentRatingKey: String?
        let parentRatingKey: String?
        let seasonNumber: Int?
        let episodeNumber: Int?
        let year: Int?
        let summary: String?
        let posterPath: String?
    }

    static func plan(api: APIClient, ratingKey: String, quality: DownloadQuality) async throws -> Plan {
        let container = try await api.requestContainer(.metadata(ratingKey: ratingKey))
        guard let metadata = container.Metadata?.first,
              let versions = metadata.Media,
              let mediaIndex = MediaVersions.preferredIndex(versions, capabilities: .current.withoutOriginalFiles),
              let part = versions[mediaIndex].Part?.first else {
            throw DownloadResolverError.noMediaFound
        }

        let book = await api.addresses
        let file = try await measured(file(among: versions, of: metadata, from: book.kind(of: ratingKey), quality: quality), in: book)
        let durationMs = (file?.media.Part?.first ?? part).duration ?? metadata.duration ?? 0

        let markers = SkipSegments.make(markers: metadata.Marker ?? [], chapters: metadata.Chapter ?? [], durationSecs: Double(durationMs) / 1000)
            .map { StoredMarker(type: $0.storedType, startMs: Int(($0.startSecs * 1000).rounded()), endMs: Int(($0.endSecs * 1000).rounded())) }

        let mediaType = metadata.mediaType
        let posterPath: String? = mediaType == "episode"
            ? (metadata.grandparentThumb ?? metadata.thumb)
            : metadata.thumb

        let bitrate = quality.maxVideoBitrate
        let sessionID = UUID().uuidString
        let estimatedBytes: Int64
        let source: Source
        if let file {
            estimatedBytes = file.bytes
            source = .file(file, book)
        } else {
            estimatedBytes = bitrate.map { estimateBytes(kbps: $0, durationMs: durationMs) } ?? part.size ?? estimateBytes(kbps: 12000, durationMs: durationMs)
            let isWithinLimit = versions[mediaIndex].isWithin(bitrate)
            let ceiling = isWithinLimit && !book.isPlex(ratingKey) ? nil : bitrate
            guard let url = hlsURL(from: book, ratingKey: ratingKey, mediaIndex: mediaIndex, file: part.key, sessionID: sessionID, maxVideoBitrate: ceiling) else {
                throw DownloadResolverError.noURL
            }
            try await requestDecision(startURL: url, token: api.token)
            source = .converted(url, book.pieceFault(of: versions[mediaIndex], in: ratingKey, isCopied: isWithinLimit))
        }

        log.notice("Planned download \(ratingKey, privacy: .public) quality=\(quality.shortLabel, privacy: .public) bitrate=\(bitrate ?? 0) file=\(file != nil)")

        return Plan(
            source: source,
            sessionID: file == nil ? sessionID : nil,
            estimatedBytes: estimatedBytes,
            durationMs: durationMs,
            markers: markers,
            initialViewOffsetMs: metadata.viewOffset ?? 0,
            title: metadata.title,
            mediaType: mediaType,
            showTitle: metadata.grandparentTitle,
            grandparentRatingKey: metadata.grandparentRatingKey,
            parentRatingKey: metadata.parentRatingKey,
            seasonNumber: metadata.parentIndex,
            episodeNumber: metadata.index,
            year: metadata.year,
            summary: metadata.summary,
            posterPath: posterPath
        )
    }

    /// The best of `versions` to download as it lies on the server, if any is played here and within the quality chosen. A download goes on
    /// the way it began: one that has pieces of a converted copy stays one, and one of a file keeps to that file while the server has it.
    private static func file(among versions: [PlexMedia], of title: PlexMetadata, from kind: ServerKind?, quality: DownloadQuality) -> DownloadedFile? {
        guard !FileManager.default.fileExists(atPath: DownloadPaths.playlistURL(ratingKey: title.id).path) else { return nil }
        if let begun = DownloadPaths.file(ratingKey: title.id), versions.contains(where: begun.isOf) { return begun }
        let files = versions.compactMap { DownloadedFile($0, of: title, from: kind, ceiling: quality.maxVideoBitrate, capabilities: .current) }
        return MediaVersions.preferredIndex(files.map(\.media)).map { files[$0] }
    }

    /// `file` in its true length, or nil where the server does not hand out parts of it, so a converted copy has to do. Only the head of the
    /// answer is waited for: a server that sends the whole film instead is not listened to.
    private static func measured(_ file: DownloadedFile?, in book: ServerAddressBook) async throws -> DownloadedFile? {
        guard let file, let request = file.lengthRequest(in: book) else { return nil }
        let (bytes, response) = try await HTTPSession.current.bytes(for: request)
        bytes.task.cancel()
        guard let answer = response as? HTTPURLResponse else { return nil }
        let measured = file.measured(status: answer.statusCode, contentRange: answer.value(forHTTPHeaderField: "Content-Range"))
        if measured?.bytes != file.bytes {
            log.notice("The server gives \(measured?.bytes ?? 0) bytes of a file of \(file.bytes), status \(answer.statusCode)")
        }
        return measured
    }

    /// Asks the server to decide on the download's stream before it starts, as the player does. A Plex server that holds a
    /// playback or clip session for this device refuses a transcode it has not decided on ("session lacking permission to
    /// transcode key"), so without this the next title in the queue failed whenever a clip or a paused download had left one
    /// open. A server that does not answer is not a refusal; one that refuses says why.
    private static func requestDecision(startURL: URL, token: String) async throws {
        guard let decision = await StreamResolver.fetchDecision(startURL: startURL, token: token), decision.isRefusal else { return }
        throw DownloadResolverError.refused(PlaybackDecisionCopy.refusalMessage(decision))
    }

    private static func estimateBytes(kbps: Int, durationMs: Int) -> Int64 {
        let seconds = Double(durationMs) / 1000.0
        let videoBytes = Double(kbps) * 1000.0 / 8.0 * seconds
        let audioBytes = 192_000.0 / 8.0 * seconds
        return Int64(videoBytes + audioBytes)
    }

    /// Builds the universal-transcoder HLS master-playlist URL. Mirrors the proven streaming format,
    /// minus the playback offset. `maxVideoBitrate == nil` (Original) direct-streams at source quality.
    private static func hlsURL(from book: ServerAddressBook, ratingKey: String, mediaIndex: Int, file: String, sessionID: String, maxVideoBitrate: Int?) -> URL? {
        var order = StreamOrder(title: ratingKey, session: sessionID, device: ServerAddressBook.Device(identifier: PlexHeaders.clientIdentifier, platform: "iOS"))
        order.mediaIndex = mediaIndex
        order.file = file
        order.namesPlayer = true
        order.subtitles = "none"
        order.subtitleSize = 100
        order.profile = StreamProfile.extra(for: .current)
        order.maxBitrate = maxVideoBitrate
        return book.stream(order)
    }
}
