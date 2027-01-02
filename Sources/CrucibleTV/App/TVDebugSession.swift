import Foundation
#if DEBUG
import CrucibleCore
import UIKit
import MidgarCore
#endif

/// Launch-time switches for simulator runs and UI tests. Everything that changes the session only
/// exists in DEBUG builds.
enum TVDebugSession {
    /// True under `CRUCIBLE_UITEST=1`: endless decorative animations stay off so XCUITest can
    /// reach idle.
    static var disablesAmbientAnimation: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["CRUCIBLE_UITEST"] == "1"
        #else
        false
        #endif
    }

    #if DEBUG
    /// With `CRUCIBLE_STYLE=light|dark` pins the window's appearance: the tvOS simulator cannot be
    /// switched with `simctl ui appearance`, so this is how screens are checked in Light.
    @MainActor
    static func applyAppearance(to window: UIWindow) {
        switch ProcessInfo.processInfo.environment["CRUCIBLE_STYLE"] {
        case "light": window.overrideUserInterfaceStyle = .light
        case "dark": window.overrideUserInterfaceStyle = .dark
        default: break
        }
    }

    /// A fresh install, and a launch that connects to the mock server, are not in the demo: its flag, tour and welcome are forgotten.
    @MainActor
    private static func forgetDemo() {
        UserDefaults.standard.removeObject(forKey: DemoMode.activeKey)
        DemoTour.shared.reset()
        TVDemoState.clearIntro()
    }

    private static let mockMachineIdentifier = "9c1f0e2a7b3d4e5f8a6b1c2d3e4f5a6b"

    /// With `CRUCIBLE_TONIGHT=any|halfHour|hour|twoHours` starts Home on that Tonight I have budget; a UI test run starts on Any
    /// length unless it asks, so no test inherits a time another one chose.
    @MainActor
    private static func applyTonight(_ environment: [String: String]) {
        guard let value = environment["CRUCIBLE_TONIGHT"] ?? (environment["CRUCIBLE_UITEST"] == "1" ? TonightBudget.any.rawValue : nil) else { return }
        TonightBudgetStore.set(TonightBudget(rawValue: value) ?? .any)
    }

    /// A UI test run starts with every list, library, row of buttons and Statistics in its default order, filter and range, so no test inherits
    /// another's; `CRUCIBLE_KEEP_CHOICES=1` keeps them for a relaunch within one test.
    private static func forgetArrangements(_ environment: [String: String]) {
        guard environment["CRUCIBLE_UITEST"] == "1", environment["CRUCIBLE_KEEP_CHOICES"] != "1" else { return }
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where ["listSort.", "controlOrder.", "library.options.", "stats.range"].contains(where: key.hasPrefix) {
            defaults.removeObject(forKey: key)
        }
    }

    /// With `CRUCIBLE_FRESH=1` first forgets the account, server, remembered address and Top Shelf
    /// snapshot, so every launch starts as a new install; it owes the welcome of a first library only with `CRUCIBLE_WELCOME=1`.
    /// UI tests (`CRUCIBLE_UITEST=1`) see the Trakt invitation on title pages only with `CRUCIBLE_TRAKT_INVITE=1`, so the tests
    /// that walk a title page are not changed by it. `CRUCIBLE_FIGHT_CARD` and `CRUCIBLE_SERVER_INVITE` stage a fight card and the
    /// invitations to Crucible Server (`CompanionStaging`). With `CRUCIBLE_MOCK=<url>` replaces the
    /// stored connection with the mock Plex server, named `CRUCIBLE_MOCK_NAME` where that is given, signed in as Marcus, exactly like the
    /// marketing capture harness, and forgets the languages remembered per show, every show's own playback rules, what Live TV
    /// was left on and whether the account owns the server, so no test inherits another's; the launch learns ownership again
    /// from plex.tv when `CRUCIBLE_PLEXTV` points at the mock. `CRUCIBLE_SERVER` opens with a real Jellyfin or Emby server instead
    /// (`ServerPass.staged`). The real launch pipeline then runs against either.
    @MainActor
    static func bootstrapIfRequested() {
        let environment = ProcessInfo.processInfo.environment
        if environment["CRUCIBLE_FRESH"] == "1" {
            EyeComfort.forget()
            AccountSessionReset.signOut(.tv)
            LiveTVPreferences.forgetAll()
            forgetDemo()
            ProMomentLedger().reset()
            WelcomeLedger.shared.stageFreshInstall(owesWelcome: environment["CRUCIBLE_WELCOME"] == "1")
            MidgarLog.notice("Debug session: fresh install state", category: .lifecycle)
        }
        if environment["CRUCIBLE_UITEST"] == "1", environment["CRUCIBLE_TRAKT_INVITE"] != "1" {
            WelcomeLedger.shared.dismissTraktInvite()
        }
        applyTonight(environment)
        forgetArrangements(environment)
        CompanionStaging.apply(environment)
        if let pass = ServerPass.staged(environment) {
            forgetDemo()
            ServerBootstrap.clear()
            _ = pass.becomeFirst()
            return MidgarLog.notice("Debug session: \(pass.name) at \(pass.address.absoluteString)", category: .lifecycle)
        }
        guard let value = environment["CRUCIBLE_MOCK"], let base = URL(string: value) else { return }
        forgetDemo()
        TitleRulesStore.forgetAll()
        LiveTVPreferences.forgetAll()
        ServerBootstrap.clear()
        ServerBootstrap.saveToken("mock-token")
        ServerBootstrap.saveServer(uri: base, name: environment["CRUCIBLE_MOCK_NAME"] ?? "Marcus-PC", machineIdentifier: mockMachineIdentifier)
        UserDefaults.standard.set("Marcus", forKey: "plex_account_name")
        FinishedTitlesLedger.shared.seedFromEnvironment()
        ShowTrackMemory.forgetAll()
        ServerOwnership.setForTesting(false, machineIdentifier: mockMachineIdentifier)
        MidgarLog.notice("Debug session: mock connection \(base.absoluteString)", category: .lifecycle)
    }
    #endif
}
