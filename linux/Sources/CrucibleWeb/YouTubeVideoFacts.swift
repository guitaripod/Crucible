import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What a channel's public feed leaves out of a video and a card needs: its length, whether it is being broadcast now or
/// is still to come, and what its publisher wrote. Read from the site's own player endpoint without an account or
/// cookies, one small request a video, so a row of feed cards can show lengths and a Live Now row can be found without a
/// yt-dlp run per video.
package struct YouTubeVideoFacts: Sendable, Codable, Equatable {
    package var duration: Double?
    package var isLive: Bool
    package var isUpcoming: Bool
    /// When a broadcast began, or is to begin.
    package var startsAt: Date?
    package var summary: String?
    package var readAt: Date

    package init(duration: Double?, isLive: Bool, isUpcoming: Bool, startsAt: Date? = nil, summary: String? = nil, readAt: Date) {
        self.duration = duration
        self.isLive = isLive
        self.isUpcoming = isUpcoming
        self.startsAt = startsAt
        self.summary = summary
        self.readAt = readAt
    }

    /// Reads the player endpoint's answer. The site may refuse to play the video to an anonymous caller and still say all
    /// of this, so the answer's playability is not looked at.
    package init?(player data: Data, readAt: Date) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let details = root["videoDetails"] as? [String: Any] else { return nil }
        let micro = (root["microformat"] as? [String: Any])?["playerMicroformatRenderer"] as? [String: Any]
        let broadcast = micro?["liveBroadcastDetails"] as? [String: Any]
        let live = (details["isLive"] as? Bool ?? false) || (broadcast?["isLiveNow"] as? Bool ?? false)
        let upcoming = details["isUpcoming"] as? Bool ?? false
        let length = (details["lengthSeconds"] as? String).flatMap(Double.init) ?? 0
        let start = (broadcast?["startTimestamp"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
        let summary = (details["shortDescription"] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        self.init(duration: live || upcoming || length <= 0 ? nil : length, isLive: live, isUpcoming: upcoming, startsAt: start,
                  summary: summary.flatMap { $0.isEmpty ? nil : String($0.prefix(Self.summaryLimit)) }, readAt: readAt)
    }

    /// The most of a description kept: a hero shows four lines of it.
    package static let summaryLimit = 600
    /// How long a broadcast's facts hold before it is asked again: it may have ended or begun.
    package static let liveLife: TimeInterval = 4 * 60

    /// Whether the facts still hold at `now`: a length holds for good, a broadcast's state for a few minutes.
    package func isCurrent(at now: Date) -> Bool {
        guard isLive || isUpcoming else { return true }
        return now.timeIntervalSince(readAt) < Self.liveLife
    }

    /// `entry` with what these facts add to it.
    package func applied(to entry: WebEntry) -> WebEntry {
        var entry = entry
        if let duration, (entry.duration ?? 0) <= 0 { entry.duration = duration }
        entry.isLive = isLive
        entry.isUpcoming = isUpcoming
        if isUpcoming, let startsAt { entry.startsAt = startsAt }
        if entry.summary == nil { entry.summary = summary }
        return entry
    }

    /// Asks the site for the facts of the video `id`.
    package static func read(_ id: String, now: Date = Date()) async throws -> YouTubeVideoFacts {
        var request = URLRequest(url: URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        let body: [String: Any] = ["videoId": id, "context": ["client": ["clientName": "WEB", "clientVersion": clientVersion, "hl": "en", "gl": "US"]]]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(YouTubeClient.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw YouTubeError.unreadable }
        guard http.statusCode == 200 else { throw YouTubeError.http(http.statusCode) }
        guard let facts = YouTubeVideoFacts(player: data, readAt: now) else { throw YouTubeError.unreadable }
        return facts
    }

    private static let clientVersion = "2.20251210.01.00"
}
