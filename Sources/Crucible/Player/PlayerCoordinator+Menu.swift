import AVKit
import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import MidgarCore
@preconcurrency import UIKit

/// The player's menu: the button the phone and the deck's More open, and the rows inside it — the sleep timer, the
/// tracks, the quality, the chapters and the sheet that chooses the deck's controls.
extension PlayerCoordinator {
    func installMoreButton(on playerVC: AVPlayerViewController) {
        playerVC.loadViewIfNeeded()
        guard let host = playerVC.contentOverlayView else { return }
        let button = PlayerMoreButton { [weak self] in self?.playerMenu() ?? UIMenu() }
        button.install(in: host, listeningOn: playerVC.view)
        moreButton = button
    }

    /// Everything the player offers besides the transport; `customizing` adds the sheet that chooses the deck's controls, which
    /// Picture First has none of.
    func playerMenu(customizing: Bool = true) -> UIMenu {
        var children: [UIMenuElement] = trackMenus()
        if let speed = menu(for: .speed) { children.append(speed) }
        if let quality = menu(for: .quality) { children.append(quality) }
        if let rules = titleRulesMenu() { children.append(rules) }
        if pictureInPictureLayer() != nil, !isInPiP {
            children.append(UIAction(title: PlayerDeckControl.pictureInPicture.title, image: UIImage(systemName: "pip.enter")) { [weak self] _ in
                self?.startPictureInPicture()
            })
        }
        children.append(PlayerSleepMenu.menu(timer: session.sleepTimer, isEpisode: request.isEpisode) { [weak self] choice in
            self?.setSleepTimer(choice)
        })
        if let chapters = session.stream?.chapters, !chapters.isEmpty {
            let current = session.absolutePosition.flatMap { ChapterList.current(chapters, at: $0) }
            children.append(UIMenu(title: ChapterList.title, image: UIImage(systemName: "list.bullet.rectangle"), children: chapters.map { chapter in
                UIAction(title: ChapterList.menuTitle(chapter), state: chapter == current ? .on : .off) { [weak self] _ in
                    self?.viewerActed()
                    self?.session.seek(toAbsolute: chapter.startSecs)
                }
            }))
        }
        if session.stream != nil {
            children.append(UIAction(title: StreamInfo.title, image: UIImage(systemName: "info.circle")) { [weak self] _ in
                self?.showStreamInfo()
            })
        }
        guard customizing else { return UIMenu(children: children) }
        children.append(UIAction(title: PictureFirst.enter, image: UIImage(systemName: "arrow.up.left.and.arrow.down.right")) { [weak self] _ in
            self?.setPictureFirst(true)
        })
        children.append(UIAction(
            title: String(localized: "Customize controls", comment: "Player menu row that opens the sheet choosing the deck's controls"),
            image: UIImage(systemName: "slider.horizontal.3")
        ) { [weak self] _ in
            guard let self, let host = playerVC else { return }
            customizeControls(from: host)
        })
        return UIMenu(children: children)
    }

    /// This Show (or This Movie): how this title skips each kind of stretch, plays on and counts down over Settings, taken
    /// up at once.
    private func titleRulesMenu() -> UIMenu? {
        guard session.titleRulesKey != nil else { return nil }
        return TitleRulesMenu.menu(
            mediaType: request.mediaType,
            rules: session.titleRules,
            presentKinds: Set(session.stream?.segments.map { SkipKind($0.kind) } ?? []),
            change: { [weak self] edit in self?.changeTitleRules(edit) }
        )
    }

    /// The skip button's long press: how this show or movie skips the stretch the button offers, under the title's name.
    func skipRuleMenu() -> [UIMenuElement] {
        guard session.titleRulesKey != nil, let kind = shownSkip?.kind,
              let rule = TitleRule.all(for: session.titleRules, isShow: request.isEpisode, present: [kind]).first(where: { $0.id == .skip(kind) }) else { return [] }
        let name = request.isEpisode ? request.metadata?.showName : request.metadata?.title
        let heading = [name, rule.title].compactMap { $0 }.joined(separator: " · ")
        return [UIMenu(title: heading, options: .displayInline, children: TitleRulesMenu.actions(for: rule) { [weak self] edit in self?.changeTitleRules(edit) })]
    }

    private func changeTitleRules(_ change: (inout TitlePlaybackRules) -> Void) {
        viewerActed()
        session.changeTitleRules(change)
        moreButton?.refreshMenu()
    }

    /// Subtitles and Audio for the streams the server lists. Showing or hiding the subtitle already in the stream is instant;
    /// another language or audio track resolves the stream again at the playhead.
    private func trackMenus() -> [UIMenuElement] {
        guard let stream = session.stream else { return [] }
        var menus: [UIMenuElement] = []
        if !stream.subtitles.isEmpty {
            let options = PlaybackTrackMenu.subtitleOptions(stream.subtitles, selectedId: session.selectedSubtitleId)
            menus.append(PlayerTrackMenu.menu(title: String(localized: "Subtitles"), symbol: "captions.bubble", options: options) { [weak self] id in
                self?.selectStreams(subtitleId: id, audioId: self?.session.selectedAudioStreamId)
            })
        }
        if stream.audioTracks.count > 1 {
            let options = PlaybackTrackMenu.audioOptions(stream.audioTracks, selectedId: session.selectedAudioStreamId)
            menus.append(PlayerTrackMenu.menu(title: String(localized: "Audio"), symbol: "speaker.wave.2", options: options) { [weak self] id in
                self?.selectStreams(subtitleId: self?.session.selectedSubtitleId, audioId: id)
            })
        }
        return menus
    }

    func selectStreams(subtitleId: Int?, audioId: Int?) {
        viewerActed()
        MidgarLog.notice("Switching streams ratingKey=\(request.ratingKey) audio=\(String(describing: audioId)) subtitle=\(String(describing: subtitleId))", category: .playback)
        let session = session
        Task { [weak self] in
            do {
                try await session.selectStreams(subtitleId: subtitleId, audioStreamId: audioId)
            } catch {
                guard !Task.isCancelled else { return }
                self?.showPlaybackError(error.localizedDescription)
            }
            self?.moreButton?.refreshMenu()
            self?.refreshDeck()
        }
    }

    private func showStreamInfo() {
        guard let stream = session.stream, let playerVC else { return }
        let lines = StreamInfo.lines(
            stream: stream,
            route: HomeServerRoute.classify(stream.url),
            quality: QualityPolicy.current(for: stream.url),
            audioId: session.selectedAudioStreamId,
            subtitleId: session.selectedSubtitleId
        )
        let message = lines.map { "\($0.label): \($0.value)" }.joined(separator: "\n")
        let alert = UIAlertController(title: StreamInfo.title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        playerVC.present(alert, animated: true)
    }
}
