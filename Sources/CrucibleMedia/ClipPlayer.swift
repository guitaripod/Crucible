import AVFoundation
import CrucibleCore
import Foundation
import MidgarCore

/// Plays one clip of the Clips feed over and over: the title transcoded from its scene, back to the scene's first moment
/// each time it reaches the clip's end, which is never past where the viewer stopped. Where the picture is on the title's
/// own timeline comes from the transcode's clock (`TranscodeClock`), so a start from the clip lands on the frame on screen.
/// The transcode is ended on the server when the clip is let go.
@MainActor
package final class ClipPlayer {
    package let clip: LibraryClip
    package let player = AVPlayer()
    private let soundLift = SoundLift()
    /// How far the picture is through the clip, from 0 to 1, a few times a second while it plays.
    package var onProgress: ((Double) -> Void)?
    /// Called once, when the first picture of the scene can be shown.
    package var onReady: (() -> Void)?
    private let api: APIClient
    private let source: TopShelfBuilder.Source
    private let session: String
    /// Whether the stream is the whole title, which plays from its beginning unless the player is sent to the scene.
    private let holdsWholeTitle: Bool
    private var clock: TranscodeClock?
    private var timeObserver: Any?
    private var readiness: NSKeyValueObservation?
    private var isLooping = false
    private var hasStarted = false
    private var preparedAt: CFTimeInterval = 0
    private var opening: Task<Void, Never>?
    private var isReleased = false

    package init(clip: LibraryClip, api: APIClient, source: TopShelfBuilder.Source) {
        self.clip = clip
        self.api = api
        self.source = source
        session = ServerSeat.of(clip.item.id).marked(id: "crucible-clip-\(UUID().uuidString.prefix(8).lowercased())")
        holdsWholeTitle = !source.book.isPlex(clip.item.id)
        clock = holdsWholeTitle ? .itemTimeline : nil
        player.automaticallyWaitsToMinimizeStalling = true
        player.preventsDisplaySleepDuringVideoPlayback = true
    }

    /// The connection a feed's clips are streamed over: this server, at the quality the viewer chose for it.
    package static func source(api: APIClient, machineIdentifier: String) async -> TopShelfBuilder.Source {
        let serverURL = await api.baseURL
        return TopShelfBuilder.Source(
            serverURL: serverURL,
            token: api.token,
            machineIdentifier: machineIdentifier,
            clientIdentifier: PlexHeaders.clientIdentifier,
            platform: AppPlatform.plexName,
            maxVideoBitrate: QualityPolicy.current(for: serverURL).ceiling
        )
    }

    /// Asks the server for its decision on the clip's stream, as the player does, then opens it and buffers its start without
    /// playing, so the clip is ready the moment it is reached. A refused stream is logged with the server's reason.
    package func prepare() {
        guard !hasStarted, !isReleased, let url = LibraryClips.stream(for: clip, source: source, session: session) else { return }
        hasStarted = true
        preparedAt = CACurrentMediaTime()
        let token = source.token
        opening = Task { [weak self] in
            let decision = await StreamResolver.fetchDecision(startURL: url, token: token)
            guard let self, !self.isReleased, !Task.isCancelled else { return }
            if let decision, decision.isRefusal {
                MidgarLog.error("Clip of ratingKey=\(clip.item.id) refused: code=\(decision.generalCode ?? 0) \(decision.generalText ?? "")", category: .playback)
                return
            }
            open(url)
        }
    }

    private func open(_ url: URL) {
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = LibraryClips.length
        soundLift.follow(player)
        soundLift.attach(to: item, track: nil, key: "clip:\(clip.item.id)")
        readiness = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let status = item.status
            Task { @MainActor [weak self] in self?.statusChanged(status) }
        }
        player.replaceCurrentItem(with: item)
        if holdsWholeTitle {
            player.seek(to: CMTime(seconds: clip.start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.tick(time.seconds) }
        }
    }

    package func play() {
        prepare()
        PlaybackAudio.shared.claim(for: self)
        player.play()
    }

    package func pause() {
        player.pause()
    }

    package var isMuted: Bool {
        get { player.isMuted }
        set { player.isMuted = newValue }
    }

    /// Where the picture is on the title's timeline, inside the clip: the scene's first moment until the stream's clock reads.
    package var position: Double {
        guard let clock, let reading = currentReading else { return clip.start }
        return min(max(reading + clock.offset(start: LibraryClips.streamStart(of: clip)), clip.start), clip.end)
    }

    /// Stops the picture and ends the transcode on the server, which would otherwise keep encoding a clip nobody watches.
    package func release() {
        guard !isReleased else { return }
        isReleased = true
        opening?.cancel()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        readiness = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        PlaybackAudio.shared.resign(self)
        guard hasStarted else { return }
        let api = api
        let session = session
        Task { try? await api.requestVoid(.stopTranscode(session: session)) }
    }

    private var currentReading: Double? {
        let seconds = player.currentTime().seconds
        return seconds.isFinite && seconds >= 0 ? seconds : nil
    }

    private func statusChanged(_ status: AVPlayerItem.Status) {
        switch status {
        case .readyToPlay:
            MidgarLog.notice("Clip of ratingKey=\(clip.item.id) ready in \(Int((CACurrentMediaTime() - preparedAt) * 1000)) ms", category: .playback)
            onReady?()
            onReady = nil
        case .failed:
            let event = player.currentItem?.errorLog()?.events.last
            MidgarLog.error(
                "Clip of ratingKey=\(clip.item.id) failed: \(player.currentItem?.error?.localizedDescription ?? "unknown"), HTTP \(event?.errorStatusCode ?? 0) \(event?.errorDomain ?? "") \(event?.errorComment ?? "")",
                category: .playback
            )
        default:
            break
        }
    }

    /// Learns the clock from the first reading of a ready stream, reports the progress and loops at the clip's end.
    private func tick(_ seconds: Double) {
        guard !isReleased, seconds.isFinite, player.currentItem?.status == .readyToPlay else { return }
        let start = LibraryClips.streamStart(of: clip)
        if clock == nil {
            clock = start < TranscodeClock.decisiveStart ? .fromStreamStart : TranscodeClock.read(start: start, reading: seconds)
        }
        guard let clock, !isLooping else { return }
        let position = seconds + clock.offset(start: start)
        onProgress?(min(max((position - clip.start) / max(clip.length, 1), 0), 1))
        guard position >= clip.end else { return }
        loop(to: clip.start - clock.offset(start: start))
    }

    /// Back to the scene's first moment, exactly, so a clip that ends where the viewer stopped never shows a frame past it.
    private func loop(to playerSeconds: Double) {
        isLooping = true
        player.seek(to: CMTime(seconds: max(0, playerSeconds), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            MainActor.assumeIsolated { self?.isLooping = false }
        }
    }
}
