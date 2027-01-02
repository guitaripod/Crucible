import AVKit
import CrucibleCore
import CrucibleMedia
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// What the deck does and what it reads: the transport, the scrubber, the stream menus, the volume and the speeds.
extension PlayerCoordinator {
    /// Puts the deck over the player's picture and points it at the session.
    func installDeck(on playerVC: AVPlayerViewController) {
        playerVC.loadViewIfNeeded()
        let deck = PlayerDeck()
        self.deck = deck

        deck.onPlayPause = { [weak self] in self?.togglePlayback() }
        deck.onSkipBack = { [weak self] in self?.move(by: -Double(Preferences.skipBackSeconds)) }
        deck.onSkipForward = { [weak self] in self?.move(by: Double(Preferences.skipForwardSeconds)) }
        deck.onSeek = { [weak self] seconds in self?.seek(toItemClock: seconds) }
        deck.onScrubbing = { [weak self] scrubbing, landing in self?.session.viewerScrubbing(scrubbing, landing: landing) }
        deck.onClose = { [weak self] in Haptics.light(); self?.close() }
        deck.onMinimize = { [weak self] in self?.minimize() }
        deck.onSkipShown = { [weak self] in self?.performShownSkip() }
        deck.skipMenuElements = { [weak self] in self?.skipRuleMenu() ?? [] }
        deck.onControl = { [weak self] control in self?.handle(control) }
        deck.onVolume = { [weak self] level in self?.setVolume(level) }
        deck.onMute = { [weak self] in self?.toggleMute() }
        deck.onMore = { [weak self] in self?.playerMenu() ?? UIMenu() }
        deck.onMenu = { [weak self] control in self?.menu(for: control) }

        deck.show(pictureInPictureAvailable: AVPictureInPictureController.isPictureInPictureSupported())
        deck.show(minimize: canMinimize)
        deck.isHidden = true
        playerVC.showsPlaybackControls = true
        startDeck()
        refreshDeck()
    }

    /// The system player's floating skip and More give way once a fold hands the picture to the screen, whose deck carries both;
    /// Picture First keeps the floating skip, its one control over the picture.
    func handControlsToDeck() {
        moreButton?.remove()
        moreButton = nil
        guard surface == nil else { return }
        floatingSkip?.dismiss(animated: false)
        floatingSkip = nil
    }

