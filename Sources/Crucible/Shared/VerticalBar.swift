import UIKit

/// Whether the system draws a screen's bars down a side edge rather than across its top and bottom: true on an
/// iPhone Duo's outer display and on its inner display held sideways.
///
/// Read from the traits every time, never from the device, because one window gains and loses the bar by folding,
/// turning or sharing the screen. While it is vertical the navigation item's buttons stack at the top and the view
/// controller's toolbar items dock at the foot.
enum VerticalBar {
    static func isPresent(in traits: UITraitCollection?) -> Bool {
        #if canImport(UIKit, _version: 9127.0.85)
        guard #available(iOS 27.1, *), let traits else { return false }
        return traits.verticalBarEdge == .leading || traits.verticalBarEdge == .trailing
        #else
        return false
        #endif
    }

    /// Calls `changed` whenever a trait that can move the screen's bars changes.
    @MainActor
    static func observe<Controller: UIViewController>(
        _ controller: Controller, _ changed: @escaping @MainActor (Controller) -> Void
    ) {
        #if canImport(UIKit, _version: 9127.0.85)
        guard #available(iOS 27.1, *) else { return }
        controller.registerForTraitChanges(UITraitCollection.systemTraitsAffectingVerticalBarEdge) {
            (observed: Controller, _: UITraitCollection) in
            MainActor.assumeIsolated { changed(observed) }
        }
        #endif
    }

    /// The foot of the bar: `items`, or no toolbar at all while the bars run across the screen.
    @MainActor
    static func show(_ items: [UIBarButtonItem]?, on controller: UIViewController) {
        guard let navigation = controller.navigationController else { return }
        controller.toolbarItems = items
        navigation.setToolbarHidden(items == nil, animated: false)
    }

    /// Asks an item to stay in the bar ahead of its neighbours, or to be the first to leave for overflow.
    @MainActor
    static func rank(_ item: UIBarButtonItem, _ rank: Rank) {
        #if canImport(UIKit, _version: 9127.0.85)
        guard #available(iOS 27.0, *) else { return }
        switch rank {
        case .keep: item.visibilityPriority = .high
        case .standard: item.visibilityPriority = .standard
        case .first: item.visibilityPriority = .low
        }
        #endif
    }

    enum Rank { case keep, standard, first }

    /// A tool item with the icon and the title the system needs to draw it down a side edge and to name it in overflow.
    static func item(title: String, symbol: String, action: @escaping @MainActor () -> Void) -> UIBarButtonItem {
        let primary = UIAction(title: title, image: UIImage(systemName: symbol)) { _ in
            MainActor.assumeIsolated { action() }
        }
        return UIBarButtonItem(primaryAction: primary)
    }
}
