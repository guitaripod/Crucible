import Foundation
#if DEBUG
import CrucibleCore
import MidgarCore
import MidgarUI
import UIKit
#endif

/// Launch-time switches for simulator runs and UI tests. Everything that changes the session only exists in DEBUG builds.
enum PhoneDebugSession {
    /// Whether this launch starts as a new install (`CRUCIBLE_FRESH=1`), which also means no window comes back as it was:
    /// the system keeps a scene's restored state apart from the app's data, so a test that left the Library tab open
    /// would otherwise open the next test's new install on it. Always false outside DEBUG builds.
    static var startsFresh: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["CRUCIBLE_FRESH"] == "1"
        #else
        false
        #endif
    }

    /// True under `CRUCIBLE_UITEST=1`: the skip button's fill steps each second instead of sweeping, so XCUITest can reach idle
    /// while the button shows. Always false outside DEBUG builds.
    static var stepsSkipFill: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["CRUCIBLE_UITEST"] == "1"
        #else
        false
        #endif
    }

    #if DEBUG
    private static let mockMachineIdentifier = "9c1f0e2a7b3d4e5f8a6b1c2d3e4f5a6b"

    /// With `CRUCIBLE_FRESH=1` first forgets the account, the server, the demo, its tour, Eye Comfort and every show's own playback rules, so
    /// every launch starts as a new install;
    /// the welcome is owed only with `CRUCIBLE_WELCOME=1`, which also stages it on its own over a saved session.
    /// `CRUCIBLE_FIGHT_CARD` and `CRUCIBLE_SERVER_INVITE` stage a fight card and the invitations to Crucible Server (`CompanionStaging`).
    /// With `CRUCIBLE_PHONE_MOCK=<url>` then signs in to the mock Plex server as Marcus, the way the Apple TV tests do, for what the
    /// built-in demo cannot show (a Plex Home); `CRUCIBLE_PLEXTV` points plex.tv at the same mock. `CRUCIBLE_SERVER` opens with a real
    /// Jellyfin or Emby server instead (`ServerPass.staged`). A launch with
    /// `MIDGAR_FILM_SLOW=<times>` runs everything Core Animation times that many times slower, for a recording that is played
    /// back at life speed (`MidgarFilmPace`).
    @MainActor
    static func bootstrapIfRequested() {
        let environment = ProcessInfo.processInfo.environment
        MidgarFilmPace.slowWindows()
        if environment["CRUCIBLE_FRESH"] == "1" {
            AccountSessionReset.signOut(.phone)
            forgetDemo()
            CrucibleSidebar.forgetFirstLook()
            TitleRulesStore.forgetAll()
            EyeComfort.forget()
            LiveTVPreferences.forgetAll()
            MidgarLog.notice("Debug session: fresh install state", category: .lifecycle)
        }
        CompanionStaging.apply(environment)
        if environment["CRUCIBLE_FRESH"] == "1" || environment["CRUCIBLE_WELCOME"] == "1" {
            WelcomeLedger.shared.stageFreshInstall(owesWelcome: environment["CRUCIBLE_WELCOME"] == "1")
        }
        if let value = environment["CRUCIBLE_PHONE_MOCK"], let base = URL(string: value) {
            forgetDemo()
            ServerBootstrap.clear()
            ServerBootstrap.saveToken("mock-token")
            ServerBootstrap.saveServer(uri: base, name: "Marcus-PC", machineIdentifier: mockMachineIdentifier)
            UserDefaults.standard.set("Marcus", forKey: "plex_account_name")
            MidgarLog.notice("Debug session: mock connection \(base.absoluteString)", category: .lifecycle)
        }
        if let pass = ServerPass.staged(environment) {
            forgetDemo()
            ServerBootstrap.clear()
            _ = pass.becomeFirst()
            MidgarLog.notice("Debug session: \(pass.name) at \(pass.address.absoluteString)", category: .lifecycle)
        }
        FinishedTitlesLedger.shared.seedFromEnvironment()
        applyTonight(environment)
    }

    /// With `CRUCIBLE_TONIGHT=any|halfHour|hour|twoHours` starts Home on that Tonight I have budget; a UI test run starts on Any
    /// length unless it asks, so no test inherits a time another one chose.
    @MainActor
    private static func applyTonight(_ environment: [String: String]) {
        guard let value = environment["CRUCIBLE_TONIGHT"] ?? (environment["CRUCIBLE_UITEST"] == "1" ? TonightBudget.any.rawValue : nil) else { return }
        TonightBudgetStore.set(TonightBudget(rawValue: value) ?? .any)
    }

    /// With `CRUCIBLE_OPEN=sports` and `CRUCIBLE_SPORTS_FIXTURE=<file>` shows Sports Research over the first screen with the report in
    /// that file, for screenshots of states a live server cannot be put in on demand. With `CRUCIBLE_WALK` starts the walk it
    /// describes once the main screen is up (`PhoneDebugWalk`), and with `CRUCIBLE_DEMO` starts the demo from the welcome screen.
    @MainActor
    static func openIfRequested(over root: UIViewController) {
        let environment = ProcessInfo.processInfo.environment
        if let tabBar = root as? TabBarController { PhoneDebugWalk.startIfRequested(on: tabBar) }
        if environment["CRUCIBLE_DEMO"] != nil, let setup = (root as? UINavigationController)?.viewControllers.first as? ServerSetupViewController {
            setup.startTheDemo()
        }
        guard environment["CRUCIBLE_OPEN"] == "sports", let path = environment["CRUCIBLE_SPORTS_FIXTURE"] else { return }
        let screen = SportsResearchViewController(source: SportsFixture(url: fixtureFile(path)))
        root.present(UINavigationController(rootViewController: screen), animated: false)
    }

    /// The report at `path`, or one of the same name in the app's Documents when the launch came from outside the app's
    /// container, as a device launch does.
    private static func fixtureFile(_ path: String) -> URL {
        let file = URL(fileURLWithPath: path)
        guard !FileManager.default.isReadableFile(atPath: file.path) else { return file }
        return URL.documentsDirectory.appendingPathComponent((path as NSString).lastPathComponent)
    }

    /// With `CRUCIBLE_DEMO_DONE="play,browse,statistics"` marks those tour steps done. Called once the demo session has begun, because
    /// beginning it starts a new tour.
    @MainActor
    static func seedDemoTourIfRequested() {
        guard let raw = ProcessInfo.processInfo.environment["CRUCIBLE_DEMO_DONE"] else { return }
        let steps = raw.split(separator: ",").compactMap { DemoTourStep(rawValue: $0.trimmingCharacters(in: .whitespaces)) }
        for step in steps { DemoTour.shared.record(step, demoActive: true) }
        MidgarLog.notice("Debug session: demo tour steps pre-completed: \(steps.map(\.rawValue))", category: .lifecycle)
    }

    /// With `CRUCIBLE_DEMO=free` or `CRUCIBLE_DEMO=pro` the demo that just began opens on Home with its welcome sheet counted as
    /// shown, and `free` turns its Preview Free Version on, so a walk finds Crucible Pro's features locked as on a free install.
    /// The switch acts only on the welcome screen of a device that is not signed in, so it can never replace a real session.
    @MainActor
    static func poseDemoIfRequested() {
        guard let pose = ProcessInfo.processInfo.environment["CRUCIBLE_DEMO"] else { return }
        DemoPhoneSession.shared.introWasShown()
        if pose == "free" { DemoMode.shared.setPreviewsFreeVersion(true) }
        MidgarLog.notice("Debug session: demo started without its welcome sheet, previewing \(pose == "free" ? "the free version" : "Pro")", category: .lifecycle)
    }

    /// A fresh install is not in the demo: its flag, tour, welcome sheet and the watch state the demo library saved are forgotten.
    @MainActor
    private static func forgetDemo() {
        if let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            try? FileManager.default.removeItem(at: support.appendingPathComponent("CrucibleDemo", isDirectory: true))
        }
        UserDefaults.standard.removeObject(forKey: DemoMode.activeKey)
        DemoTour.shared.reset()
        DemoPhoneSession.shared.endSession()
    }
    #endif
}
