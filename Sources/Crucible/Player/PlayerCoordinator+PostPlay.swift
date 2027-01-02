import AVKit
import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import MidgarCore
@preconcurrency import UIKit

/// What follows once nothing plays next: titles like the one that ended, a card of it to share, and its rating and comments.
extension PlayerCoordinator {
    /// The episode about to play as the advance card names it: its code and title.
    static func indicatorTitle(for offer: UpNextOffer) -> String {
        let code = Formatters.episodeCode(offer.episode.parentIndex, offer.episode.index)
        return [code, offer.episode.visibleTitle].compactMap { $0 }.joined(separator: " · ")
    }

    /// Once nothing plays next, titles like the one that ended wait over its last frame. Without any, the last episode of a
    /// show closes the player as it always has, and a movie stays on its last frame.
    func offerWhatsNext(after finish: PlaybackFinish) {
        guard postPlay == nil, postPlayTask == nil, !isFinishing, !isAdvancing else { return }
        let ended = request
        postPlayTask = Task { [weak self] in
            guard let self else { return }
            let suggestions = await PostPlay.suggestions(for: ended, api: api)
            guard !Task.isCancelled else { return }
            postPlayTask = nil
            guard !isFinishing, !isAdvancing, ended.ratingKey == request.ratingKey, !isInPiP else { return }
            if !suggestions.isEmpty, presentPostPlay(suggestions, after: ended) { return }
            if finish == .noNextEpisode { await dismissPlayer() }
        }
    }

    private func presentPostPlay(_ suggestions: [PlexMetadata], after ended: PlaybackRequest) -> Bool {
        guard let playerVC, playerVC.presentedViewController == nil, playerVC.viewIfLoaded?.window != nil else { return false }
        removeUpNextOverlay()
        bringControlsBack()
        removeSkipButton()
        removeSkipToast(animated: false)
        let origin = WatchCardOrigin(finished: ended)
        let screen = PostPlayViewController(
            heading: PostPlay.heading(for: ended),
            items: suggestions,
            onPick: { [weak self] item in self?.playSuggestion(item) },
            onShare: origin.map { origin in { [weak self] in self?.shareCard(origin) } },
            onRate: canOpenAfterword ? { [weak self] in self?.openAfterword() } : nil,
            onClose: { [weak self] in self?.close() }
        )
        playerVC.present(screen, animated: !UIAccessibility.isReduceMotionEnabled)
        postPlay = screen
        MidgarLog.notice("Post-play offered \(suggestions.count) titles after ratingKey=\(ended.ratingKey)", category: .playback)
        return true
    }

    /// A movie plays in this player, as the next episode would; a show opens its screen, which the player closes onto.
    private func playSuggestion(_ item: PlexMetadata) {
        viewerActed()
        guard item.mediaType == "movie" else {
            let navigation = Self.navigation(under: presentingVC ?? dock?.tabBarController)
            navigation?.pushViewController(DetailRouter.viewController(for: .related(item), api: api), animated: false)
            close()
            return
        }
        removePostPlay()
        startsNewRun()
        let offline = DownloadManager.shared.offlineAsset(for: item.id).map {
            Self.offlineSource(from: $0, resumeSecs: DownloadManager.shared.item(for: item.id)?.resumeSecs ?? 0)
        }
        advance(to: PlaybackRequest(item: item, offline: offline), announcing: item.title)
    }

    /// Closes the player and, once it has gone, opens the card for what just ended over the screen it was opened from.
    private func shareCard(_ origin: WatchCardOrigin) {
        viewerActed()
        close()
        Task { [api, weak self] in
            guard let host = self?.presentingVC else { return }
            for _ in 0..<40 where host.presentedViewController != nil {
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard host.presentedViewController == nil, host.view.window != nil else { return }
            WatchCardScreens.present(origin, api: api, from: host)
        }
    }

    /// The stack the player was opened from, where a title picked at the end of playback is pushed.
    private static func navigation(under presenter: UIViewController?) -> UINavigationController? {
        if let navigation = presenter as? UINavigationController { return navigation }
        if let navigation = presenter?.navigationController { return navigation }
        let tabBar = presenter as? TabBarController ?? presenter?.tabBarController as? TabBarController
        return tabBar?.currentNavigation
    }

    /// Takes the titles off the player, unless the player itself is going away and takes them along.
    func removePostPlay(dismissing: Bool = true) {
        postPlayTask?.cancel()
        postPlayTask = nil
        if dismissing, let postPlay, postPlay.presentingViewController != nil {
            postPlay.dismiss(animated: false)
        }
        postPlay = nil
    }
}
