import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// Eye Comfort as a row of three buttons for any menu: Off, Evening and Bedtime, the one that is on ticked.
@MainActor
enum EyeComfortMenu {
    static func section(changed: (@MainActor () -> Void)? = nil) -> UIMenu {
        let levels = EyeComfort.Level.allCases.map { level in
            UIAction(title: level.title, image: UIImage(systemName: level.symbol), state: Preferences.eyeComfort == level ? .on : .off) { _ in
                Haptics.selection()
                EyeComfort.set(level)
                changed?()
            }
        }
        let section = UIMenu(title: EyeComfortCopy.title, options: .displayInline, children: levels)
        section.preferredElementSize = .medium
        return section
    }
}
