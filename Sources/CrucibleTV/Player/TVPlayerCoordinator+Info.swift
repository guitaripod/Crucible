import AVKit
import CrucibleCore
import CrucibleMedia
import UIKit

extension TVPlayerCoordinator {
    /// Loads the server's full record and the artwork for the info panel. The record is usually
    /// cached by the stream resolver already, so this rarely costs a request of its own.
    func loadInfo() {
        guard let display = request.metadata else { return }
        let ratingKey = request.ratingKey
        let api = self.api
        metadataTask?.cancel()
        metadataTask = Task { [weak self] in
            async let detail = try? api.requestContainer(.metadata(ratingKey: ratingKey)).Metadata?.first
            async let artwork = TVPlayerMetadata.loadArtwork(path: display.posterPath)
            let (record, picture) = await (detail, artwork)
            guard !Task.isCancelled, let self else { return }
            infoItems = TVPlayerMetadata.items(display: display, detail: record, artwork: picture)
            session?.player?.currentItem?.externalMetadata = infoItems
            titleDetail = request.isExtra ? nil : record
            if session?.stream != nil { refreshTrackMenus() }
        }
    }

    /// Runs for every item the session creates, so a restarted transcode or a re-resolved stream
    /// keeps its info panel and its Up Next proposal. The engine asks the television for the film's own picture mode itself,
    /// before it gives the item, and the system player must not ask again after it.
    func configure(item: AVPlayerItem) {
        playerVC.appliesPreferredDisplayCriteriaAutomatically = session?.playsOriginalFile != true
        item.externalMetadata = infoItems
        item.nextContentProposal = makeProposal()
        applyChapters(to: item)
        revealOnReplacement(item)
    }
}
