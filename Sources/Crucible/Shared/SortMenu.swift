import CrucibleCore
import CrucibleDesign
import UIKit

extension SortMenu {
    /// A bar button whose menu is read each time it opens, so it always fits the titles on screen.
    static func barButtonItem(_ current: @escaping @MainActor () -> ListSortMenu, onSelect: @escaping @MainActor (String) -> Void) -> UIBarButtonItem {
        let deferred = UIDeferredMenuElement.uncached { completion in
            completion(elements(current(), onSelect: onSelect))
        }
        let item = UIBarButtonItem(title: String(localized: "Sort"), image: symbol, menu: UIMenu(children: [deferred]))
        item.accessibilityLabel = String(localized: "Sort")
        item.accessibilityIdentifier = "list.sort"
        return item
    }

    static func barButtonItem(_ list: SortableList, items: @escaping @MainActor () -> [some ListSortable], onChange: @escaping @MainActor () -> Void) -> UIBarButtonItem {
        barButtonItem({ list.menu(for: items()) }, onSelect: { key in
            list.select(key: key)
            onChange()
        })
    }
}
