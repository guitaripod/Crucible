import AVFoundation
import CrucibleCore

/// A title watched with others (`Together`).
extension PlaybackSession: TogetherPlayer {
    /// A title of the library that plays for the viewer themselves, which is what a group can watch.
    private var canBeShared: Bool { listensTo != .nothing && !request.isExtra }

    /// Whether the group says when this title runs.
    package var isTogether: Bool { canBeShared && Together.shared.group != nil }

    /// The place a group begins this title at, for a start that has asked the server for nothing yet.
    var startWithGroup: PlaybackRequest? {
        guard canBeShared, let place = Together.shared.place(toBegin: request.ratingKey) else { return nil }
        return request.resuming(at: place)
    }

    /// This is the player on screen now.
    func beginTogether() {
        guard canBeShared else { return }
        Together.shared.began(self, of: request.ratingKey, at: request.resumePosition)
    }

    package var togetherReading: TogetherReading? {
        guard let player, !isStopped, !isAtItsEnd else { return nil }
        let place = bestKnownPosition
        guard isItemReady, !isRestarting, !isRecovering, !isChangingStreams, !isSuspended, !tracker.isHeld, !tracker.isSeeking, scrubOrigin == nil,
              let item = player.currentItem else { return TogetherReading(place: place, motion: .busy) }
        let motion: TogetherReading.Motion = switch player.timeControlStatus {
        case .playing: .running
        case .waitingToPlayAtSpecifiedRate: .starved
        default: item.isPlaybackLikelyToKeepUp || item.isPlaybackBufferFull ? .still : .busy
        }
        return TogetherReading(place: place, motion: motion)
    }

    /// The last moments of a title, in which players stop by themselves one after another.
    private var isAtItsEnd: Bool { request.durationSecs > 0 && bestKnownPosition > request.durationSecs - 1 }

    package func take(_ step: TogetherStep) {
        guard let player, !isStopped else { return }
        switch step {
        case .play:
            player.defaultRate = 1
            player.playImmediately(atRate: 1)
        case .pause: player.pause()
        case .move(let place): move(toAbsolute: place, plays: intendsToPlay, reason: "together")
        case .pace(let pace):
            guard player.rate > 0 else { return }
            player.rate = Float(pace)
        case .ask, .ready, .waiting: break
        }
    }

    /// In a group nothing skips by itself, and out of one this title's rules hold again.
    package func groupChanged() { applyTitleRules() }
}
