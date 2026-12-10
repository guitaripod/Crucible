@preconcurrency import UIKit

/// Long-press menus built as inline sections, so a poster's menu reads in parts — play, save, mark, go, manage — instead
/// of one list that runs past the fold with no rhythm.
@MainActor
enum MenuSections {
    static func menu(title: String? = nil, _ groups: [[UIMenuElement]]) -> UIMenu {
        UIMenu(title: title ?? "", children: sections(groups))
    }

    /// The groups as inline menus, for a deferred menu whose sections are only known when it opens.
    static func sections(_ groups: [[UIMenuElement]]) -> [UIMenuElement] {
        groups.filter { !$0.isEmpty }.map { UIMenu(options: .displayInline, children: $0) }
    }
}
