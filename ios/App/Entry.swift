import CrucibleCore
import CrucibleDemo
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
            MidgarProAccess.installPlaybackOffer(firstOfferAfter: 3, laterOfferEvery: 5)
            MidgarProAccess.installReviewMoments()
        }
        DemoMode.shared.install(demoProvider())
        HostedBrain.installDemo(DemoBrain())
        _ = UIApplicationMain(
            CommandLine.argc,
            CommandLine.unsafeArgv,
            nil,
            NSStringFromClass(AppDelegate.self)
        )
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
