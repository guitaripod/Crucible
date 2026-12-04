import UIKit

/// The Home collection view. The first rail always fits below the hero at the top, but tvOS still
/// scrolls a focused row into view: a nudge that slides the hero text up under the tab bar, or,
/// when focus climbs back from a lower rail, a scroll that stops with that rail at the top of the
/// screen and the hero out of sight. While the first rail holds focus the system's scrolling is
/// therefore ignored and `bringHeroBack()` is the only thing that moves the view; focus on a
/// lower rail scrolls normally.
final class TVHomeCollectionView: TVCollectionView {
    var holdsHeroInPlace = true
    private var isPlacingHero = false

    override var contentOffset: CGPoint {
        get { super.contentOffset }
        set {
            guard !holdsHeroInPlace || isPlacingHero else { return }
            super.contentOffset = newValue
        }
    }

    override func setContentOffset(_ contentOffset: CGPoint, animated: Bool) {
        guard !holdsHeroInPlace || isPlacingHero else { return }
        super.setContentOffset(contentOffset, animated: animated)
    }

    /// Scrolls to the top, where the hero is fully in view.
    func bringHeroBack() {
        guard contentOffset.y != 0 else { return }
        isPlacingHero = true
        defer { isPlacingHero = false }
        TVMotion.animate(TVMetrics.Duration.heroReturn, options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]) { [self] in
            contentOffset = CGPoint(x: contentOffset.x, y: 0)
        }
    }
}
