import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import MidgarCore
import UIKit

extension PlayerCoordinator {
    /// The Subtitles menu: every track the server lists, then Make Subtitles in the device's language from the paired
    /// Crucible Server, which says what it is doing while it works. Nil when there is nothing to list or offer.
    func subtitlesMenu() -> UIMenu? {
        guard let stream = session.stream else { return nil }
        let offers = SubtitleMaking.shared.canOffer
        guard !stream.subtitles.isEmpty || offers else { return nil }
        let options = PlaybackTrackMenu.subtitleOptions(stream.subtitles, selectedId: session.selectedSubtitleId)
        let tracks = PlayerTrackMenu.menu(title: String(localized: "Subtitles"), symbol: "captions.bubble", options: options) { [weak self] id in
            self?.selectStreams(subtitleId: id, audioId: self?.session.selectedAudioStreamId)
        }
        guard offers else { return tracks }
        return tracks.replacingChildren(tracks.children + [UIMenu(options: .displayInline, children: [makeSubtitlesAction()])])
    }

    private func makeSubtitlesAction() -> UIAction {
        let ratingKey = request.ratingKey
        if let step = SubtitleMaking.shared.step(of: ratingKey) {
            return UIAction(title: SubtitleMakingCopy.making, subtitle: SubtitleMakingCopy.menuDetail(step), image: UIImage(systemName: "hourglass"), attributes: .disabled) { _ in }
        }
        return UIAction(title: SubtitleMakingCopy.offer, subtitle: SubtitleMakingCopy.offerDetail, image: UIImage(systemName: "captions.bubble.fill")) { [weak self] _ in
            self?.viewerActed()
            SubtitleMaking.shared.start(ratingKey: ratingKey)
        }
    }

    /// Shows how the making of this title's subtitles goes, whichever player asked for them, and turns them on once Plex
    /// lists them.
    func followSubtitleMaking() {
        let watch = subtitleMaking.watch ?? SubtitleMakingWatch(
            ratingKey: { [weak self] in self?.request.ratingKey },
            onChange: { [weak self] change in self?.subtitlesChanged(change) }
        )
        subtitleMaking.watch = watch
        watch.titleChanged()
    }

    private func subtitlesChanged(_ change: SubtitleMakingWatch.Change) {
        guard !isFinishing else { return }
        switch change {
        case .show(let status): showSubtitleStatus(status)
        case .turnOn(let id): turnOnMadeSubtitles(id)
        case .clear:
            subtitleMaking.card?.dismiss(animated: false)
            subtitleMaking.card = nil
        }
    }

    private func turnOnMadeSubtitles(_ id: Int) {
        let session = session
        Task { [weak self] in
            var status = SubtitleMakingStatus.ready
            do {
                try await session.selectStreams(subtitleId: id, audioStreamId: session.selectedAudioStreamId)
            } catch {
                guard !Task.isCancelled else { return }
                status = .failed(error.localizedDescription)
            }
            guard let self, session === self.session, !isFinishing else { return }
            showSubtitleStatus(status)
        }
    }

    /// The menus are rebuilt when the making starts and ends; the steps between are read as a menu opens, so an open one is
    /// left alone.
    private func showSubtitleStatus(_ status: SubtitleMakingStatus) {
        if status == .working(.asking) || !status.isWorking {
            moreButton?.refreshMenu()
            refreshDeck()
        }
        if case .failed(let message) = status, isDocked || isInPiP { return alertSubtitleFailure(message) }
        guard let overlay = playerVC?.contentOverlayView else { return }
        let card = subtitleMaking.card.flatMap { $0.superview == overlay ? $0 : nil }
            ?? SubtitleMakingCard.install(in: overlay, within: PlayerRoom.of(overlay).underButtons)
        subtitleMaking.card = card
        card.show(status)
    }

    /// With the picture docked or in the corner there is no player to show a card in.
    private func alertSubtitleFailure(_ message: String) {
        let alert = UIAlertController(title: SubtitleMakingCopy.failedTitle, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        let host = isDocked ? dock?.presentationHost : (playerVC ?? presentingVC)
        host?.present(alert, animated: true)
    }
}

/// The player's watch over the subtitles being made for its title, and the card that shows it.
@MainActor
struct SubtitleMakingViews {
    var watch: SubtitleMakingWatch?
    var card: SubtitleMakingCard?
}
