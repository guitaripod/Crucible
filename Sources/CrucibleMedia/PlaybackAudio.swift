import AVFoundation
import CrucibleCore
import Foundation
import MidgarCore

/// Holds the device's sound for the app only while something plays. An iPhone or iPad treats an app whose audio is set up for
/// films, and which listens for remote commands, as the one playing, and hands it the AirPlay route: set up at launch, that
/// took the speakers and the television from whatever was using them while the viewer only browsed. A player claims the
/// sound as it starts and gives it back when it ends, and the route goes back with it.
///
/// The Apple TV app sets its audio up once at launch, as it owns the screen it plays on, so nothing here runs there.
@MainActor
package final class PlaybackAudio {
    package static let shared = PlaybackAudio()

    /// How long the sound is kept after the last player ended, so the next episode or clip takes it over without a gap.
    private static let linger: Duration = .seconds(1)

    private let owners = NSHashTable<AnyObject>.weakObjects()
    private var release: Task<Void, Never>?
    private let queue = DispatchQueue(label: "com.guitaripod.crucible.playback-audio", qos: .userInitiated)

    private init() {}

    /// `owner` is about to play. Called before its player is told to.
    package func claim(for owner: AnyObject) {
        #if os(iOS)
        owners.add(owner)
        release?.cancel()
        release = nil
        queue.sync { Self.takeSound() }
        #endif
    }

    /// `owner` has stopped for good. The sound is given back once nobody else has claimed it.
    package func resign(_ owner: AnyObject) {
        #if os(iOS)
        guard owners.contains(owner) else { return }
        owners.remove(owner)
        guard owners.allObjects.isEmpty else { return }
        release?.cancel()
        release = Task { [weak self] in
            try? await Task.sleep(for: Self.linger)
            guard !Task.isCancelled, let self, self.owners.allObjects.isEmpty else { return }
            self.queue.async { Self.giveSoundBack() }
        }
        #endif
    }

    /// The engine sets the sound up for films the first time it opens a file, which may be one the viewer has not played yet: with no
    /// player about, it goes back to how it was.
    func settle() {
        #if os(iOS)
        guard owners.allObjects.isEmpty, release == nil else { return }
        queue.async {
            let session = AVAudioSession.sharedInstance()
            guard session.category == .playback else { return }
            try? session.setCategory(.soloAmbient, mode: .default)
        }
        #endif
    }

    #if os(iOS)
    private nonisolated static func takeSound() {
        let session = AVAudioSession.sharedInstance()
        guard session.category != .playback || session.mode != .moviePlayback else { return }
        do {
            try session.setCategory(.playback, mode: .moviePlayback)
        } catch {
            MidgarLog.error("Audio could not be set up for playback: \(error.localizedDescription)", category: .playback)
        }
    }

    /// Runs off the main thread, which giving the sound back holds up for a tenth of a second and more.
    private nonisolated static func giveSoundBack() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            MidgarLog.error("Audio could not be given back: \(error.localizedDescription)", category: .playback)
        }
        try? session.setCategory(.soloAmbient, mode: .default)
        MidgarLog.notice("Audio given back: nothing plays", category: .playback)
    }
    #endif
}
