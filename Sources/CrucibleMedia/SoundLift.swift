import AVFoundation
import CrucibleCore
import Foundation
import MidgarCore

/// Boost Quiet Sound for one player: gives each item it plays the lift its sound and the output ask for (`SoundLiftPlan`), and
/// follows the setting and the output while it plays. An item whose plan has not changed is left alone, as a new one costs
/// the sound a moment's gap.
@MainActor
final class SoundLift {
    private weak var item: AVPlayerItem?
    private var track: PlexStream?
    private var key = ""
    private var applied: SoundLiftPlan?
    private let volume = PlayerVolume()
    private var volumeObserver: NSKeyValueObservation?
    private var loading: Task<Void, Never>?
    nonisolated(unsafe) private var observers: [any NSObjectProtocol] = []

    init() {
        for name in [Preferences.boostsQuietSoundChanged, AVAudioSession.routeChangeNotification, AVAudioSession.spatialPlaybackCapabilitiesChangedNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.update() }
            })
        }
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    /// Follows `player`'s own volume, which the sound it hands over to be lifted has been through.
    func follow(_ player: AVPlayer) {
        volumeObserver = player.observe(\.volume, options: [.initial, .new]) { @Sendable [volume] player, _ in
            volume.set(player.volume)
        }
    }

    /// Lifts `item`, which plays `track` (nil when nothing is known of it). `key` names what is learned about its loudness: the
    /// show, the movie or the channel.
    func attach(to item: AVPlayerItem, track: PlexStream?, key: String) {
        if self.item !== item { applied = nil }
        self.item = item
        self.track = track
        self.key = key
        update()
    }

    private func update() {
        guard let item else { return }
        let plan = SoundLiftPlan.make(isOn: Preferences.boostsQuietSound, track: track, output: Self.output)
        guard plan != applied else { return }
        applied = plan
        loading?.cancel()
        guard let plan else {
            item.audioMix = nil
            return
        }
        if #available(iOS 27.0, tvOS 27.0, *) {
            item.audioMix = SoundTap.mix(for: plan, key: key, volume: volume, tracks: [])
        } else {
            liftTracks(of: item, plan: plan)
        }
    }

    /// Before iOS and tvOS 27: once the file's audio tracks are known. A stream has none, and plays as it is.
    private func liftTracks(of item: AVPlayerItem, plan: SoundLiftPlan) {
        let key = key
        loading = Task { [weak self, weak item] in
            guard let asset = item?.asset, let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty,
                  !Task.isCancelled, let self, let item, item === self.item, self.applied == plan else { return }
            item.audioMix = SoundTap.mix(for: plan, key: key, volume: volume, tracks: tracks)
        }
    }

    private static var output: SoundOutput {
        let session = AVAudioSession.sharedInstance()
        let ports = session.currentRoute.outputs
        let channels = max(ports.map { $0.channels?.count ?? 0 }.max() ?? 0, session.outputNumberOfChannels)
        #if os(tvOS)
        let isRoom = !ports.contains { [.bluetoothA2DP, .bluetoothLE, .headphones].contains($0.portType) }
        #else
        let isRoom = ports.contains { $0.portType == .HDMI }
        #endif
        return SoundOutput(channels: channels, isSpatial: ports.contains(where: \.isSpatialAudioEnabled), isRoom: isRoom)
    }
}
