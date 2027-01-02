import AVFoundation
import CrucibleCore
import Foundation
import MidgarCore

/// A session that plays a file the engine has open (`OriginalFile`). The engine's player is the session's player, so everything that
/// reads its clock, plays, pauses or seeks works as on a file the system opens itself; what differs is here: how it is opened, started
/// and given back, and that its sound, its subtitles and its failures are the engine's.
extension PlaybackSession {
    /// How long a player the engine is done with may keep its last frame before the file is closed all the same.
    private static let partingLimit: Duration = .seconds(30)
    /// How long the clock of an item that has just been put in the player is not believed.
    private static let settleLimit: Duration = .seconds(20)
    /// How near its place a new item's clock must read to be believed.
    private static let settledWithin = 3.0

    /// What this session may ask the server for: a file for the engine only while the engine can take it.
    var capabilities: PlaybackCapabilities {
        let canOpen = player == nil ? takesOriginalFiles && !request.isOnChannel : takesOriginalFiles && original != nil
        return canOpen ? .current : .current.withoutOriginalFiles
    }

    /// Whether the stream is one the engine has open.
    package var playsOriginalFile: Bool { original != nil }

    /// Where the surface draws the subtitles this device reads out of the file itself. Called with what belongs on the picture each time
    /// that changes.
    package var drawSubtitles: (@MainActor ([DrawnSubtitle]) -> Void)? {
        get { subtitleFeed.draw }
        set { subtitleFeed.draw = newValue }
    }

    /// The picture went into a window of the system's, where the app cannot draw over it, or came back.
    package func pictureLeft(_ isAway: Bool) {
        isPictureInWindow = isAway
        subtitleFeed.isHeld = isAway
        original?.screen = screen
    }

    private var screen: PictureScreen {
        if isPictureInWindow { return .window }
        return player?.isExternalPlaybackActive == true ? .other : .app
    }

    /// Opens `found` with the engine, once: a Play pressed while it is being opened ahead joins that. A file the engine does not take
    /// goes to the server's converter instead, and is not tried again while the app runs.
    func open(_ found: ResolvedStream) async throws -> ResolvedStream {
        let task = opening ?? Task { try await self.openOriginal(found) }
        opening = task
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private func openOriginal(_ found: ResolvedStream) async throws -> ResolvedStream {
        defer { opening = nil }
        let began = ContinuousClock.now
        do {
            guard let open = OriginalFileOpener.open else { throw OriginalFileFailure(message: "no engine", isTheFile: false) }
            let opened = try await open(OriginalFileRequest(stream: found, start: request.resumePosition, in: await api.addresses, download: request.offline))
            guard !isStopped, !Task.isCancelled else {
                opened.close(resetsDisplay: !Self.isAnyPlaying)
                throw CancellationError()
            }
            original = opened
            MidgarLog.notice("Opened here ratingKey=\(request.ratingKey) in \(Int((began.duration(to: .now).seconds * 1000).rounded())) ms", category: .playback)
            return found
        } catch {
            guard !isStopped, !Task.isCancelled, !(error is CancellationError) else { throw CancellationError() }
            giveUpEngine(on: found, because: error)
            stream = nil
            request = request.withoutDownload
            return try await resolve()
        }
    }

    /// Opens the prepared file before the viewer presses Play. Not on an Apple TV, where the television would change its picture mode
    /// over the screen the viewer is still reading.
    func openAhead(_ found: ResolvedStream) {
        #if !os(tvOS)
        guard original == nil, opening == nil else { return }
        Task { [weak self] in
            _ = try? await self?.open(found)
            PlaybackAudio.shared.settle()
        }
        #endif
    }

    private func giveUpEngine(on stream: ResolvedStream, because error: any Error) {
        let failure = error as? OriginalFileFailure
        takesOriginalFiles = false
        if failure?.isTheFile != false, let key = stream.media?.Part?.first?.key { OriginalFiles.refuse(key) }
        MidgarLog.error("Could not be opened here ratingKey=\(request.ratingKey): \(failure?.message ?? error.localizedDescription)", category: .playback)
    }

    /// Takes the open file on as the one this session plays.
    func follow(_ original: any OriginalFile) {
        original.tell = { [weak self] event in self?.handle(event) }
        original.screen = screen
        subtitleFeed.screenChanged = { [weak self] in
            guard let self else { return }
            self.original?.screen = screen
        }
        subtitleFeed.start(on: original.player) { [weak original] in original?.subtitles(at: $0) ?? DrawnSubtitles(shown: [], span: 0..<0) }
    }

    private func handle(_ event: OriginalFileEvent) {
        guard !isStopped, original != nil else { return }
        switch event {
        case .itemChanged:
            takeOriginalItem()
        case .subtitlesChanged:
            subtitleFeed.refresh()
        case .subtitleAsked(let id):
            MidgarLog.notice("The system's subtitle menu asks for \(id.map(String.init) ?? "none") ratingKey=\(request.ratingKey)", category: .playback)
            guard id != selectedSubtitleId, chooseInOriginal(StreamChoice(subtitleId: id, audioStreamId: selectedAudioStreamId)) else { return }
            subtitlesTurnedOff = id == nil
            rememberLanguagesForShow()
        case .ended:
            originalEnded()
        case .failed(let failure):
            if let stream { giveUpEngine(on: stream, because: failure) }
            handleFailure(failure.message)
        }
    }

    /// The engine put another item in the player. Until its clock reads where the viewer is, the viewer counts as being where they were.
    private func takeOriginalItem() {
        guard let item = player?.currentItem else { return }
        configureItem?(item)
        watchCurrentItem()
        settleOriginal(at: bestKnownPosition)
    }

    /// Holds the viewer's place at `place` until the item in the player has got there.
    private func settleOriginal(at place: Double) {
        settleTask?.cancel()
        tracker.beginSeek(to: place)
        settleTask = Task { [weak self] in
            let deadline = ContinuousClock.now.advanced(by: Self.settleLimit)
            while ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled, let self, !isStopped else { return }
                guard seekChase.inFlight == nil else { return }
                if isItemReady, let reading = player?.currentTime().seconds, abs(reading - place) < Self.settledWithin { break }
            }
            guard let self, !Task.isCancelled else { return }
            tracker.endSeek()
            subtitleFeed.refresh()
        }
    }

