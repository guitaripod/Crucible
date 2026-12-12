import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// Where a title's request stands, in the words and marks the Discover screens show for it. A state that Seerr can still be
/// asked about opens the request sheet; a title the server already plays plays instead.
enum DiscoveryRequestState: Equatable {
    case request
    case pending
    case approved
    case downloading(progress: Double?, transfer: SeerrTransfer?)
    case onServer
    case partiallyAvailable
    case declined
    case failed
    case blocklisted

    init(_ availability: DiscoveryAvailability) {
        switch availability {
        case .onServer:
            self = .onServer
        case .notAvailable, .unknown:
            self = .request
        case .inSeerr(let state):
            switch state {
            case .notRequested: self = .request
            case .pending: self = .pending
            case .approved: self = .approved
            case .downloading(let progress, _, let transfer): self = .downloading(progress: progress, transfer: transfer)
            case .partiallyAvailable: self = .partiallyAvailable
            case .available: self = .onServer
            case .declined: self = .declined
            case .failed: self = .failed
            case .blocklisted: self = .blocklisted
            }
        }
    }

    var title: String {
        switch self {
        case .request: return SeerrCopy.request
        case .pending: return SeerrCopy.label(.pending)
        case .approved: return SeerrCopy.label(.approved)
        case .downloading(let progress, let transfer): return SeerrCopy.label(.downloading(progress: progress, eta: nil, transfer: transfer))
        case .onServer: return DiscoveryCopy.openInCrucible
        case .partiallyAvailable: return SeerrCopy.label(.partiallyAvailable)
        case .declined: return SeerrCopy.label(.declined)
        case .failed: return SeerrCopy.label(.failed)
        case .blocklisted: return SeerrCopy.label(.blocklisted)
        }
    }

    var symbol: String {
        switch self {
        case .request: return "plus"
        case .pending: return "hourglass"
        case .approved: return "checkmark.circle"
        case .downloading: return "arrow.down.circle"
        case .onServer: return "play.circle"
        case .partiallyAvailable: return "circle.lefthalf.filled"
        case .declined: return "xmark.circle"
        case .failed: return "exclamationmark.triangle"
        case .blocklisted: return "nosign"
        }
    }

    var tint: UIColor {
        switch self {
        case .onServer: return DiscoveryPalette.gold
        case .declined, .failed, .blocklisted: return Theme.Color.labelSecondary
        case .request, .pending, .approved, .downloading, .partiallyAvailable: return DiscoveryPalette.accentText
        }
    }

    var progress: Double? {
        guard case .downloading(let progress, _) = self else { return nil }
        return progress
    }

    /// Whether tapping the state asks Seerr about it, which a title the server already plays does not.
    var opensSheet: Bool {
        self != .onServer
    }
}

/// The one place the Discover tab's menus and actions live: asking Seerr for a title, the Trakt watchlist, the title's page on
/// Trakt, sharing it, and playing one the server already has.
@MainActor
enum DiscoveryActions {
    static func request(_ item: DiscoveryItem, api: APIClient, from host: UIViewController, onChange: (() -> Void)? = nil) {
        DiscoveryRequestSheet.present(for: item, api: api, from: host, onChange: onChange)
    }

    /// The same request, named for the screens that read it as `request(item:)`.
    static func request(item: DiscoveryItem, api: APIClient, from host: UIViewController, onChange: (() -> Void)? = nil) {
        request(item, api: api, from: host, onChange: onChange)
    }

    /// Opens a Discover title where it belongs: a title the library has goes straight to Crucible's own detail page,
    /// while a title the library lacks opens the same page filled from Trakt, which asks Seerr for it. A cached answer that
    /// does not name the server is asked again by title before the page is chosen, so a title that landed since the cache
    /// was written never opens the page meant for one the library lacks.
    ///
    /// One title opens at a time per navigation stack, so a second tap while the first is being decided does not push the
    /// page twice, and a page whose screen was left while Seerr answered is not pushed over wherever the viewer went.
    static func open(_ item: DiscoveryItem, api: APIClient, from host: UIViewController) {
        guard let navigation = host.navigationController else { return }
        let stack = ObjectIdentifier(navigation)
        guard !opening.contains(stack) else { return }
        opening.insert(stack)
        Task { @MainActor [weak host] in
            defer { opening.remove(stack) }
            let answer = await destination(for: item, api: api)
            guard let host, isFrontmost(host) else { return }
            if let ratingKey = answer.ratingKey {
                await openInCrucible(item, ratingKey: ratingKey, api: api, from: host)
            } else {
                host.navigationController?.pushViewController(MediaDetailViewController(api: api, discovery: item), animated: true)
            }
        }
    }

    /// The navigation stacks with a title being opened right now.
    private static var opening = Set<ObjectIdentifier>()

    /// How long a tap waits for Seerr to say where a title stands before it opens the Trakt page, which finds the library's
    /// copy on its own and offers Open in Crucible when Seerr answers late.
    private static let openPatience = Duration.milliseconds(1500)

