import AVFoundation
import CrucibleCore
import CrucibleDesign
import CrucibleIntelligence
import MidgarCore
import MidgarStage
import MidgarUI
import UIKit
import UserNotifications

class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        CrucibleLog.configure()
        CrucibleLog.logUncaughtExceptions()
        MidgarTheme.install(.crucible)
        MidgarLog.notice("App launched (log: \(MidgarLog.logFileURLs.first?.path ?? "none"))", category: .lifecycle)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        application.beginReceivingRemoteControlEvents()
        #if DEBUG
        PhoneDebugSession.bootstrapIfRequested()
        #endif
        WelcomeLedger.shared.settleAtLaunch()
        ProAccess.shared.configureForLaunch(store: nil)
        HostedBrain.configureForLaunch()
        Intelligence.configureForLaunch()
        PaywallPresenter.install()
        MidgarHeroRenderer.prepare()
        DemoCoordinator.shared.install()
        DownloadManager.shared.bootstrap()
        NotificationCoordinator.shared.install()
        ServerRouteMonitor.shared.start()
        Self.followAppActivity()
        PreferenceSetting.didChange = { setting in Self.preferenceChanged(setting) }
        UNUserNotificationCenter.current().delegate = self
        if !WelcomeLedger.shared.isWelcomeOwed { Self.askForNotifications() }
        if #available(iOS 26.0, *) {
            installMainMenu()
        }
        return true
    }

    /// Asks for permission to send notifications; the system answers at once when it was already given or refused. A new install asks
    /// when its welcome closes instead of at launch, over the sign-in screen, before the viewer has seen anything worth hearing about.
    static func askForNotifications() {
        #if DEBUG
        guard ProcessInfo.processInfo.environment["CRUCIBLE_NO_PROMPTS"] == nil else { return }
        #endif
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// The route monitor looks again when the app comes back to the front, and rests while it is away.
    private static func followAppActivity() {
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ServerRouteMonitor.shared.appBecameActive() }
        }
        center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ServerRouteMonitor.shared.appResignedActive() }
        }
    }

    /// Carries a change made in Settings to the part of the app that owns it.
    private static func preferenceChanged(_ setting: PreferenceSetting) {
        switch setting {
        case .appearance:
            for window in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows) {
                let duration = UIAccessibility.isReduceMotionEnabled ? 0 : 0.25
                UIView.transition(with: window, duration: duration, options: .transitionCrossDissolve) {
                    AppearanceController.apply(to: window)
                }
            }
        case .downloadOverCellular:
            DownloadManager.shared.cellularPreferenceChanged()
        case .ratingReminderTiming, .quietHours:
            NotificationCoordinator.shared.preferencesChanged()
        default:
            if setting.notificationKind != nil { NotificationCoordinator.shared.preferencesChanged() }
        }
    }

    /// The iPad menu bar: a New Window item, no document, print, find or text formatting groups, and Crucible's own menus.
    @available(iOS 26.0, *)
    private func installMainMenu() {
        let configuration = UIMainMenuSystem.Configuration()
        configuration.newScenePreference = .included
        configuration.documentPreference = .removed
        configuration.printingPreference = .removed
        configuration.findingPreference = .removed
        configuration.inspectorPreference = .removed
        configuration.textFormattingPreference = .removed
        UIMainMenuSystem.shared.setBuildConfiguration(configuration) { builder in
            AppMenu.build(builder)
        }
    }

    /// Before iPadOS 26 the same commands fill the shortcut overlay shown while Command is held.
    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system == .main else { return }
        if #available(iOS 26.0, *) { return }
        AppMenu.buildLegacy(builder)
    }

    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        DownloadManager.shared.handleBackgroundEvents(identifier: identifier, completionHandler: completionHandler)
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: "Default", sessionRole: connectingSceneSession.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    /// Handles the response on the main actor and answers it there: UIKit updates the app's snapshot when the answer comes,
    /// which it can only do on the main thread, and the async form of this method answers from whichever thread its task
    /// ended on, which stopped the app whenever a notification was tapped.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let tap = NotificationTap(response)
        nonisolated(unsafe) let answer = completionHandler
        Task { @MainActor in
            await NotificationCoordinator.shared.handle(tap)
            answer()
        }
    }
}
