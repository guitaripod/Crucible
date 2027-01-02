import AVKit
import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import MidgarCore
@preconcurrency import UIKit

/// The clip editor while it is open: its screen, whether the film ran before it, and the watch that keeps the film still.
@MainActor
final class ClipStudioSitting {
    let screen: ClipStudioViewController
    let wasPlaying: Bool
    private var watch: NSKeyValueObservation?

    init(screen: ClipStudioViewController, wasPlaying: Bool, film: AVPlayer) {
        self.screen = screen
        self.wasPlaying = wasPlaying
        watch = film.observe(\.timeControlStatus, options: [.new]) { [weak screen] film, _ in
            guard film.timeControlStatus != .paused else { return }
            Task { @MainActor in
                film.pause()
                screen?.togglePlayback()
            }
        }
    }

    func end() {
        watch = nil
        screen.tearDown()
    }
}

/// Making a clip of what is on screen: the film is paused where it is, the editor opens over it, and closing it gives the film back as
/// it was. The film's own stream stays as it is; the clip comes from one beside it.
extension PlayerCoordinator {
    var canOpenClipStudio: Bool {
        clipStudio == nil && afterwordScreen == nil && !isFinishing && !isInPiP && !isDocked && session.stream != nil
    }

    func openClipStudio() {
        guard canOpenClipStudio, !isAdvancing, !isChangingPresentation, let playerVC, let film = session.player, let moment = session.absolutePosition,
              let host = alertHost, host === playerVC || host === screen, host.viewIfLoaded?.window != nil, !host.isBeingDismissed else { return }
        let wasPlaying = film.rate > 0 || film.timeControlStatus == .waitingToPlayAtSpecifiedRate
        film.pause()
        viewerActed()
        removeSkipToast(animated: false)
        do {
            let pixels = min(host.view.bounds.width, host.view.bounds.height) * host.traitCollection.displayScale
            let studio = try ClipStudio(subject: clipSubject, pausedAt: moment, api: api, sharpness: min(max(pixels * 0.6, 540), 1080))
            let screen = ClipStudioViewController(studio: studio, film: film, stills: clipStills())
            screen.onClose = { [weak self] in self?.closeClipStudio() }
            clipStudio = ClipStudioSitting(screen: screen, wasPlaying: wasPlaying, film: film)
            Haptics.light()
            host.present(screen, animated: true)
            MidgarLog.notice("Clip: opened ratingKey=\(request.ratingKey) at \(Int(moment)) s offline=\(request.offline != nil)", category: .playback)
        } catch {
            MidgarLog.error("Clip: no room to work in: \(error.localizedDescription)", category: .playback)
            if wasPlaying { film.play() }
            host.presentSimpleAlert(title: ClipStudioCopy.makeFailed, message: error.localizedDescription)
        }
    }

    private func closeClipStudio() {
        guard let sitting = clipStudio else { return }
        clipStudio = nil
        sitting.end()
        viewerActed()
        sitting.screen.dismiss(animated: true) { [weak self] in
            guard let self, !isFinishing else { return }
            adoptFoldIfNeeded()
            if sitting.wasPlaying { session.player?.play() }
        }
    }

    /// Lets go of the editor when the player closes under it.
    func dropClipStudio() {
        clipStudio?.end()
        clipStudio = nil
    }

    func clipMenuItem() -> UIMenuElement? {
        guard canOpenClipStudio else { return nil }
        return UIAction(title: ClipStudioCopy.make, image: UIImage(systemName: ClipStudioCopy.symbol)) { [weak self] _ in self?.openClipStudio() }
    }

    private var clipSubject: ClipStudio.Subject {
        let subtitle = session.stream?.subtitles.first { $0.id == session.selectedSubtitleId }
        let part = ScrubStills.part(of: session.stream?.media)
        let source = ClipSource.Title(
            ratingKey: request.ratingKey,
            mediaIndex: session.stream?.mediaIndex ?? 0,
            file: part.map { ClipStream.File(key: $0.key, sound: session.selectedAudioStreamId) },
            duration: request.durationSecs,
            download: request.playsConvertedCopy ? request.offline?.fileURL : nil,
            hasSubtitles: !request.playsConvertedCopy && subtitle.map { !$0.isBitmap } ?? false,
            subtitle: subtitle,
            playerStart: session.streamStart
        )
        return ClipStudio.Subject(
            source: source, title: request.metadata?.title ?? titleDetail?.title ?? "", show: request.metadata?.showName,
            season: request.metadata?.seasonNumber, episode: request.metadata?.episodeNumber
        )
    }

    /// Frames for the editor's strip from the moment it opens, while the scene itself is on its way.
    private func clipStills() -> (any ScrubStillSource)? {
        if let offline = request.offline, offline.file?.isOpenedHere != true { return FileScrubStills(fileURL: offline.fileURL) }
        return ScrubStills.part(of: session.stream?.media).map { ServerStillSource.stills(of: $0, api: api) }
    }
}
