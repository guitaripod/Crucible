import CrucibleCore
import CrucibleDesign
import UIKit

/// What the header above a library grid shows: the title and count, the watch-filter chips, the
/// Genre and Sort menus and the Browse Folders button.
struct TVLibraryHeaderContent: Hashable {
    struct Choice: Hashable {
        var key: String
        var title: String
        var isSelected: Bool
    }

    struct FacetMenu: Hashable {
        var facet: LibraryFacet
        var choices: [Choice]
        var selectedKey: String?
    }

    struct Handlers: Hashable {
        var onFacet: @MainActor (LibraryFacet, String?) -> Void = { _, _ in }
        var onFilter: @MainActor (LibraryWatchFilter) -> Void = { _ in }
        var onGenre: @MainActor (String?) -> Void = { _ in }
        var onBrowseFolders: @MainActor () -> Void = {}
        var onCollections: @MainActor () -> Void = {}
        var onForYouReport: @MainActor () -> Void = {}
        var manageMenu: @MainActor () -> UIMenu? = { nil }

        static func == (lhs: Handlers, rhs: Handlers) -> Bool { true }
        func hash(into hasher: inout Hasher) {}
    }

    var title: String
    var count: String?
    var chips: [TVChipItem]
    var genreTitle: String
    var isGenreSelected: Bool
    var genres: [Choice]
    var sort: TVSortChoice
    var facets: [FacetMenu] = []
    var showsManage = false
    var handlers = Handlers()
}

/// The header block that scrolls above the grid. It is updated in place, so a filter change never
/// rebuilds the view the focus is sitting on.
final class TVLibraryHeaderView: UIView {
    /// The buttons after the watch filters, in their default order; the raw values name them in the saved order.
    private enum Control: String {
        case genre, sort, filters, manage, collections, folders
    }

    private let titleView = TVScreenTitleView(clearsTabBar: false)
    private let row = TVArrangeableRow(order: .library) { id in
        Control(rawValue: id).map { "tv.library.\($0.rawValue)" } ?? "tv.chip.\(id)"
    }
    private lazy var upGuide = TVHeaderUpGuide(header: self)
    private var content: TVLibraryHeaderContent?

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = false
        row.onSelect = { [weak self] in self?.pressed($0) }
        row.onArranging = { [weak self] _ in self?.showTitle() }

        let stack = UIStackView(arrangedSubviews: [titleView, row])
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = Theme.Space.m
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        upGuide.focusMoved(context)
    }

    func configure(_ content: TVLibraryHeaderContent) {
        self.content = content
        showTitle()
        row.setChips(chips(for: content))
        upGuide.target = row.entryButton
    }

    func arrangeButtons() {
        row.beginArranging()
    }

    /// The title and count, or how to move the buttons while they are being arranged.
    private func showTitle() {
        guard let content else { return }
        titleView.configure(TVScreenTitleContent(title: content.title, summary: row.isArranging ? ArrangeCopy.remoteButtons : content.count))
    }

    private func pressed(_ id: String) {
        guard let handlers = content?.handlers else { return }
        switch Control(rawValue: id) {
        case .collections: handlers.onCollections()
        case .folders: handlers.onBrowseFolders()
        case .genre, .sort, .filters, .manage: break
        case nil: LibraryWatchFilter(rawValue: id).map(handlers.onFilter)
        }
    }

    private func chips(for content: TVLibraryHeaderContent) -> [TVArrangeableRow.Chip] {
        var chips = content.chips.map { TVArrangeableRow.Chip(id: $0.id, title: $0.title, symbol: $0.symbol, isSelected: $0.isSelected) }
        if !content.genres.isEmpty {
            chips.append(.init(id: Control.genre.rawValue, title: content.genreTitle, isSelected: content.isGenreSelected, menu: genreMenu(content)))
        }
        chips.append(.init(id: Control.sort.rawValue, title: content.sort.chipTitle, menu: sortMenu(content)))
        if !content.facets.isEmpty {
            let title = String(localized: "Filters", comment: "Button that opens the menu of extra library filters")
            let isFiltering = content.facets.contains { $0.selectedKey != nil }
            chips.append(.init(id: Control.filters.rawValue, title: title, isSelected: isFiltering, menu: filtersMenu(content)))
        }
        if content.showsManage, let manage = content.handlers.manageMenu() {
            chips.append(.init(id: Control.manage.rawValue, title: ManageCopy.menuTitle, menu: manage))
        }
        chips.append(.init(id: Control.collections.rawValue, title: String(localized: "Collections"), symbol: "rectangle.stack"))
        chips.append(.init(
            id: Control.folders.rawValue,
            title: String(localized: "Folders", comment: "Short name of the button that browses a library by its folders"),
            symbol: "folder",
            accessibilityLabel: String(localized: "Browse Folders")
        ))
        return chips
    }

    /// The Sort menu, ending in the way to rearrange the row for whoever has not held a button.
    private func sortMenu(_ content: TVLibraryHeaderContent) -> UIMenu {
        let arrange = UIAction(title: ArrangeCopy.arrangeButtons, image: UIImage(systemName: "arrow.left.arrow.right")) { [weak self] _ in
            self?.arrangeButtons()
        }
        var children = SortMenu.elements(content.sort.menu, titled: false, onSelect: content.sort.onSelect)
        if content.sort.menu.fields.contains({ $0.isSelected && $0.key == LibraryGridOptions.forYou }) {
            children.append(UIMenu(options: .displayInline, children: [UIAction(title: String(localized: "About This Order"), image: UIImage(systemName: "info.circle")) { [weak self] _ in
                self?.content?.handlers.onForYouReport()
            }]))
        }
        children.append(UIMenu(options: .displayInline, children: [arrange]))
        return UIMenu(title: ListSortMenu.title, children: children)
    }

    private func filtersMenu(_ content: TVLibraryHeaderContent) -> UIMenu {
        UIMenu(title: String(localized: "Filters", comment: "Button that opens the menu of extra library filters"), children: content.facets.map { menu in
            let all = UIAction(title: menu.facet.allTitle, state: menu.selectedKey == nil ? .on : .off) { [weak self] _ in
                self?.content?.handlers.onFacet(menu.facet, nil)
            }
            let choices = menu.choices.map { choice in
                UIAction(title: choice.title, state: choice.isSelected ? .on : .off) { [weak self] _ in
                    self?.content?.handlers.onFacet(menu.facet, choice.key)
                }
            }
            return UIMenu(title: menu.facet.title, image: UIImage(systemName: menu.facet.symbol), children: [all] + choices)
        })
    }

    private func genreMenu(_ content: TVLibraryHeaderContent) -> UIMenu {
        let all = UIAction(title: String(localized: "All Genres"), state: content.isGenreSelected ? .off : .on) { [weak self] _ in
            self?.content?.handlers.onGenre(nil)
        }
        let genres = content.genres.map { genre in
            UIAction(title: genre.title, state: genre.isSelected ? .on : .off) { [weak self] _ in
                self?.content?.handlers.onGenre(genre.key)
            }
        }
        return UIMenu(title: String(localized: "Genre"), children: [all] + genres)
    }
}

extension TVHostCell {
    /// Shows the Library header. The hosted view is kept between configurations, so a refresh never
    /// rebuilds the button the focus is on.
    func showLibraryHeader(_ content: TVLibraryHeaderContent) {
        let header = (hosted as? TVLibraryHeaderView) ?? {
            let created = TVLibraryHeaderView()
            host(created)
            return created
        }()
        header.configure(content)
    }
}
