import Foundation

/// Orders the followed channels' newest videos by how likely the viewer is to watch them, so the YouTube page leads with
/// the channels they keep coming back to rather than whichever channel posted most in the last hour. A channel's pull is
/// read from the viewer's own history (each watch counts by how far it got, a month-old watch for half), a saved video
/// adds to it, and a video's freshness halves every two days. No channel takes more than its share of the top: each
/// further video of a channel already picked counts for less, so one channel posting fifteen trailers in an hour fills
/// two places, not fifteen.
package struct WebFeedRanker: Sendable {
    package enum Reason: Sendable, Equatable {
        /// Being broadcast now by a channel the viewer follows.
        case live
        /// From a channel the viewer has watched this many videos of.
        case favorite(watched: Int)
        /// New from a followed channel the viewer has not watched much of yet.
        case new
    }

    package struct Pick: Sendable, Equatable {
        package let entry: WebEntry
        package let score: Double
        package let reason: Reason
        /// The pull of the video's channel, from 0 (never watched) towards 1.
        package let affinity: Double
    }

    /// How strongly the viewer is drawn to each channel, keyed by `channelKey`.
    package let affinities: [String: Double]
    /// How many of each channel's videos the viewer has watched, keyed by `channelKey`.
    package let watchCounts: [String: Int]
    private let watched: Set<String>
    private let now: Date
    private let namesToIDs: [String: String]

    /// Each further video of a channel already in the list is worth this share of the one before it.
    package static let repeatPenalty = 0.4
    /// A video's freshness halves over this many hours.
    package static let freshnessHalfLife: Double = 48
    /// A watch's weight halves over this many days.
    package static let memoryHalfLife: Double = 30
    /// The watches the pull is read from: the latest this many.
    private static let historyWindow = 600

    package init(history: [WebWatch], subscriptions: [WebChannel], watchLater: [WebEntry] = [], now: Date = Date()) {
        self.now = now
        var namesToIDs: [String: String] = [:]
        for channel in subscriptions { namesToIDs[Self.normalized(channel.title)] = channel.id }
        self.namesToIDs = namesToIDs
        var weights: [String: Double] = [:]
        var counts: [String: Int] = [:]
        var watched: Set<String> = []
        for watch in history.prefix(Self.historyWindow) {
            watched.insert(watch.entry.id)
            guard let key = Self.key(of: watch.entry, names: namesToIDs) else { continue }
            let days = max(now.timeIntervalSince(watch.watchedAt) / 86_400, 0)
            weights[key, default: 0] += Self.engagement(of: watch) * pow(0.5, days / Self.memoryHalfLife)
            counts[key, default: 0] += 1
        }
        for entry in watchLater {
            guard let key = Self.key(of: entry, names: namesToIDs) else { continue }
            weights[key, default: 0] += 0.5
        }
        affinities = weights.mapValues { $0 / ($0 + 2) }
        watchCounts = counts
        self.watched = watched
    }

    /// The channel a video belongs to as the ranker keys it: its channel id, else the id of the followed channel whose name
    /// it carries, else that name. History brought in from the account often names a channel without its id.
    package func channelKey(of entry: WebEntry) -> String? {
        Self.key(of: entry, names: namesToIDs)
    }

    /// The pull of `entry`'s channel.
    package func affinity(of entry: WebEntry) -> Double {
        channelKey(of: entry).flatMap { affinities[$0] } ?? 0
    }

    /// The feed's videos the viewer has not watched or begun, best first: Shorts, broadcasts still to come, `hidden` videos
    /// and those `isLive` says nothing about stay out unless named. `isLive` answers for each video whether it is being
    /// broadcast now, as far as the caller knows.
    package func rank(_ feed: [WebEntry], hidden: Set<String> = [], limit: Int? = nil, isLive: (WebEntry) -> Bool = { $0.isLive }) -> [Pick] {
        var candidates: [(pick: Pick, channel: String)] = []
        var seen: Set<String> = []
        for entry in feed where entry.kind == .video && !entry.isShort && !entry.isUpcoming {
            guard !watched.contains(entry.id), !hidden.contains(entry.id), seen.insert(entry.id).inserted else { continue }
            let live = isLive(entry)
            let channel = channelKey(of: entry) ?? entry.id
            let affinity = affinities[channel] ?? 0
            let hours = max(now.timeIntervalSince(entry.published ?? now), 0) / 3600
            let freshness = live ? 1 : pow(0.5, hours / Self.freshnessHalfLife)
            var score = (0.04 + affinity) * (0.25 + 0.75 * freshness)
            if live { score += 0.25 + affinity }
            let count = watchCounts[channel] ?? 0
            let reason: Reason = live ? .live : (count >= 2 && affinity > 0.2 ? .favorite(watched: count) : .new)
            candidates.append((Pick(entry: entry, score: score, reason: reason, affinity: affinity), channel))
        }
        candidates.sort { $0.pick.score != $1.pick.score ? $0.pick.score > $1.pick.score : ($0.pick.entry.published ?? .distantPast) > ($1.pick.entry.published ?? .distantPast) }
        return Self.spread(candidates, limit: limit ?? candidates.count)
    }

    /// Takes the best video each time, counting a channel's videos for less the more of them are already taken.
    private static func spread(_ candidates: [(pick: Pick, channel: String)], limit: Int) -> [Pick] {
        var remaining = candidates
        var taken: [String: Int] = [:]
        var picks: [Pick] = []
        picks.reserveCapacity(min(limit, candidates.count))
        while picks.count < limit, !remaining.isEmpty {
            var best = 0
            var bestScore = -Double.infinity
            for (index, candidate) in remaining.enumerated() {
                if candidate.pick.score <= bestScore { break }
                let effective = candidate.pick.score * pow(repeatPenalty, Double(taken[candidate.channel] ?? 0))
                if effective > bestScore {
                    bestScore = effective
                    best = index
                }
            }
            let chosen = remaining.remove(at: best)
            taken[chosen.channel, default: 0] += 1
            picks.append(chosen.pick)
        }
        return picks
    }

    /// How much a watch says about the viewer's interest: one finished counts whole, one left early by how far it got,
    /// and one merely opened (or brought in from the account with no position) for a quarter.
    private static func engagement(of watch: WebWatch) -> Double {
        if watch.isFinished { return 1 }
        guard watch.position >= WebLibrary.worthResuming, watch.duration > 0 else { return 0.25 }
        return min(max(watch.position / watch.duration, 0.25), 1)
    }

    private static func key(of entry: WebEntry, names: [String: String]) -> String? {
        if let id = entry.channelID, !id.isEmpty { return id }
        guard let name = entry.channel.map(normalized), !name.isEmpty else { return nil }
        return names[name] ?? name
    }

    /// A channel's name as two spellings of it compare: case and runs of spaces ignored, and the space the site leaves
    /// after some names dropped.
    package static func normalized(_ name: String) -> String {
        name.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// Where a muted preview of a video starts: the moment the site says viewers replay most, past its opening and before its
/// end, a couple of seconds early so the moment builds; without that, a little way in, past the usual greeting. A
/// broadcast plays from its live edge and a clip under a minute from its start.
package enum WebPreviewMoment {
    /// Seconds into the video, or nil for a broadcast's live edge.
    package static func start(of video: WebVideo) -> Double? {
        if video.isLive { return nil }
        let duration = video.duration ?? 0
        guard duration >= 60 else { return 0 }
        let lower = duration * 0.05
        let upper = duration * 0.85
        let peak = video.heatmap.filter { $0.start >= lower && $0.end <= upper }.max { $0.value < $1.value }
        if let peak, peak.value > 0 { return max(peak.start - 2, 0) }
        return min(max(duration * 0.15, 20), 120)
    }
}
