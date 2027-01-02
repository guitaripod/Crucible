import AppIntents
import CrucibleShelf

/// Plays on from where the viewer stopped last. Siri, the Shortcuts app and the button in the Control Center all run it, so the
/// widget extension has it too; it always does its work in the app.
struct ResumeWatchingIntent: AppIntent {
    static let title: LocalizedStringResource = "Continue Watching"
    static let description = IntentDescription("Plays what you stopped last from where you stopped, or the next episode.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        OutsideDesk.shared.open(OutsideLinks.resume)
        return .result()
    }
}
