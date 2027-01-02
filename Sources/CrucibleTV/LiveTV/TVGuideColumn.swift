import CrucibleCore
import CrucibleDesign
import UIKit

/// Keeps Up and Down in the guide at one time of day, as every TV guide does.
///
/// The focus engine goes to the airing nearest the middle of the focused one, and beside a long film that is often what the next
/// channel shows later. A guide in the gap on either side of the focused row sends the press to what the neighbouring channel
/// shows at the time the viewer is at: now, until they go sideways to something later.
@MainActor
final class TVGuideColumn {
    private static let thickness: CGFloat = 4

    private unowned let collectionView: TVCollectionView
    private let rows: () -> [[DateInterval]]
    private let above = UIFocusGuide()
    private let below = UIFocusGuide()
    private let aboveTop: NSLayoutConstraint
    private let belowTop: NSLayoutConstraint
    /// The time the viewer is at, or nil for now, which moves on with the clock.
    private var moment: Date?

    /// `rows` answers what each channel's airings span, by section and item.
    init(collectionView: TVCollectionView, rows: @escaping () -> [[DateInterval]]) {
        self.collectionView = collectionView
        self.rows = rows
        above.isEnabled = false
        below.isEnabled = false
        aboveTop = collectionView.pinAcross(above, thickness: Self.thickness)
        belowTop = collectionView.pinAcross(below, thickness: Self.thickness)
        collectionView.onLayout = { [weak self] in self?.place() }
    }

    /// Takes the time from an airing the focus reached any other way than from the channel above or below it.
    func follow(_ context: UICollectionViewFocusUpdateContext) {
        if let path = context.nextFocusedIndexPath, let airing = airing(at: path) {
            let isAlongTheColumn = context.previouslyFocusedIndexPath != nil && !context.focusHeading.isDisjoint(with: [.up, .down])
            if !isAlongTheColumn { moment = LiveGuideMath.column(of: airing, now: Date()) }
        }
        place()
    }

    private func airing(at path: IndexPath) -> DateInterval? {
        let rows = rows()
        guard rows.indices.contains(path.section), rows[path.section].indices.contains(path.item) else { return nil }
        return rows[path.section][path.item]
    }

    /// Points each guide at its channel's airing, and switches it off where there is none on the screen.
    private func place() {
        let focused = TVPlayPauseShortcut.focusedIndexPath(in: collectionView)?.section
        aim(above, aboveTop, at: focused.map { $0 - 1 }) { $0.maxY }
        aim(below, belowTop, at: focused.map { $0 + 1 }) { $0.minY - Theme.LiveGuide.rowSpacing }
    }

    /// `gap` answers where the gap between the focused row and the one at `section` begins, from the frame of an airing there.
    private func aim(_ guide: UIFocusGuide, _ top: NSLayoutConstraint, at section: Int?, gap: (CGRect) -> CGFloat) {
        let rows = rows()
        guard let section, rows.indices.contains(section),
              let item = LiveGuideMath.index(at: moment ?? Date(), in: rows[section]),
              let cell = collectionView.cellForItem(at: IndexPath(item: item, section: section))
        else {
            guide.isEnabled = false
            return
        }
        top.settle(at: gap(cell.frame) + (Theme.LiveGuide.rowSpacing - Self.thickness) / 2)
        guide.preferredFocusEnvironments = [cell]
        guide.isEnabled = true
    }
}
