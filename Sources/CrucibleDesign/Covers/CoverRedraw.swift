import CrucibleCore
@preconcurrency import UIKit

extension CoverWatch {
    /// Draws a list's items again where they stand whenever what the viewer has blurred changes.
    package static func redrawing<Section: Hashable & Sendable, Item: Hashable & Sendable>(_ list: @escaping @MainActor @Sendable () -> UICollectionViewDiffableDataSource<Section, Item>?) -> CoverWatch {
        CoverWatch {
            guard let list = list() else { return }
            var snapshot = list.snapshot()
            guard !snapshot.itemIdentifiers.isEmpty else { return }
            snapshot.reconfigureItems(snapshot.itemIdentifiers)
            list.apply(snapshot, animatingDifferences: false)
        }
    }
}
