import AVKit
import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import MidgarCore
import UIKit

extension TVPlayerCoordinator {
    /// Looks up the next episode ahead of time and hands it to the player as a content proposal that
    /// the system presents, as our Up Next card, when the credits begin or at the end of an item
    /// without credits. The card is installed as soon as the episode is known; its frame arrives
    /// whenever the image does.
    func prepareUpNext(for session: PlaybackSession) {
        upNextTask?.cancel()
        upNextTask = Task { [weak self] in
            guard let offer = await Self.nextEpisode(of: session), !Task.isCancelled else { return }
            guard let self, session === self.session else { return }
            installUpNext(offer, hasCredits: session.creditsStartSecs != nil, session: session)
            let preview = await Self.loadPreview(for: offer.episode)
            guard !Task.isCancelled, session === self.session, let preview else { return }
            showPreview(preview, on: session)
        }
    }

    /// The next episode for the card, asked again a little later while the server does not answer, so one dropped request
    /// does not cost the whole episode its Up Next card.
    private static func nextEpisode(of session: PlaybackSession) async -> UpNextOffer? {
        for attempt in 0..<upNextLookupAttempts {
            if attempt > 0 {
                try? await Task.sleep(for: upNextLookupRetry)
                guard !Task.isCancelled else { return nil }
            }
            switch await session.lookUpNextEpisode() {
            case .offer(let offer): return offer
            case .nothingNext: return nil
            case .failed: continue
            }
        }
        return nil
    }

    private static let upNextLookupAttempts = 4
    private static let upNextLookupRetry: Duration = .seconds(15)

    private func installUpNext(_ offer: UpNextOffer, hasCredits: Bool, session: PlaybackSession) {
        MidgarLog.notice("Up Next prepared: \(offer.episode.id) credits=\(String(describing: session.creditsStartSecs)) offset=\(session.streamOffset)", category: .playback)
        upNextOffer = offer
        let card = TVUpNextViewController(
            offer: offer,
            hasCredits: hasCredits,
            autoplaysAtEnd: AutoplayRule.autoplays(reason: .playbackEnded, isQueue: offer.queue != nil),
            countdown: session.titleRules.countdown(settings: UpNextOffer.countdownSeconds)
        )
        card.onDeferred = { [weak self] in self?.upNextCardWasDeferred() }
        card.onRate = { [weak self] in self?.openAfterword() }
        card.isAtEndOfItem = { [weak self] in self?.isItemNearEnd ?? false }
        card.asksStillWatching = { [weak self] in self?.asksStillWatching ?? false }
        card.stopsAfterThisItem = { [weak session] in session?.stopsAtEndOfItem ?? false }
        upNextCard = card
        playerVC.contentProposalViewController = card
        session.player?.currentItem?.nextContentProposal = makeProposal()
        refreshPanels()
    }

    private func showPreview(_ preview: UIImage, on session: PlaybackSession) {
        upNextPreview = preview
        upNextCard?.setPreview(preview)
        guard !isUpNextCardVisible else { return }
        session.player?.currentItem?.nextContentProposal = makeProposal()
    }

    private static func loadPreview(for episode: PlexMetadata) async -> UIImage? {
        guard let path = episode.visibleThumb ?? episode.grandparentThumb else { return nil }
        return await ImageLoader.shared.loadBackdrop(path: path, width: 640)
    }

    func makeProposal() -> AVContentProposal? {
        guard let offer = upNextOffer, let session else { return nil }
        let transition = session.creditsStartSecs.map {
            CMTime(seconds: max(0, $0 - session.streamOffset), preferredTimescale: 600)
        } ?? .indefinite
        return AVContentProposal(
            contentTimeForTransition: transition,
            title: Self.title(of: offer.episode),
            previewImage: upNextPreview
        )
    }

    private static func title(of episode: PlexMetadata) -> String {
        [Formatters.episodeCode(episode.parentIndex, episode.index), episode.visibleTitle].compactMap { $0 }.joined(separator: " · ")
    }

    private var isItemNearEnd: Bool {
        guard let item = session?.player?.currentItem else { return false }
        let duration = item.duration.seconds
        return duration.isFinite && item.currentTime().seconds >= duration - 2
    }

