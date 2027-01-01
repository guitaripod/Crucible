import CrucibleCore
import CrucibleDesign
import UIKit

/// A list's Sort chip: the menu it opens and what a choice does.
struct TVSortChoice: Hashable, Sendable {
    var menu: ListSortMenu
    var onSelect: @MainActor @Sendable (String) -> Void

    init(menu: ListSortMenu, onSelect: @escaping @MainActor @Sendable (String) -> Void) {
        self.menu = menu
        self.onSelect = onSelect
    }

    /// The chip of a list sorted on the device: it keeps the choice, then runs `onChange` to draw the list again. Nil for a list
    /// whose titles leave nothing to choose.
    @MainActor
    init?(_ list: SortableList, items: [some ListSortable], onChange: @escaping @MainActor @Sendable () -> Void) {
        let menu = list.menu(for: items)
        guard menu.isWorthShowing else { return nil }
        self.init(menu: menu) { key in
            list.select(key: key)
            onChange()
        }
    }

    var chipTitle: String { String(localized: "Sort: \(menu.selectedTitle)") }

    /// The same chip in the header of a shelf.
    @MainActor
    var headerChoice: TVSectionHeader.Choice {
        TVSectionHeader.Choice(title: chipTitle, isOn: false, menu: SortMenu.menu(menu, onSelect: onSelect), identifier: "tv.sort")
    }

    static func == (lhs: TVSortChoice, rhs: TVSortChoice) -> Bool { lhs.menu == rhs.menu }

    func hash(into hasher: inout Hasher) { hasher.combine(menu.spokenValue) }
}

/// What a pushed screen's title shows: the title, an optional summary on the same line (a count, a
/// weekly total) and an optional description below.
struct TVScreenTitleContent: Hashable, Sendable {
    var title: String
    var summary: String?
    var detail: String?
    /// Why the detail is drawn out of focus; it is a stand-in then, and this is what is read aloud.
    var detailCover: String?
    /// The Sort chip after the summary.
    var sort: TVSortChoice?

    init(title: String, summary: String? = nil, detail: String? = nil, sort: TVSortChoice? = nil) {
        self.title = title
        self.summary = summary
        self.detail = detail
        self.sort = sort
    }

    var spokenText: String {
        [title, summary, detailCover ?? detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ")
    }
}

/// The one title of a pushed screen: title2 with an optional summary on its baseline and an optional
/// description below that is limited to a `TVMetrics.Column`, and read by VoiceOver as one header element.
/// Host it as a non-focusable collection cell (`TVScreenTitleView.registration()` with
/// `section()`), as a section header (`headerRegistration()` with `headerItem()`), or put the view
/// anywhere else. With `clearsTabBar` it keeps `TVMetrics.tabBarClearance` free above the title, so
/// every pushed screen starts at the same y under the floating tab bar.
final class TVScreenTitleView: UIView {
    static let headerKind = "tv.screenTitle.header"

    private let titleLabel = UILabel()
    private let summaryLabel = UILabel()
    private let detailLabel = CoverableLabel()
    private let sortButton = UIButton(type: .system)
    private var upGuide: TVHeaderUpGuide?
    private var content = TVScreenTitleContent(title: "")

