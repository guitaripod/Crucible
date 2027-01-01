import AetherEngine
import CrucibleCore
import CrucibleMedia
import Foundation

/// The engine behind Original Files: AetherEngine, which reads any film file, repackages it on the device as it plays and hands it to the
/// system's own player with the picture untouched. Only the App Store apps carry it (docs/ORIGINAL_FILES.md).
public enum OriginalFileEngine {
    /// Called once at launch, before the first screen.
    @MainActor
    public static func install() {
        #if DEBUG
        guard isWanted else { return }
        #endif
        EngineDiary.shared.start()
        OriginalFileOpener.install { request in
            try await EngineFile.open(request)
        }
    }

    #if DEBUG
    /// A debug run against the mock server has the server convert what the system cannot open, as its tests expect, unless it asks for
    /// the engine with `CRUCIBLE_ENGINE=1`, or `talk` to have every line the engine says in the app's log. `CRUCIBLE_ENGINE=0` leaves the
    /// engine out of any debug run.
    private static var isWanted: Bool {
        let environment = ProcessInfo.processInfo.environment
        if let asked = environment["CRUCIBLE_ENGINE"] { return asked != "0" }
        return environment["CRUCIBLE_PHONE_MOCK"] == nil && environment["CRUCIBLE_MOCK"] == nil
    }
    #endif
}
