import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

extension LibraryGridOptions {
    static func optionsImage(filtering: Bool) -> UIImage? {
        UIImage(systemName: filtering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
    }
}

/// The trailing "folders" button shared by the library host and stand-alone grids: one tap to the library's folders.
@MainActor
enum LibraryFoldersButton {
    static func barButtonItem(open: @escaping @MainActor () -> Void) -> UIBarButtonItem {
        let item = UIBarButtonItem(title: String(localized: "Browse Folders"), image: UIImage(systemName: "folder"), primaryAction: UIAction { _ in open() }, menu: nil)
        item.accessibilityLabel = String(localized: "Browse Folders")
        item.accessibilityIdentifier = "library.folders"
        return item
    }
}

/// The trailing "grid size" control shared by the library host and stand-alone grids. The menu is
/// built lazily on every open so its checkmark always reflects the stored preference, and each
/// choice names the columns it gives at the grid's current width (`width`) and card shape (`aspect`),
/// which on a large screen is more than the phone's two or three.
@MainActor
enum LibraryGridSizeMenu {
    static func barButtonItem(
        width: @escaping @MainActor () -> CGFloat,
        aspect: @escaping @MainActor () -> CGFloat,
        onChange: @escaping @MainActor @Sendable () -> Void
    ) -> UIBarButtonItem {
        let item = UIBarButtonItem(image: UIImage(systemName: "square.grid.2x2"), menu: menu(width: width, aspect: aspect, onChange: onChange))
        item.title = String(localized: "Grid Size")
        item.accessibilityLabel = String(localized: "Grid Size")
        return item
    }

    static func menu(
        width: @escaping @MainActor () -> CGFloat,
        aspect: @escaping @MainActor () -> CGFloat,
        onChange: @escaping @MainActor @Sendable () -> Void
    ) -> UIMenu {
        let deferred = UIDeferredMenuElement.uncached { completion in
            let current = Preferences.libraryColumns
            let large = Theme.gridColumns(forWidth: width(), preferred: 2, aspect: aspect())
            let compact = Theme.gridColumns(forWidth: width(), preferred: 3, aspect: aspect())
            let dense = Theme.gridColumns(forWidth: width(), preferred: 4, aspect: aspect())
            completion([
                action(title: String(localized: "Large (\(large) columns)", comment: "Grid size menu choice with the number of columns it gives; one column when the artwork is landscape"), symbol: "square.grid.2x2", columns: 2, current: current, onChange: onChange),
                action(title: String(localized: "Compact (\(compact) columns)"), symbol: "square.grid.3x3", columns: 3, current: current, onChange: onChange),
                action(title: String(localized: "Dense (\(dense) columns)", comment: "Grid size menu choice: smaller posters without titles, with the number of columns it gives"), symbol: "square.grid.4x3.fill", columns: 4, current: current, onChange: onChange),
            ])
        }
        return UIMenu(title: String(localized: "Grid Size"), children: [deferred])
    }

    private static func action(
        title: String,
        symbol: String,
        columns: Int,
        current: Int,
        onChange: @escaping @MainActor @Sendable () -> Void
    ) -> UIAction {
        UIAction(title: title, image: UIImage(systemName: symbol), state: current == columns ? .on : .off) { _ in
            guard set(columns) else { return }
            onChange()
        }
    }

    /// Stores the column preference; false when it already held `columns`.
    @discardableResult
    static func set(_ columns: Int) -> Bool {
        guard Preferences.libraryColumns != columns else { return false }
        Preferences.libraryColumns = columns
        Haptics.selection()
        MidgarLog.info("Library grid columns -> \(columns)", category: .ui)
        return true
    }
}
