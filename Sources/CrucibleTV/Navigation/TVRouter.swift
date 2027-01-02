import CrucibleCore
import CrucibleStats
import MidgarCore
import UIKit

/// The single place that opens things from outside a screen: `crucible://` links from Top Shelf and
/// Siri, and the in-app jumps that must land on a known tab. Links that arrive before the main UI
/// exists wait here, only the latest one is kept, and run the moment the UI is activated.
@MainActor
final class TVRouter {
    private weak var tabBar: TVRootTabBarController?
    private var pending: URL?
    private var resolveTask: Task<Void, Never>?
    #if DEBUG
    private static var launchLinkConsumed = false
    #endif

    /// Called by the coordinator once the tab bar is on screen; runs a link that arrived earlier.
    func activate(_ tabBar: TVRootTabBarController) {
        self.tabBar = tabBar
        #if DEBUG
        TVDebugScreen.openIfRequested(on: tabBar)
        TVDebugWalk.startIfRequested(on: tabBar)
        queueLaunchLink()
        #endif
        guard let url = pending else { return }
        pending = nil
        handle(url)
    }

    #if DEBUG
    /// UI tests start from a link without the system's "Open in Crucible?" prompt: the environment
    /// variable `CRUCIBLE_OPEN_LINK` names a `crucible://` URL that runs once the main UI is up.
    private func queueLaunchLink() {
        guard !Self.launchLinkConsumed, pending == nil,
              let url = ProcessInfo.processInfo.environment["CRUCIBLE_OPEN_LINK"].flatMap(URL.init(string:)) else { return }
        Self.launchLinkConsumed = true
        pending = url
        scheduleLaterLaunchLink()
    }

