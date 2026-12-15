import CrucibleCore
import Foundation
import UIKit

/// Applies the user's appearance preference (System, Dark, Light) to every window in the app on Apple TV.
@MainActor
enum TVAppearanceController {
    static var style: UIUserInterfaceStyle {
        #if DEBUG
        if let pinned = debugPin { return pinned }
        #endif
        switch Preferences.appearance {
        case .system: return .unspecified
        case .dark: return .dark
        case .light: return .light
        }
    }

    static func apply(to window: UIWindow) {
        window.overrideUserInterfaceStyle = style
    }

    static func apply() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.windows.forEach { apply(to: $0) }
        }
    }

    #if DEBUG
    /// With `CRUCIBLE_STYLE=light|dark` pins every window's appearance: the tvOS simulator cannot be switched with
    /// `simctl ui appearance`, so this is how screens are checked in Light.
    private static var debugPin: UIUserInterfaceStyle? {
        switch ProcessInfo.processInfo.environment["CRUCIBLE_STYLE"] {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }
    #endif
}
