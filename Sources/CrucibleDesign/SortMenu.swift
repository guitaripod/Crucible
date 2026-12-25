import CrucibleCore
import UIKit

/// The Sort menu of every list: what to sort by, then the two directions of the choice.
@MainActor
package enum SortMenu {
    package static var symbol: UIImage? { UIImage(systemName: "arrow.up.arrow.down") }

    /// The choices for a menu without a title of its own; `titled` false leaves naming them to the menu they go in.
    package static func elements(_ menu: ListSortMenu, titled: Bool = true, onSelect: @escaping @MainActor (String) -> Void) -> [UIMenuElement] {
        let fields = UIMenu(title: titled ? ListSortMenu.title : "", options: .displayInline, children: menu.fields.map { action($0, onSelect) })
        let directions = UIMenu(options: .displayInline, children: menu.directions.map { action($0, onSelect) })
        return menu.fields.isEmpty ? [directions] : [fields, directions]
    }

    package static func menu(_ menu: ListSortMenu, onSelect: @escaping @MainActor (String) -> Void) -> UIMenu {
        UIMenu(title: ListSortMenu.title, image: symbol, children: elements(menu, titled: false, onSelect: onSelect))
    }

    private static func action(_ choice: ListSortMenu.Choice, _ onSelect: @escaping @MainActor (String) -> Void) -> UIAction {
        UIAction(
            title: choice.title,
            image: choice.source.flatMap(BrandMark.init(source:))?.menuImage,
            state: choice.isSelected ? .on : .off
        ) { _ in
            guard !choice.isSelected else { return }
            Haptics.selection()
            onSelect(choice.key)
        }
    }
}
