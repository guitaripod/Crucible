import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// The desktop's Share: the web address of a title or a list, copied to the clipboard, and the way back in, a shared link
/// opened as the title on the viewer's own server (`ShareActions` and `SharedLinkOpener` on the phone).
@MainActor
enum ShareLinks {
    static let symbol: Symbol = "link"
    static let item = MenuView.Item(id: "copyLink", title: SharingCopy.copyLink, symbol: symbol)
    static let listItem = MenuView.Item(id: "shareList", title: SharingCopy.shareList, symbol: "square.and.arrow.up")
    /// How long a link may take before the window says one is being made.
    private static let patience: Duration = .milliseconds(600)

    /// What a title's menu copies a link to; nil for what has no page of its own, and where nothing can be shared.
    static func origin(of item: PlexMetadata) -> WatchCardOrigin? {
        SharedTitles.isAvailable ? WatchCardOrigin(item: item) : nil
    }

    // MARK: Copying

    /// Copies the link to `scope` of what `origin` names, or to what it opens on, with what the viewer says about it.
    static func copy(_ origin: WatchCardOrigin, scope: WatchCardScope? = nil, take: SharedTake? = nil, api: APIClient, from view: View) {
        make(from: view) { try await SharedTitles.shared.link(for: origin, scope: scope, api: api).carrying(take).url }
    }

    /// Copies the link to a title of the watchlist, which no server may have.
    static func copy(watchlisted item: PlexMetadata, from view: View) {
        make(from: view) { try await SharedTitles.shared.link(for: item, api: nil).url }
    }

    /// Copies a Discover title's page, or its page on Trakt when it has no TMDB number.
    static func copy(_ item: DiscoveryItem, from view: View) {
        make(from: view) { SharedTitles.link(for: item)?.url ?? item.webURL }
    }

    /// Copies the short link of the list the titles `items` brings make.
    static func copyList(_ kind: SharedList.Kind, name: String, api: APIClient?, from view: View, items: @escaping @MainActor () async throws -> [PlexMetadata]) {
        make(from: view) { try await SharedTitles.shared.link(kind: kind, name: name, items: items(), api: api) }
    }

    /// Copies the link that invites somebody to one of the viewer's servers.
    static func copy(_ invite: HouseInvite, in window: Window) {
        window.copy(invite.url.absoluteString)
        PlayerToast.flash(SharingCopy.linkCopied, symbol: symbol, in: window)
    }

    /// Says `message` about an invite, with a button that copies its link.
    static func offer(_ invite: HouseInvite, title: String, message: String, in window: Window) {
        AlertView.confirm(title: title, message: message, confirm: SharingCopy.copyLink, role: .normal, in: window) { [weak window] in
            window.map { copy(invite, in: $0) }
        }
    }

    /// Makes a link and copies it with a word that it did, or says what went wrong.
    private static func make(from view: View, _ link: @escaping @MainActor () async throws -> URL) {
        guard let window = view.window else { return }
        let waiting = note(SharingCopy.makingLink, in: window)
        Task { [weak window] in
            defer { waiting.cancel() }
            do {
                let url = try await link()
                guard let window else { return }
                window.copy(url.absoluteString)
                PlayerToast.flash(SharingCopy.linkCopied, symbol: symbol, in: window)
            } catch {
                MidgarLog.notice("Share link not made: \(error.localizedDescription)", category: .networking)
                guard let window else { return }
                AlertView.notice(title: SharingCopy.cannotShare, message: (error as? SharingError)?.errorDescription ?? ConnectionError.message(for: error), in: window)
            }
        }
    }

    /// Says `words` over `window` once the work it covers has taken long enough to notice.
    private static func note(_ words: String, in window: Window) -> Task<Void, Never> {
        Task { [weak window] in
            try? await Task.sleep(for: patience)
            guard !Task.isCancelled, let window else { return }
            PlayerToast.flash(words, symbol: symbol, in: window)
        }
    }

    // MARK: Opening

    /// Opens what someone shared on top of the page in front: the title on the viewer's server when it is there, its
    /// Discover page when Trakt is connected, and otherwise a word that the server lacks it, with a way to ask for it.
    static func open(_ link: SharedLink, in root: RootView) {
        guard let window = root.window else { return }
        root.closePlayer()
        let api = root.payload.api
        let waiting = note(String(localized: "Loading…"), in: window)
        Task { [weak root] in
            defer { waiting.cancel() }
            do {
                switch link {
                case .title(let title):
                    let destination = try await SharedTitles.shared.destination(of: title, api: api)
                    if let root { show(destination, link: title, in: root) }
                case .list(let address):
                    let list = await SharedTitles.shared.list(at: address)
                    guard let root, let window = root.window else { return }
                    guard let list else {
                        AlertView.notice(title: SharingCopy.cannotOpen, message: SharingCopy.listGone, in: window)
                        return
                    }
                    root.push(SharedListScreen(list: list, address: address, api: api))
                }
            } catch {
                MidgarLog.notice("Shared link not opened: \(error.localizedDescription)", category: .networking)
                guard let window = root?.window else { return }
                AlertView.notice(title: SharingCopy.cannotOpen, message: ConnectionError.message(for: error), in: window)
            }
        }
    }

    private static func show(_ destination: SharedDestination, link: SharedTitleLink, in root: RootView) {
        let api = root.payload.api
        switch destination {
        case .server(let item): ItemActions.openDetail(item, api: api, from: root.current?.top ?? root)
        case .discovery(let item): root.push(DiscoverDetailScreen(item, api: api))
        case .absent(let item): offer(item, link: link, api: api, in: root)
        }
    }

    private static func offer(_ item: DiscoveryItem, link: SharedTitleLink, api: APIClient, in root: RootView) {
        guard let window = root.window else { return }
        var actions: [AlertView.Action] = []
        if SeerrAccount.shared.isConnected {
            actions.append(AlertView.Action(SeerrCopy.request) { [weak root] in
                if let screen = root?.current?.top { DiscoverActions.request(item, api: api, from: screen) }
            })
        }
        actions.append(AlertView.Action(SharingCopy.openPage) { Browser.open(link.url) })
        actions.append(AlertView.Action(String(localized: "Cancel"), role: .cancel))
        AlertView(title: item.title, message: SharingCopy.notOnServer(item.title, server: ServerBootstrap.connection()?.serverName), actions: actions)
            .present(in: window)
    }
}
