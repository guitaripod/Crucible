import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

extension PlayerScreen {
    /// Make Subtitles in the app's language from the paired Crucible Server, or "Making…" while it works; nil when no
    /// server is paired or what plays is not a Plex item.
    func makeSubtitlesEntry() -> ContextMenuView.Entry? {
        guard SubtitleMaking.shared.canOffer, case .plex(_, let item, _) = source else { return nil }
        let ratingKey = item.id
        if SubtitleMaking.shared.isMaking(ratingKey) {
            return .action(ContextMenuView.Action(SubtitleMakingCopy.making, isEnabled: false) {})
        }
        return .action(ContextMenuView.Action(SubtitleMakingCopy.offer, detail: SubtitleMakingCopy.offerDetail, symbol: "captions.bubble") { [weak self] in
            self?.makeSubtitles(ratingKey: ratingKey)
        })
    }

    /// Asks Crucible Server for the subtitles and turns them on once Plex lists them: a file playing directly takes the
    /// new track beside it, a converted stream is asked for again with it. A failure says why.
    private func makeSubtitles(ratingKey: String) {
        say(SubtitleMakingCopy.making, symbol: "captions.bubble")
        Task { [weak self] in
            do throws(CompanionError) {
                let made = try await SubtitleMaking.shared.make(ratingKey: ratingKey)
                guard let self, case .plex(let api, let item, _) = self.source, item.id == ratingKey, let id = made.streamId else { return }
                await self.adopt(subtitle: id, ratingKey: ratingKey, api: api)
                self.say(SubtitleMakingCopy.ready, symbol: "captions.bubble")
            } catch {
                self?.say("\(SubtitleMakingCopy.failedTitle): \(SubtitleMakingCopy.failure(error))")
            }
        }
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