    /// Switches the sound and the subtitle in the open file itself, which asks nothing of the server. Returns false when there is no such
    /// file, or the engine does not find a track in it, which the server's converter then has to give.
    func chooseInOriginal(_ choice: StreamChoice) -> Bool {
        guard let original, let stream, stream.isOriginal else { return false }
        let playing = PlaybackTrackMenu.playingAudioId(stream.audioTracks, selectedId: selectedAudioStreamId)
        let wanted = PlaybackTrackMenu.playingAudioId(stream.audioTracks, selectedId: choice.audioStreamId)
        guard original.choose(subtitle: choice.subtitleId), wanted == playing || wanted.map(original.choose(sound:)) == true else {
            takesOriginalFiles = false
            MidgarLog.notice("A track is not in the open file ratingKey=\(request.ratingKey); the server converts it", category: .playback)
            return false
        }
        self.stream = stream.playing(audio: choice.audioStreamId, subtitle: choice.subtitleId)
        selectedSubtitleId = choice.subtitleId
        selectedAudioStreamId = choice.audioStreamId
        if wanted != playing { settleOriginal(at: bestKnownPosition) }
        rememberLanguagesForShow()
        rememberSelectionOnServer()
        subtitleFeed.refresh()
        emit(.tracksChanged)
        return true
    }

    /// Puts `resolved`, the same title from another address or in another version, in the player the engine has. False when the engine
    /// cannot, and the title goes on through the converter.
    func reopenOriginal(_ resolved: ResolvedStream, at position: Double, autoplay: Bool) async -> Bool {
        guard let original else { return false }
        do {
            tracker.beginSeek(to: position)
            try await original.reopen(OriginalFileRequest(stream: resolved, start: position, in: await api.addresses, download: request.offline))
            guard !isStopped else { return true }
            if autoplay { original.play() }
            return true
        } catch {
            tracker.endSeek()
            guard !isStopped, !(error is CancellationError) else { return true }
            giveUpEngine(on: resolved, because: error)
            return false
        }
    }

    /// Gives the file back and leaves its player empty, for a stream the system plays by itself from here on.
    func leaveOriginal() {
        guard let original else { return }
        self.original = nil
        endFollowing(original)
        original.close(resetsDisplay: false)
        if isRecovering { finishRecovery() }
    }

    /// Gives the file back at the end of the session. A player that keeps its last frame is emptied by its surface, and only then is the
    /// file closed. The television keeps its picture mode while anything else plays.
    func closeOriginal(keepsLastFrame: Bool) {
        guard let original else { return }
        self.original = nil
        endFollowing(original)
        guard keepsLastFrame else { return original.close(resetsDisplay: !Self.isAnyPlaying) }
        Task {
            let deadline = ContinuousClock.now.advanced(by: Self.partingLimit)
            while original.player.currentItem != nil, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(200))
            }
            original.close(resetsDisplay: !Self.isAnyPlaying)
        }
    }

    private func endFollowing(_ original: any OriginalFile) {
        settleTask?.cancel()
        settleTask = nil
        original.tell = nil
        subtitleFeed.stop()
    }
}
