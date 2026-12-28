import Foundation
#if canImport(os)
import os
#endif

/// Where the sound goes: how many channels the output plays, whether it places surround sound around the listener's head,
/// and whether it is a television's or a receiver's, which has volume to spare.
package struct SoundOutput: Equatable, Sendable {
    package let channels: Int
    package let isSpatial: Bool
    package let isRoom: Bool

    package init(channels: Int, isSpatial: Bool, isRoom: Bool) {
        self.channels = channels
        self.isSpatial = isSpatial
        self.isRoom = isRoom
    }
}

/// How a stream's sound is lifted on an output: the channels it is handled in and the level it is brought to.
package struct SoundLiftPlan: Equatable, Sendable {
    package let channels: Int
    package let target: LoudnessTarget

    /// The plan for `track` on `output`, or nil to leave the sound alone. Handling a sound means decoding it, which costs
    /// Dolby Atmos its height, so Atmos goes untouched to an output with speakers for it; where it is mixed down to two
    /// anyway, or placed around the head from its surround channels, being heard matters more.
    package static func make(isOn: Bool, track: PlexStream?, output: SoundOutput) -> SoundLiftPlan? {
        guard isOn else { return nil }
        let atmos = track.map { DetailFormat.isAtmos($0) && $0.codec?.lowercased() == "eac3" } ?? false
        guard !(atmos && output.channels > 2) else { return nil }
        let source = track?.channels ?? 2
        let surround = source > 2 && (output.isSpatial || output.channels > 2)
        return SoundLiftPlan(channels: surround ? (source > 6 ? 8 : 6) : 2, target: output.isRoom ? .room : .personal)
    }
}

/// What was learned about how loud each title is while the app runs, so a rebuilt stream or the show's next episode starts at
/// the right level. Holds the titles heard last.
package final class LoudnessMemory: Sendable {
    package static let shared = LoudnessMemory()
    private static let capacity = 60

    private struct Kept {
        var learned: [String: LoudnessRide.Learned] = [:]
        var order: [String] = []
    }

    private let kept = OSAllocatedUnfairLock(initialState: Kept())

    package init() {}

    package func learned(for key: String) -> LoudnessRide.Learned? {
        kept.withLock { $0.learned[key] }
    }

    package func keep(_ learned: LoudnessRide.Learned, for key: String) {
        kept.withLock { kept in
            kept.order.removeAll { $0 == key }
            kept.order.append(key)
            kept.learned[key] = learned
            if kept.order.count > Self.capacity { kept.learned[kept.order.removeFirst()] = nil }
        }
    }
}

extension Preferences {
    private static let boostsQuietSoundKey = "audio.boostsQuietSound"

    /// Posted when the setting changed, so what is playing takes it up at once.
    package static let boostsQuietSoundChanged = Notification.Name("com.guitaripod.crucible.boostsQuietSoundChanged")

    /// Whether a quietly mixed title is lifted past full volume (on until the viewer turns it off).
    package static var boostsQuietSound: Bool {
        get { UserDefaults.standard.object(forKey: boostsQuietSoundKey) as? Bool ?? true }
        set {
            guard newValue != boostsQuietSound else { return }
            UserDefaults.standard.set(newValue, forKey: boostsQuietSoundKey)
            NotificationCenter.default.post(name: boostsQuietSoundChanged, object: nil)
        }
    }
}
