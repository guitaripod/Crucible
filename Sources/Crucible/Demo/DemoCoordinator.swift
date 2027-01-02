import CoreSpotlight
import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

extension DemoCrucibleServer {
    /// The demo's Crucible Server with this iPhone or iPad among its paired devices.
    static var shownOverview: CrucibleServerOverview {
        overview(deviceName: UIDevice.current.name, platform: UIDevice.current.userInterfaceIdiom == .pad ? "ipados" : "ios") // duo-audit:ignore names the device to the demo's server, not layout
    }
}

/// Runs the iPhone side of the demo that no single screen owns: the welcome sheet after the first entry, the tour's "Show me" jumps,
/// the soft paywall that waits for a quiet screen, and leaving the demo.
@MainActor
final class DemoCoordinator {
    static let shared = DemoCoordinator()

    private static let finalePollInterval: Duration = .milliseconds(750)

    private weak var tabBar: TabBarController?
    private var finaleTask: Task<Void, Never>?
    private var keyboardIsUp = false
    private var keyboardObservers: [NSObjectProtocol] = []

    func install() {
        DemoTour.shared.onFinale = { [weak self] in self?.finaleIsDue() }
        DemoTour.shared.hasSidebar = UIDevice.current.userInterfaceIdiom == .phone // duo-audit:ignore which devices have the sidebar that slides over the tabs, not layout
        trackKeyboard()
    }

