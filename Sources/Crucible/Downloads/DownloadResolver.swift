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

/// Plans an offline download. Plex's universal transcoder only produces HLS (single-file `.mp4`
/// transcode returns HTTP 400), so every download is an HLS stream fetched with `AVAssetDownloadTask`
/// into a local `.movpkg`. Quality is controlled by `maxVideoBitrate`; Original keeps source codecs,
/// HDR and surround sound via direct-stream remuxing, under the same client profile as streaming.
enum DownloadResolver {
    private static let log = Logger(subsystem: "com.guitaripod.crucible", category: "downloads")

    struct Plan: Sendable {
        let url: URL
        /// What has to be put right in the list of its pieces.
        let pieceFault: PieceFault?
        let sessionID: String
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

        let durationMs = part.duration ?? metadata.duration ?? 0

        let markers = SkipSegments.make(markers: metadata.Marker ?? [], chapters: metadata.Chapter ?? [], durationSecs: Double(durationMs) / 1000)
            .map { StoredMarker(type: $0.storedType, startMs: Int(($0.startSecs * 1000).rounded()), endMs: Int(($0.endSecs * 1000).rounded())) }

        let mediaType = metadata.mediaType
        let posterPath: String? = mediaType == "episode"
            ? (metadata.grandparentThumb ?? metadata.thumb)
            : metadata.thumb

        let bitrate = quality.maxVideoBitrate
        let estimatedBytes: Int64
        if let bitrate {
            estimatedBytes = estimateBytes(kbps: bitrate, durationMs: durationMs)
        } else {
            estimatedBytes = part.size ?? estimateBytes(kbps: 12000, durationMs: durationMs)
        }

        let sessionID = UUID().uuidString
        let book = await api.addresses
        let isWithinLimit = versions[mediaIndex].isWithin(bitrate)
        let ceiling = isWithinLimit && !book.isPlex(ratingKey) ? nil : bitrate
        guard let url = hlsURL(from: book, ratingKey: ratingKey, mediaIndex: mediaIndex, file: part.key, sessionID: sessionID, maxVideoBitrate: ceiling) else {
            throw DownloadResolverError.noURL
        }

        try await requestDecision(startURL: url, token: api.token)

        log.notice("Planned HLS download \(ratingKey, privacy: .public) quality=\(quality.shortLabel, privacy: .public) bitrate=\(bitrate ?? 0)")

        return Plan(
            url: url,
            pieceFault: book.pieceFault(of: versions[mediaIndex], in: ratingKey, isCopied: isWithinLimit),
            sessionID: sessionID,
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