    /// `CRUCIBLE_OPEN_LINK_LATER=<seconds>:<url>` delivers a second link that long after launch, to
    /// exercise links that arrive while something is already on screen.
    private func scheduleLaterLaunchLink() {
        guard let text = ProcessInfo.processInfo.environment["CRUCIBLE_OPEN_LINK_LATER"],
              let colon = text.firstIndex(of: ":"),
              let seconds = Double(text[..<colon]),
              let url = URL(string: String(text[text.index(after: colon)...])) else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            self?.handle(url)
        }
    }
    #endif

    /// Opens Live TV, and for a link that names a channel playlist, asks before adding it.
    private func open(_ link: LiveTVLink) {
        guard let tabBar, let navigation = tabBar.select(.liveTV) else { return }
        navigation.popToRootViewController(animated: false)
        guard case .add(let playlist) = link, let host = navigation.topViewController else { return }
        let alert = UIAlertController(title: LiveTVCopy.importQuestion(playlist.name), message: [LiveTVCopy.importText, playlist.address.host ?? ""].joined(separator: "\n\n"),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: LiveTVCopy.add, style: .default) { _ in
            let playlists = TVLivePlaylistsViewController(showsDestinationSwitch: false)
            navigation.pushViewController(playlists, animated: TVMotion.animationsEnabled)
            playlists.add(playlist)
        })
        host.present(alert, animated: TVMotion.animationsEnabled)
    }

    /// Called when the main UI goes away (sign out, relaunch); drops anything still queued.
    func deactivate() {
        resolveTask?.cancel()
        resolveTask = nil
        tabBar = nil
        pending = nil
    }

    /// Routes a `crucible://` URL. Returns false when the URL is not one of ours.
    @discardableResult
    func handle(_ url: URL) -> Bool {
        let open: @MainActor () -> Void
        if let live = LiveTVLink(url: url) {
            open = { self.open(live) }
        } else if let link = DeepLink(url: url) {
            open = { self.open(link) }
        } else if let ask = OutsideAsk(url: url) {
            open = { self.carryOut(ask) }
        } else {
            MidgarLog.notice("Ignored unrecognised URL \(Self.redacted(url))", category: .lifecycle)
            return false
        }
        MidgarLog.notice("Link \(Self.redacted(url)), main UI \(tabBar == nil ? "not ready" : "ready")", category: .lifecycle)
        if tabBar == nil { pending = url } else { open() }
        return true
    }

    private func open(_ link: DeepLink) {
        switch link {
        case .item(let ratingKey, let mediaType?):
            open(ratingKey: ratingKey, mediaType: mediaType)
        case .item(let ratingKey, nil):
            resolve(ratingKey: ratingKey) { router, item in
                guard ["movie", "show", "episode"].contains(item.mediaType) else {
                    MidgarLog.error("Deep link item \(item.id) is a \(item.mediaType), which has no detail screen", category: .lifecycle)
                    return
                }
                router.open(ratingKey: item.id, mediaType: item.mediaType)
            }
        case .play(let ratingKey):
            if TVPlayerCoordinator.active?.goesOn(to: ratingKey) == true { return }
            play { try await $0.requestContainer(.metadata(ratingKey: ratingKey)).Metadata?.first }
        }
    }

    /// Does what somebody asked of Siri or a shortcut.
    private func carryOut(_ ask: OutsideAsk) {
        switch ask {
        case .resume: play(finding: { try await OutsideLibrary(api: $0).goOn() }, otherwise: { $0.showHome() })
        case .play(let name): play(finding: { try await OutsideLibrary(api: $0).title(named: name) }, otherwise: { $0.search(for: name) })
        case .search(let words?): search(for: words)
        case .search(nil): show(.search)
        case .scene(let words): search(for: words, isDescription: true)
        case .page(let page): open(page)
        case .pro: break
        }
    }

    private func open(_ page: OutsidePage) {
        switch page {
        case .home, .downloads: showHome()
        case .library: show(.library)
        case .guide: show(.liveTV)
        case .statistics: showStatistics()
        case .search: show(.search)
        }
    }

    /// Plays what `finding` finds: a film or an episode itself, a show from the episode its own Play button offers. When there is
    /// nothing to play, `otherwise` says what the screen shows instead.
    private func play(finding: @escaping @Sendable (APIClient) async throws -> PlexMetadata?, otherwise: (@MainActor (TVRouter) -> Void)? = nil) {
        guard let api = tabBar?.environment.api else { return }
        resolveTask?.cancel()
        resolveTask = Task { [weak self] in
            let item = try? await finding(api)
            let start = if let item { await StartEpisode.start(of: item, api: api) } else { nil as (item: PlexMetadata, position: Double?)? }
            guard !Task.isCancelled, let self else { return }
            if let start { return play(TVPlaybackRequest(item: start.item, resumeSeconds: start.position)) }
            MidgarLog.error("A title asked for from outside cannot be played", category: .playback)
            otherwise?(self)
        }
    }

    private func showHome() {
        guard let tabBar else { return }
        dismissPresented(over: tabBar) { tabBar.showHome().popToRootViewController(animated: false) }
    }

    /// Shows the detail screen for an item from anywhere: closes whatever is presented (the
    /// player, a modal), selects Home, unwinds it to its root and pushes the detail on top.
    func open(ratingKey: String, mediaType: String) {
        guard let tabBar else {
            pending = DeepLink.item(ratingKey: ratingKey, mediaType: mediaType).url
            return
        }
        dismissPresented(over: tabBar) {
            let navigation = tabBar.showHome()
            navigation.popToRootViewController(animated: false)
            let detail = TVScreens.detail(tabBar.environment, ratingKey: ratingKey, mediaType: mediaType)
            navigation.pushViewController(detail, animated: true)
        }
    }

    /// Closes whatever is presented, selects the tab for `destination` and shows its root screen.
    func show(_ destination: TVTabDestination) {
        guard let tabBar else { return }
        dismissPresented(over: tabBar) {
            tabBar.select(destination)?.popToRootViewController(animated: false)
        }
    }

    /// Closes whatever is presented and searches for `words` in the Search tab, as if they had been typed there, or has a
    /// description worked out.
    func search(for words: String, isDescription: Bool = false) {
        guard let tabBar else { return }
        dismissPresented(over: tabBar) {
            guard let navigation = tabBar.select(.search) else { return }
            navigation.popToRootViewController(animated: false)
            let field = (navigation.topViewController as? UISearchContainerViewController)?.searchController
            (field?.searchResultsUpdater as? TVSearchResultsViewController)?.search(for: words, isDescription: isDescription)
        }
    }

    /// Closes whatever is presented and opens Statistics in the You tab.
    func showStatistics(entry: StatsEntryPoint = .statistics) {
        guard let tabBar else { return }
        dismissPresented(over: tabBar) {
            guard let navigation = tabBar.select(.you) else { return }
            navigation.popToRootViewController(animated: false)
            navigation.pushViewController(TVScreens.statistics(tabBar.environment, entry: entry), animated: true)
        }
    }

    /// Starts playback from anywhere, replacing whatever is presented.
    func play(_ request: TVPlaybackRequest) {
        guard let tabBar else {
            pending = DeepLink.play(ratingKey: request.ratingKey).url
            return
        }
        dismissPresented(over: tabBar) {
            TVScreens.play(tabBar.environment, request: request, from: tabBar)
        }
    }

    /// Looks the item up on the server for links that do not say what it is or where it resumes.
    private func resolve(
        ratingKey: String,
        then action: @escaping @MainActor (TVRouter, PlexMetadata) -> Void
    ) {
        guard let api = tabBar?.environment.api else { return }
        resolveTask?.cancel()
        resolveTask = Task { [weak self] in
            do {
                let container = try await api.requestContainer(.metadata(ratingKey: ratingKey))
                guard !Task.isCancelled, let self, let item = container.Metadata?.first else {
                    MidgarLog.error("Deep link item \(ratingKey) not found", category: .lifecycle)
                    return
                }
                action(self, item)
            } catch {
                guard !Task.isCancelled else { return }
                MidgarLog.error("Deep link lookup for \(ratingKey) failed: \(String(describing: error))", category: .networking)
            }
        }
    }

    /// An outside URL reduced to scheme and host: its path and query are not ours to keep in a log.
    private static func redacted(_ url: URL) -> String {
        "\(url.scheme ?? "?")://\(url.host ?? "")"
    }

    private func dismissPresented(over tabBar: TVRootTabBarController, then action: @escaping @MainActor () -> Void) {
        guard tabBar.presentedViewController != nil else {
            action()
            return
        }
        Task {
            if TVPlayerCoordinator.active?.isInCorner != true { await TVPlayerCoordinator.endActive() }
            guard tabBar.presentedViewController != nil else {
                action()
                return
            }
            tabBar.dismiss(animated: false) { action() }
        }
    }
}