    init(clearsTabBar: Bool = true, column: CGFloat = TVMetrics.Column.wide) {
        super.init(frame: .zero)
        titleLabel.font = TVFont.screenTitle
        titleLabel.textColor = Theme.Color.label
        titleLabel.numberOfLines = 2
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        summaryLabel.font = TVFont.screenSummary
        summaryLabel.textColor = Theme.Color.labelSecondary
        summaryLabel.adjustsFontSizeToFitWidth = true
        summaryLabel.minimumScaleFactor = 0.8
        detailLabel.font = TVFont.screenDetail
        detailLabel.textColor = Theme.Color.labelSecondary
        detailLabel.numberOfLines = 0

        let line = UIStackView(arrangedSubviews: [titleLabel, summaryLabel])
        line.axis = .horizontal
        line.alignment = .lastBaseline
        line.spacing = Theme.Space.m

        sortButton.isHidden = true
        sortButton.accessibilityIdentifier = "tv.sort"
        sortButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        let heading = UIStackView(arrangedSubviews: [line, sortButton])
        heading.axis = .horizontal
        heading.alignment = .center
        heading.spacing = Theme.Space.l

        let stack = UIStackView(arrangedSubviews: [heading, detailLabel])
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = Theme.Space.s
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: clearsTabBar ? TVMetrics.tabBarClearance : 0),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Space.xs),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            detailLabel.widthAnchor.constraint(lessThanOrEqualToConstant: column),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .header
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ content: TVScreenTitleContent) {
        self.content = content
        titleLabel.text = content.title
        summaryLabel.text = content.summary
        summaryLabel.isHidden = (content.summary ?? "").isEmpty
        detailLabel.show(content.detail.map { CoverableText(standIn: $0, isCovered: content.detailCover != nil) })
        detailLabel.isHidden = (content.detail ?? "").isEmpty
        accessibilityLabel = content.spokenText
        showSort(content.sort)
    }

    /// Shows the Sort chip and sends Up from the grid to it. VoiceOver then reads the title and the chip as two elements.
    private func showSort(_ sort: TVSortChoice?) {
        sortButton.isHidden = sort == nil
        isAccessibilityElement = sort == nil
        titleLabel.isAccessibilityElement = sort != nil
        titleLabel.accessibilityLabel = content.spokenText
        titleLabel.accessibilityTraits = .header
        summaryLabel.isAccessibilityElement = false
        guard let sort else {
            sortButton.menu = nil
            upGuide?.target = nil
            return
        }
        TVButton.configure(menu: SortMenu.menu(sort.menu, onSelect: sort.onSelect), title: sort.chipTitle, style: .chip(selected: false), on: sortButton)
        sortButton.accessibilityValue = sort.menu.selectedDirection
        if upGuide == nil { upGuide = TVHeaderUpGuide(header: self) }
        upGuide?.target = sortButton
    }

    override var canBecomeFocused: Bool { false }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        upGuide?.focusMoved(context)
    }

    /// A non-focusable cell hosting the title; the identifier of the cell is `tv.screenTitle`.
    static func registration(clearsTabBar: Bool = true, column: CGFloat = TVMetrics.Column.wide) -> UICollectionView.CellRegistration<TVHostCell, TVScreenTitleContent> {
        UICollectionView.CellRegistration<TVHostCell, TVScreenTitleContent> { cell, _, content in
            let view = (cell.hosted as? TVScreenTitleView) ?? {
                let created = TVScreenTitleView(clearsTabBar: clearsTabBar, column: column)
                cell.host(created)
                return created
            }()
            view.configure(content)
        }
    }

    /// A full-width section for the title cell; the cell sizes itself to its text.
    static func section(clearsTabBar: Bool = true) -> NSCollectionLayoutSection {
        let height = NSCollectionLayoutDimension.estimated((clearsTabBar ? TVMetrics.tabBarClearance : 0) + 100)
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: height)
        let item = NSCollectionLayoutItem(layoutSize: size)
        let section = NSCollectionLayoutSection(group: NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [item]))
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: TVMetrics.shelfTopInset, trailing: 0)
        return section
    }

    /// The title as a section header: attach `headerItem()` to a section's `boundarySupplementaryItems`.
    static func headerRegistration(
        clearsTabBar: Bool = true,
        content: @escaping @MainActor (IndexPath) -> TVScreenTitleContent?
    ) -> UICollectionView.SupplementaryRegistration<TVScreenTitleHeaderView> {
        UICollectionView.SupplementaryRegistration<TVScreenTitleHeaderView>(elementKind: headerKind) { header, _, indexPath in
            header.configure(content(indexPath), clearsTabBar: clearsTabBar)
        }
    }

    static func headerItem(clearsTabBar: Bool = true) -> NSCollectionLayoutBoundarySupplementaryItem {
        NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: NSCollectionLayoutSize(
                widthDimension: .fractionalWidth(1),
                heightDimension: .estimated((clearsTabBar ? TVMetrics.tabBarClearance : 0) + 100)
            ),
            elementKind: headerKind,
            alignment: .top
        )
    }
}

extension UICollectionView {
    /// Headers are not items, so a redraw that keeps them leaves the title as it was; this brings the one on screen up to date.
    func refreshScreenTitle(_ content: TVScreenTitleContent) {
        for case let header as TVScreenTitleHeaderView in visibleSupplementaryViews(ofKind: TVScreenTitleView.headerKind) {
            header.update(content)
        }
    }
}

/// The supplementary view that hosts a `TVScreenTitleView`, kept from one update to the next so its Sort chip keeps focus.
final class TVScreenTitleHeaderView: UICollectionReusableView {
    private var title: TVScreenTitleView?

    func configure(_ content: TVScreenTitleContent?, clearsTabBar: Bool) {
        guard let content else {
            title?.removeFromSuperview()
            title = nil
            return
        }
        if title == nil { title = install(TVScreenTitleView(clearsTabBar: clearsTabBar)) }
        title?.configure(content)
    }

    func update(_ content: TVScreenTitleContent) {
        title?.configure(content)
    }

    private func install(_ view: TVScreenTitleView) -> TVScreenTitleView {
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: topAnchor),
            view.bottomAnchor.constraint(equalTo: bottomAnchor),
            view.leadingAnchor.constraint(equalTo: leadingAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        return view
    }
}
