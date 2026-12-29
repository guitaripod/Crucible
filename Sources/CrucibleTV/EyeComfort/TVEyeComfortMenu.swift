import CrucibleCore
@preconcurrency import UIKit

/// Eye Comfort's button in a player's transport bar: one press goes to the other light and leaves the switch up for the remote.
@MainActor
enum TVEyeComfortMenu {
    static func item() -> UIAction {
        UIAction(title: EyeComfortCopy.title, image: UIImage(systemName: EyeComfortCopy.symbol), state: Preferences.eyeComfort == .off ? .off : .on) { _ in
            guard let root = TVNavigation.frontRoot else { return EyeComfort.press() }
            TVEyeComfortSwitchViewController.press(over: root)
        }
    }
}
