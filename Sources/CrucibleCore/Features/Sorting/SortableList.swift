import Foundation

/// One list with a Sort button: where its order is kept, the order it starts in and the fields it can offer. The choice is
/// kept per `scope`, so a playlist put in order by year stays that way while the next one keeps its own.
package struct SortableList: Sendable {
    package let scope: String
    package let fields: [ListSortField]
    package let initial: ListSort
    package let standard: Standard

    /// What the list calls the order it came in, and what turning that order round means.
    package enum Standard: Equatable, Sendable {
        /// An order of its own, such as Playlist Order, that reads In Order or Reversed.
        case named(String)
        /// A list that arrives with the latest first, by the date the title names, so it reads Newest First or Oldest First.
        case newestFirst(String)

        var title: String {
            switch self {
            case .named(let title), .newestFirst(let title): return title
            }
        }

        func directionTitle(ascending: Bool) -> String {
            switch self {
            case .named: return ListSortField.standard.directionTitle(ascending: ascending)
            case .newestFirst: return ListSortField.dateAdded.directionTitle(ascending: !ascending)
            }
        }
    }

    package init(scope: String, fields: [ListSortField], initial: ListSort? = nil, standard: Standard = .named(ListSortField.standard.title)) {
        self.scope = scope
        self.fields = fields
        self.initial = initial ?? ListSort(fields.first ?? .title)
        self.standard = standard
    }

    package var storageKey: String { "listSort.\(scope)" }

    package func current(in defaults: UserDefaults = .standard) -> ListSort {
        guard let sort = defaults.string(forKey: storageKey).flatMap(ListSort.init(key:)), fields.contains(sort.field) else { return initial }
        return sort
    }

    package func select(_ sort: ListSort, in defaults: UserDefaults = .standard) {
        guard fields.contains(sort.field) else { return }
        if sort == initial {
            defaults.removeObject(forKey: storageKey)
        } else {
            defaults.set(sort.key, forKey: storageKey)
        }
    }

    package func select(key: String, in defaults: UserDefaults = .standard) {
        ListSort(key: key).map { select($0, in: defaults) }
    }

    package func sorted<Item: ListSortable>(_ items: [Item], in defaults: UserDefaults = .standard) -> [Item] {
        current(in: defaults).sorted(items)
    }

    /// Whether the list shows the order it came in, the only one its titles can be moved in by hand.
    package func isStandard(in defaults: UserDefaults = .standard) -> Bool {
        current(in: defaults) == ListSort(.standard)
    }

    package func title(of field: ListSortField) -> String {
        field == .standard ? standard.title : field.title
    }

    private func directionTitle(ascending: Bool, of field: ListSortField) -> String {
        field == .standard ? standard.directionTitle(ascending: ascending) : field.directionTitle(ascending: ascending)
    }

    /// The menu for `items`: the list's own order, the chosen field, and every field the titles differ in.
    package func menu<Item: ListSortable>(for items: [Item], in defaults: UserDefaults = .standard) -> ListSortMenu {
        let current = current(in: defaults)
        return menu(offering: fields.filter { $0 == .standard || $0 == current.field || Self.differs(items, in: $0) }, current: current, isWorthShowing: items.count > 1)
    }

    /// The menu with every field, for a list the server sorts and whose titles have not all been read.
    package func fullMenu(in defaults: UserDefaults = .standard) -> ListSortMenu {
        menu(offering: fields, current: current(in: defaults))
    }

    private func menu(offering offered: [ListSortField], current: ListSort, isWorthShowing: Bool = true) -> ListSortMenu {
        ListSortMenu(
            fields: offered.map { field in
                let isSelected = field == current.field
                return .init(key: isSelected ? current.key : ListSort(field).key, title: title(of: field), isSelected: isSelected)
            },
            directions: [current.field.startsAscending, !current.field.startsAscending].map { ascending in
                .init(
                    key: ListSort(current.field, ascending: ascending).key,
                    title: directionTitle(ascending: ascending, of: current.field),
                    isSelected: ascending == current.ascending
                )
            },
            isWorthShowing: isWorthShowing
        )
    }

    private static func differs<Item: ListSortable>(_ items: [Item], in field: ListSortField) -> Bool {
        var first: ListSortValue??
        for item in items {
            let value = item.sortValue(field)
            guard let known = first else {
                first = .some(value)
                continue
            }
            if known != value { return true }
        }
        return false
    }
}