    /// Follows the picture and the playhead while the player is on screen, and lets go of the deck when it closes.
    func startDeck() {
        deckLink?.invalidate()
        let link = CADisplayLink(target: self, selector: #selector(deckTicked))
        link.preferredFrameRateRange = MidgarFrameRate.drift.range()
        link.add(to: .main, forMode: .common)
        deckLink = link
    }

    /// Stops following the picture without taking the deck away, for a player docked in the bar whose deck is off screen:
    /// nothing it redraws can be seen, and the bar tells the playhead where it is.
    func stopDeckClock() {
        deckLink?.invalidate()
        deckLink = nil
    }

    func stopDeck() {
        deckLink?.invalidate()
        deckLink = nil
        deck?.removeFromSuperview()
        deck = nil
    }

    @objc private func deckTicked() {
        if let surface { return tickSurface(surface) }
        guard let deck, let playerVC, deck.window != nil else { return }
        if deck.isHidden {
            deck.isHidden = false
            playerVC.showsPlaybackControls = false
        }
        deck.place(video: deck.convert(playerVC.videoBounds, from: playerVC.view))
        if abs(itemDuration - deck.content.duration) > 0.5 { refreshDeck() }
        let seconds = session.player?.currentTime().seconds ?? 0
        deck.show(position: seconds.isFinite ? max(0, seconds) : 0, playing: (session.player?.rate ?? 0) > 0)
    }

    /// Everything the deck says about the item: its name, its length, its chapters, the skip it offers and the
    /// settings it shows.
    func refreshDeck() {
        guard let deck, let player = session.player else { return }
        let duration = itemDuration
        let offset = session.streamOffset
        deck.show(PlayerDeck.Content(
            title: request.metadata?.title ?? "",
            subtitle: subtitleLine,
            duration: duration,
            offset: offset,
            chapters: chapterPlaces(duration: duration, offset: offset),
            credits: creditsPlace(duration: duration, offset: offset)
        ))
        MidgarLog.notice("DECK content duration=\(duration) chapters=\(chapterPlaces(duration: duration, offset: offset)) credits=\(String(describing: creditsPlace(duration: duration, offset: offset))) segments=\(session.stream?.segments.count ?? -1) chaptersRaw=\(session.stream?.chapters.count ?? -1)", category: .playback)
        deck.show(controls: Preferences.playerDeckControls)
        deck.show(minimize: canMinimize)
        deck.refreshSkipIntervals()
        deck.show(volume: player.volume, muted: player.isMuted, speed: player.defaultRate, pictureInPicture: isInPiP)
    }

    /// What the deck says under the title: the show and the episode number for an episode, the year and the rating for a
    /// movie, as the item's own card writes them.
    private var subtitleLine: String? {
        guard let metadata = request.metadata else { return nil }
        if let show = metadata.showName {
            return [show, Formatters.episodeCode(metadata.seasonNumber, metadata.episodeNumber)].compactMap { $0 }.joined(separator: " · ")
        }
        let parts = [titleDetail?.year.map(String.init), titleDetail?.contentRating].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The length of what plays, on the player's own clock: a transcode's item runs from where it started encoding.
    private var itemDuration: Double {
        if let item = session.player?.currentItem {
            let seconds = item.duration.seconds
            if seconds.isFinite, seconds > 0 { return seconds }
        }
        return max(request.durationSecs - session.streamOffset, 0)
    }

    private func chapterPlaces(duration: Double, offset: Double) -> [Double] {
        guard duration > 0 else { return [] }
        return ChapterList.playable(session.stream?.chapters ?? []).compactMap { chapter in
            let place = (chapter.startSecs - offset) / duration
            return place > 0.005 && place < 0.995 ? place : nil
        }
    }

    private func creditsPlace(duration: Double, offset: Double) -> Double? {
        guard duration > 0, let credits = session.stream?.segments.first(where: { $0.kind == .credits }) else { return nil }
        let place = (credits.startSecs - offset) / duration
        return place > 0.005 && place < 0.995 ? place : nil
    }

    // MARK: - Transport

    func togglePlayback() {
        guard let player = session.player else { return }
        Haptics.light()
        if player.rate > 0 || player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
            player.pause()
        } else {
            player.play()
        }
    }

    private func move(by seconds: Double) {
        Haptics.light()
        viewerActed()
        session.move(by: seconds, reason: "deck")
    }

    /// The scrubber's place is on the player's clock; the session takes a place on the title's.
    private func seek(toItemClock seconds: Double) {
        viewerActed()
        session.seek(toAbsolute: seconds + session.streamOffset)
    }

    private func setVolume(_ level: Float) {
        Haptics.selection()
        session.player?.volume = min(max(level, 0), 1)
        session.player?.isMuted = level <= 0.001
        refreshDeck()
    }

    private func toggleMute() {
        guard let player = session.player else { return }
        Haptics.light()
        player.isMuted.toggle()
        refreshDeck()
    }

    // MARK: - The second row

    private func handle(_ control: PlayerDeckControl) {
        switch control {
        case .pictureInPicture:
            startPictureInPicture()
        case .eyeComfort:
            Haptics.light()
            EyeComfort.press()
        case .clip:
            openClipStudio()
        case .volume, .subtitles, .audio, .speed, .quality:
            break
        }
        viewerActed()
    }

    /// Each control's own menu, built when it opens so it shows what is playing now.
    func menu(for control: PlayerDeckControl) -> UIMenu? {
        switch control {
        case .subtitles:
            return subtitlesMenu()
        case .audio:
            return audioMenu()
        case .speed:
            return speedMenu()
        case .quality:
            return qualityMenu()
        case .eyeComfort:
            return UIMenu(children: [EyeComfortMenu.section()])
        case .volume, .pictureInPicture, .clip:
            return nil
        }
    }

    /// The file's audio tracks when there is a choice, and Boost Quiet Sound under them.
    func audioMenu() -> UIMenu? {
        guard let stream = session.stream else { return nil }
        let options = stream.audioTracks.count > 1 ? PlaybackTrackMenu.audioOptions(stream.audioTracks, selectedId: session.selectedAudioStreamId) : []
        let tracks = PlayerTrackMenu.menu(title: String(localized: "Audio"), symbol: "speaker.wave.3", options: options) { [weak self] id in
            self?.selectStreams(subtitleId: self?.session.selectedSubtitleId, audioId: id)
        }
        return tracks.replacingChildren(tracks.children + [UIMenu(options: .displayInline, children: [boostQuietSoundAction()])])
    }

    private func boostQuietSoundAction() -> UIAction {
        UIAction(title: SoundLiftCopy.title, image: UIImage(systemName: SoundLiftCopy.symbol), state: Preferences.boostsQuietSound ? .on : .off) { [weak self] _ in
            self?.viewerActed()
            PreferenceSetting.boostQuietSound.setOn(!Preferences.boostsQuietSound)
            self?.moreButton?.refreshMenu()
            self?.refreshDeck()
        }
    }

    private func speedMenu() -> UIMenu {
        let current = session.player?.defaultRate ?? 1
        let actions = session.isTogether ? [UIAction(title: TogetherCopy.oneSpeed, attributes: .disabled) { _ in }] : Self.speeds.map { speed in
            UIAction(title: Self.speedTitle(speed), state: abs(current - speed) < 0.01 ? .on : .off) { [weak self] _ in
                self?.setSpeed(speed)
            }
        }
        return UIMenu(title: String(localized: "Speed"), image: UIImage(systemName: "gauge.with.dots.needle.67percent"), children: actions)
    }

    private func setSpeed(_ speed: Float) {
        guard let player = session.player else { return }
        Haptics.selection()
        viewerActed()
        let wasPlaying = player.rate > 0
        player.defaultRate = speed
        if wasPlaying { player.rate = speed }
        MidgarLog.notice("Playback speed \(speed) ratingKey=\(request.ratingKey)", category: .playback)
        refreshDeck()
    }

    /// The quality the server sends from now on: the stream is resolved again at the playhead, so the change is what plays.
    private func qualityMenu() -> UIMenu {
        let current = QualityPolicy.current(for: session.stream?.url ?? URL(string: "http://localhost")!)
        let actions = Preferences.Quality.allCases.map { quality in
            UIAction(title: quality.title, state: quality == current ? .on : .off) { [weak self] _ in
                self?.setQuality(quality)
            }
        }
        return UIMenu(title: String(localized: "Quality"), image: UIImage(systemName: "4k.tv"), children: actions)
    }

    private func setQuality(_ quality: Preferences.Quality) {
        guard Preferences.streamingQuality != quality else { return }
        Haptics.selection()
        viewerActed()
        Preferences.streamingQuality = quality
        MidgarLog.notice("Streaming quality \(quality.rawValue) ratingKey=\(request.ratingKey)", category: .playback)
        let session = session
        Task { [weak self] in
            do {
                try await session.reloadStream()
            } catch {
                guard !Task.isCancelled else { return }
                self?.showPlaybackError(error.localizedDescription)
            }
            self?.refreshDeck()
        }
    }

    static let speeds: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    private static func speedTitle(_ speed: Float) -> String {
        let value = Double(speed)
        let text = value == value.rounded() ? String(format: "%.0f", value) : String(format: "%.2f", value)
            .replacingOccurrences(of: "0$", with: "")
        return "\(text)×"
    }

    // MARK: - The controls' own sheet

    /// Opens the sheet that chooses the second row and the skip distances, and applies what it changes at once.
    func customizeControls(from host: UIViewController) {
        let sheet = PlayerControlsSheet()
        sheet.onChanged = { [weak self] in
            guard let self else { return }
            refreshDeck()
            deck?.show(controls: Preferences.playerDeckControls)
        }
        let navigation = UINavigationController(rootViewController: sheet)
        navigation.modalPresentationStyle = .pageSheet
        if let presentation = navigation.sheetPresentationController {
            presentation.detents = [.large()]
            presentation.prefersGrabberVisible = true
        }
        host.present(navigation, animated: true)
    }
}
