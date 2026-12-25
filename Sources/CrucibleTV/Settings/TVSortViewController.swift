import CrucibleCore
import CrucibleDesign
import UIKit

/// The Sort By page of a list that looks like Settings: what to sort by, then the two directions of the choice, with checkmarks.
/// Select applies a choice at once; Back returns to the list in its new order.
final class TVSortViewController: TVSettingsScaffold {
    private let menu: @MainActor () -> ListSortMenu
    private let onSelect: @MainActor (String) -> Void
    private let heading: TVSettingsHeading

    init(list: String, menu: @escaping @MainActor () -> ListSortMenu, onSelect: @escaping @MainActor (String) -> Void) {
        self.menu = menu
        self.onSelect = onSelect
        heading = TVSettingsHeading(title: ListSortMenu.title, body: list)
        super.init()
        title = ListSortMenu.title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredFocusRowID: String? {
        menu().fields.firstIndex(where: \.isSelected).map { "sort.field.\($0)" }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        installHeading(heading)
        refreshRows()
    }

    override func rowDidSelect(_ id: String) {
        guard let choice = choices.first(where: { $0.id == id })?.choice, !choice.isSelected else { return }
        onSelect(choice.key)
        refreshRows()
    }

    private var choices: [(id: String, choice: ListSortMenu.Choice, symbol: String)] {
        let menu = menu()
        return menu.fields.enumerated().map { ("sort.field.\($0.offset)", $0.element, "line.3.horizontal.decrease") }
            + menu.directions.enumerated().map { ("sort.direction.\($0.offset)", $0.element, $0.offset == 0 ? "arrow.down" : "arrow.up") }
    }

    private func refreshRows() {
        setRows(choices.map { TVRowItem(id: $0.id, title: $0.choice.title, symbol: $0.symbol, accessory: $0.choice.isSelected ? .checkmark : .none) })
    }
}

extension TVSettingsScaffold {
    static let sortRowID = "list.sort"

    /// The row that leads a list the viewer can sort, saying how it is sorted now; nil for a list with nothing to choose.
    func sortRow(_ list: SortableList, items: [some ListSortable]) -> TVRowItem? {
        let menu = list.menu(for: items)
        guard menu.isWorthShowing else { return nil }
        return TVRowItem(
            id: Self.sortRowID,
            title: String(localized: "Sort", comment: "Button that opens the sort menu, not the verb"),
            value: menu.selectedTitle,
            symbol: "arrow.up.arrow.down",
            accessory: .chevron
        )
    }

    func openSort(_ list: SortableList, named name: String, items: @escaping @MainActor () -> [some ListSortable], onChange: @escaping @MainActor () -> Void) {
        TVNavigation.push(TVSortViewController(list: name, menu: { list.menu(for: items()) }, onSelect: { key in
            list.select(key: key)
            onChange()
        }), from: self)
    }
}
