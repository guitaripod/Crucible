import CrucibleCore
import MidgarCore
import UIKit

/// Mark for a Clip: an Apple TV has nowhere to cut a clip or send it from, so the moment on screen is put down on the server and
/// waits on Home of the viewer's iPhone and iPad, where the clip editor opens right at it.
extension TVPlayerCoordinator {
    func clipMarkMenuItem() -> UIAction? {
        guard !request.isExtra, session?.stream != nil else { return nil }
        return UIAction(title: ClipMarkCopy.mark, image: UIImage(systemName: ClipMarkCopy.symbol)) { [weak self] _ in self?.markForClip() }
    }

    func markForClip() {
        guard let seconds = session?.absolutePosition else { return }
        viewerActed()
        let mark = ClipMark(ratingKey: request.ratingKey, seconds: seconds)
        Task { [weak self, api] in
            do {
                try await ClipMarkDesk.shared.add(mark, api: api)
                self?.say(ClipMarkCopy.marked(at: mark.seconds), detail: ClipMarkCopy.hint, symbol: ClipMarkCopy.symbol)
            } catch {
                MidgarLog.error("Clip mark failed: \(error.localizedDescription)", category: .playback)
                self?.say(ClipMarkCopy.failed, detail: ConnectionError.message(for: error), symbol: "exclamationmark.triangle.fill")
            }
        }
    }

    private func say(_ title: String, detail: String, symbol: String) {
        guard !isFinishing, !isInCorner, let overlay = playerVC.contentOverlayView else { return }
        TVPlayerNote.show(title, detail: detail, symbol: symbol, in: overlay)
    }
}