    private func upNextCardWasDeferred() {
        viewerActed()
        isUpNextCardVisible = false
        session?.setUpNextVisible(false)
        refreshOffers()
    }

    /// The engine's own Up Next answers. The card handles the credits; the answer for the end of the
    /// item is the safety net for when no card is on screen (the viewer chose to watch the credits, or
    /// the card never came): play the next episode with autoplay, unless nobody has touched the remote for
    /// long enough that Crucible should ask first, otherwise close the player.
    func handle(_ offer: UpNextOffer) {
        switch offer.reason {
        case .requested:
            advance(to: offer, byViewer: true)
        case .credits:
            break
        case .playbackEnded where afterwordScreen != nil && !isUpNextCardVisible:
            afterwordScreen?.show(upNext: offer, preview: upNextPreview)
            whenAfterwordCloses { [weak self] in self?.goOn(to: offer) }
        case .playbackEnded:
            let ended = session
            let grace = upNextOffer == nil ? Duration.zero : Self.upNextCardGrace
            Task { [weak self] in
                try? await Task.sleep(for: grace)
                guard let self, ended === session, !isFinishing, !isAdvancing, !isUpNextCardVisible else { return }
                if offer.autoplays, !asksStillWatching {
                    advance(to: offer)
                } else {
                    await finish(animated: true)
                }
            }
        }
    }

    /// Whether the card is over the player already, or on its way there. A skip that crosses the credits and lands on the end of the episode
    /// has the system offer the card for both, the second time before the first has settled, and it ends the app when the card it presents is
    /// the one on screen.
    private func isCardUp(over player: AVPlayerViewController) -> Bool {
        guard let card = upNextCard else { return false }
        return card.presentingViewController != nil || player.presentedViewController === card
    }

    func playerViewController(
        _ playerViewController: AVPlayerViewController,
        shouldPresent proposal: AVContentProposal
    ) -> Bool {
        guard !isFinishing, !isInCorner, !isCardUp(over: playerViewController) else { return false }
        if let session, !session.isAtCreditsOrEnd {
            MidgarLog.notice("Up Next proposal refused before the credits ratingKey=\(request.ratingKey) position=\(Int(session.absolutePosition ?? -1)) credits=\(Int(session.creditsStartSecs ?? -1))", category: .playback)
            session.heal(reason: "Up Next proposal before the credits")
            return false
        }
        if holdsUpNextForAfterword() {
            MidgarLog.notice("Up Next waits in the rating and comments ratingKey=\(request.ratingKey)", category: .playback)
            return false
        }
        if let offer = upNextOffer, upNextCard?.startsInstantly == true {
            MidgarLog.notice("Up Next set to Instant ratingKey=\(request.ratingKey); starting the next episode without the card", category: .playback)
            advance(to: offer)
            return false
        }
        MidgarLog.notice("Up Next proposal presented for ratingKey=\(request.ratingKey) stillWatching=\(asksStillWatching) unattended=\(unattendedEpisodes)", category: .playback)
        isUpNextCardVisible = true
        session?.setUpNextVisible(true)
        clearContextualActions()
        return true
    }

    func playerViewController(
        _ playerViewController: AVPlayerViewController,
        didAccept proposal: AVContentProposal
    ) {
        guard let offer = upNextOffer else { return }
        let byViewer = upNextCard?.acceptedByViewer ?? false
        if !byViewer, let session, !session.isAtCreditsOrEnd {
            MidgarLog.notice("Up Next countdown ended away from the credits ratingKey=\(request.ratingKey); staying on this episode", category: .playback)
            isUpNextCardVisible = false
            session.setUpNextVisible(false)
            session.player?.currentItem?.nextContentProposal = makeProposal()
            return
        }
        advance(to: offer, byViewer: byViewer)
    }

    func playerViewController(
        _ playerViewController: AVPlayerViewController,
        didReject proposal: AVContentProposal
    ) {
        isUpNextCardVisible = false
        finishedAnItem = true
        Task { await finish(animated: false) }
    }
}
