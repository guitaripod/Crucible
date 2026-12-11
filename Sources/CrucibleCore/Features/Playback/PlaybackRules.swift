import Foundation

/// When an item counts as watched: the playhead has reached the credits, or, for an item without credits
/// markers, 95 percent played (a minute before the end of a half-hour episode, two and a half of a long one).
/// The server is held to this rule (`CompletionReporting`), so its own 90 percent never finishes an item first.
package enum WatchedRule {
    package static let threshold = 0.95

    /// How close to the credits start an item counts as finished: a playhead two seconds short of them is
    /// the credits, not the last scene.
    package static let creditsTolerance = 2.0

    package static func progress(positionMs: Int, durationMs: Int) -> Double {
        guard durationMs > 0 else { return 0 }
        return min(1, Double(positionMs) / Double(durationMs))
    }

    package static func isWatched(positionMs: Int, durationMs: Int) -> Bool {
        durationMs > 0 && positionMs > 0 && progress(positionMs: positionMs, durationMs: durationMs) >= threshold
    }

    /// Whether the viewer finished the item: the playhead reached the credits, or the percentage says so.
    /// An item with neither a known duration nor credits markers is never finished by position alone.
    package static func isFinished(positionSecs: Double, durationSecs: Double, creditsStartSecs: Double?) -> Bool {
        guard positionSecs.isFinite, positionSecs >= 0 else { return false }
        if let creditsStartSecs, creditsStartSecs > 0, positionSecs >= creditsStartSecs - creditsTolerance {
            return true
        }
        guard durationSecs > 0 else { return false }
        return positionSecs / durationSecs >= threshold
    }
}

/// Where a timeline report may place the server's playhead. Plex counts a play (a history row, a higher view count and its
/// scrobble webhooks) from any report that reaches the point it finishes an item at: its played threshold, 90% by default,
/// or the first credits marker, whichever comes first. A long episode with no credits markers was therefore marked watched
/// five minutes before its end. Crucible decides instead: until `WatchedRule` says the viewer finished, every report stays
/// just under that point, and once it does the real position goes out. While an A-B loop repeats, every playing report
/// stays under it, so a loop never counts a view on each pass.
package enum CompletionReporting {
    /// The share of a title Plex finishes an item at, unless its server is set lower.
    package static let playedThreshold = 0.90

    /// How far under the point, in seconds, a report stays, so a rounding never lands on it.
    package static let margin = 1.0

    /// The position to report for `positionSecs`: the position itself once the viewer finished the item, else held under
    /// the server's completion point.
    package static func position(_ positionSecs: Double, durationSecs: Double, creditsStartSecs: Double?) -> Double {
        if WatchedRule.isFinished(positionSecs: positionSecs, durationSecs: durationSecs, creditsStartSecs: creditsStartSecs) {
            return positionSecs
        }
        return capped(positionSecs, durationSecs: durationSecs, creditsStartSecs: creditsStartSecs)
    }

    /// `positionSecs` held below the item's played threshold and its first credits marker, or the position itself when
    /// neither is known.
    package static func capped(_ positionSecs: Double, durationSecs: Double, creditsStartSecs: Double?) -> Double {
        guard positionSecs.isFinite else { return positionSecs }
        var ceiling = Double.infinity
        if durationSecs > 0 { ceiling = durationSecs * playedThreshold - margin }
        if let creditsStartSecs, creditsStartSecs > 0 { ceiling = min(ceiling, creditsStartSecs - margin) }
        guard ceiling.isFinite else { return positionSecs }
        return min(positionSecs, max(ceiling, 0))
    }
}

/// The order episodes play in, and the one after a given episode. One rule for the player's Up Next, the
/// episode screen's link to the next episode and a show's Continue button, so a show never offers three
/// different answers. The server's own order is not trusted: an episode's season and number decide.
package enum EpisodeOrder {
    package static func sorted(_ episodes: [PlexMetadata]) -> [PlexMetadata] {
        episodes.enumerated()
            .sorted { left, right in
                let a = (left.element.parentIndex ?? 0, left.element.index ?? 0, left.offset)
                let b = (right.element.parentIndex ?? 0, right.element.index ?? 0, right.offset)
                return a < b
            }
            .map(\.element)
    }

    /// The episode after `ratingKey`, when it is one of `episodes`: the next entry in episode order, or nil
    /// for the last one. Follows the season and episode numbers, never the list the server happened to send.
    package static func next(after ratingKey: String, in episodes: [PlexMetadata]) -> PlexMetadata? {
        let ordered = sorted(episodes)
        guard let current = ordered.firstIndex(where: { $0.id == ratingKey }), current + 1 < ordered.count else {
            return nil
        }
        return ordered[current + 1]
    }
}

