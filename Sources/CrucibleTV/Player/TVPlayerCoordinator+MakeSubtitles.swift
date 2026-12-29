import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import MidgarCore
import UIKit

extension TVPlayerCoordinator {
    /// Make Subtitles in the TV's language from the paired Crucible Server, or what it is doing while it works.
    func makeSubtitlesAction() -> UIAction {
        let ratingKey = request.ratingKey
        if let step = SubtitleMaking.shared.step(of: ratingKey) {
            return UIAction(title: SubtitleMakingCopy.making, subtitle: SubtitleMakingCopy.detail(step.stage), image: UIImage(systemName: "hourglass"), attributes: .disabled) { _ in }
        }
        return UIAction(title: SubtitleMakingCopy.offer, subtitle: SubtitleMakingCopy.offerDetail, image: UIImage(systemName: "captions.bubble.fill")) { [weak self] _ in
            self?.viewerActed()
            SubtitleMaking.shared.start(ratingKey: ratingKey)
        }
    }

    /// Shows how the making of this title's subtitles goes, whichever player asked for them, and turns them on once Plex
    /// lists them.
    func followSubtitleMaking() {
        let watch = subtitleWatch ?? SubtitleMakingWatch(
            ratingKey: { [weak self] in self?.request.ratingKey },
            onChange: { [weak self] change in self?.subtitlesChanged(change) }
        )
        subtitleWatch = watch
        watch.titleChanged()
    }

    func dropSubtitleCard() {
        subtitleCard?.dismiss(animated: false)
        subtitleCard = nil
        subtitleMenuStep = nil
    }

    private func subtitlesChanged(_ change: SubtitleMakingWatch.Change) {
        guard !isFinishing, session != nil else { return }
        switch change {
        case .show(let status): showSubtitleStatus(status)
        case .turnOn(let id): turnOnMadeSubtitles(id)
        case .clear: dropSubtitleCard()
        }
    }

    private func turnOnMadeSubtitles(_ id: Int) {
        guard let session else { return }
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

    private func showSubtitleStatus(_ status: SubtitleMakingStatus) {
        refreshSubtitleMenu(for: status)
        if case .failed(let message) = status, isInCorner { return alertSubtitleFailure(message) }
        guard let overlay = playerVC.contentOverlayView else { return }
        let card = subtitleCard ?? SubtitleMakingCard.install(in: overlay)
        subtitleCard = card
        card.show(status)
    }

    /// A rebuild closes a menu that is open, so between the start and the end of the making it waits until the viewer has
    /// left the transport bar.
    private func refreshSubtitleMenu(for status: SubtitleMakingStatus) {
        guard case .working(let step) = status, step.stage != nil else {
            subtitleMenuStep = nil
            return refreshTrackMenus()
        }
        guard step.stage != subtitleMenuStep, !isFocusOnPlayerControl else { return }
        subtitleMenuStep = step.stage
        refreshTrackMenus()
    }

    /// With the picture in the corner there is no player to show a card in.
    private func alertSubtitleFailure(_ message: String) {
        let alert = UIAlertController(title: SubtitleMakingCopy.failedTitle, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        topmost(from: rootPresenter ?? playerVC).present(alert, animated: true)
    }
}
