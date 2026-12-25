import AVFoundation
import CrucibleCore
import CrucibleDesign
import MidgarCore
import MidgarStage
import MidgarUI
import UIKit

public final class TVAppDelegate: UIResponder, UIApplicationDelegate {
    public func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        CrucibleLog.configure()
        CrucibleLog.logUncaughtExceptions()
        MidgarTheme.install(.crucible)
        MidgarLog.notice("App launched — \(AppInfo.versionSummary) (log: \(MidgarLog.logFileURLs.first?.path ?? "none"))", category: .lifecycle)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        #if DEBUG
        TVDebugSession.bootstrapIfRequested()
        #endif
        WelcomeLedger.shared.settleAtLaunch()
        ServerRouteMonitor.shared.start()
        MidgarHeroRenderer.prepare()
        Self.followAppActivity()
        PreferenceSetting.didChange = { setting in Self.preferenceChanged(setting) }
        return true
    }

    /// Carries a change made in Settings to the part of the app that owns it.
    @MainActor
    private static func preferenceChanged(_ setting: PreferenceSetting) {
        guard setting == .appearance else { return }
        for window in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows) {
            let duration = UIAccessibility.isReduceMotionEnabled ? 0 : 0.25
            UIView.transition(with: window, duration: duration, options: .transitionCrossDissolve) {
                TVAppearanceController.apply(to: window)
            }
        }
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

    public func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: "Default", sessionRole: connectingSceneSession.role)
        configuration.delegateClass = TVSceneDelegate.self
        return configuration
    }

    public func applicationDidReceiveMemoryWarning(_ application: UIApplication) {
        MidgarLog.notice("Memory warning: purging the in-memory image cache", category: .lifecycle)
        TVFramedArtwork.shared.empty()
        Task { await ImageLoader.shared.purgeMemoryCache() }
    }
}
