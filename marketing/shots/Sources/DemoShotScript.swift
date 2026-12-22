import AVKit
import UIKit
@testable import Crucible
@testable import CrucibleCore
import CrucibleDesign
#if canImport(CrucibleDemo)
import CrucibleDemo
#endif

/// A demo library that starts slowly and fails its first start, so the capture can show the progress state and the failure alert before
/// the demo opens.
actor ScriptedDemoProvider: DemoProviding {
    private let base: any DemoProviding
    private let startDelay: Duration
    private var failuresLeft: Int

    init(base: any DemoProviding, startDelay: Duration, failures: Int) {
        self.base = base
        self.startDelay = startDelay
        self.failuresLeft = failures
    }

    func start() async throws -> DemoEndpoint {
        try await Task.sleep(for: startDelay)
        if failuresLeft > 0 {
            failuresLeft -= 1
            throw DemoError.unavailable
        }
        return try await base.start()
    }

    func stop() async {
        await base.stop()
    }
}

/// Walks the demo from the Welcome screen to leaving it and back, capturing every state a reviewer or a new user sees. Run it twice in
/// the same simulator (the second time with CRUCIBLE_SHOT_SCRIPT=demo-resume and the install kept) to see the demo come back after a relaunch.
@MainActor
enum DemoShotScript {
    private static var environment: [String: String] { ProcessInfo.processInfo.environment }

    static func prepare(mock: URL) {
        let base: any DemoProviding
        #if canImport(CrucibleDemo)
        if environment["CRUCIBLE_SHOT_DEMO_LIBRARY"] == "real" {
            base = DemoLibraryProvider()
        } else {
            base = DemoMockProvider(environment: [DemoMockProvider.environmentVariable: mock.absoluteString])!
        }
        #else
        base = DemoMockProvider(environment: [DemoMockProvider.environmentVariable: mock.absoluteString])!
        #endif
        let script = environment["CRUCIBLE_SHOT_SCRIPT"]
        let showsFailure = script == "demo"
        DemoMode.shared.install(ScriptedDemoProvider(base: base, startDelay: showsFailure ? .seconds(2.5) : .milliseconds(1500), failures: showsFailure ? 1 : 0))
    }

    static func run() async {
        if environment["CRUCIBLE_SHOT_SCRIPT"] == "demo-resume" {
            await resumeAfterRelaunch()
        } else if environment["CRUCIBLE_SHOT_SCRIPT"] == "demo-upnext" {
            await upNextOverlay()
        } else if environment["CRUCIBLE_SHOT_SCRIPT"] == "demo-afterword" {
            await afterword()
        } else {
            await enterAndTour()
        }
        await ShotHarness.capture("done")
    }

    private static func enterAndTour() async {
        guard await waitForWelcome() != nil else { return }
        await ShotHarness.settle(1.5)
        await ShotHarness.capture("d00-welcome")

        press("Try the demo", in: welcome())
        await ShotHarness.settle(0.9)
        await ShotHarness.capture("d01-starting")
        await ShotHarness.settle(2.6)
        await ShotHarness.capture("d02-failure")
        invoke("Try Again", on: topPresented() as? UIAlertController)
        await ShotHarness.settle(0.4)

        guard let tabBar = await ShotHarness.waitForTabBar() else { return }
        await ShotHarness.settle(3.5)
        await ShotHarness.capture("d03-intro")
        if let intro = topPresented() as? DemoIntroViewController {
            await extraLargeText(on: intro, name: "d03b-intro-xl")
        }
        press("Start exploring", in: topPresented())
        await ShotHarness.settle(1.2)
        await ShotHarness.capture("d04-home")

        let you = tabBar.open(.you)
        await ShotHarness.settle(1.5)
        await ShotHarness.capture("d05-you")
        openTour(you)
        await ShotHarness.settle(1)
        await ShotHarness.capture("d06-tour-0")

        DemoCoordinator.shared.show(.play, from: tabBar)
        await ShotHarness.settle(5)
        await ShotHarness.capture("d07-playing")
        await dismissEverything(tabBar)

        DemoCoordinator.shared.show(.browse, from: tabBar)
        await ShotHarness.settle(5)
        await ShotHarness.capture("d08-library")

        openTour(tabBar.open(.you))
        await ShotHarness.settle(1)
        await ShotHarness.capture("d09-tour-partial")

        DemoCoordinator.shared.show(.search, from: tabBar)
        await ShotHarness.settle(3)
        await ShotHarness.capture("d10-search")

        DemoCoordinator.shared.show(.statistics, from: tabBar)
        await ShotHarness.settle(14)
        await ShotHarness.capture("d11-stats")
        await ShotHarness.settle(3)
        await ShotHarness.capture("d12-finale")
        if let finale = topPresented() as? DemoFinaleViewController {
            await extraLargeText(on: finale, name: "d12b-finale-xl")
            press("See Crucible Pro", in: finale.view)
            await ShotHarness.settle(3)
            await ShotHarness.capture("d13-paywall-from-finale")
            press("Close", in: topPresented(), accessibilityLabel: true)
            await ShotHarness.settle(1.5)
            press("Keep exploring", in: topPresented())
            await ShotHarness.settle(1.5)
        }

        DemoCoordinator.shared.show(.poster, from: tabBar)
        await ShotHarness.settle(16)
        await ShotHarness.capture("d14-poster")
        await dismissEverything(tabBar)

        DemoCoordinator.shared.show(.download, from: tabBar)
        await ShotHarness.settle(4)
        await ShotHarness.capture("d15-downloads")

        let youAgain = tabBar.open(.you)
        openTour(youAgain)
        await ShotHarness.settle(1.2)
        await ShotHarness.capture("d16-tour-done")
        await extraLargeTextOnTour(youAgain, name: "d16b-tour-xl")

        let api = tabBar.api
        youAgain?.popToRootViewController(animated: false)
        youAgain?.pushViewController(SettingsViewController(api: api), animated: false)
        await ShotHarness.settle(2)
        await ShotHarness.capture("d17-settings")
        scrollToBottom(youAgain?.topViewController)
        await ShotHarness.settle(1)
        await ShotHarness.capture("d17b-settings-bottom")
        guard environment["CRUCIBLE_DEMO_STAY"] != "1" else { return }
        await leaveFromTour(tabBar)
    }

