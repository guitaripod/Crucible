import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// The Sort button of every list and its menu: what to sort by, then the two directions of the chosen one.
@MainActor
enum SortMenu {
    static let symbol: Symbol = "arrow.up.arrow.down"

    static func title(_ menu: ListSortMenu) -> String { String(localized: "Sort: \(menu.selectedTitle)") }

    /// Puts a Sort button on the title's line that shows the order in use, or takes it away from a list with nothing to
    /// sort. `choose` gets the key picked.
    static func show(_ menu: ListSortMenu?, on heading: ScreenTitleView, choose: @escaping (String) -> Void) {
        guard let menu, menu.isWorthShowing else {
            heading.accessory = nil
            return
        }
        let button = heading.accessory ?? ButtonView(style: .chip(selected: false), title: nil, symbol: "chevron.down", symbolTrailing: true)
        button.title = title(menu)
        button.onPress = { [weak button] in
            guard let button else { return }
            present(menu, from: button.frameInWindow, in: button.window, choose: choose)
        }
        heading.accessory = button
        heading.setNeedsLayout()
    }

    static func present(_ menu: ListSortMenu, from anchor: Rect, in window: Window?, choose: @escaping (String) -> Void) {
        guard let window else { return }
        ContextMenuView(anchor: anchor) { entries(menu, choose: choose) }.present(in: window)
    }

    private static func entries(_ menu: ListSortMenu, choose: @escaping (String) -> Void) -> [ContextMenuView.Entry] {
        func rows(_ choices: [ListSortMenu.Choice]) -> [ContextMenuView.Entry] {
            choices.map { choice in
                .action(.init(choice.title, isChecked: choice.isSelected) {
                    if !choice.isSelected { choose(choice.key) }
                })
            }
        }
        return [.section(ListSortMenu.title)] + rows(menu.fields) + (menu.directions.isEmpty ? [] : [.separator] + rows(menu.directions))
    }
}
