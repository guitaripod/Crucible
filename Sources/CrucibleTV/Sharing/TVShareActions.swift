import CrucibleCore
import UIKit

/// Sharing from the sofa: an Apple TV has nothing to send with, so every Share opens a code that a phone scans, and the
/// title's or the list's page on the web does the rest.
@MainActor
enum TVShareActions {
    static let symbol = "square.and.arrow.up"

    /// The Share item of a title's menu; nil for what has no page of its own, and where nothing can be shared.
    static func element(for item: PlexMetadata, api: APIClient, host: UIViewController?) -> UIAction? {
        WatchCardOrigin(item: item).flatMap { element($0, title: item.title, api: api, host: host) }
    }

    static func element(_ origin: WatchCardOrigin, title: String, api: APIClient, host: UIViewController?) -> UIAction? {
        action(SharingCopy.share, name: title, host: host) { try await SharedTitles.shared.link(for: origin, api: api).url }
    }

    /// The Share item of a watchlist title, which no server may have.
    static func element(watchlisted item: PlexMetadata, host: UIViewController?) -> UIAction? {
        action(SharingCopy.share, name: item.title, host: host) { try await SharedTitles.shared.link(for: item, api: nil).url }
    }

    /// The Share item of a Discover title: its page, or its page on Trakt when it has no TMDB number.
    static func element(for item: DiscoveryItem, host: UIViewController?) -> UIAction? {
        action(SharingCopy.share, name: item.title, host: host) { SharedTitles.link(for: item)?.url ?? item.webURL }
    }

    /// The Share List item for the titles `items` brings when it is chosen.
    static func listElement(
        _ kind: SharedList.Kind,
        name: String,
        api: APIClient?,
        host: UIViewController?,
        items: @escaping @MainActor () async throws -> [PlexMetadata]
    ) -> UIAction? {
        action(SharingCopy.shareList, name: name, host: host) { try await SharedTitles.shared.link(kind: kind, name: name, items: items(), api: api) }
    }

    static func share(_ origin: WatchCardOrigin, scope: WatchCardScope? = nil, title: String, api: APIClient, from host: UIViewController) {
        show(title, from: host) { try await SharedTitles.shared.link(for: origin, scope: scope, api: api).url }
    }

    private static func action(_ title: String, name: String, host: UIViewController?, link: @escaping @MainActor () async throws -> URL) -> UIAction? {
        guard SharedTitles.isAvailable, let host else { return nil }
        return UIAction(title: title, image: UIImage(systemName: symbol)) { [weak host] _ in
            if let host { show(name, from: host, link: link) }
        }
    }

    private static func show(_ name: String, from host: UIViewController, link: @escaping @MainActor () async throws -> URL) {
        TVNavigation.push(TVShareViewController(name: name, link: link), from: host)
    }
}
