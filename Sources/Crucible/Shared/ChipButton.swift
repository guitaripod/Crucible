import UIKit

/// A chip that can open a menu and also be held to start arranging its row. A menu button opens on touch down, which would
/// win over every hold, so under a finger this one waits for the tap to end; a keyboard, a pointer's secondary click and
/// VoiceOver open it as they open any menu.
final class ChipButton: UIButton {
    /// Whether the row this chip is in can be arranged.
    var waitsForTap = false
    private var opensNow = false

    private var hasTouch: Bool {
        if #available(iOS 17.4, *) { return waitsForTap && isTracking && !opensNow }
        return false
    }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        hasTouch ? nil : super.contextMenuInteraction(interaction, configurationForMenuAtLocation: location)
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        let tapped = waitsForTap && showsMenuAsPrimaryAction && isTouchInside
        super.endTracking(touch, with: event)
        guard tapped, #available(iOS 17.4, *) else { return }
        opensNow = true
        performPrimaryAction()
        opensNow = false
    }
}
