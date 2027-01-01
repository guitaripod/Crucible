import CrucibleCore
import CrucibleDesign
import UIKit

/// The groups on the viewer's servers that they could join, looked for while Home is on screen.
extension HomeViewController {
    func watchInvitations() {
        invitationsTask?.cancel()
        invitationsTask = Task { [weak self] in
            await Together.shared.watchOffers { [weak self] in self?.show(invitations: $0) }
        }
    }

    private func show(invitations found: [TogetherGroup]) {
        guard invitations != found else { return }
        invitations = found
        guard !isShowingSkeleton else { return }
        rebuildSnapshot(animated: true) { if case .invitation = $0 { true } else { false } }
    }

    func join(_ id: String) {
        guard let group = invitations.first(where: { $0.id == id }) else { return }
        Haptics.light()
        Together.shared.enter(group, api: api) { [weak self] in TogetherMenu.alert($0, over: self) }
    }
}
