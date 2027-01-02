import CrucibleCore
import MidgarCore
import UIKit

/// Holding the remote's Play/Pause anywhere in the app, the players included, goes to Eye Comfort's other light and leaves its
/// switch up for a few seconds. A click of Play/Pause does what it always did: a gesture that listens for it waits for the hold to
/// fail, which it does the moment the button comes up, and a view gets the press as it happens and loses it to the hold. Keeping
/// the press back until the hold has failed (`delaysTouchesBegan`) would give the view its end twice, and a card would play twice.
@MainActor
final class TVEyeComfortHold: NSObject, UIGestureRecognizerDelegate {
    private static let duration: TimeInterval = 0.45
    private static let playPause = NSNumber(value: UIPress.PressType.playPause.rawValue)
    private weak var window: UIWindow?
    private let hold = UILongPressGestureRecognizer()

    init(window: UIWindow) {
        self.window = window
        super.init()
        hold.addTarget(self, action: #selector(held(_:)))
        hold.allowedPressTypes = [Self.playPause]
        hold.minimumPressDuration = Self.duration
        hold.delegate = self
        window.addGestureRecognizer(hold)
    }

    @objc private func held(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, let root = window?.rootViewController else { return }
        TVEyeComfortSwitchViewController.press(over: root)
        MidgarLog.notice("Eye Comfort: held Play/Pause, now \(Preferences.eyeComfort)", category: .ui)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive press: UIPress) -> Bool {
        Preferences.eyeComfortHold
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        Preferences.eyeComfortHold && otherGestureRecognizer.allowedPressTypes.contains(Self.playPause)
    }
}
