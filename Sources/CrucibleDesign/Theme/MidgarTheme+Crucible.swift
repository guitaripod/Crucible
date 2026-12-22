import MidgarUI
import UIKit

extension MidgarTheme {
    /// Crucible's accent and its warm labels, which MidgarUI's components draw with: the phone's sidebar and the bug board among them.
    package static var crucible: MidgarTheme {
        MidgarTheme(
            accent: MidgarColor(Theme.Color.accent),
            label: MidgarColor(Theme.Color.label),
            secondaryLabel: MidgarColor(Theme.Color.labelSecondary)
        )
    }
}
