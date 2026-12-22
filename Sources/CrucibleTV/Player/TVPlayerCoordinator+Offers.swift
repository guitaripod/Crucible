import CrucibleCore
import CrucibleMedia
import MidgarCore
import UIKit

/// Something Select does over the picture while it is offered.
struct TVPlayerOffer {
    let title: String
    let symbol: String
    let action: @MainActor () -> Void
}

/// What the player offers over the picture: Skip Intro and Skip Credits, Undo Skip, and Rate & Comments while the credits run.
/// The playback's own comes first: the system's controls put the focus on it, and in Picture First it is the click's.
extension TVPlayerCoordinator {
    func showSkip(_ marker: SkipMarker) {
        guard shownMarker != marker else { return }
        shownMarker = marker
        playbackOffer = TVPlayerOffer(title: marker.title, symbol: "forward.fill") { [weak self] in self?.skip(marker) }
        refreshOffers()
    }

    private func skip(_ marker: SkipMarker) {
        clearContextualActions()
        session?.seek(toAbsolute: marker.endSecs)
    }

    func showUndo(returningTo position: Double) {
        shownMarker = nil
        playbackOffer = TVPlayerOffer(title: String(localized: "Undo Skip"), symbol: "arrow.uturn.backward") { [weak self] in
            self?.clearContextualActions()
            self?.session?.undoAutoSkip(returnTo: position)
        }
        refreshOffers()
    }

    /// Takes away what the playback offered. Rate & Comments stays for as long as it is due.
    func clearContextualActions() {
        shownMarker = nil
        playbackOffer = nil
        refreshOffers()
    }

    /// Puts the offers there are on screen, and leaves the ones already there alone, so the focus stays on them.
    func refreshOffers() {
        let offers = [playbackOffer, afterwordOffer].compactMap { $0 }
        if let pictureFirst {
            guard !offers.isEmpty else { return pictureFirst.clearOffers() }
            return pictureFirst.showOffers(offers) { [weak self] in self?.take($0) }
        }
        let actions = offers.reversed().map(contextualAction)
        guard playerVC.contextualActions.map(\.title) != actions.map(\.title) else { return }
        playerVC.contextualActions = actions
        MidgarLog.info("Offered over the picture ratingKey=\(request.ratingKey): \(actions.map(\.title))", category: .playback)
    }

    /// The system's button is never wider than about fourteen letters beside a symbol, and scrolls what does not fit, so a longer
    /// title goes without.
    private func contextualAction(for offer: TVPlayerOffer) -> UIAction {
        let symbol = offer.title.count > 14 ? nil : UIImage(systemName: offer.symbol)
        return UIAction(title: offer.title, image: symbol) { [weak self] _ in self?.take(offer) }
    }

    private func take(_ offer: TVPlayerOffer) {
        viewerActed()
        offer.action()
    }
}
