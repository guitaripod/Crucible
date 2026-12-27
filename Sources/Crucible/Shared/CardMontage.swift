import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// A trackpad pointer or a hovering Apple Pencil resting on a card, which plays the scenes of its title until it leaves.
final class MontageHover: UIHoverGestureRecognizer {
    private weak var card: (any MontageCard)?

    init(card: any MontageCard) {
        self.card = card
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        addTarget(self, action: #selector(moved))
    }

    /// The recogniser is its own target, since it has no closure of its own.
    @objc private func moved() {
        guard let card else { return }
        switch state {
        case .began: MontageStage.shared.rest(on: card)
        case .ended, .cancelled, .failed: MontageStage.shared.leave(card)
        default: break
        }
    }
}

/// A held card plays the scenes of its title in the lifted preview for as long as its menu is open.
@MainActor
enum MontageHold {
    /// The menu has the finger's rest behind it already, so the scenes need not wait for another.
    private static let settling = Duration.milliseconds(100)

    static func began(in collectionView: UICollectionView) {
        guard let point = collectionView.contextMenuInteraction?.location(in: collectionView), let index = collectionView.indexPathForItem(at: point),
              let card = collectionView.cellForItem(at: index)?.contentView.montageCard else { return }
        MontageStage.shared.rest(on: card, settling: settling)
    }

    static func ended() {
        MontageStage.shared.leave()
    }
}

/// A screen of cards that play their scenes while held.
class CardCollectionViewController: UICollectionViewController {
    override func collectionView(_ collectionView: UICollectionView, willDisplayContextMenu configuration: UIContextMenuConfiguration,
                                 animator: (any UIContextMenuInteractionAnimating)?) {
        MontageHold.began(in: collectionView)
    }

    override func collectionView(_ collectionView: UICollectionView, willEndContextMenuInteraction configuration: UIContextMenuConfiguration,
                                 animator: (any UIContextMenuInteractionAnimating)?) {
        MontageHold.ended()
    }
}

extension UIView {
    /// This view or the first one in it that is a card with scenes.
    fileprivate var montageCard: (any MontageCard)? {
        if let card = self as? any MontageCard { return card }
        for view in subviews {
            if let card = view.montageCard { return card }
        }
        return nil
    }
}
