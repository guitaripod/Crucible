import CrucibleCore
import CrucibleDesign
import UIKit

/// Keeps Up and Down in the guide at one time of day, as every TV guide does.
///
/// The focus engine goes to the airing nearest the middle of the focused one, and beside a long film that is often what the next
/// channel shows later. A guide in the gap on either side of the focused row sends the press to what the neighbouring channel
/// shows at the time the viewer is at: now, until they go sideways to something later. A press that comes while the rows still scroll
/// finds no airing to aim the guide at, so the screen asks `heir` whether the engine went astray.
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

    /// Takes the time from an airing the viewer came to from outside the guide or went sideways to. Going to the channel above or
    /// below keeps it, and so does a move the viewer did not make, such as when the focused airing leaves the guide.
    func follow(_ context: UICollectionViewFocusUpdateContext) {
        if let path = context.nextFocusedIndexPath, let airing = airing(at: path) {
            let isOwnStep = !context.focusHeading.isDisjoint(with: [.left, .right])
            if context.previouslyFocusedIndexPath == nil || isOwnStep { moment = LiveGuideMath.column(of: airing, now: Date()) }
        }
        place()
    }

    /// Where a move up or down that is about to end at a later or an earlier airing should end instead. Nil for a move that keeps the time.
    func heir(of context: UICollectionViewFocusUpdateContext) -> IndexPath? {
        guard !context.focusHeading.isDisjoint(with: [.up, .down]), let from = context.previouslyFocusedIndexPath, let path = context.nextFocusedIndexPath,
              from.section != path.section, rows().indices.contains(path.section), let item = index(in: rows()[path.section]), item != path.item
        else { return nil }
        return IndexPath(item: item, section: path.section)
    }

    /// The place in `row` of what its channel shows at the time the viewer is at.
    func index(in row: [DateInterval]) -> Int? {
        let now = Date()
        return LiveGuideMath.index(at: moment.map { max($0, now) } ?? now, in: row)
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
              let item = index(in: rows[section]),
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