    /// The finale waits while the keyboard is up, or a field has the cursor of a keyboard that is always there, so it never lands on a
    /// search the user is still typing.
    private func trackKeyboard() {
        guard keyboardObservers.isEmpty else { return }
        let center = NotificationCenter.default
        keyboardObservers = [
            center.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { [weak self] _ in // duo-audit:ignore only notes that a keyboard is up, never lays anything out
                MainActor.assumeIsolated { self?.keyboardIsUp = true }
            },
            center.addObserver(forName: UIResponder.keyboardDidHideNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.keyboardIsUp = false }
            },
        ]
    }

    /// The main screen is up: the demo's welcome sheet is shown now if it is still owed.
    func mainAppDidAppear(_ tabBar: TabBarController) {
        self.tabBar = tabBar
        guard DemoMode.shared.isActive, DemoPhoneSession.shared.introIsPending, tabBar.presentedViewController == nil else { return }
        DemoPhoneSession.shared.introWasShown()
        tabBar.present(DemoIntroViewController(), animated: true)
    }

    // MARK: - Show me

    /// Takes the user to where `step` happens, in the window `source` is in, and starts it where that takes no more than a tap.
    func show(_ step: DemoTourStep, from source: UIViewController) {
        guard let tabBar = (source.view.window?.rootViewController as? TabBarController) ?? frontTabBar,
              tabBar.presentedViewController == nil else { return }
        switch step {
        case .play: playHighlightedTitle(in: tabBar)
        case .browse: tabBar.open(.library)
        case .sidebar: openSidebar(in: tabBar)
        case .search: searchForSample(in: tabBar)
        case .scene: (tabBar.open(.search)?.topViewController as? SearchViewController)?.run(sample: SearchCopy.demoScene)
        case .fightCard: openFightNight(in: tabBar)
        case .whatToWatch: openWhatToWatch(in: tabBar)
        case .statistics: openStatistics(in: tabBar, showingPoster: false)
        case .poster: openStatistics(in: tabBar, showingPoster: true)
        case .download: downloadSuggestedTitle(in: tabBar)
        }
    }

    private func playHighlightedTitle(in tabBar: TabBarController) {
        tabBar.open(.home)
        tabBar.homeScreen?.playHighlightedTitle()
    }

    private func searchForSample(in tabBar: TabBarController) {
        let navigation = tabBar.open(.search)
        guard let query = DemoPhoneSearchSample.query(fromTitles: tabBar.homeScreen?.sampleTitles ?? []),
              let search = navigation?.topViewController as? SearchViewController else { return }
        search.run(sample: query)
    }

    /// Home's first screen with the sidebar sliding over it, where the swipe that opens it would start.
    private func openSidebar(in tabBar: TabBarController) {
        tabBar.open(.home)
        tabBar.homeSidebar.open()
    }

    /// The page of the demo library's fight night, which shows its fight card under the buttons.
    private func openFightNight(in tabBar: TabBarController) {
        guard let key = DemoCrucibleServer.fightNight else { return }
        tabBar.openMedia(ratingKey: key, mediaType: "movie")
    }

    private func openWhatToWatch(in tabBar: TabBarController) {
        tabBar.open(.home)
        tabBar.homeScreen?.openWhatToWatch()
    }

    private func openStatistics(in tabBar: TabBarController, showingPoster: Bool) {
        let navigation = tabBar.open(.you)
        let statistics = StatisticsViewController(api: tabBar.api, entry: .tour)
        statistics.opensPosterWhenLoaded = showingPoster
        navigation?.pushViewController(statistics, animated: true)
    }

    private func downloadSuggestedTitle(in tabBar: TabBarController) {
        if let title = tabBar.homeScreen?.downloadCandidate {
            DownloadManager.shared.requestDownload(metadata: title)
        }
        tabBar.open(.downloads)
    }

    // MARK: - Soft paywall

    private func finaleIsDue() {
        finaleTask?.cancel()
        finaleTask = Task { [weak self] in
            var quietChecks = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.finalePollInterval)
                guard let self, !Task.isCancelled else { return }
                let screen = currentScreen()
                switch DemoPhoneFinaleGate.decision(
                    demoIsActive: DemoMode.shared.isActive, ownsPro: ProAccess.shared.isPro, screen: screen, quietChecks: quietChecks
                ) {
                case .drop:
                    return
                case .present:
                    presentFinale()
                    return
                case .wait:
                    quietChecks = DemoPhoneFinaleGate.quietChecks(after: screen, previous: quietChecks)
                }
            }
        }
    }

    /// The main screen of the window in front: the one the person is using when an iPad shows several.
    private var frontTabBar: TabBarController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.filter { Self.frontness($0) != nil }
        let front = scenes.sorted { (Self.frontness($0) ?? 0) < (Self.frontness($1) ?? 0) }
            .compactMap { ($0.keyWindow ?? $0.windows.first)?.rootViewController as? TabBarController }
            .first
        return front ?? tabBar
    }

    /// How far in front a window is: the active one first, then one in the foreground, then one in the background. A scene that is not
    /// attached yet has no place.
    private static func frontness(_ scene: UIWindowScene) -> Int? {
        [UIScene.ActivationState.foregroundActive, .foregroundInactive, .background].firstIndex(of: scene.activationState)
    }

    private func currentScreen() -> DemoPhoneFinaleGate.Screen {
        guard let tabBar = frontTabBar else { return .init(appIsActive: false, hasModal: true, inTransition: false, keyboardIsUp: keyboardIsUp) }
        let navigation = tabBar.selectedViewController as? UINavigationController
        return .init(
            appIsActive: UIApplication.shared.applicationState == .active,
            hasModal: tabBar.presentedViewController != nil,
            inTransition: tabBar.transitionCoordinator != nil || navigation?.transitionCoordinator != nil,
            keyboardIsUp: keyboardIsUp || tabBar.isEditingText
        )
    }

    private func presentFinale() {
        guard let tabBar = frontTabBar else { return }
        MidgarLog.notice("Demo finale shown", category: .ui)
        let sheet = DemoFinaleViewController()
        sheet.onConnect = { [weak self, weak sheet] in
            guard let sheet else { return }
            self?.confirmLeaving(from: sheet)
        }
        tabBar.present(sheet, animated: true)
    }

    // MARK: - Leaving

    func confirmLeaving(from presenter: UIViewController) {
        let alert = UIAlertController(title: DemoPhoneCopy.leaveConfirmTitle, message: DemoPhoneCopy.leaveConfirmMessage, preferredStyle: .alert)
        let scene = presenter.view.window?.windowScene?.delegate as? SceneDelegate
        alert.addAction(UIAlertAction(title: DemoPhoneCopy.leaveTitle, style: .destructive) { [weak self] _ in
            self?.leave(scene: scene)
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        presenter.present(alert, animated: true)
    }

    /// Ends the demo like a sign-out and brings the welcome screen back.
    func leave(scene: SceneDelegate?) {
        Task { [weak self] in
            self?.finaleTask?.cancel()
            await DemoMode.shared.exit(.phone)
            self?.forgetWhatTheDemoLeftBehind()
            scene?.reconfigureRoot()
        }
    }

    /// The demo donates nothing to Spotlight, Handoff or Siri, so this only makes sure that stays true after it ends, and that the
    /// fictional library's per-show settings do not carry over to a real server.
    private func forgetWhatTheDemoLeftBehind() {
        DemoPhoneSession.shared.endSession()
        AutoDownloadPolicy.forgetAll()
        NSUserActivity.deleteAllSavedUserActivities {}
        CSSearchableIndex.default().deleteAllSearchableItems { _ in }
    }
}