    /// Where a tapped title should open: a cached answer naming the server's copy at once, else Seerr asked afresh, else,
    /// when Seerr is slower than `openPatience`, whatever was known before the tap.
    private static func destination(for item: DiscoveryItem, api: APIClient) async -> DiscoveryAvailability {
        let cached = DiscoveryAvailabilityBook.shared.cached(for: item)
        if let cached, cached.ratingKey != nil { return cached }
        let race = DiscoveryOpenRace()
        return await withCheckedContinuation { continuation in
            race.continuation = continuation
            race.timer = Task { @MainActor in
                try? await Task.sleep(for: openPatience)
                guard !Task.isCancelled else { return }
                race.finish(cached ?? .unknown)
            }
            Task { @MainActor in
                race.finish(await DiscoveryAvailabilityBook.shared.availability(for: item, api: api, fresh: true))
            }
        }
    }

    /// Whether `host`, or the screen it is part of, is still the top of its navigation stack and on screen.
    private static func isFrontmost(_ host: UIViewController) -> Bool {
        guard host.viewIfLoaded?.window != nil, let navigation = host.navigationController else { return false }
        var screen: UIViewController? = host
        while let current = screen, current.parent !== navigation {
            screen = current.parent
        }
        return screen != nil && screen === navigation.topViewController && navigation.presentedViewController == nil
    }

    private static func openInCrucible(_ item: DiscoveryItem, ratingKey: String, api: APIClient, from host: UIViewController) async {
        guard let local = try? await api.requestContainer(.metadata(ratingKey: ratingKey)).Metadata?.first else {
            host.navigationController?.pushViewController(MediaDetailViewController(api: api, discovery: item), animated: true)
            return
        }
        HomeMediaActions.openDetail(local, api: api, from: host.navigationController)
    }

    static func menu(
        for item: DiscoveryItem,
        api: APIClient,
        host: UIViewController,
        extra: [UIMenuElement] = [],
        onChange: (() -> Void)? = nil
    ) -> UIMenu {
        let cached = DiscoveryAvailabilityBook.shared.cached(for: item)
        var primary: [UIMenuElement] = []
        let state = DiscoveryRequestState(cached ?? .unknown)
        if state.opensSheet {
            primary.append(requestElement(for: item, availability: cached, api: api, host: host, onChange: onChange))
        }
        if let play = playElement(for: item, availability: cached, api: api, host: host) {
            primary.append(play)
        }
        let saves = [
            watchlistElement(for: item, host: host, onChange: onChange),
            plexWatchlistElement(for: item, api: api, host: host, onChange: onChange),
        ]
        var goes: [UIMenuElement] = [
            UIAction(title: DiscoveryCopy.openOnTrakt, image: UIImage(systemName: "safari")) { _ in
                openOnTrakt(item)
            },
            UIAction(title: DiscoveryCopy.share, image: UIImage(systemName: "square.and.arrow.up")) { [weak host] _ in
                guard let host else { return }
                share(item, from: host)
            },
        ]
        goes.append(contentsOf: extra)
        return MenuSections.menu([primary, saves, goes])
    }

    static func toggleWatchlist(_ item: DiscoveryItem, from host: UIViewController, onChange: (() -> Void)? = nil) {
        Task { @MainActor [weak host] in
            let listed = await DiscoveryStore.shared.watchlistContains(item)
            do {
                try await DiscoveryStore.shared.setWatchlist(!listed, for: item)
                Haptics.success()
                guard let host else { return }
                showToast(
                    listed ? DiscoveryCopy.traktWatchlistRemoved : DiscoveryCopy.traktWatchlistAdded,
                    symbol: listed ? "bookmark.slash" : "bookmark.fill",
                    in: host
                )
                onChange?()
            } catch {
                Haptics.error()
                host?.presentTraktMessage(error.localizedDescription)
            }
        }
    }

    static func openOnTrakt(_ item: DiscoveryItem) {
        UIApplication.shared.open(item.webURL)
    }