    /// Plays the highlighted title and captures the Up Next card in portrait, at the largest text size, and in landscape.
    private static func upNextOverlay() async {
        rotate(to: .portrait)
        guard await waitForWelcome() != nil else { return }
        press("Try the demo", in: welcome())
        guard let tabBar = await ShotHarness.waitForTabBar() else { return }
        await ShotHarness.settle(3.5)
        press("Start exploring", in: topPresented())
        await ShotHarness.settle(1)
        DemoCoordinator.shared.show(.play, from: tabBar)
        await ShotHarness.settle(3)
        await captureUpNext(named: "u1-portrait", tabBar: tabBar)
        await captureUpNext(named: "u2-portrait-xl", tabBar: tabBar, largeText: true)
        rotate(to: .landscapeRight)
        await ShotHarness.settle(3)
        await captureUpNext(named: "u3-landscape", tabBar: tabBar)
        await captureUpNext(named: "u4-landscape-xl", tabBar: tabBar, largeText: true)
    }

    /// Plays a title to its credits and captures the rating and the comments beside them, then leaves the app as it stands to be
    /// driven by hand. `CRUCIBLE_SHOT_PLAY=<rating key>:<movie|episode>` names the title; without it the highlighted one plays.
    /// Trakt is connected unless `CRUCIBLE_SHOT_TRAKT=0`, and `CRUCIBLE_SHOT_PAUSED=1` pauses the title before the screen opens.
    private static func afterword() async {
        rotate(to: environment["CRUCIBLE_SHOT_LANDSCAPE"] == "1" ? .landscapeRight : .portrait)
        guard await waitForWelcome() != nil else { return }
        press("Try the demo", in: welcome())
        guard let tabBar = await ShotHarness.waitForTabBar() else { return }
        await ShotHarness.settle(3.5)
        press("Start exploring", in: topPresented())
        await ShotHarness.settle(1)
        if environment["CRUCIBLE_SHOT_TRAKT"] != "0" { await ShotIntegrations.connectTrakt() }
        if let title = environment["CRUCIBLE_SHOT_PLAY"]?.split(separator: ":"), title.count == 2, let home = tabBar.open(.home) {
            let page = MediaDetailViewController(api: tabBar.api, ratingKey: String(title[0]), mediaType: String(title[1]))
            home.pushViewController(page, animated: false)
            await ShotHarness.settle(2)
            page.play()
        } else {
            DemoCoordinator.shared.show(.play, from: tabBar)
        }
        await ShotHarness.settle(4)
        guard let player = PlayerCoordinator.current, let credits = player.session.creditsStartSecs else { return }
        player.session.seek(toAbsolute: credits - 1)
        await ShotHarness.settle(4)
        await ShotHarness.capture("a1-credits")
        if environment["CRUCIBLE_SHOT_PAUSED"] == "1" {
            player.session.player?.pause()
            await ShotHarness.settle(1)
        }
        player.openAfterword()
        await ShotHarness.settle(2.5)
        await ShotHarness.capture("a2-open")
        player.session.player?.pause()
        await ShotHarness.settle(1)
        await ShotHarness.capture("a3-paused")
    }