/// How playback reaches the stored resume position. A transcode starts there through the stream URL
/// and must never be seeked again; a direct-play file seeks exactly; a downloaded HLS item seeks
/// loosely once it is ready.
package enum ResumeStrategy: Equatable, Sendable {
    case none
    case seekExact(Double)
    case seekWhenReady(Double)

    package static let offlineToleranceBefore = 3.0

    package static func make(resumePosition: Double, isDirectPlay: Bool, isOffline: Bool) -> ResumeStrategy {
        guard resumePosition > 0 else { return .none }
        if isOffline { return .seekWhenReady(resumePosition) }
        return isDirectPlay ? .seekExact(resumePosition) : .none
    }

    /// Where on the item's timeline the stream begins: the URL offset of a transcode, zero for a file.
    package static func streamStart(resumePosition: Double, isDirectPlay: Bool) -> Double {
        isDirectPlay ? 0 : StreamPosition.transcodeStart(resumePosition)
    }
}

/// Maps the player's own clock onto the item's timeline.
package enum StreamPosition {
    /// The item-timeline position for a player time and stream offset, or nil when either is unusable.
    package static func absolute(playerSeconds: Double, streamOffset: Double) -> Double? {
        let position = playerSeconds + streamOffset
        return position.isFinite && position >= 0 ? position : nil
    }

    /// Where a transcode asked to start at `target` really starts: the server takes whole seconds, so the
    /// stream's zero is the whole second at or before the target.
    package static func transcodeStart(_ target: Double) -> Double {
        guard target.isFinite, target > 0 else { return 0 }
        return target.rounded(.down)
    }

    /// Where a rebuilt transcode must still seek after it opens at `landed` when `target` was asked for: the server starts on
    /// a whole second and the keyframe at or before it, so a skip past an intro would otherwise land a second or two inside
    /// it. Nil when the stream already shows the target, or when the gap is too wide to be that rounding.
    package static func landingCorrection(target: Double, landed: Double) -> Double? {
        guard target.isFinite, landed.isFinite else { return nil }
        let gap = target - landed
        guard gap > 0.05, gap <= 10 else { return nil }
        return target
    }
}

/// A jump of the playhead on a transcode that is large enough to need a new transcoder offset.
package enum TranscodeSeekPolicy {
    package static let jumpThreshold = 5.0

    package static func isJump(from previous: Double, to current: Double) -> Bool {
        abs(current - previous) > jumpThreshold
    }

    /// Whether `target` lies before where the transcode on the player started encoding, which only a new transcode
    /// can show: a Plex playlist spans the whole item, but the server only made the segments from the start on.
    package static func isBeforeStream(_ target: Double, streamStart: Double) -> Bool {
        target < streamStart - 1
    }

    /// Whether a jump inside a transcode needs the server to encode from somewhere else. The player goes back
    /// on its own, since the server already made those segments, and forward into what it has loaded; only a
    /// jump further ahead restarts the transcode there. A restart replaces the item, which also resets
    /// choices the viewer made on it, such as turning its subtitles off.
    package static func needsRestart(from previous: Double, to current: Double, loaded: [ClosedRange<Double>]) -> Bool {
        guard current > previous else { return false }
        return !loaded.contains { $0.contains(current) }
    }
}

/// Timings shared by every playback surface.
package enum PlaybackTiming {
    package static let timelineInterval = 10.0
    package static let saveInterval = 5.0
    package static let transcodePingInterval: Duration = .seconds(20)
    /// How long after the picture starts the log says what is being decoded: by then the item has its tracks and an Apple TV
    /// has finished matching its output to them.
    package static let pictureLogDelay: Duration = .seconds(4)
    /// How often a converted stream's frames are sampled for a dead picture (`PictureWatchdog`): often enough to catch it
    /// within the first couple of seconds, rarely enough that its cost is invisible next to decoding.
    package static let pictureSampleInterval: Duration = .milliseconds(400)
    package static let autoSkipUndoWindow: Duration = .seconds(4)
    /// How much of a stream has to be loaded ahead of the playhead for a start to be told to play it (`expectPicture`).
    package static let startBuffer = 2.0
    /// How long after a start, a jump or a rebuild the player is watched for a picture it holds back.
    package static let startHurryWindow: Duration = .seconds(20)
    /// How long after the viewer lets go of the scrubber a transcode is moved to where they let go: by then the system
    /// player has made its last move and plays again if it was playing.
    package static let scrubSettle: Duration = .milliseconds(80)
    /// How close to the resume position the playhead has to be for a prepared player's seek to count as landed.
    package static let resumeLandedTolerance = 5.0
}
