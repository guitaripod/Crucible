import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import MidgarCore
@preconcurrency import UIKit

/// Opens the clip editor at a moment that was marked on another device, with no player under it: the scene comes straight from the
/// server. The moment is taken off the list once its clip has gone somewhere.
@MainActor
enum ClipMarkStudio {
    private static var opening: Task<Void, Never>?
    private static let sound = NSObject()
    /// The editor while it is open at a mark.
    private(set) static weak var screen: ClipStudioViewController?

    static func open(_ clip: WaitingClip, api: APIClient, over host: UIViewController) {
        guard opening == nil, host.presentedViewController == nil else { return }
        Haptics.light()
        opening = Task {
            defer { opening = nil }
            do {
                guard let item = try await api.requestContainer(.metadata(ratingKey: clip.mark.ratingKey)).Metadata?.first,
                      let source = source(of: item) else { throw ClipSourceError.unreadable }
                guard host.viewIfLoaded?.window != nil, host.presentedViewController == nil else { return }
                try present(clip, item: item, source: source, api: api, over: host)
            } catch {
                MidgarLog.error("Clip: the marked moment did not open: \(error.localizedDescription)", category: .playback)
                host.presentSimpleAlert(title: ClipMarkCopy.gone, message: ConnectionError.message(for: error))
            }
        }
    }

    private static func present(_ clip: WaitingClip, item: PlexMetadata, source: ClipSource.Title, api: APIClient, over host: UIViewController) throws {
        PlayerCoordinator.current?.session.player?.pause()
        let pixels = min(host.view.bounds.width, host.view.bounds.height) * host.traitCollection.displayScale
        let subject = ClipStudio.Subject(source: source, title: item.title, show: item.showName, season: item.seasonNumber, episode: item.episodeNumber)
        let studio = try ClipStudio(subject: subject, pausedAt: clip.mark.seconds, api: api, sharpness: min(max(pixels * 0.6, 540), 1080))
        let stills = ScrubStills.part(of: item.Media?[safe: source.mediaIndex]).map { ServerStillSource.stills(of: $0, api: api) }
        let screen = ClipStudioViewController(studio: studio, film: nil, stills: stills)
        screen.onDelivered = { ClipMarks.shared.finish(clip.id) }
        screen.onClose = { [weak screen] in
            screen?.tearDown()
            PlaybackAudio.shared.resign(sound)
            screen?.dismiss(animated: true)
        }
        PlaybackAudio.shared.claim(for: sound)
        host.present(screen, animated: true)
        self.screen = screen
        MidgarLog.notice("Clip: opened a mark ratingKey=\(clip.mark.ratingKey) at \(Int(clip.mark.seconds)) s", category: .playback)
    }

    /// The version of the title this device would play, with the subtitle the server has chosen for it when that can be written on a clip.
    private static func source(of item: PlexMetadata) -> ClipSource.Title? {
        guard let key = item.ratingKey, let versions = item.Media, let index = MediaVersions.preferredIndex(versions) else { return nil }
        let part = ScrubStills.part(of: versions[index])
        let chosen = { (kind: Int) in versions[index].Part?.first?.Stream?.first { $0.streamType == kind && $0.selected == true } }
        let subtitle = chosen(3)
        return ClipSource.Title(
            ratingKey: key, mediaIndex: index, file: part.map { ClipStream.File(key: $0.key, sound: chosen(2)?.id) },
            duration: item.durationSecs ?? 0, download: nil, hasSubtitles: subtitle.map { !$0.isBitmap } ?? false, subtitle: subtitle, playerStart: 0
        )
    }
}
