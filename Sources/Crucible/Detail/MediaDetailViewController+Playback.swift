import CrucibleCore
import MidgarCore
@preconcurrency import UIKit

/// The title's page after a sitting: its progress and its watched mark are right before the player has left the screen, and an
/// episode's page becomes the page of the episode the viewer got to.
extension MediaDetailViewController: PlaybackOrigin {
    func followPlayback() {
        playback = PlaybackFollower(show: { [weak self] in
            self?.showOfEpisode
        }, isOnScreen: { [weak self] in
            self?.viewIfLoaded?.window != nil
        }, catchUp: { [weak self] news in
            guard let self, let model, !news.titles.isEmpty else { return }
            showKnown(model.applying(news.titles))
        })
    }

    /// The show an episode's page follows the viewer through; nil on any other page.
    private var showOfEpisode: String? {
        model.flatMap { $0.isEpisode ? $0.showKey : nil }
    }

    /// When the viewer went on to other episodes, or finished this one, the page of the episode they are at takes this one's
    /// place. Back still leads to where this page was opened from.
    func playerMovedOn(_ coordinator: PlayerCoordinator) {
        guard let model, let show = showOfEpisode, let news = playback?.peek(), let left = news.landing,
              let episode = left.target(among: [model.item]), episode.id != ratingKey else { return }
        let page = MediaDetailViewController(api: api, reached: episode.applying(news.titles), showRatingKey: show)
        page.playerCoordinator = coordinator
        MidgarLog.notice("Back from the player: the page of \(ratingKey) gives way to \(episode.id), left \(left.ratingKey) finished=\(left.finished)", category: .playback)
        guard viewIfLoaded?.window != nil else { return give(way: page, coordinator) }
        let isMoving = transitionCoordinator?.animate(alongsideTransition: nil) { [weak self] _ in self?.give(way: page, coordinator) } ?? false
        if !isMoving { give(way: page, coordinator) }
    }

    private func give(way page: MediaDetailViewController, _ coordinator: PlayerCoordinator) {
        guard let navigation = navigationController, navigation.topViewController === self else { return }
        navigation.setViewControllers(navigation.viewControllers.dropLast() + [page], animated: false)
        coordinator.presentingVC = page
    }
}
