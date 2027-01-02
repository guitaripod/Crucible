import UIKit

/// The results of a search, under the field and the keyboard the system's search container draws over them.
///
/// The container shows its field whenever focus is near the top of the results, wherever they are scrolled to, so focus
/// that climbs back to the first rows brings the list all the way up, clear of the field. The tab bar follows the list
/// through the container (`host`): given the list directly, the search takes its first row to the top of the screen and the
/// remote can no longer reach the keyboard.
class TVSearchScreenViewController: TVScreenViewController {
    weak var searchController: UISearchController?
    weak var host: UIViewController?

    private var isFocusAtTop = true

    final override var hidesBarsWhileScrolling: Bool { false }

    override func viewDidLoad() {
        super.viewDidLoad()
        host?.setContentScrollView(collectionView, for: .top)
    }

    /// Without the field the list begins at the edge of the screen, with the tab bar's foot still hanging over it: it gets
    /// room to rest lower, and the bar leaves by the distance the list keeps from the end of that room.
    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        collectionView.contentInset.top = isFieldAway ? Self.edgeMargin + Self.barFoot : 0
        if collectionView.contentOffset.y < topOffset || isFocusAtTop { collectionView.contentOffset.y = topOffset }
    }

    override func collectionView(
        _ collectionView: UICollectionView,
        didUpdateFocusIn context: UICollectionViewFocusUpdateContext,
        with coordinator: UIFocusAnimationCoordinator
    ) {
        super.collectionView(collectionView, didUpdateFocusIn: context, with: coordinator)
        isFocusAtTop = context.nextFocusedIndexPath.map(fitsUnderField) ?? isFocusAtTop
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        guard scrollView === collectionView, isFocusAtTop else { return }
        targetContentOffset.pointee.y = topOffset
    }

    /// How far the first row stands below the edge of the screen once the field is away, past its own inset.
    private static let edgeMargin: CGFloat = 36
    /// What is left of the tab bar and its shadow on the screen when the container has taken its field away.
    private static let barFoot: CGFloat = 68

    private var isFieldAway: Bool { view.safeAreaInsets.top > 0 }

    private var topOffset: CGFloat { isFieldAway ? -Self.edgeMargin : 0 }

    /// Whether the item is whole on the screen with the list at its top.
    private func fitsUnderField(_ indexPath: IndexPath) -> Bool {
        guard let item = collectionView.layoutAttributesForItem(at: indexPath) else { return false }
        return item.frame.maxY - topOffset <= collectionView.bounds.height - collectionView.safeAreaInsets.bottom
    }
}
