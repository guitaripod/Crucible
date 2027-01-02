#if os(iOS)
import AppIntents
import SwiftUI
import WidgetKit

/// The button for the Control Center, the Lock Screen and the Action button: one press and what was watched last plays on.
@available(iOS 18.0, *)
struct ResumeControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "ResumeWatching") {
            ControlWidgetButton(action: ResumeWatchingIntent()) { Label("Continue Watching", systemImage: "play.fill") }
        }
        .displayName("Continue Watching")
        .description("Plays what you stopped last from where you stopped, or the next episode.")
    }
}
#endif
