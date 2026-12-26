import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// Sharing a title or a list as a link to its page on the web, which anyone can open: the page shows what it is, where it
/// streams, and Crucible for those who do not have it.
@MainActor
enum ShareActions {
    private static let symbol = "square.and.arrow.up"
    /// How long a link may take before a note says one is being made.
    private static let patience = Duration.milliseconds(600)

    /// The Share and Share Card items for `origin`, as every title's menu carries them. `scope` is what the link names when
    /// that is not what the card opens on, and `card` leaves the card out where there is nothing to boast about yet.
    static func elements(
        _ origin: WatchCardOrigin?,
        scope: WatchCardScope? = nil,
        api: APIClient,
        host: UIViewController?,
        card: Bool = true
    ) -> [UIMenuElement] {
        guard let host, let origin, !origin.scopes.isEmpty else { return [] }
        var elements: [UIMenuElement] = []
        if SharedTitles.isAvailable {
            let share = UIAction(title: SharingCopy.share, image: UIImage(systemName: symbol)) { [weak host] _ in
                guard let host else { return }
                Self.share(origin, scope: scope, api: api, from: host)
            }
            share.accessibilityIdentifier = "share.link"
            elements.append(share)
        }
        if card, let action = WatchCardScreens.action(origin, api: api, host: host) { elements.append(action) }
        return elements
    }

    /// The Share List item for the titles `items` brings when it is chosen; nil where titles cannot be shared.
    static func listElement(
        _ kind: SharedList.Kind,
        name: String,
        api: APIClient?,
        host: UIViewController?,
        items: @escaping @MainActor () async throws -> [PlexMetadata]
    ) -> UIAction? {
        guard SharedTitles.isAvailable else { return nil }
        let action = UIAction(title: SharingCopy.shareList, image: UIImage(systemName: symbol)) { [weak host] _ in
            guard let host else { return }
            make(from: host) { try await SharedTitles.shared.link(kind: kind, name: name, items: items(), api: api) }
        }
        action.accessibilityIdentifier = "share.list"
        return action
    }

    static func shareList(_ kind: SharedList.Kind, name: String, items: [PlexMetadata], api: APIClient, from host: UIViewController) {
        make(from: host) { try await SharedTitles.shared.link(kind: kind, name: name, items: items, api: api) }
    }

    static func share(_ origin: WatchCardOrigin, scope: WatchCardScope? = nil, api: APIClient, from host: UIViewController) {
        make(from: host) { try await SharedTitles.shared.link(for: origin, scope: scope, api: api).url }
    }

    /// Shares a title of the watchlist, which no server may have.
    static func share(watchlisted item: PlexMetadata, from host: UIViewController) {
        make(from: host) { try await SharedTitles.shared.link(for: item, api: nil).url }
    }

    /// Shares a Discover title by its page, or by its page on Trakt when it has no TMDB number.
    static func share(_ item: DiscoveryItem, from host: UIViewController) {
        present([SharedTitles.link(for: item)?.url ?? item.webURL], from: host)
    }

    /// Makes a link and hands it to the share sheet. One that takes a while says so, with a way out.
    private static func make(from host: UIViewController, _ link: @escaping @MainActor () async throws -> URL) {
        Task { @MainActor [weak host] in
            let work = Task { @MainActor in try await link() }
            let note = UIAlertController(title: SharingCopy.makingLink, message: nil, preferredStyle: .alert)
            note.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { _ in work.cancel() })
            let waiting = Task { @MainActor [weak host] in
                try? await Task.sleep(for: patience)
                guard !Task.isCancelled, let host, host.presentedViewController == nil else { return }
                host.present(note, animated: true)
            }
            let result = await work.result
            waiting.cancel()
            if note.presentingViewController != nil { await note.dismissed() }
            guard let host, !work.isCancelled else { return }
            switch result {
            case .success(let url):
                present([url], from: host)
            case .failure(let error):
                guard !(error is CancellationError) else { return }
                Haptics.error()
                MidgarLog.notice("Share link not made: \(error.localizedDescription)", category: .networking)
                host.presentSimpleAlert(title: SharingCopy.cannotShare, message: (error as? SharingError)?.errorDescription ?? ConnectionError.message(for: error))
            }
        }
    }

    /// The share sheet over `host`, from the middle of a wide screen, where a menu that has closed leaves nothing to point at.
    static func present(_ items: [Any], from host: UIViewController) {
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = host.view
            popover.sourceRect = CGRect(x: host.view.bounds.midX, y: host.view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        sheet.completionWithItemsHandler = { activity, completed, _, _ in
            guard completed else { return }
            MidgarLog.info("Link shared to=\(activity?.rawValue ?? "unknown")", category: .lifecycle)
        }
        host.present(sheet, animated: true)
    }
}

private extension UIViewController {
    func dismissed() async {
        await withCheckedContinuation { continuation in dismiss(animated: true) { continuation.resume() } }
    }
}

/// The link that goes out with a share card: with the picture wherever words can go with one, and left out where only the
/// picture belongs. It belongs to no actor, because the sheet asks for the item from a queue of its own.
nonisolated final class CardLinkItem: NSObject, UIActivityItemSource {
    private static let pictureOnly: Set<UIActivity.ActivityType> = [.saveToCameraRoll, .assignToContact, .print, .copyToPasteboard]

    private let url: URL

    init(url: URL) {
        self.url = url
    }

    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        url
    }

    func activityViewController(_ activityViewController: UIActivityViewController, itemForActivityType activityType: UIActivity.ActivityType?) -> Any? {
        guard let activityType, Self.pictureOnly.contains(activityType) else { return url }
        return nil
    }
}
