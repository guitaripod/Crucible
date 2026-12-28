import UIKit

/// Navigation rules shared by every tvOS screen: one guarded push, a Reduce-Motion-aware pop and the
/// navigation controller with its bar hidden that every tab and the launch root use.
@MainActor
enum TVNavigation {
    /// Pushes `controller` on the navigation stack that holds `presenter`. A second push while the
    /// first is still in flight, from a screen that is no longer on top, or under an alert or menu,
    /// is ignored: two quick clicks of the Siri Remote must not stack two identical detail screens.
    /// Returns whether the push happened.
    @discardableResult
    static func push(_ controller: UIViewController, from presenter: UIViewController) -> Bool {
        guard let navigation = presenter.navigationController,
              isOnTop(presenter, in: navigation),
              navigation.transitionCoordinator == nil,
              !blocksPush(presenter.presentedViewController)
        else { return false }
        navigation.setNavigationBarHidden(true, animated: false)
        navigation.pushViewController(controller, animated: TVMotion.animationsEnabled)
        return true
    }

    /// Puts `controller` in the place of the screen on top of `presenter`'s stack, the way a sibling page replaces the one it
    /// was opened from, under the same guards as `push`. Returns whether the replacement happened.
    @discardableResult
    static func replace(_ presenter: UIViewController, with controller: UIViewController) -> Bool {
        guard let navigation = presenter.navigationController,
              isOnTop(presenter, in: navigation),
              navigation.transitionCoordinator == nil,
              !blocksPush(presenter.presentedViewController)
        else { return false }
        navigation.setNavigationBarHidden(true, animated: false)
        navigation.setViewControllers(navigation.viewControllers.dropLast() + [controller], animated: TVMotion.animationsEnabled)
        return true
    }

    /// Puts `controller` in the place of `presenter` while a full-screen player covers both, so the player leaves to it as if
    /// it had been there all along. Returns whether the replacement happened.
    static func replaceCovered(_ presenter: UIViewController, with controller: UIViewController) -> Bool {
        guard let navigation = presenter.navigationController, navigation.topViewController === presenter,
              presenter.presentedViewController != nil else { return false }
        navigation.setNavigationBarHidden(true, animated: false)
        navigation.setViewControllers(navigation.viewControllers.dropLast() + [controller], animated: false)
        return true
    }

    @discardableResult
    static func pop(from presenter: UIViewController) -> Bool {
        guard let navigation = presenter.navigationController,
              isOnTop(presenter, in: navigation),
              navigation.transitionCoordinator == nil
        else { return false }
        navigation.setNavigationBarHidden(true, animated: false)
        navigation.popViewController(animated: TVMotion.animationsEnabled)
        return true
    }

    /// The screen the viewer is looking at under `root`'s tabs and navigation stacks.
    static func visibleScreen(under root: UIViewController) -> UIViewController {
        if let tabs = root as? UITabBarController, let selected = tabs.selectedViewController { return visibleScreen(under: selected) }
        if let navigation = root as? UINavigationController, let top = navigation.topViewController { return visibleScreen(under: top) }
        return root
    }

    /// The root of the window in front, for a player that comes back from the corner to wherever the viewer has got to.
    static var frontRoot: UIViewController? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first { $0.isKeyWindow } }.first?.rootViewController
    }

    static func topmost(over root: UIViewController) -> UIViewController {
        var top = root
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }

    static func makeNavigationController(root: UIViewController) -> UINavigationController {
        let navigation = UINavigationController(rootViewController: root)
        navigation.setNavigationBarHidden(true, animated: false)
        return navigation
    }

    /// An alert, menu or sheet over the presenter blocks a push. The search controller of the Search
    /// tab is always "presented" by its container and does not.
    private static func blocksPush(_ presented: UIViewController?) -> Bool {
        guard let presented else { return false }
        return !(presented is UISearchController)
    }

    private static func isOnTop(_ presenter: UIViewController, in navigation: UINavigationController) -> Bool {
        var candidate: UIViewController? = presenter
        while let controller = candidate {
            if controller === navigation.topViewController { return true }
            candidate = controller.parent
        }
        return false
    }
}
