import CrucibleCore
import Foundation
import Kiln

/// Shines Core's Eye Comfort on Crucible's windows: over what each one shows, video included, but not over the pictures it
/// saves or copies.
@MainActor
enum EyeComfortLight {
    /// Keeps every window of `windows` in the light Preferences ask for, from now on.
    static func follow(_ windows: @escaping @MainActor () -> [Window]) {
        windows().forEach { apply(to: $0, animated: false) }
        NotificationCenter.default.addObserver(forName: Preferences.eyeComfortChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { windows().forEach { apply(to: $0, animated: true) } }
        }
    }

    static func apply(to window: Window, animated: Bool) {
        let light = EyeComfort.light.linear
        let change = EyeComfort.lastChange
        window.setLight(LightColor(red: Float(light.red), green: Float(light.green), blue: Float(light.blue)), spreads: change == .switched,
                        animation: animated ? .timed(duration: Float(change.duration), curve: .easeInOut) : nil)
    }
}
