import AVKit
import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import MidgarCore
import UIKit

extension TVPlayerCoordinator {
    /// The transport bar, from what a viewer does to the title to what they set once: Rate & Comments, Mark for a Clip, Subtitles,
    /// Audio, Picture (quality, Eye Comfort, Picture First) and More (the show's page, Watch Together, This Show or This Movie, the sleep timer).
    /// A running sleep timer and a group the viewer is in stand in the bar itself. Off and the subtitle travelling with the stream switch at once; another subtitle or audio
    /// track resolves the stream again at the playhead, like choosing it on the detail screen before pressing Play. Image-based
    /// subtitles are listed but disabled. A new quality re-resolves the stream at the playhead so the change is what plays.
    func refreshTrackMenus() {
        guard let session, let stream = session.stream else {
            playerVC.transportBarCustomMenuItems = []
            return
        }
        let sleep = sleepMenu(session)
        let isSleepSet = session.sleepTimer != nil
        let together = TogetherMenu.player(for: request, api: api) { [weak self] in self?.playerVC }
        let isTogether = Together.shared.status != nil
        playerVC.transportBarCustomMenuItems = [
            afterwordMenuItem(),
            isTogether ? together : nil,
            clipMarkMenuItem(),
            subtitlesMenu(session, stream: stream),
            audioMenu(session, stream: stream),
            pictureMenu(for: stream),
            isSleepSet ? sleep : nil,
            moreMenu([showPageAction(), isTogether ? nil : together, titleRulesMenu(session), isSleepSet ? nil : sleep].compactMap { $0 }),
        ].compactMap { $0 }
        refreshPanels()
    }

    /// How the picture looks: the quality the server sends, the light it is shown in, and whether anything stands over it.
    private func pictureMenu(for stream: ResolvedStream) -> UIMenu {
        UIMenu(
            title: String(localized: "Picture", comment: "Player menu: picture settings (framing, zoom, adjustments)"),
            image: UIImage(systemName: "tv"),
            children: [qualityMenu(for: stream), TVEyeComfortMenu.item(), pictureFirstMenuItem()]
        )
    }

    /// What is set once and left alone, behind one button; a single thing keeps its own.
    private func moreMenu(_ elements: [UIMenuElement]) -> UIMenuElement? {
        guard elements.count > 1 else { return elements.first }
        return UIMenu(title: String(localized: "More"), image: UIImage(systemName: "ellipsis"), children: elements)
    }

    private func subtitlesMenu(_ session: PlaybackSession, stream: ResolvedStream) -> UIMenu? {
        let offers = SubtitleMaking.shared.canOffer
        guard !stream.subtitles.isEmpty || offers else { return nil }
        let options = PlaybackTrackMenu.subtitleOptions(stream.subtitles, selectedId: session.selectedSubtitleId)
        let tracks = menu(title: String(localized: "Subtitles"), symbol: "captions.bubble", options: options) { [weak self] id in
            self?.selectStreams(subtitleId: id, audioId: session.selectedAudioStreamId)
        }
        guard offers else { return tracks }
        return tracks.replacingChildren(tracks.children + [UIMenu(options: .displayInline, children: [makeSubtitlesAction()])])
    }

    /// The file's audio tracks when there is a choice, and Boost Quiet Sound under them.
    private func audioMenu(_ session: PlaybackSession, stream: ResolvedStream) -> UIMenu {
        let options = stream.audioTracks.count > 1 ? PlaybackTrackMenu.audioOptions(stream.audioTracks, selectedId: session.selectedAudioStreamId) : []
        let tracks = menu(title: String(localized: "Audio"), symbol: "speaker.wave.2", options: options) { [weak self] id in
            self?.selectStreams(subtitleId: session.selectedSubtitleId, audioId: id)
        }
        let boost = UIAction(title: SoundLiftCopy.title, image: UIImage(systemName: SoundLiftCopy.symbol), state: Preferences.boostsQuietSound ? .on : .off) { [weak self] _ in
            PreferenceSetting.boostQuietSound.setOn(!Preferences.boostsQuietSound)
            self?.refreshTrackMenus()
        }
        return tracks.replacingChildren(tracks.children + [UIMenu(options: .displayInline, children: [boost])])
    }

    /// This Show (or This Movie): how this title skips each kind of stretch, plays on and counts down over Settings, taken
    /// up at once.
    private func titleRulesMenu(_ session: PlaybackSession) -> UIMenu? {
        guard session.titleRulesKey != nil else { return nil }
        return TitleRulesMenu.menu(
            mediaType: request.mediaType,
            rules: session.titleRules,
            presentKinds: Set(session.stream?.segments.map { SkipKind($0.kind) } ?? []),
            change: { [weak self] edit in self?.changeTitleRules(edit) }
        )
    }

    private func changeTitleRules(_ change: (inout TitlePlaybackRules) -> Void) {
        session?.changeTitleRules(change)
        refreshTrackMenus()
    }

