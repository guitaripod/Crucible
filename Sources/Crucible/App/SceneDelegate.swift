import CrucibleCore
import CrucibleDesign
import CrucibleShelf
import CrucibleStats
import MidgarBoardUI
import MidgarCore
import MidgarUI
import UIKit

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var pendingActivity: NSUserActivity?
    private var pendingInvite: CompanionInvite?
    private var pendingDevice: CompanionDeviceInvite?
    private var pendingLive: LiveTVLink?
    private var pendingShared: SharedLink?
    private var pendingHouse: HouseInvite?
    /// An invite taken in the demo, for the sign-in screen that comes up once the demo is left.
    private var acceptedHouse: HouseInvite?
    private var launchTask: Task<Void, Never>?
    private var traktObserver: (any NSObjectProtocol)?

    /// The window that connects to the server on behalf of every window. The others hold their launch screen and take its result, so
    /// several windows never validate the route or fetch the library at the same time.
    private static weak var launchLeader: SceneDelegate?
    /// What the last successful connection produced, kept so a window opened later shows the library at once.
    private static var latestPayload: LaunchPayload?
    private static let minimumWindowSize = CGSize(width: 320, height: 480)

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }
        windowScene.sizeRestrictions?.minimumSize = Self.minimumWindowSize
        TextSizeControl.adopt(windowScene)
        let window = UIWindow(windowScene: windowScene)
        window.tintColor = Theme.Color.accent
        AppearanceController.apply(to: window)
        window.backgroundColor = CrystalGlyphView.canvas
        self.window = window
        window.makeKeyAndVisible()
        EyeComfortLightView.install(in: window)
        traktObserver = TraktToast.observeWatched(in: window)

        let links = connectionOptions.userActivities.compactMap(Self.webLink) + connectionOptions.urlContexts.map(\.url)
        pendingShared = links.lazy.compactMap(SharedLink.init(url:)).first
        pendingHouse = links.lazy.compactMap(HouseInvite.init(url:)).first
        pendingActivity = connectionOptions.userActivities.first { $0.activityType != NSUserActivityTypeBrowsingWeb } ?? (PhoneDebugSession.startsFresh ? nil : session.stateRestorationActivity)
        pendingInvite = connectionOptions.urlContexts.lazy.compactMap { CompanionInvite(url: $0.url) }.first
        pendingDevice = connectionOptions.urlContexts.lazy.compactMap { CompanionDeviceInvite(url: $0.url) }.first
        pendingLive = connectionOptions.urlContexts.lazy.compactMap { LiveTVLink(url: $0.url) }.first
        connectionOptions.urlContexts.map(\.url).first(where: OutsideRouter.knows).map(OutsideDesk.shared.open)
        MidgarBugBoard.handle(connectionOptions)
        CompanionAdvertiser.shared.refresh()
        MidgarLog.notice("Window connected (\(UIApplication.shared.connectedScenes.count) open, activity: \(pendingActivity?.activityType ?? "none"))", category: .lifecycle)
        connectToLibrary()
    }

    /// A new window joins whatever the app is doing: the library when another window already shows it, the connection in progress, or a
    /// fresh connection when nothing is running.
    private func connectToLibrary() {
        if let payload = Self.latestPayload {
            adopt(payload, freshHome: false)
        } else if Self.launchLeader != nil {
            follow()
        } else {
            reconfigureRoot()
        }
    }

    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        completionHandler(MidgarBugBoard.handle(shortcutItem))
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        let link = Self.webLink(userActivity)
        if let house = link.flatMap(HouseInvite.init(url:)) {
            offerHouse(house)
        } else if let shared = link.flatMap(SharedLink.init(url:)) {
            openShared(shared)
        } else {
            route(userActivity)
        }
    }

    /// The page of crucible.midgarcorp.cc a tapped web link leads to.
    private static func webLink(_ activity: NSUserActivity) -> URL? {
        activity.activityType == NSUserActivityTypeBrowsingWeb ? activity.webpageURL : nil
    }

    /// Asks about the server of an invite as soon as there is a library or a sign-in screen to ask over.
    private func offerHouse(_ invite: HouseInvite) {
        guard isShowingServerSetup || window?.rootViewController is TabBarController, let host = topPresented() else {
            pendingHouse = invite
            return
        }
        pendingHouse = nil
        InviteFlow.ask(about: invite, over: host) { [weak self] in self?.take($0) }
    }

    /// The viewer wants in: from the sign-in screen that is up, from a fresh one once the demo is left, or beside the servers here.
    private func take(_ invite: HouseInvite) {
        let root = window?.rootViewController
        let goOn: () -> Void = { [weak self] in
            if let setup = self?.serverSetup {
                setup.take(invite)
            } else if DemoMode.shared.isActive {
                self?.acceptedHouse = invite
                DemoCoordinator.shared.leave(scene: self)
            } else {
                self?.presentSetup(beside: invite)
            }
        }
        guard root?.presentedViewController != nil else { return goOn() }
        root?.dismiss(animated: true, completion: goOn)
    }

    /// Several servers in one Home is part of Crucible Pro.
    private func presentSetup(beside invite: HouseInvite) {
        ProAccess.shared.requestUnlock(.severalServers) { [weak self] isUnlocked in
            guard isUnlocked, let host = self?.topPresented() else { return }
            let setup = ServerSetupViewController(purpose: .beside, allowsCancel: true, invite: invite)
            setup.onConnected = { [weak self] _ in self?.reconfigureRoot() }
            let nav = UINavigationController(rootViewController: setup)
            nav.modalPresentationStyle = .fullScreen
            host.present(nav, animated: true)
        }
    }

    private func openShared(_ link: SharedLink) {
        guard let tabBar = window?.rootViewController as? TabBarController else {
            pendingShared = link
            return
        }
        SharedLinkOpener.open(link, in: tabBar)
    }

    /// A `crucible://pair` link from a Crucible Server QR code the Camera scanned, a `crucible://add-device` link from the
    /// code an Apple TV shows, a title or list someone shared, or what a widget asks for.
    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        if let invite = URLContexts.lazy.compactMap({ CompanionInvite(url: $0.url) }).first {
            offerPairing(invite)
        } else if let device = URLContexts.lazy.compactMap({ CompanionDeviceInvite(url: $0.url) }).first {
            offerAdding(device)
        } else if let live = URLContexts.lazy.compactMap({ LiveTVLink(url: $0.url) }).first {
            openLiveTV(live)
        } else if let shared = URLContexts.lazy.compactMap({ SharedLink(url: $0.url) }).first {
            openShared(shared)
        } else if let house = URLContexts.lazy.compactMap({ HouseInvite(url: $0.url) }).first {
            offerHouse(house)
        } else if let ask = URLContexts.lazy.map(\.url).first(where: OutsideRouter.knows) {
            OutsideDesk.shared.open(ask)
        }
    }

    /// Opens Live TV, and for a link that names a channel playlist, asks before adding it.
    private func openLiveTV(_ link: LiveTVLink) {
        guard let tabBar = window?.rootViewController as? TabBarController else {
            pendingLive = link
            return
        }
        if tabBar.presentedViewController != nil { tabBar.dismiss(animated: false) }
        let screen = tabBar.openLiveTV()
        guard case .add(let playlist) = link else { return }
        let alert = UIAlertController(title: LiveTVCopy.importQuestion(playlist.name), message: [LiveTVCopy.importText, playlist.address.host ?? ""].joined(separator: "\n\n"),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: LiveTVCopy.add, style: .default) { _ in
            let playlists = LivePlaylistsViewController(showsDestinationSwitch: false)
            (screen?.navigationController ?? tabBar.currentNavigation)?.pushViewController(playlists, animated: true)
            playlists.add(playlist)
        })
        tabBar.present(alert, animated: true)
    }

    private func offerAdding(_ device: CompanionDeviceInvite) {
        guard window?.rootViewController is TabBarController, let host = topPresented() else {
            pendingDevice = device
            return
        }
        CompanionPairingFlow.confirmAdd(device, from: host)
    }

    private func offerPairing(_ invite: CompanionInvite) {
        guard window?.rootViewController is TabBarController, let host = topPresented() else {
            pendingInvite = invite
            return
        }
        CompanionPairingFlow.confirm(invite, from: host)
    }

    private func topPresented() -> UIViewController? {
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }

    func stateRestorationActivity(for scene: UIScene) -> NSUserActivity? {
        (window?.rootViewController as? TabBarController)?.restorationActivity()
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        guard Self.isOnlyWindowInForeground(scene) else { return }
        ServerStateSync.shared.enteredForeground()
        StatsManager.shared.kickBackgroundSync()
        DownloadManager.shared.handleEnteredForeground()
        ProAccess.shared.refresh()
        AutoDownloadPolicy.shared.evaluateOnForeground()
        refreshDemoLibrary()
        CompanionAdvertiser.shared.refresh()
        Task { await GuideStore.shared.refresh() }
    }

    /// The last window to leave takes the app's live connection to the server with it.
    func sceneDidEnterBackground(_ scene: UIScene) {
        guard Self.isOnlyWindowInForeground(scene) else { return }
        ServerStateSync.shared.enteredBackground()
        WidgetShelfKeeper.shared.appLeft()
    }

    /// The work that follows the app coming back runs once, for the first window to return, not again for every other window;
    /// the work that follows it leaving runs once, for the last window to go.
    private static func isOnlyWindowInForeground(_ scene: UIScene) -> Bool {
        !UIApplication.shared.connectedScenes.contains { other in
            other !== scene && (other.activationState == .foregroundActive || other.activationState == .foregroundInactive)
        }
    }

    /// A window closed while it was connecting hands the connection to another window, so the rest never wait on a launch nobody runs.
    func sceneDidDisconnect(_ scene: UIScene) {
        MidgarLog.notice("Window closed", category: .lifecycle)
        guard Self.launchLeader === self else { return }
        launchTask?.cancel()
        launchTask = nil
        Self.launchLeader = nil
        Self.otherWindows(than: self).first?.reconfigureRoot()
    }

    /// A window that moves between the Duo's displays hears about its new geometry before it takes the new size,
    /// so the layout it leaves is dissolved out over the one it arrives in.
    @available(iOS 26.0, *)
    func windowScene(
        _ windowScene: UIWindowScene, didUpdateEffectiveGeometry previousEffectiveGeometry: UIWindowScene.Geometry
    ) {
        guard !windowScene.effectiveGeometry.isInteractivelyResizing else { return }
        MidgarDisplayMove.perform(in: window)
    }

    /// The demo library lives inside the app, so a long stay in the background can end it. Coming back asks it to start again, and if it
    /// answers somewhere new the app signs in to the new address, or returns to the welcome screen when it cannot start.
    private func refreshDemoLibrary() {
        guard DemoMode.shared.isActive, let previous = DemoMode.shared.endpoint?.serverURL else { return }
        Task { @MainActor [weak self] in
            let resumed = await DemoMode.shared.resume()
            guard let self else { return }
            if !resumed { AccountSessionReset.signOut(.phone) }
            if !resumed || DemoMode.shared.endpoint?.serverURL != previous { reconfigureRoot() }
        }
    }

    private func route(_ activity: NSUserActivity) {
        guard let tabBar = window?.rootViewController as? TabBarController else {
            pendingActivity = activity
            return
        }
        tabBar.restore(from: activity)
    }

    /// Starts over in every window: this one connects, the others wait on it and then show what it found.
    func reconfigureRoot() {
        launchTask?.cancel()
        Self.latestPayload = nil
        Self.launchLeader = self
        Self.otherWindows(than: self).forEach { $0.follow() }
        guard DemoMode.shared.isActive else {
            showConnectionOrSetup()
            return
        }
        resumeDemo()
    }

    private static func otherWindows(than scene: SceneDelegate) -> [SceneDelegate] {
        UIApplication.shared.connectedScenes.compactMap { $0.delegate as? SceneDelegate }.filter { $0 !== scene }
    }

    private var followers: [SceneDelegate] {
        Self.launchLeader === self ? Self.otherWindows(than: self) : []
    }

    /// Waits on the window that connects. A sign-in already on screen stays, so whatever was typed there is kept.
    private func follow() {
        launchTask?.cancel()
        launchTask = nil
        guard !isShowingServerSetup else { return }
        launchGate().showLoading(status: String(localized: "Connecting…"))
    }

    private var serverSetup: ServerSetupViewController? {
        (window?.rootViewController as? UINavigationController)?.viewControllers.first as? ServerSetupViewController
    }

    private var isShowingServerSetup: Bool { serverSetup != nil }

    private func showConnectionOrSetup() {
        if let connection = ServerBootstrap.connection() {
            launch(connection: connection)
        } else {
            showServerSetup()
            followers.forEach { $0.showServerSetup() }
        }
    }

    /// A demo that was running when the app last quit starts its library again before anything is shown, because the library comes back
    /// on a new address. When it cannot, the app falls back to the welcome screen like after a sign-out.
    private func resumeDemo() {
        showLoading(DemoPhoneCopy.startingStatus)
        launchTask = Task { @MainActor [weak self] in
            let resumed = await DemoMode.shared.resume()
            guard !Task.isCancelled, let self else { return }
            if !resumed { AccountSessionReset.signOut(.phone) }
            showConnectionOrSetup()
        }
    }

    private func showLoading(_ status: String) {
        launchGate().showLoading(status: status)
        followers.forEach { $0.launchGate().showLoading(status: status) }
    }

    /// The main UI is never on screen with a broken connection: the launch screen holds until the
    /// route is validated (healing it if needed) and both Home and Library payloads are in hand.
    private func launch(connection: PlexConnection) {
        AccountSessionReset.reconcileServer(machineIdentifier: connection.machineIdentifier, .phone)
        let gate = launchGate()
        showLoading(String(localized: "Connecting to \(connection.serverName)…"))
        launchTask = Task { @MainActor [weak self, weak gate] in
            let outcome = await AppLaunchSession.run(connection: connection) { message in
                Task { @MainActor in self?.showLoading(message) }
            }
            guard !Task.isCancelled, let self, let gate else { return }
            launchTask = nil
            switch outcome {
            case .success(let payload):
                let tabBar = self.buildMainApp(payload)
                let followers = self.followers
                Self.launchLeader = nil
                Self.latestPayload = payload
                gate.playSuccess { [weak self] in
                    self?.present(root: tabBar)
                }
                followers.forEach { $0.adopt(payload, freshHome: true) }
            case .failure(let failure):
                let followers = self.followers
                Self.launchLeader = nil
                showFailure(failure, connection: connection)
                followers.forEach { $0.showFailure(failure, connection: connection) }
            }
        }
    }

    private func showFailure(_ failure: LaunchFailure, connection: PlexConnection) {
        let gate = launchGate()
        let hasOffline = DownloadManager.shared.items.contains { $0.state == .completed }
        if case .signInExpired = failure {
            gate.showSignInExpired(message: ServerSignInCopy.expired(connection.serverName), canOpenDownloads: hasOffline)
        } else {
            gate.showFailure(
                title: String(localized: "Couldn't Reach \(connection.serverName)"),
                message: failure.message,
                canOpenDownloads: hasOffline
            )
        }
        gate.onOpenDownloads = { [weak self] in self?.showOfflineDownloads(connection: ServerBootstrap.connection() ?? connection) }
    }

    /// Shows the library another window connected to, without connecting again. Home loads its own shelves when the payload is no longer
    /// fresh.
    private func adopt(_ payload: LaunchPayload, freshHome: Bool) {
        launchTask?.cancel()
        launchTask = nil
        let tabBar = TabBarController(payload: payload, preloadsHome: freshHome)
        if let gate = window?.rootViewController as? LaunchViewController {
            gate.playSuccess { [weak self] in self?.present(root: tabBar) }
        } else {
            present(root: tabBar)
        }
    }

    private func launchGate() -> LaunchViewController {
        (window?.rootViewController as? LaunchViewController) ?? installLaunchScreen()
    }

    /// A main app being replaced ends the title playing in its window, so the server hears where it stopped.
    private func endMainAppPlayback() {
        (window?.rootViewController as? TabBarController)?.miniPlayer.closeActive()
    }

    private func installLaunchScreen() -> LaunchViewController {
        let gate = LaunchViewController()
        gate.onRetry = { [weak self] in self?.reconfigureRoot() }
        gate.onSwitchServer = { [weak self] in self?.switchServerFromLaunchFailure() }
        gate.onSignInAgain = { [weak self] in self?.signInAgain() }
        gate.switchTitle = DemoMode.shared.isActive ? DemoPhoneCopy.leaveTitle : String(localized: "Switch Server")
        endMainAppPlayback()
        guard isShowingServerSetup, let window else {
            window?.rootViewController = gate
            return gate
        }
        dissolve(window, to: gate)
        return gate
    }

    /// A sign-in that just finished hands over to the launch screen with a dissolve, so the welcome's crystal becomes the launch
    /// screen's instead of cutting to it.
    private func dissolve(_ window: UIWindow, to root: UIViewController) {
        let duration = UIAccessibility.isReduceMotionEnabled ? 0 : 0.35
        UIView.transition(with: window, duration: duration, options: [.transitionCrossDissolve, .curveEaseInOut]) {
            window.rootViewController = root
        }
    }

    private func buildMainApp(_ payload: LaunchPayload) -> TabBarController {
        let api = payload.api
        let connection = payload.connection
        APIClient.onBaseURLChanged.withLock { handler in
            handler = { [weak api] newURL in
                guard let api else { return }
                Task { @MainActor in
                    ImageLoader.shared.configure(baseURL: newURL, token: api.token, machineIdentifier: connection.machineIdentifier)
                    DownloadManager.shared.configure(baseURL: newURL, token: api.token)
                }
            }
        }
        ImageLoader.shared.configure(baseURL: connection.serverURI, token: connection.authToken, machineIdentifier: connection.machineIdentifier)
        DownloadManager.shared.configure(baseURL: connection.serverURI, token: connection.authToken)
        StatsManager.shared.configure(api: api)
        MontageStage.shared.configure(api: api)
        StatsManager.shared.kickBackgroundSync()
        ServerRouteMonitor.shared.mainAppReady()
        ServerStateSync.shared.attach(api: api, server: connection.machineIdentifier)
        WidgetShelfKeeper.shared.attach(server: connection.machineIdentifier)
        return TabBarController(payload: payload)
    }

    private func present(root: UIViewController) {
        guard let window else { return }
        window.backgroundColor = Theme.Color.canvas
        endMainAppPlayback()
        UIView.transition(with: window, duration: 0.4, options: [.transitionCrossDissolve, .curveEaseOut]) {
            window.rootViewController = root
        } completion: { [weak self] _ in
            guard let self else { return }
            if let tabBar = root as? TabBarController {
                PlayerOrders.shared.onStart = { [weak tabBar] link in tabBar.map { RemoteStart.play(link, in: $0) } }
                OutsideDesk.shared.onOpen = { url in
                    guard let front = NotificationCoordinator.frontTabBar() else { return false }
                    OutsideRouter.open(url, in: front)
                    return true
                }
                SharePlay.shared.open(api: tabBar.api)
                DemoCoordinator.shared.mainAppDidAppear(tabBar)
                NotificationCoordinator.shared.mainAppDidAppear(tabBar)
                WelcomeCoordinator.shared.mainAppDidAppear(tabBar)
            }
            #if DEBUG
            PhoneDebugSession.openIfRequested(over: root)
            #endif
            if let invite = self.pendingInvite {
                self.pendingInvite = nil
                self.offerPairing(invite)
            } else if let device = self.pendingDevice {
                self.pendingDevice = nil
                self.offerAdding(device)
            } else if let live = self.pendingLive {
                self.pendingLive = nil
                self.openLiveTV(live)
            } else if let shared = self.pendingShared {
                self.pendingShared = nil
                self.openShared(shared)
                self.pendingActivity = nil
            } else if let house = self.pendingHouse {
                self.offerHouse(house)
            } else if let tabBar = root as? TabBarController, let ask = OutsideDesk.shared.take() {
                OutsideRouter.open(ask, in: tabBar)
                self.pendingActivity = nil
            }
            guard let pending = self.pendingActivity else { return }
            self.pendingActivity = nil
            self.route(pending)
        }
    }

    private func showServerSetup() {
        launchTask?.cancel()
        launchTask = nil
        guard !isShowingServerSetup else { return }
        let setup = ServerSetupViewController(invite: acceptedHouse)
        acceptedHouse = nil
        setup.onConnected = { [weak self] connection in
            self?.lead(connection: connection)
        }
        let nav = UINavigationController(rootViewController: setup)
        window?.backgroundColor = Theme.Color.canvas
        endMainAppPlayback()
        window?.rootViewController = nav
        if let house = pendingHouse { DispatchQueue.main.async { [weak self] in self?.offerHouse(house) } }
        #if DEBUG
        DispatchQueue.main.async { PhoneDebugSession.openIfRequested(over: nav) }
        #endif
    }

    /// The window where the sign-in finished connects for every window.
    private func lead(connection: PlexConnection) {
        Self.latestPayload = nil
        Self.launchLeader = self
        Self.otherWindows(than: self).forEach { $0.follow() }
        launch(connection: connection)
    }

    /// Switching server means signing in to another one, which a demo that cannot start has no use for: leaving the demo shows the welcome
    /// screen instead.
    private func switchServerFromLaunchFailure() {
        guard DemoMode.shared.isActive else {
            presentServerSwitcher()
            return
        }
        DemoCoordinator.shared.leave(scene: self)
    }

    /// Signing in again keeps the server and replaces only the account: plex.tv's page opens at once, and a server with accounts of its
    /// own is asked itself.
    private func signInAgain() {
        guard ServerKind.ofFirst != .plex else { return presentServerSwitcher(signsInAgain: true) }
        guard let gate = window?.rootViewController else { return }
        gate.present(ServerSignInController(known: ServerPurpose.knownAddresses) { [weak self] pass in
            guard ServerPurpose.first.admit(pass) != nil else { return }
            Haptics.success()
            gate.dismiss(animated: true) { self?.reconfigureRoot() }
        }, animated: true)
    }

    private func presentServerSwitcher(signsInAgain: Bool = false) {
        guard let gate = window?.rootViewController else { return }
        let setup = ServerSetupViewController(allowsCancel: true, signsInAgain: signsInAgain)
        setup.onConnected = { [weak self] _ in
            gate.dismiss(animated: true) { self?.reconfigureRoot() }
        }
        let nav = UINavigationController(rootViewController: setup)
        nav.modalPresentationStyle = .fullScreen
        gate.present(nav, animated: true)
    }

    private func showOfflineDownloads(connection: PlexConnection) {
        guard let gate = window?.rootViewController else { return }
        let api = APIClient(baseURL: connection.serverURI, token: connection.authToken)
        ImageLoader.shared.configure(baseURL: connection.serverURI, token: connection.authToken, machineIdentifier: connection.machineIdentifier)
        DownloadManager.shared.configure(baseURL: connection.serverURI, token: connection.authToken)
        let offlineHome = OfflineHomeViewController(api: api, connection: connection)
        let nav = UINavigationController(rootViewController: offlineHome)
        nav.modalPresentationStyle = .fullScreen
        gate.present(nav, animated: true)
    }
}
