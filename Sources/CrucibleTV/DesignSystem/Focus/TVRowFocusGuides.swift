import UIKit

/// Full-width focus guides just above and below a vertical collection's short rows, such as chip rows and a hero's buttons.
///
/// The focus engine looks for the next item along the focused item's own column. A row narrower than the screen, or one
/// scrolled sideways, leaves that column empty: a press up or down from past its end skips the row or goes nowhere, and a
/// chip past the end of the row above can never reach the tab bar. Each guide sends that press to the row's item nearest
/// the focused one, and only while focus is on the other side of the row, so moving out of the row is never caught.
@MainActor
final class TVRowFocusGuides {
    private struct Row {
        let above: UIFocusGuide
        let below: UIFocusGuide
        let aboveTop: NSLayoutConstraint
        let belowTop: NSLayoutConstraint
    }

    private static let thickness: CGFloat = 4

    private unowned let collectionView: TVCollectionView
    private let sections: () -> [Int]
    private var rows: [Row] = []

    /// `sections` answers the indexes of the rows to guide into, in any order, each time the guides are placed.
    init(collectionView: TVCollectionView, sections: @escaping () -> [Int]) {
        self.collectionView = collectionView
        self.sections = sections
        collectionView.onLayout = { [weak self] in self?.update() }
    }

    /// Places each guide at its row's edges and points it at the row's item nearest the focused one. Runs after every
    /// layout pass of the collection; call it after a focus move too, which need not lay anything out.
    func update() {
        let guided = sections()
        while rows.count < guided.count { rows.append(makeRow()) }
        let focused = UIFocusSystem.focusSystem(for: collectionView)?.focusedItem as? UIView
        let focusedSection = focused.flatMap(section(of:))
        for (index, row) in rows.enumerated() {
            guard index < guided.count,
                  let focused,
                  let focusedSection,
                  let span = verticalSpan(of: guided[index]),
                  let target = nearestCell(in: guided[index], to: focused)
            else {
                row.above.isEnabled = false
                row.below.isEnabled = false
                continue
            }
            row.aboveTop.settle(at: span.lowerBound - Self.thickness)
            row.belowTop.settle(at: span.upperBound)
            row.above.preferredFocusEnvironments = [target]
            row.below.preferredFocusEnvironments = [target]
            row.above.isEnabled = focusedSection < guided[index]
            row.below.isEnabled = focusedSection > guided[index]
        }
    }

    private func makeRow() -> Row {
        let above = UIFocusGuide()
        let below = UIFocusGuide()
        above.isEnabled = false
        below.isEnabled = false
        let aboveTop = collectionView.pinAcross(above, thickness: Self.thickness)
        let belowTop = collectionView.pinAcross(below, thickness: Self.thickness)
        return Row(above: above, below: below, aboveTop: aboveTop, belowTop: belowTop)
    }

    /// The top and bottom of a row's items in content coordinates, which a sideways-scrolling row keeps.
    private func verticalSpan(of section: Int) -> ClosedRange<CGFloat>? {
        guard section < collectionView.numberOfSections,
              collectionView.numberOfItems(inSection: section) > 0,
              let frame = collectionView.layoutAttributesForItem(at: IndexPath(item: 0, section: section))?.frame
        else { return nil }
        return frame.minY...frame.maxY
    }

    /// The on-screen cell of `section` whose centre is horizontally closest to the focused view's.
    private func nearestCell(in section: Int, to focused: UIView) -> UICollectionViewCell? {
        let visible = collectionView.convert(collectionView.bounds, to: nil)
        let x = focused.convert(focused.bounds, to: nil).midX
        return collectionView.indexPathsForVisibleItems
            .filter { $0.section == section }
            .compactMap { collectionView.cellForItem(at: $0) }
            .map { (cell: $0, frame: $0.convert($0.bounds, to: nil)) }
            .filter { $0.frame.maxX > visible.minX && $0.frame.minX < visible.maxX }
            .min { abs($0.frame.midX - x) < abs($1.frame.midX - x) }?
            .cell
    }

    /// The section of the cell or section header holding `view`, or nil when focus is outside the collection.
    private func section(of view: UIView) -> Int? {
        var candidate: UIView? = view
        while let current = candidate, current !== collectionView {
            if let cell = current as? UICollectionViewCell { return collectionView.indexPath(for: cell)?.section }
            if let header = current as? UICollectionReusableView {
                let kind = UICollectionView.elementKindSectionHeader
                return collectionView.indexPathsForVisibleSupplementaryElements(ofKind: kind)
                    .first { collectionView.supplementaryView(forElementKind: kind, at: $0) === header }?
                    .section
            }
            candidate = current.superview
        }
        return nil
    }
}

extension UICollectionView {
    /// Adds a focus guide across the visible width, `thickness` tall, at a content height the returned constraint sets.
    func pinAcross(_ guide: UIFocusGuide, thickness: CGFloat) -> NSLayoutConstraint {
        addLayoutGuide(guide)
        let top = guide.topAnchor.constraint(equalTo: contentLayoutGuide.topAnchor)
        NSLayoutConstraint.activate([
            top,
            guide.heightAnchor.constraint(equalToConstant: thickness),
            guide.leadingAnchor.constraint(equalTo: frameLayoutGuide.leadingAnchor),
            guide.trailingAnchor.constraint(equalTo: frameLayoutGuide.trailingAnchor),
        ])
        return top
    }
}

extension NSLayoutConstraint {
    /// Changes the constant only when it moved, so what is placed inside a layout pass settles after one more pass.
    func settle(at value: CGFloat) {
        if abs(constant - value) > 0.5 { constant = value }
    }
}
