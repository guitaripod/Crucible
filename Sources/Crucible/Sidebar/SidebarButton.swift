import CrucibleCore
import CrucibleDesign
import UIKit

/// The button that opens the phone's sidebar, at the leading end of every tab's first screen: the sidebar opens over
/// that screen only, so a screen further in keeps the place for its back button. A window the system gives a sidebar
/// of its own has no button, and a screen with leading items of its own keeps them.
@MainActor
enum SidebarButton {
    static let identifier = "sidebar.button"

    /// A new button for one screen's bar, since a bar item sits in one bar only.
    static func make(identifier: String = identifier, in screen: UIViewController) -> UIBarButtonItem {
        let item = UIBarButtonItem(image: UIImage(systemName: "sidebar.leading"), primaryAction: UIAction { [weak screen] _ in
            Haptics.selection()
            (screen?.tabBarController as? TabBarController)?.homeSidebar.toggle()
        })
        item.title = HomeSidebarCopy.title
        item.accessibilityLabel = HomeSidebarCopy.title
        item.accessibilityIdentifier = identifier
        return item
    }

    /// Gives `screen` the button when it is its tab's first screen in a window with this sidebar, and takes it away
    /// when it no longer is.
    static func offer(on screen: UIViewController) {
        let item = screen.navigationItem
        let shown = item.leftBarButtonItems ?? []
        let ours = shown.count == 1 && shown[0].accessibilityIdentifier == identifier
        guard shown.isEmpty || ours else { return }
        let wanted = wantsButton(screen)
        if wanted, !ours {
            item.leftBarButtonItem = make(in: screen)
        } else if !wanted, ours {
            item.leftBarButtonItem = nil
        }
    }

    /// A tab's first screen, in a tab of this window, while the window has this sidebar and not the system's.
    private static func wantsButton(_ screen: UIViewController) -> Bool {
        guard let navigation = screen.navigationController, navigation.viewControllers.first === screen,
              let tabBar = navigation.tabBarController as? TabBarController else { return false }
        return tabBar.homeSidebar.isAvailable
    }
}