    private static func captureUpNext(named name: String, tabBar: UIViewController, largeText: Bool = false) async {
        for _ in 0..<400 {
            if let overlay = all(UIView.self, in: topPresented()?.view).first(where: { String(describing: type(of: $0)) == "UpNextOverlayView" }) {
                let window = overlay.window
                if largeText { window?.traitOverrides.preferredContentSizeCategory = .accessibilityExtraLarge }
                await ShotHarness.settle(1)
                await ShotHarness.capture(name)
                let frame = overlay.convert(overlay.bounds, to: nil)
                let affecting = overlay.constraintsAffectingLayout(for: .horizontal).map { "\($0)" }.joined(separator: "\n")
                try? "frame=\(frame) window=\(window?.bounds ?? .zero) host=\(overlay.superview?.frame ?? .zero) ambiguous=\(overlay.hasAmbiguousLayout)\nOWN:\(overlay.constraints.map { "\($0)" }.joined(separator: "\n"))\nHOST:\((overlay.superview?.constraints ?? []).map { "\($0)" }.joined(separator: "\n"))".write(toFile: "\(ShotHarness.signalDirectory)/\(name).png.txt", atomically: true, encoding: .utf8)
                window?.traitOverrides.preferredContentSizeCategory = .large
                return
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    static func rotate(to orientation: UIInterfaceOrientationMask) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: orientation)) { _ in }
        topPresented()?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }

    /// Closes whatever sits over the tab bar, the player included, until nothing does.
    private static func dismissEverything(_ tabBar: UIViewController) async {
        for _ in 0..<6 {
            guard let presented = tabBar.presentedViewController else { return }
            (presented as? AVPlayerViewController)?.player?.pause()
            tabBar.dismiss(animated: false)
            await ShotHarness.settle(1)
        }
    }

    private static func resumeAfterRelaunch() async {
        guard let tabBar = await ShotHarness.waitForTabBar() else { return }
        await ShotHarness.settle(3)
        await ShotHarness.capture("r00-resumed-home")
        let you = tabBar.open(.you)
        await ShotHarness.settle(1.5)
        openTour(you)
        await ShotHarness.settle(1)
        await ShotHarness.capture("r01-resumed-tour")
        await leaveFromTour(tabBar)
    }

    private static func leaveFromTour(_ tabBar: TabBarController) async {
        let you = tabBar.open(.you)
        openTour(you)
        await ShotHarness.settle(1)
        guard let tour = you?.topViewController as? DemoTourViewController else { return }
        DemoCoordinator.shared.confirmLeaving(from: tour)
        await ShotHarness.settle(1)
        await ShotHarness.capture("d18-leave-confirm")
        invoke("Leave the demo", on: topPresented() as? UIAlertController)
        await ShotHarness.settle(3)
        await ShotHarness.capture("d19-welcome-again")
    }

    private static func extraLargeTextOnTour(_ you: UINavigationController?, name: String) async {
        guard let tour = you?.topViewController else { return }
        await extraLargeText(on: tour, name: name)
    }

    private static func extraLargeText(on controller: UIViewController, name: String) async {
        let window = controller.view.window
        window?.traitOverrides.preferredContentSizeCategory = .accessibilityExtraLarge
        await ShotHarness.settle(1.2)
        await ShotHarness.capture(name)
        window?.traitOverrides.preferredContentSizeCategory = .large
        await ShotHarness.settle(0.8)
    }

    private static func openTour(_ you: UINavigationController?) {
        guard let root = you?.viewControllers.first as? YouViewController else { return }
        root.collectionView(root.collectionView, didSelectItemAt: IndexPath(item: 0, section: 0))
    }

    private static func welcome() -> UIView? {
        ((ShotHarness.rootWindow?.rootViewController as? UINavigationController)?.topViewController as? ServerSetupViewController)?.view
    }

    private static func waitForWelcome() async -> UIView? {
        for _ in 0..<300 {
            if let view = welcome(), view.window != nil { return view }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return nil
    }

    private static func topPresented() -> UIViewController? {
        var top = ShotHarness.rootWindow?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }

    private static func all<T: UIView>(_ type: T.Type, in view: UIView?) -> [T] {
        guard let view else { return [] }
        let own: [T] = (view as? T).map { [$0] } ?? []
        return own + view.subviews.flatMap { all(type, in: $0) }
    }

    private static func press(_ title: String, in view: UIView?, accessibilityLabel: Bool = false) {
        let button = all(UIButton.self, in: view).first {
            accessibilityLabel ? $0.accessibilityLabel == title : ($0.configuration?.title ?? "").contains(title)
        }
        button?.sendActions(for: .primaryActionTriggered)
    }

    private static func press(_ title: String, in controller: UIViewController?, accessibilityLabel: Bool = false) {
        press(title, in: controller?.view, accessibilityLabel: accessibilityLabel)
    }

    private static func invoke(_ title: String, on alert: UIAlertController?) {
        guard let alert, let action = alert.actions.first(where: { $0.title == title }) else { return }
        let handler = action.value(forKey: "handler")
        alert.dismiss(animated: false) {
            typealias Handler = @convention(block) (UIAlertAction) -> Void
            if let handler { unsafeBitCast(handler as AnyObject, to: Handler.self)(action) }
        }
    }

    private static func scrollToBottom(_ controller: UIViewController?) {
        guard let collection = (controller as? UICollectionViewController)?.collectionView else { return }
        collection.layoutIfNeeded()
        let bottom = collection.contentSize.height - collection.bounds.height + collection.adjustedContentInset.bottom
        collection.setContentOffset(CGPoint(x: 0, y: max(-collection.adjustedContentInset.top, bottom)), animated: false)
    }
}
