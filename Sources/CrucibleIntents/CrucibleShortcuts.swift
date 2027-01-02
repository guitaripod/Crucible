import AppIntents
import CrucibleCore

/// What Siri, Spotlight, the Shortcuts app and the Action button know without any setup. The phrases are translated in
/// `Localization/AppShortcuts.xcstrings`; each keeps `${applicationName}`, by which Siri tells the app.
struct CrucibleShortcuts: AppShortcutsProvider {
    static let shortcutTileColor: ShortcutTileColor = .orange

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ResumeWatchingIntent(),
            phrases: ["Continue watching on \(.applicationName)", "Resume on \(.applicationName)"],
            shortTitle: "Continue Watching",
            systemImageName: "play.fill"
        )
        AppShortcut(
            intent: PlayTitleIntent(),
            phrases: ["Play \(\.$target) on \(.applicationName)", "Watch \(\.$target) on \(.applicationName)", "Play something on \(.applicationName)"],
            shortTitle: "Play a Title",
            systemImageName: "film"
        )
        AppShortcut(
            intent: FindSceneIntent(),
            phrases: ["Find a scene with \(.applicationName)", "Find a scene on \(.applicationName)"],
            shortTitle: "Find a Scene",
            systemImageName: "sparkle.magnifyingglass"
        )
        AppShortcut(
            intent: OpenPageIntent(),
            phrases: ["Open \(\.$target) in \(.applicationName)"],
            shortTitle: "Open a Page",
            systemImageName: "rectangle.stack"
        )
    }

    /// Siri hears the names in "Play … on Crucible" only once it has been told them, and again each time they change.
    @MainActor
    static func install() {
        OutsideTitles.shared.onChange = { updateAppShortcutParameters() }
    }
}
