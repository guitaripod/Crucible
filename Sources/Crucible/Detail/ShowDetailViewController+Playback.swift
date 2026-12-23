import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// The show page after a sitting: before the player has left the screen the page shows the season the viewer got to, with what
/// they watched marked, and stands at the episode they left, or at the next one when they left in the credits.
extension ShowDetailViewController {
    func followPlayback() {
        playback = PlaybackFollower(show: { [weak self] in
            self?.showRatingKey
        }, isOnScreen: { [weak self] in
            self?.viewIfLoaded?.window != nil
        }, catchUp: { [weak self] news in
            self?.catchUp(with: news)
        })
    }

    private func catchUp(with news: PlaybackBookmark.News) {
        guard let current = model, !showsLoadingSkeleton else { return }
        let updated = current.applying(news.titles)
        guard let left = news.landing, !multiSelect.isEditing, let episode = updated.landingEpisode(for: left) else {
            model = updated
            applyAtOnce()
            return
        }
        let season = current.selectedSeasonKey
        seasonTask?.cancel()
        model = updated.showingSeason(of: episode)
        applyAtOnce()
        if row(of: episode.id) == nil {
            showsSkipped = true
            highlightsOnly = false
            applyAtOnce()
        }
        MidgarLog.notice("Back from the player: at \(episode.id), left \(left.ratingKey) finished=\(left.finished)", category: .playback)
        guard news.movedOn(to: episode.id) || model?.selectedSeasonKey != season else { return }
        land(on: episode.id)
    }

    /// Scrolls to an episode's row, twice, since the rows above it only have their own height once they were laid out.
    private func land(on ratingKey: String) {
        guard let path = row(of: ratingKey) else { return }
        for _ in 0..<2 {
            collectionView.scrollToItem(at: path, at: .centeredVertically, animated: false)
            collectionView.layoutIfNeeded()
        }
        landedEpisode = ratingKey
        guard transitionCoordinator == nil, presentedViewController == nil else { return }
        pointOutLanding()
    }

    /// Lights the row the viewer was brought back to for a moment, and takes VoiceOver and a keyboard's focus there.
    func pointOutLanding() {
        guard let ratingKey = landedEpisode else { return }
        landedEpisode = nil
        guard let cell = row(of: ratingKey).flatMap({ collectionView.cellForItem(at: $0) }) else { return }
        cell.glow()
        UIAccessibility.post(notification: .layoutChanged, argument: cell)
        if let focus = UIFocusSystem.focusSystem(for: view), focus.focusedItem != nil {
            focus.requestFocusUpdate(to: cell)
        }
    }

    private func row(of ratingKey: String) -> IndexPath? {
        let item = dataSource.snapshot().itemIdentifiers.first {
            guard case .episode(let episode) = $0 else { return false }
            return episode.id == ratingKey
        }
        return item.flatMap { dataSource.indexPath(for: $0) }
    }
}

extension UICollectionViewCell {
    /// A tint between the cell's background and its content that fades away, which says "here" without asking for anything.
    fileprivate func glow() {
        let light = UIView(frame: bounds.insetBy(dx: -Theme.Space.s, dy: 0))
        light.backgroundColor = Theme.Color.accentTint
        light.layer.cornerRadius = Theme.Radius.m
        light.layer.cornerCurve = .continuous
        light.isUserInteractionEnabled = false
        light.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        insertSubview(light, belowSubview: contentView)
        UIView.animate(withDuration: 0.9, delay: 0.5, options: [.curveEaseOut, .allowUserInteraction]) {
            light.alpha = 0
        } completion: { _ in
            light.removeFromSuperview()
        }
    }
}
