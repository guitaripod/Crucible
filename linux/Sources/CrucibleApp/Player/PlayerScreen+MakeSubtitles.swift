import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

extension PlayerScreen {
    /// The Plex title on screen; nil for a file, a channel or a web video, which Crucible Server cannot write beside.
    private var subtitleRatingKey: String? {
        guard case .plex(_, let item, _) = source else { return nil }
        return item.id
    }

    /// Make Subtitles in the app's language from the paired Crucible Server, or what it is doing while it works; nil when no
    /// server is paired or what plays is not a Plex item.
    func makeSubtitlesEntry() -> ContextMenuView.Entry? {
        guard SubtitleMaking.shared.canOffer, let ratingKey = subtitleRatingKey else { return nil }
        if let step = SubtitleMaking.shared.step(of: ratingKey) {
            return .action(ContextMenuView.Action(SubtitleMakingCopy.making, detail: SubtitleMakingCopy.menuDetail(step), isEnabled: false) {})
        }
        return .action(ContextMenuView.Action(SubtitleMakingCopy.offer, detail: SubtitleMakingCopy.offerDetail, symbol: "captions.bubble") {
            SubtitleMaking.shared.start(ratingKey: ratingKey)
        })
    }

    /// Shows how the making of this title's subtitles goes, whichever player asked for them, and turns them on once Plex
    /// lists them: a file playing directly takes the new track beside it, a converted stream is asked for again with it.
    func followSubtitleMaking() {
        guard subtitleRatingKey != nil else { return }
        let watch = SubtitleMakingWatch(
            ratingKey: { [weak self] in self?.subtitleRatingKey },
            onChange: { [weak self] change in self?.subtitlesChanged(change) }
        )
        subtitleWatch = watch
        watch.titleChanged()
    }

    private func subtitlesChanged(_ change: SubtitleMakingWatch.Change) {
        guard !closed else { return }
        switch change {
        case .show(let status): showSubtitleStatus(status)
        case .turnOn(let id):
            guard case .plex(let api, let item, _) = source else { return }
            Task { [weak self] in
                await self?.adopt(subtitle: id, ratingKey: item.id, api: api)
                guard let self, !closed else { return }
                showSubtitleStatus(.ready)
            }
        case .clear: subtitleCard?.dismiss()
        }
    }

    private func showSubtitleStatus(_ status: SubtitleMakingStatus) {
        let card = subtitleCard ?? {
            let view = SubtitleMakingCard()
            addSubview(view)
            subtitleCard = view
            return view
        }()
        layoutSubtitleCard()
        card.show(status)
    }

    func layoutSubtitleCard() {
        guard let subtitleCard else { return }
        let metrics = Theme.current.metrics
        let stage = pictureStage.isEmpty ? bounds : pictureStage
        let margin = metrics.tv(48)
        let width = max(min(stage.width - margin * 2, metrics.tv(800)), 1)
        subtitleCard.frame = Rect(x: stage.maxX - margin - width, y: stage.minY + margin, width: width, height: metrics.tv(260))
        subtitleCard.alpha = isMini ? 0 : 1
    }

    /// Puts the server's new subtitle `id` in the stream's list when the file plays directly, then chooses it.
    private func adopt(subtitle id: Int, ratingKey: String, api: APIClient) async {
        if let stream, stream.isDirectPlay, !stream.subtitles.contains(where: { $0.id == id }) {
            let fresh = try? await api.requestContainer(.metadata(ratingKey: ratingKey)).Metadata?.first
            let listed = fresh?.Media?.first?.Part?.first?.Stream?.first { $0.id == id }
            guard let listed, let current = self.stream else { return }
            self.stream = ResolvedStream(url: current.url, isDirectPlay: true, sessionId: current.sessionId, subtitles: current.subtitles + [listed],
                                         audioTracks: current.audioTracks, markers: current.markers, media: current.media, decision: current.decision,
                                         chapters: current.chapters, chosenSubtitleId: current.chosenSubtitleId,
                                         chosenAudioStreamId: current.chosenAudioStreamId, segments: current.segments)
        }
        choose(track: id, audio: false)
    }
}
