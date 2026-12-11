import AVFoundation
import CrucibleCore
import Foundation
import MidgarCore

/// Reports the playhead to the server's timeline: the player's state every ten seconds (and whenever the
/// periodic observer fires on a seek or a new item), `playing`/`paused` on every state change and `stopped`
/// when it is stopped. One reporter serves a whole session; a change
/// of stream only changes the offset of its `PlayheadTracker`, which also decides what position is
/// true: a report never reads the player's clock directly, so a clock that lost its place cannot
/// write the start of the stream over the server's record. Every report the server accepts is
/// noted in the `PlaybackResumeStore`. Every report is held under the server's completion point until the viewer finished
/// the item by Crucible's rule (`CompletionReporting`), so the server never marks an episode watched minutes before its end.
///
/// Reports leave one at a time, in the order they were made: the observers fire from two places (the
/// periodic tick and the player's state) and a request takes as long as the network takes, so a report made
/// before the stop could otherwise land after it and put a finished item back where it was ten seconds
/// earlier. Once the reporter is stopped nothing else is sent: the queued tick that was on its way out is
/// dropped, and only `stopped` follows it.
@MainActor
package final class PlaybackReporter {
    private let api: APIClient
    private let ratingKey: String
    private let durationMs: Int
    private let tracker: PlayheadTracker
    private let resumeStore: PlaybackResumeStore
    private let server: String
    private weak var player: AVPlayer?
    private var timeObserverToken: Any?
    private var statusObservation: NSKeyValueObservation?
    /// The tail of the report chain: every report awaits the one before it.
    private var pending: Task<Void, Never>?
    private var isStopped = false
    /// Where the item's credits begin, once the stream's markers are known: the closing credits finish the item by
    /// Crucible's rule, the first credits are where the server would finish it.
    package struct Credits: Sendable {
        package var closing: Double?
        package var first: Double?

        package init(closing: Double?, first: Double?) {
            self.closing = closing
            self.first = first
        }
    }

    package var credits = Credits(closing: nil, first: nil)
    /// Whether reports are held back while the player that came back from an absence asks the server what happened meanwhile.
    private var isHolding = false

    package init(
        api: APIClient,
        ratingKey: String,
        durationMs: Int,
        player: AVPlayer,
        tracker: PlayheadTracker,
        resumeStore: PlaybackResumeStore,
        server: String
    ) {
        self.api = api
        self.ratingKey = ratingKey
        self.durationMs = durationMs
        self.player = player
        self.tracker = tracker
        self.resumeStore = resumeStore
        self.server = server
        setupObservers()
    }

    /// Reports Crucible's value moment, the first film or episode of the viewer's own library that started to play; the demo's
    /// fictional library does not count. MidgarSignals sends it once per install and ignores every later call.
    private static func noteFirstPlay() {
        guard !DemoMode.shared.isActive else { return }
        MidgarSignals.noteValue()
    }

    private func setupObservers() {
        guard let player else { return }

        timeObserverToken = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: PlaybackTiming.timelineInterval, preferredTimescale: 1),
            queue: .main
        ) { [weak self, weak player] time in
            let isReady = player?.currentItem?.status == .readyToPlay
            let state = player?.timeControlStatus == .paused ? "paused" : "playing"
            Task { @MainActor [weak self] in
                guard let self, let position = self.tracker.position(playerSeconds: time.seconds, isReady: isReady) else { return }
                self.enqueue(state: state, position: position)
            }
        }

        statusObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] observedPlayer, _ in
            let isReady = observedPlayer.currentItem?.status == .readyToPlay
            let state: String
            switch observedPlayer.timeControlStatus {
            case .playing: state = "playing"
            case .paused: state = "paused"
            default: return
            }
            let seconds = observedPlayer.currentTime().seconds
            Task { @MainActor [weak self] in
                guard let self, let position = self.tracker.position(playerSeconds: seconds, isReady: isReady) else { return }
                self.enqueue(state: state, position: position)
                if state == "playing" { Self.noteFirstPlay() }
            }
        }
    }

    /// Puts a report at the end of the chain, so it leaves after every report made before it.
    private func enqueue(state: String, position: Double) {
        guard !isStopped, !isHolding else { return }
        let previous = pending
        let position = placed(position)
        let api = api
        let ratingKey = ratingKey
        let durationMs = durationMs
        let resumeStore = resumeStore
        let server = server
        pending = Task { [weak self] in
            await previous?.value
            guard let self, !self.isStopped else { return }
            await Self.report(
                api: api, ratingKey: ratingKey, state: state, position: position,
                durationMs: durationMs, resumeStore: resumeStore, server: server
            )
        }
    }

    private static func report(
        api: APIClient,
        ratingKey: String,
        state: String,
        position: Double,
        durationMs: Int,
        resumeStore: PlaybackResumeStore,
        server: String
    ) async {
        do {
            try await api.requestConfirmed(.timeline(ratingKey: ratingKey, state: state, timeMs: Int(position * 1000), durationMs: durationMs))
            resumeStore.recordReport(server: server, ratingKey: ratingKey, positionSecs: position)
            if state == "stopped" {
                MidgarLog.notice("Reported the stop of \(ratingKey) at \(Int(position)) s", category: .playback)
            }
        } catch {
            MidgarLog.error("Timeline report (\(state)) failed for \(ratingKey) at \(Int(position)) s: \(error.localizedDescription)", category: .playback)
        }
    }

    /// Reports `state` ("paused", for instance) right away, at `positionSecs` or else at the tracked position. It still leaves
    /// after every report queued before it: a report made for a player that has since moved (the pause taken on the way back to
    /// the foreground, say) must not land after the one that carries the new position and put the server behind it.
    package func send(state: String, positionSecs: Double? = nil) async {
        guard !isStopped, let tracked = positionSecs ?? currentPosition() else { return }
        let position = placed(tracked)
        await pending?.value
        guard !isStopped else { return }
        await Self.report(
            api: api, ratingKey: ratingKey, state: state, position: position,
            durationMs: durationMs, resumeStore: resumeStore, server: server
        )
    }

    /// Drops every report the player's own observers make until `releaseReports`: a player back from an absence reads a place the
    /// server may have moved past, and the pause and rebuild it goes through would otherwise tell the server that place first.
    package func holdReports() {
        isHolding = true
    }

    package func releaseReports() {
        isHolding = false
    }

    /// Ends reporting without a stop: the item was finished elsewhere while this player was away, and any position it sent would
    /// put a stale place back on a watched item.
    package func abandon() {
        guard !isStopped else { return }
        isStopped = true
        isHolding = false
        if let token = timeObserverToken, let player {
            player.removeTimeObserver(token)
        }
        timeObserverToken = nil
        statusObservation = nil
        pending?.cancel()
        pending = nil
    }

    /// The place a report carries for `position`: the position itself once the viewer finished the item, else held under
    /// the server's completion point.
    private func placed(_ position: Double) -> Double {
        let duration = Double(durationMs) / 1000
        if WatchedRule.isFinished(positionSecs: position, durationSecs: duration, creditsStartSecs: credits.closing) { return position }
        return CompletionReporting.capped(position, durationSecs: duration, creditsStartSecs: credits.first)
    }

    private func currentPosition() -> Double? {
        tracker.position(playerSeconds: player?.currentTime().seconds, isReady: player?.currentItem?.status == .readyToPlay)
    }

    /// Ends reporting: drops every queued report except the stop, which goes out after them so nothing
    /// already sent can be overtaken by a stale one.
    package func stop(positionSecs: Double? = nil) async {
        guard !isStopped else { return }
        isStopped = true
        if let token = timeObserverToken, let player {
            player.removeTimeObserver(token)
        }
        timeObserverToken = nil
        statusObservation = nil
        await pending?.value
        pending = nil
        guard let tracked = positionSecs ?? currentPosition() else { return }
        let position = placed(tracked)
        await Self.report(
            api: api, ratingKey: ratingKey, state: "stopped", position: position,
            durationMs: durationMs, resumeStore: resumeStore, server: server
        )
    }
}
