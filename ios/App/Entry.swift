import CrucibleCore
import CrucibleDemo
import CrucibleEngine
import CrucibleStore
import MidgarUI
import UIKit

@main
enum Entry {
    @MainActor
    static func main() {
        CrucibleLog.configure()
        if MidgarProAccess.reachesMidgarServices {
            MidgarCrashReplyBanner.install()
            MidgarServices.live().install()
            if asksForRatings { MidgarProAccess.installReviewMoments() }
        }
        DemoMode.shared.install(demoProvider())
        HostedBrain.installDemo(DemoBrain())
        OriginalFileEngine.install()
        CrucibleShortcuts.install()
        _ = UIApplicationMain(
            CommandLine.argc,
            CommandLine.unsafeArgv,
            nil,
            NSStringFromClass(AppDelegate.self)
        )
    }

    /// A UI test launched with `CRUCIBLE_NO_PROMPTS` is never asked for a rating, which would cover the page it checks.
    private static var asksForRatings: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.environment["CRUCIBLE_NO_PROMPTS"] == nil
        #else
        return true
        #endif
    }

    /// The fictional library the welcome screen offers. A debug build can point it at a running mock server instead, to build screens
    /// without the in-app library.
    private static func demoProvider() -> any DemoProviding {
        #if DEBUG
        if let mock = DemoMockProvider() { return mock }
        #endif
        return DemoLibraryProvider()
    }
}
