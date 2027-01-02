import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

extension PlayerScreen {
    /// Mark for a Clip: puts the moment on screen down on the server, for the clip editor on the viewer's iPhone or iPad; nil when
    /// what plays is not a Plex item.
    func clipMarkEntry() -> ContextMenuView.Entry? {
        guard case .plex(let api, let item, _) = source, !isOnLibraryChannel else { return nil }
        return .action(ContextMenuView.Action(ClipMarkCopy.mark, symbol: Symbol(ClipMarkCopy.symbol)) { [weak self] in
            self?.markForClip(item.id, api: api)
        })
    }

    private func markForClip(_ ratingKey: String, api: APIClient) {
        let mark = ClipMark(ratingKey: ratingKey, seconds: position)
        Task { [weak self] in
            do {
                try await ClipMarkDesk.shared.add(mark, api: api)
                self?.say("\(ClipMarkCopy.marked(at: mark.seconds)) · \(ClipMarkCopy.hint)", symbol: Symbol(ClipMarkCopy.symbol))
            } catch {
                MidgarLog.error("Clip mark failed: \(error.localizedDescription)", category: .playback)
                self?.say(ClipMarkCopy.failed)
            }
        }
    }
}
