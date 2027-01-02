import CrucibleCore
import CrucibleWeb
import Foundation
import MidgarCore

/// The single place that opens things from outside a screen (`TVRouter`): `crucible://` links a later launch handed over,
/// and the pages of the web that Crucible opens itself (`SharedLink`).
/// A link that arrives before the main UI exists waits here, only the latest one is kept, and it runs once the UI is up.
@MainActor
final class Router {
    /// Somebody sent the link of a server, which the app coordinator takes up: it may end this session or start one.
    var onInvite: ((HouseInvite) -> Void)?
    private weak var root: RootView?
    private var pending: DeepLink?
    private var pendingWeb: WebLink?
    private var pendingLive: LiveTVLink?
    private var pendingShared: SharedLink?
    private var pendingAsk: OutsideAsk?
    private var resolveTask: Task<Void, Never>?

    /// Called once the main UI is on screen; runs a link that arrived earlier.
    func activate(_ root: RootView) {
        self.root = root
        if let web = pendingWeb {
            pendingWeb = nil
            root.open(web)
        }
        if let live = pendingLive {
            pendingLive = nil
            root.openLiveTV(live)
        }
        if let shared = pendingShared {
            pendingShared = nil
            ShareLinks.open(shared, in: root)
        }
        if let ask = pendingAsk {
            pendingAsk = nil
            root.carryOut(ask, with: self)
        }
        guard let link = pending else { return }
        pending = nil
        handle(link)
    }

    /// Called when the main UI goes away (sign out, another server); drops anything still queued.
    func deactivate() {
        resolveTask?.cancel()
        resolveTask = nil
        root = nil
        pending = nil
        pendingWeb = nil
        pendingLive = nil
        pendingShared = nil
        pendingAsk = nil
    }

    /// Routes a `crucible://` URL, an invite to a server, a page of a shared title or list, or any other web address, which plays through yt-dlp;
    /// false when it is none of them.
    @discardableResult
    func handle(_ url: URL) -> Bool {
        if let invite = HouseInvite(url: url) {
            onInvite?(invite)
            return true
        }
        if let shared = SharedLink(url: url) {
            MidgarLog.notice("Shared link, main UI \(root == nil ? "not ready" : "ready")", category: .lifecycle)
            if let root { ShareLinks.open(shared, in: root) } else { pendingShared = shared }
            return true
        }
        if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", let web = WebLink(url.absoluteString) {
            MidgarLog.notice("Web link from \(url.host ?? "?"), main UI \(root == nil ? "not ready" : "ready")", category: .lifecycle)
            if let root { root.open(web) } else { pendingWeb = web }
            return true
        }
        if let live = LiveTVLink(url: url) {
            MidgarLog.notice("Live TV link, main UI \(root == nil ? "not ready" : "ready")", category: .lifecycle)
            if let root { root.openLiveTV(live) } else { pendingLive = live }
            return true
        }
        if let ask = OutsideAsk(url: url) {
            MidgarLog.notice("Asked from outside: \(url.host ?? "?"), main UI \(root == nil ? "not ready" : "ready")", category: .lifecycle)
            if let root { root.carryOut(ask, with: self) } else { pendingAsk = ask }
            return true
        }
        guard let link = DeepLink(url: url) else {
            MidgarLog.notice("Ignored unrecognised URL \(url.scheme ?? "?")://\(url.host ?? "")", category: .lifecycle)
            return false
        }
        handle(link)
        return true
    }

    func handle(_ link: DeepLink) {
        MidgarLog.notice("Deep link \(Self.describe(link)), main UI \(root == nil ? "not ready" : "ready")", category: .lifecycle)
        guard root != nil else {
            pending = link
            return
        }
        switch link {
        case .item(let ratingKey, _):
            resolve(ratingKey) { root, item in
                guard DeepLink.isItemType(item.mediaType) else {
                    MidgarLog.error("Deep link item \(item.id) is a \(item.mediaType), which has no title page", category: .lifecycle)
                    return
                }
                root.showDetail(item)
            }
        case .play(let ratingKey):
            if root?.player?.goesOn(to: ratingKey) == true { return }
            play(finding: { try await $0.requestContainer(.metadata(ratingKey: ratingKey)).Metadata?.first })
        }
    }

    /// Plays what `finding` finds in place of what played: a film or an episode itself, a show from the episode its own Play
    /// button offers. When there is nothing to play, `otherwise` says what the window shows instead.
    func play(finding: @escaping @Sendable (APIClient) async throws -> PlexMetadata?, otherwise: (@MainActor (RootView) -> Void)? = nil) {
        guard let api = root?.payload.api else { return }
        resolveTask?.cancel()
        resolveTask = Task { [weak self] in
            let item = try? await finding(api)
            let start = if let item { await StartEpisode.start(of: item, api: api) } else { nil as (item: PlexMetadata, position: Double?)? }
            guard !Task.isCancelled, let root = self?.root else { return }
            guard let start else {
                MidgarLog.error("A title asked for from outside cannot be played", category: .playback)
                otherwise?(root)
                return
            }
            root.closePlayer()
            root.play(item: start.item, api: api, from: start.position)
        }
    }

    private static func describe(_ link: DeepLink) -> String {
        switch link {
        case .item(_, let mediaType): "item(\(mediaType ?? "any type"))"
        case .play: "play"
        }
    }

    /// Looks the item up on the server: a link names only its rating key, and the page and the player need the item.
    private func resolve(_ ratingKey: String, then action: @escaping @MainActor (RootView, PlexMetadata) -> Void) {
        guard let api = root?.payload.api else { return }
        resolveTask?.cancel()
        resolveTask = Task { [weak self] in
            do {
                let container = try await api.requestContainer(.metadata(ratingKey: ratingKey))
                guard !Task.isCancelled, let root = self?.root, let item = container.Metadata?.first else {
                    MidgarLog.error("Deep link item \(ratingKey) not found", category: .lifecycle)
                    return
                }
                action(root, item)
            } catch {
                guard !Task.isCancelled else { return }
                MidgarLog.error("Deep link lookup for \(ratingKey) failed: \(String(describing: error))", category: .networking)
            }
        }
    }
}
