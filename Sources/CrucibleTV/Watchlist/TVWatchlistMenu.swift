import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// The Add to Watchlist action every Apple TV item menu shares: the film or show itself, and an episode or season by its
/// show. The account is asked when the menu opens, so the action always names the change a tap would make.
@MainActor
enum TVWatchlistMenu {
    static func target(for item: PlexMetadata) -> String? {
        switch item.mediaType {
        case "movie", "show": return item.guid
        case "episode": return item.grandparentGuid
        case "season": return item.parentGuid
        default: return nil
        }
    }

    private static func showRatingKey(for item: PlexMetadata) -> String? {
        switch item.mediaType {
        case "episode": return item.grandparentRatingKey
        case "season": return item.parentRatingKey
        default: return nil
        }
    }

    static func element(
        for item: PlexMetadata,
        api: APIClient,
        host: UIViewController?,
        onChange: (@MainActor () -> Void)? = nil
    ) -> UIMenuElement? {
        if let guid = target(for: item) {
            return deferred(guid: guid, api: api, host: host, onChange: onChange)
        }
        guard let showKey = showRatingKey(for: item) else { return nil }
        let callback = onChange.map(Callback.init)
        return UIDeferredMenuElement.uncached { [weak host] completion in
            Task { @MainActor in
                guard let show = try? await api.requestContainer(.metadata(ratingKey: showKey)).Metadata?.first,
                      let guid = target(for: show) else {
                    completion([])
                    return
                }
                let listed = await WatchlistBook.shared.contains(guid, token: api.token) ?? false
                completion([action(guid: guid, isListed: listed, api: api, host: host, callback: callback)])
            }
        }
    }

    static func element(
        guid: String,
        api: APIClient,
        host: UIViewController?,
        onChange: (@MainActor () -> Void)? = nil
    ) -> UIMenuElement {
        deferred(guid: guid, api: api, host: host, onChange: onChange)
    }

    private static func deferred(
        guid: String,
        api: APIClient,
        host: UIViewController?,
        onChange: (@MainActor () -> Void)?
    ) -> UIDeferredMenuElement {
        let callback = onChange.map(Callback.init)
        return UIDeferredMenuElement.uncached { [weak host] completion in
            Task { @MainActor in
                let listed = await WatchlistBook.shared.contains(guid, token: api.token) ?? false
                completion([action(guid: guid, isListed: listed, api: api, host: host, callback: callback)])
            }
        }
    }

    private static func action(
        guid: String,
        isListed: Bool,
        api: APIClient,
        host: UIViewController?,
        callback: Callback?
    ) -> UIAction {
        UIAction(
            title: isListed ? WatchlistService.remove : WatchlistService.add,
            image: UIImage(systemName: isListed ? "bookmark.slash" : "bookmark")
        ) { [weak host] _ in
            Task { @MainActor in
                do {
                    if isListed {
                        try await WatchlistService.remove(guid: guid, token: api.token)
                    } else {
                        try await WatchlistService.add(guid: guid, token: api.token)
                    }
                    Haptics.success()
                    callback?.call()
                } catch {
                    Haptics.error()
                    host?.presentAlert(title: String(localized: "Couldn\u{2019}t Update"), message: error.localizedDescription)
                }
            }
        }
    }

    private final class Callback: @unchecked Sendable {
        private let body: @MainActor () -> Void

        init(_ body: @escaping @MainActor () -> Void) {
            self.body = body
        }

        @MainActor
        func call() {
            body()
        }
    }
}
