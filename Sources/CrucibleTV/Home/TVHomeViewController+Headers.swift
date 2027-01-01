import CrucibleCore
import CrucibleDesign
import CrucibleStats
import MidgarCore
import UIKit

extension TVHomeViewController {
    func sectionHeader(at indexPath: IndexPath) -> TVSectionHeader? {
        guard var header = plainHeader(at: indexPath) else { return nil }
        let row = section(at: indexPath)?.homeRow
        header.onHold = { [weak self] in self?.arrangeRows(carrying: row) }
        guard indexPath.section == firstHeaderSectionIndex else { return header }
        let budget = feed.arrangement.budget
        header.choice = TVSectionHeader.Choice(
            title: TonightCopy.choiceTitle(budget),
            isOn: budget != .any,
            menu: Self.tonightMenu(current: budget),
            identifier: "home.tonight"
        )
        if section(at: indexPath) != .nothingFits {
            header.secondaryText = TonightCopy.endsBy(budget)
        }
        return header
    }

    /// Home's rows with their order in the viewer's hands, `row` already picked up.
    func arrangeRows(carrying row: HomeRow? = nil) {
        TVNavigation.push(TVHomeRowsViewController(arranging: true, carrying: row), from: self)
    }

    /// The way to the same screen in the menu a held card opens, for the rows whose titles hold nothing to press.
    func arrangeRowsElement(at indexPath: IndexPath) -> UIMenuElement {
        let row = section(at: indexPath)?.homeRow
        return UIMenu(options: .displayInline, children: [
            UIAction(title: ArrangeCopy.arrangeRows, image: UIImage(systemName: "arrow.up.arrow.down")) { [weak self] _ in self?.arrangeRows(carrying: row) },
        ])
    }

    func section(at indexPath: IndexPath) -> TVHomeSection? {
        dataSource.snapshot().sectionIdentifiers[safe: indexPath.section]
    }

    private func plainHeader(at indexPath: IndexPath) -> TVSectionHeader? {
        guard let section = section(at: indexPath) else { return nil }
        if section == .nothingFits { return TVSectionHeader(title: "") }
        if section == .rateWatched { return TVSectionHeader(title: RatingAskCopy.rowTitle) }
        if section == .watchlistReleases { return TVSectionHeader(title: WatchlistReleaseCopy.rowTitle) }
        if section == .topTen { return TVSectionHeader(title: TopTenCopy.rowTitle(server: ServerBootstrap.connection()?.serverName)) }
        guard let bucket = section.bucket else { return nil }
        let title = feed.arrangement.title(for: bucket)
        guard bucket != .continueWatching, !feed.arrangement.shelf(for: bucket).isEmpty else { return TVSectionHeader(title: title) }
        return TVSectionHeader(title: title, seeAllAction: { [weak self] in self?.showAll(bucket) })
    }

    /// The first shelf with a header carries Tonight I have, so the choice sits right under the hero whatever rows are on.
    private var firstHeaderSectionIndex: Int? {
        dataSource.snapshot().sectionIdentifiers.firstIndex { ![.hero, .invitations, .week].contains($0) }
    }

    /// One entry per time, the current one checked; choosing one keeps it for the night and redraws Home.
    private static func tonightMenu(current: TonightBudget) -> UIMenu {
        UIMenu(title: TonightCopy.prompt, options: .singleSelection, children: TonightBudget.allCases.map { budget in
            UIAction(title: budget.title, discoverabilityTitle: TonightCopy.hint(budget), state: budget == current ? .on : .off) { _ in
                TonightBudgetStore.set(budget)
            }
        })
    }

    /// A new budget re-sorts what is loaded; focus returns to the Tonight I have chip wherever the redraw put it. The cards
    /// that stay show the same titles, so they are not drawn again, and nothing is fetched.
    func budgetChanged() {
        feed.reapplyLibraryVisibility()
        render(animated: true, redrawingCards: false)
        guard viewIfLoaded?.window != nil, let index = firstHeaderSectionIndex else { return }
        collectionView.layoutIfNeeded()
        let header = collectionView.supplementaryView(forElementKind: TVShelf.headerKind, at: IndexPath(item: 0, section: index)) as? TVSectionHeaderView
        guard let chip = header?.choiceButton, !chip.isHidden else { return }
        pendingFocus = chip
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
        pendingFocus = nil
    }

    /// Headers are not items, so a redraw that keeps a shelf leaves its header as it was; this brings each one up to date.
    func refreshHeaders() {
        for indexPath in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: TVShelf.headerKind) {
            (collectionView.supplementaryView(forElementKind: TVShelf.headerKind, at: indexPath) as? TVSectionHeaderView)?
                .configure(sectionHeader(at: indexPath))
        }
    }
}