    static func share(_ item: DiscoveryItem, from host: UIViewController) {
        let controller = UIActivityViewController(activityItems: [item.title, item.webURL], applicationActivities: nil)
        if let popover = controller.popoverPresentationController {
            popover.sourceView = host.view
            popover.sourceRect = CGRect(x: host.view.bounds.midX, y: host.view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        host.present(controller, animated: true)
    }

    static func playOnPlex(
        _ item: DiscoveryItem,
        availability: DiscoveryAvailability,
        api: APIClient,
        from host: UIViewController
    ) {
        Haptics.light()
        Task { @MainActor [weak host] in
            var answer = availability
            if answer.ratingKey == nil {
                answer = await DiscoveryAvailabilityBook.shared.availability(for: item, api: api, fresh: true)
            }
            do {
                guard let ratingKey = answer.ratingKey else { throw DiscoveryPlayError.titleNotFound }
                guard let local = try await api.requestContainer(.metadata(ratingKey: ratingKey)).Metadata?.first else {
                    throw DiscoveryPlayError.titleNotFound
                }
                guard let host else { return }
                HomeMediaActions.openDetail(local, api: api, from: host.navigationController)
            } catch {
                Haptics.error()
                host?.presentSimpleAlert(title: DiscoveryCopy.loadFailed, message: error.localizedDescription)
            }
        }
    }

    private enum DiscoveryPlayError: LocalizedError {
        case titleNotFound

        var errorDescription: String? {
            String(localized: "Crucible couldn\u{2019}t find this title on your server yet.", comment: "Shown when Seerr says a Discover title arrived but the server has no page to open it on")
        }
    }

    private static func requestElement(
        for item: DiscoveryItem,
        availability: DiscoveryAvailability?,
        api: APIClient,
        host: UIViewController,
        onChange: (() -> Void)?
    ) -> UIMenuElement {
        let state = DiscoveryRequestState(availability ?? .unknown)
        let action = UIAction(title: state.title, image: UIImage(systemName: state.symbol)) { [weak host] _ in
            guard let host else { return }
            request(item, api: api, from: host, onChange: onChange)
        }
        action.attributes = state.opensSheet ? [] : .disabled
        return action
    }

    private static func playElement(
        for item: DiscoveryItem,
        availability: DiscoveryAvailability?,
        api: APIClient,
        host: UIViewController
    ) -> UIMenuElement? {
        if let availability, let ratingKey = availability.ratingKey {
            return playAction(for: item, ratingKey: ratingKey, api: api, host: host)
        }
        if let availability, !availability.isOnServer {
            return nil
        }
        return UIDeferredMenuElement.uncached { completion in
            Task { @MainActor in
                let resolved = await DiscoveryAvailabilityBook.shared.availability(for: item, api: api, fresh: availability != nil)
                guard let ratingKey = resolved.ratingKey else {
                    completion([])
                    return
                }
                completion([playAction(for: item, ratingKey: ratingKey, api: api, host: host)])
            }
        }
    }

    private static func playAction(for item: DiscoveryItem, ratingKey: String, api: APIClient, host: UIViewController) -> UIAction {
        UIAction(title: DiscoveryCopy.openInCrucible, image: UIImage(systemName: "play.fill")) { [weak host] _ in
            guard let host else { return }
            playOnPlex(item, availability: .onServer(ratingKey: ratingKey), api: api, from: host)
        }
    }

    private static func watchlistElement(for item: DiscoveryItem, host: UIViewController, onChange: (() -> Void)?) -> UIMenuElement {
        UIDeferredMenuElement.uncached { [weak host] completion in
            Task { @MainActor in
                let listed = await DiscoveryStore.shared.watchlistContains(item)
                completion([
                    UIAction(
                        title: listed ? removeFromWatchlistTitle : DiscoveryCopy.addToTraktWatchlist,
                        image: UIImage(systemName: listed ? "bookmark.slash" : "bookmark"),
                        state: listed ? .on : .off
                    ) { [weak host] _ in
                        guard let host else { return }
                        toggleWatchlist(item, from: host, onChange: onChange)
                    },
                ])
            }
        }
    }

    private static var removeFromWatchlistTitle: String {
        String(localized: "Remove from Trakt Watchlist", comment: "Action that takes a Discover title off the viewer's Trakt watchlist")
    }

    /// The title's Add to Watchlist when the server already has it, resolved when the menu opens: a Discover title no
    /// server holds has no Plex guid to save.
    private static func plexWatchlistElement(
        for item: DiscoveryItem,
        api: APIClient,
        host: UIViewController,
        onChange: (() -> Void)?
    ) -> UIMenuElement {
        UIDeferredMenuElement.uncached { [weak host] completion in
            Task { @MainActor in
                let availability = await DiscoveryAvailabilityBook.shared.availability(for: item, api: api)
                guard let ratingKey = availability.ratingKey,
                      let local = try? await api.requestContainer(.metadata(ratingKey: ratingKey)).Metadata?.first,
                      let element = WatchlistMenu.element(for: local, api: api, host: host) else {
                    completion([])
                    return
                }
                completion([element])
            }
        }
    }

    private static func showToast(_ message: String, symbol: String, in host: UIViewController) {
        let container = host.navigationController?.view ?? host.view!
        TraktToast.show(message, symbol: symbol, in: container, belowBar: host.navigationController != nil)
    }
}

/// The first of two answers to where a tapped title stands, Seerr's or the patience running out; the later one is dropped.
@MainActor
private final class DiscoveryOpenRace {
    var continuation: CheckedContinuation<DiscoveryAvailability, Never>?
    var timer: Task<Void, Never>?

    func finish(_ answer: DiscoveryAvailability) {
        timer?.cancel()
        timer = nil
        continuation?.resume(returning: answer)
        continuation = nil
    }
}
