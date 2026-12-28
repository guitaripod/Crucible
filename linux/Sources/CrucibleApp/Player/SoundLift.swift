import CrucibleCore
import Foundation
import Kiln

/// Boost Quiet Sound for one player: hands mpv's measurement of how loud the title is to Core's `LoudnessRide`, ten times a
/// second, and its answer back to mpv as the lift.
@MainActor
final class SoundLift {
    /// Whether the sound goes to a television or a receiver, which has volume to spare.
    var isRoom = false
    private weak var player: VideoPlayer?
    private var ride: LoudnessRide?
    private var key = ""
    private var measuring: Task<Void, Never>?

    /// Lifts what `player` plays from here on. `key` names what is learned about its loudness: the show, the movie, the web
    /// video or the channel.
    func start(on player: VideoPlayer, key: String) {
        let target: LoudnessTarget = isRoom ? .room : .personal
        guard self.player !== player || self.key != key || ride?.target != target else { return }
        keep()
        self.player = player
        self.key = key
        let ride = LoudnessRide(target: target, learned: LoudnessMemory.shared.learned(for: key))
        self.ride = ride
        player.lift = ride.gain
        player.onLoudness = { [weak self] momentary, shortTerm in self?.advance(momentary: momentary, shortTerm: shortTerm) }
        guard measuring == nil else { return }
        measuring = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(LoudnessWindows.blockSeconds))
                guard let self, !Task.isCancelled else { return }
                self.player?.requestLoudness()
            }
        }
    }

    /// Plays the title as it is mixed, keeping what was learned about it.
    func stop() {
        keep()
        measuring?.cancel()
        measuring = nil
        ride = nil
        player?.onLoudness = nil
        player?.lift = nil
        player = nil
    }

    private func advance(momentary: Double, shortTerm: Double) {
        guard ride != nil else { return }
        player?.lift = ride?.advance(momentary: momentary, shortTerm: shortTerm)
    }

    private func keep() {
        if let learned = ride?.learned { LoudnessMemory.shared.keep(learned, for: key) }
    }
}

extension PlayerScreen {
    /// Starts or stops the lift of a quiet title for the setting, the output and the title now.
    func followQuietSound() {
        guard let player, !closed else { return }
        if Preferences.boostsQuietSound, isDecodedAnyway(player) {
            soundLift.start(on: player, key: showOrTitleKey)
        } else {
            soundLift.stop()
        }
    }
}
