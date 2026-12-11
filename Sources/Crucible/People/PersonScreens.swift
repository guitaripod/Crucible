import CrucibleCore
@preconcurrency import UIKit

/// Where a cast or crew bubble goes: the person's page, with the rest of the title's people beside them.
@MainActor
enum PersonScreens {
    static func canOpen(_ role: PlexRole) -> Bool {
        PersonSeed(role: role).canOpen
    }

    static func page(api: APIClient, person: PlexRole, castmates: [PlexRole], fromTitle: String?) -> PersonViewController {
        PersonViewController(api: api, seed: PersonSeed(role: person, castmates: castmates, fromTitle: fromTitle))
    }

    /// Pushes the person's page, zooming out of the bubble that opened it where the system can (iOS 18 and later); the
    /// system turns the zoom into a fade under Reduce Motion.
    static func push(_ page: PersonViewController, from controller: UIViewController, zoomingFrom bubble: @escaping @MainActor () -> UIView?) {
        if #available(iOS 18.0, *) {
            page.preferredTransition = .zoom { _ in bubble() }
        }
        controller.navigationController?.pushViewController(page, animated: true)
    }

    /// The avatar of the cast bubble at `indexPath`, or the whole cell when it draws something else.
    static func bubble(in collectionView: UICollectionView?, at indexPath: IndexPath?) -> UIView? {
        guard let indexPath, let cell = collectionView?.cellForItem(at: indexPath) else { return nil }
        return (cell.contentView as? CastContentView)?.avatarView ?? cell
    }

    /// Starts reading the person's profile while the viewer's finger is still on the bubble.
    static func prefetch(_ role: PlexRole) {
        guard let tagKey = role.tagKey else { return }
        PersonProfileStore.shared.prefetch(tagKey)
    }
}
