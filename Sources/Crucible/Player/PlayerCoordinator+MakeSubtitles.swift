import CrucibleCore
import MidgarCore
import UIKit

extension PlayerCoordinator {
    /// The Subtitles menu: every track the server lists, then Make Subtitles in the device's language from the paired
    /// Crucible Server, which reads "Making…" while it works. Nil when there is nothing to list or offer.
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
        guard !SubtitleMaking.shared.isMaking(ratingKey) else {
            return UIAction(title: SubtitleMakingCopy.making, image: UIImage(systemName: "hourglass"), attributes: .disabled) { _ in }
        }
        return UIAction(title: SubtitleMakingCopy.offer, subtitle: SubtitleMakingCopy.offerDetail, image: UIImage(systemName: "captions.bubble.fill")) { [weak self] _ in
            self?.makeSubtitles(ratingKey: ratingKey)
        }
    }

    /// Asks Crucible Server for the subtitles and turns them on once Plex lists them; a failure says why.
    private func makeSubtitles(ratingKey: String) {
        viewerActed()
        Task { [weak self] in
            do throws(CompanionError) {
                let made = try await SubtitleMaking.shared.make(ratingKey: ratingKey)
                guard let self, self.request.ratingKey == ratingKey else { return }
                if let id = made.streamId {
                    self.selectStreams(subtitleId: id, audioId: self.session.selectedAudioStreamId)
                }
            } catch {
                self?.showSubtitleFailure(SubtitleMakingCopy.failure(error))
            }
            self?.moreButton?.refreshMenu()
            self?.refreshDeck()
        }
        moreButton?.refreshMenu()
    }

    private func showSubtitleFailure(_ message: String) {
        let alert = UIAlertController(title: SubtitleMakingCopy.failedTitle, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        let host = isDocked ? dock?.presentationHost : (playerVC ?? presentingVC)
        host?.present(alert, animated: true)
    }
}
