import Foundation
import MidgarCore

/// Where the demo library answers: a Plex server and a plex.tv stand-in, both fictional, plus the credentials the app signs in with.
package struct DemoEndpoint: Equatable, Sendable {
    package var serverURL: URL
    package var plexTVURL: URL
    package var token: String
    package var machineIdentifier: String
    package var serverName: String
    package var accountName: String
    /// The rating key of the library's fight night, the video its stand-in Crucible Server keeps a fight card for.
    package var fightNight: String?

    package init(serverURL: URL, plexTVURL: URL, token: String, machineIdentifier: String, serverName: String, accountName: String, fightNight: String? = nil) {
        self.serverURL = serverURL
        self.plexTVURL = plexTVURL
        self.token = token
        self.machineIdentifier = machineIdentifier
        self.serverName = serverName
        self.accountName = accountName
        self.fightNight = fightNight
    }
}

/// The fictional library behind the demo. The App Store builds link `CrucibleDemo`, which serves it from inside the app; source builds
/// have no provider, so the demo is simply not offered there.
package protocol DemoProviding: AnyObject, Sendable {
    /// Starts the library and returns where it answers. Starting an already running library returns the same endpoint.
    func start() async throws -> DemoEndpoint

    func stop() async
}

/// The demo: a fictional Plex library that runs inside the app so nobody needs a server, an account or a Plex Pass to try Crucible.
/// While it is on, the saved session points at it, everything is unlocked unless the free version is being previewed, and the
/// Statistics and the Pro Week are the demo's own; leaving it forgets all of that like a sign-out does.
@MainActor
package final class DemoMode {
    package static let shared = DemoMode()

    package typealias Observer = @MainActor (Bool) -> Void

    package nonisolated static let activeKey = "crucible_demo_active"
    package static let freePreviewKey = "crucible_demo_free_preview"

    package private(set) var provider: (any DemoProviding)?
    package private(set) var endpoint: DemoEndpoint?

    private let defaults: UserDefaults
    private let access: ProAccess
    private var observers: [UUID: Observer] = [:]

    package init(defaults: UserDefaults = .standard, access: ProAccess? = nil) {
        self.defaults = defaults
        self.access = access ?? .shared
    }

    package var isAvailable: Bool { provider != nil }

    package var isActive: Bool { defaults.bool(forKey: Self.activeKey) }

    /// The demo shows the free version: Crucible Pro's features are locked as on a free install, reaching one opens the paywall, a
    /// purchase unlocks them for real, and the first title watched to the end starts a Pro Week of the demo's own.
    package var previewsFreeVersion: Bool { isActive && defaults.bool(forKey: Self.freePreviewKey) }

    package func setPreviewsFreeVersion(_ preview: Bool) {
        guard isActive, preview != previewsFreeVersion else { return }
        defaults.set(preview, forKey: Self.freePreviewKey)
        access.setDemoUnlocked(!preview)
        MidgarLog.notice("Demo free version preview \(preview ? "on" : "off")", category: .lifecycle)
        notify()
    }

    /// Offers the demo. Called once by an app entry point that links `CrucibleDemo`.
    package func install(_ provider: any DemoProviding) {
        self.provider = provider
    }

    /// Starts the library and signs the app in to it, unlocked, as the owner, with the demo's Pro Week still to come. Throws when the
    /// library cannot start; nothing has changed then.
    package func enter() async throws {
        guard let provider else { throw DemoError.unavailable }
        let endpoint = try await provider.start()
        configureSession(for: endpoint, resuming: false)
        self.endpoint = endpoint
        defaults.set(true, forKey: Self.activeKey)
        defaults.removeObject(forKey: Self.freePreviewKey)
        access.useDemoProWeek(false)
        access.useDemoProWeek(true)
        access.setDemoUnlocked(true)
        SportsCards.forget()
        DemoTour.shared.begin()
        MidgarLog.notice("Demo started", category: .lifecycle)
        notify()
    }

    /// Brings a demo that was running when the app last quit back to life. The library starts on a new port, so the saved server address
    /// is replaced; the Home profile watching and the free version preview stay as they were. When it cannot start the demo is left and
    /// the app returns to its welcome screen.
    @discardableResult
    package func resume() async -> Bool {
        guard isActive else { return false }
        guard let provider, let endpoint = try? await provider.start() else {
            MidgarLog.error("The demo could not resume; leaving it", category: .lifecycle)
            forgetDemoState()
            return false
        }
        guard isActive else {
            await provider.stop()
            return false
        }
        configureSession(for: endpoint, resuming: true)
        self.endpoint = endpoint
        access.useDemoProWeek(true)
        access.setDemoUnlocked(!previewsFreeVersion)
        notify()
        return true
    }

    /// Leaves the demo: stops the library and forgets the session, the statistics and the tour, exactly like a sign-out. The demo is
    /// over before the library stops, so a resume that comes in meanwhile cannot bring it back.
    package func exit(_ collaborators: AccountSessionCollaborators) async {
        forgetDemoState()
        await provider?.stop()
        endpoint = nil
        SportsCards.forget()
        DemoTour.shared.reset()
        AccountSessionReset.signOut(collaborators)
        MidgarLog.notice("Demo left", category: .lifecycle)
        notify()
    }

    @discardableResult
    package func observe(_ observer: @escaping Observer) -> UUID {
        let token = UUID()
        observers[token] = observer
        return token
    }

    package func stopObserving(_ token: UUID) {
        observers[token] = nil
    }

    /// Points the saved session at the library. Entering starts a new session; resuming only moves it to the library's new address,
    /// so the Home profile watching stays.
    private func configureSession(for endpoint: DemoEndpoint, resuming: Bool) {
        PlexTVHost.setOverride(endpoint.plexTVURL)
        TraktConfig.setOverride(endpoint.plexTVURL)
        SeerrConfig.setStandIn(endpoint.serverURL.appendingPathComponent("seerr"))
        if !resuming { ServerBootstrap.clear() }
        ServerBootstrap.saveToken(endpoint.token)
        ServerBootstrap.saveServer(uri: endpoint.serverURL, name: endpoint.serverName, machineIdentifier: endpoint.machineIdentifier)
        defaults.set(endpoint.accountName, forKey: PlexAccountName.defaultsKey)
    }

    /// The demo is over: its flag, its free version preview, its unlock and its Pro Week go, and plex.tv is the real one again.
    private func forgetDemoState() {
        defaults.set(false, forKey: Self.activeKey)
        defaults.removeObject(forKey: Self.freePreviewKey)
        PlexTVHost.setOverride(nil)
        TraktConfig.setOverride(nil)
        SeerrConfig.setStandIn(nil)
        access.useDemoProWeek(false)
        access.setDemoUnlocked(false)
    }

    private func notify() {
        let active = isActive
        for observer in observers.values { observer(active) }
    }
}

package enum DemoError: Error, Equatable, Sendable {
    case unavailable
}