    /// The sleep timer: a few lengths of time or the end of what is playing, with the time left in the menu's title, which is
    /// rebuilt whenever that time passes another minute so it never shows a figure that is no longer true.
    private func sleepMenu(_ session: PlaybackSession) -> UIMenu {
        let timer = session.sleepTimer
        let off = UIAction(title: SleepTimer.off, state: timer == nil ? .on : .off) { [weak self] _ in self?.setSleepTimer(nil) }
        let choices = SleepTimerChoice.all.map { choice in
            UIAction(title: choice.title(isEpisode: request.isEpisode), state: timer?.choice == choice ? .on : .off) { [weak self] _ in
                self?.setSleepTimer(choice)
            }
        }
        followSleepTimer(timer)
        return UIMenu(
            title: timer?.menuTitle(isEpisode: request.isEpisode) ?? SleepTimer.title,
            image: UIImage(systemName: timer == nil ? "moon.zzz" : "moon.zzz.fill"),
            children: [off] + choices
        )
    }

    /// Rebuilds the menus when a timed sleep timer's time left reaches the next whole minute down. A rebuild closes a menu that
    /// is open, so while one is it waits until the viewer has left it.
    private func followSleepTimer(_ timer: SleepTimer?) {
        sleepMenuTask?.cancel()
        sleepMenuTask = nil
        guard let remaining = timer?.remaining(), remaining > 0 else { return }
        let untilNextMinute = remaining.truncatingRemainder(dividingBy: 60)
        sleepMenuTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds((untilNextMinute == 0 ? 60 : untilNextMinute) + 0.05))
            while !Task.isCancelled, self?.isViewerInTransportBar == true {
                try? await Task.sleep(for: .seconds(2))
            }
            guard !Task.isCancelled else { return }
            self?.refreshTrackMenus()
        }
    }

    /// Whether one of the transport bar's menus is open: focus is then on one of its rows.
    private var isViewerInTransportBar: Bool {
        UIFocusSystem.focusSystem(for: playerVC.view)?.focusedItem is UICollectionViewCell
    }

    private func setSleepTimer(_ choice: SleepTimerChoice?) {
        session?.setSleepTimer(choice)
        carriedSleepTimer = session?.sleepTimer
        refreshTrackMenus()
    }

    private func menu(
        title: String,
        symbol: String,
        options: [TrackOption],
        select: @escaping @MainActor (Int?) -> Void
    ) -> UIMenu {
        let actions = options.map { option in
            UIAction(
                title: option.title,
                subtitle: option.detail,
                state: option.isSelected ? .on : .off,
                handler: { _ in select(option.id) }
            ).disabling(!option.isEnabled)
        }
        return UIMenu(title: title, image: UIImage(systemName: symbol), children: actions)
    }

    /// The quality the server sends from now on, marked with the one the current route is using.
    private func qualityMenu(for stream: ResolvedStream) -> UIMenu {
        let current = QualityPolicy.current(for: stream.url)
        let actions = Preferences.Quality.allCases.map { quality in
            UIAction(title: quality.title, state: quality == current ? .on : .off) { [weak self] _ in
                self?.setQuality(quality)
            }
        }
        let menu = UIMenu(title: String(localized: "Quality"), image: UIImage(systemName: "4k.tv"), children: actions)
        menu.subtitle = current.title
        return menu
    }

    private func setQuality(_ quality: Preferences.Quality) {
        guard Preferences.streamingQuality != quality else { return }
        Preferences.streamingQuality = quality
        MidgarLog.notice("Streaming quality \(quality.rawValue) ratingKey=\(request.ratingKey)", category: .playback)
        reloadStreamForQuality(quality)
    }

    private func reloadStreamForQuality(_ quality: Preferences.Quality) {
        guard let session else { return }
        Task { [weak self] in
            do {
                try await session.reloadStream()
            } catch {
                guard !Task.isCancelled else { return }
                self?.refreshTrackMenus()
                self?.presentFailure(error.localizedDescription, retry: { [weak self] in self?.reloadStreamForQuality(quality) })
                return
            }
            self?.refreshTrackMenus()
        }
    }

    private func selectStreams(subtitleId: Int?, audioId: Int?) {
        guard let session else { return }
        MidgarLog.notice("Switching streams ratingKey=\(request.ratingKey) audio=\(String(describing: audioId)) subtitle=\(String(describing: subtitleId))", category: .playback)
        Task { [weak self] in
            do {
                try await session.selectStreams(subtitleId: subtitleId, audioStreamId: audioId)
                self?.refreshTrackMenus()
            } catch {
                guard !Task.isCancelled else { return }
                self?.presentFailure(error.localizedDescription, retry: { [weak self] in self?.selectStreams(subtitleId: subtitleId, audioId: audioId) })
            }
        }
    }
}

private extension UIAction {
    func disabling(_ disabled: Bool) -> UIAction {
        if disabled { attributes.insert(.disabled) }
        return self
    }
}
