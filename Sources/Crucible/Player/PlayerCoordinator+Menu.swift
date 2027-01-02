import AVKit
import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import MidgarCore
@preconcurrency import UIKit

/// The player's menu: the button the phone and the deck's More open, and the rows inside it — the sleep timer, the
/// tracks, the quality, the chapters and the sheet that chooses the deck's controls.
extension PlayerCoordinator {
    /// Keeps the deck's Eye Comfort button and the player's menu on the light that is on, wherever it was changed from.
    func followEyeComfort() {
        eyeComfortWatch = EyeComfortWatch { [weak self] in
            self?.deck?.showEyeComfort()
            self?.moreButton?.refreshMenu()
        }
    }

    /// Shows what the group says over the picture, and keeps the player's menu on who is in it.
    func followTogether(on playerVC: AVPlayerViewController) {
        offerSpeeds(on: playerVC)
        togetherWatch = TogetherWatch { [weak self, weak playerVC] _ in
            self?.moreButton?.refreshMenu()
            self?.refreshDeck()
            playerVC.map { self?.offerSpeeds(on: $0) }
        }
        playerVC.loadViewIfNeeded()
        guard let host = playerVC.contentOverlayView else { return }
        togetherCard = TogetherCard.install(in: host, within: PlayerRoom.of(host).underButtons)
    }

    /// The system player's own speed menu, which a group does without.
    private func offerSpeeds(on playerVC: AVPlayerViewController) {
        playerVC.speeds = session.isTogether ? [] : AVPlaybackSpeed.systemDefaultSpeeds
    }

    func installMoreButton(on playerVC: AVPlayerViewController) {
        playerVC.loadViewIfNeeded()
        guard let host = playerVC.contentOverlayView else { return }
        let button = PlayerMoreButton(
            onClip: { [weak self] in self?.openClipStudio() }, isPaused: { [weak self] in self?.session.player?.timeControlStatus == .paused }
        ) { [weak self] in self?.playerMenu() ?? UIMenu() }
        button.install(in: host, listeningOn: playerVC.view)
        moreButton = button
    }

    /// What the menu bar's Watch Together does here: starts a group, or leaves the one this device is in. Nil where neither can be.
    var togetherTitle: String? {
        if Together.shared.status != nil { return TogetherCopy.leave }
        return Together.canStart(request) ? TogetherCopy.title : nil
    }

    func toggleTogether() {
        guard Together.shared.status == nil else { return Together.shared.leave() }
        Together.shared.beginHere(request.metadata, api: api) { [weak self] in TogetherMenu.alert($0, over: self?.alertHost) }
    }

    /// Everything the player offers besides the transport; `customizing` adds the sheet that chooses the deck's controls, which
    /// Picture First has none of.
    func playerMenu(customizing: Bool = true) -> UIMenu {
        var children: [UIMenuElement] = [
            Self.row([clipMenuItem(), afterwordMenuItem(), TogetherMenu.player(for: request, api: api) { [weak self] in self?.alertHost }]),
            EyeComfortMenu.section { [weak self] in self?.viewerActed() },
        ]
        children += trackMenus()
        if let speed = menu(for: .speed) { children.append(speed) }
        if let quality = menu(for: .quality) { children.append(quality) }
        if let rules = titleRulesMenu() { children.append(rules) }
        if canFloatPicture {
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
        let info = session.stream.map { _ in
            UIAction(title: TitleInfo.title, image: UIImage(systemName: "info.circle")) { [weak self] _ in self?.showTitleInfo() }
        }
        guard customizing else { return UIMenu(children: children + [info].compactMap { $0 }) }
        let pictureFirst = UIAction(title: PictureFirst.enter, image: UIImage(systemName: "arrow.up.left.and.arrow.down.right")) { [weak self] _ in
            self?.setPictureFirst(true)
        }
        let customize = UIAction(
            title: String(localized: "Controls", comment: "Small player menu button that opens the sheet choosing the deck's controls. On Linux, the Settings category about keys and mouse"),
            image: UIImage(systemName: "slider.horizontal.3")
        ) { [weak self] _ in
            guard let self, let host = playerVC else { return }
            customizeControls(from: host)
        }
        return UIMenu(children: children + [Self.row([info, pictureFirst, customize])])
    }

    /// Up to three entries side by side, so the whole menu fits a phone. A single one keeps its line, and so does one that opens further.
    private static func row(_ entries: [UIMenuElement?]) -> UIMenu {
        let entries = entries.compactMap { $0 }
        let beside = UIMenu(options: .displayInline, children: entries.filter { $0 is UIAction })
        if beside.children.count > 1 { beside.preferredElementSize = .medium }
        return UIMenu(options: .displayInline, children: [beside] + entries.filter { !($0 is UIAction) })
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

    /// Subtitles and Audio for the streams the server lists, with Make Subtitles from Crucible Server. Showing or hiding the subtitle already in the stream is instant;
    /// another language or audio track resolves the stream again at the playhead.
    private func trackMenus() -> [UIMenuElement] {
        guard session.stream != nil else { return [] }
        return [subtitlesMenu(), audioMenu()].compactMap { $0 }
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

    private func showTitleInfo() {
        guard let stream = session.stream else { return }
        let sections = TitleInfo.sections(
            stream: stream,
            route: HomeServerRoute.classify(stream.url),
            quality: QualityPolicy.current(for: stream.url),
            audioId: session.selectedAudioStreamId,
            subtitleId: session.selectedSubtitleId,
            detail: titleDetail,
            durationSecs: request.durationSecs
        )
        alertHost?.present(TitleInfoViewController(sections: sections, from: moreButton?.anchor), animated: true)
    }
}
