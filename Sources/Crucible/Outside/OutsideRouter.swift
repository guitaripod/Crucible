import CrucibleCore
import CrucibleDesign
import CrucibleShelf
import MidgarCore
import UIKit

/// Does what somebody asked of Crucible from outside: a `crucible://` link of a widget, of Siri, of a shortcut or of the button
/// in the Control Center.
@MainActor
enum OutsideRouter {
    /// Whether `url` is one of these, rather than a pairing, an invite or a shared title, which have their own.
    static func knows(_ url: URL) -> Bool {
        DeepLink(url: url) != nil || OutsideAsk(url: url) != nil
    }

    static func open(_ url: URL, in tabBar: TabBarController) {
        MidgarLog.notice("Asked from outside: \(url.host ?? "?")", category: .lifecycle)
        if let link = DeepLink(url: url) {
            open(link, in: tabBar)
        } else if let ask = OutsideAsk(url: url) {
            carryOut(ask, in: tabBar)
        }
    }

    private static func open(_ link: DeepLink, in tabBar: TabBarController) {
        switch link {
        case .play: RemoteStart.play(link, in: tabBar)
        case .item(let ratingKey, let mediaType?): uncovered(tabBar) { $0.openMedia(ratingKey: ratingKey, mediaType: mediaType) }
        case .item(let ratingKey, nil):
            Task { [weak tabBar] in
                guard let item = try? await tabBar?.api.requestContainer(.metadata(ratingKey: ratingKey)).Metadata?.first, DeepLink.isItemType(item.mediaType), let tabBar else { return }
                uncovered(tabBar) { $0.openMedia(ratingKey: ratingKey, mediaType: item.mediaType) }
            }
        }
    }

    private static func carryOut(_ ask: OutsideAsk, in tabBar: TabBarController) {
        switch ask {
        case .resume:
            RemoteStart.play(in: tabBar, finding: { try await OutsideLibrary(api: $0).goOn() }, otherwise: { $0.open(.home) })
        case .play(let name):
            RemoteStart.play(in: tabBar, finding: { try await OutsideLibrary(api: $0).title(named: name) }, otherwise: { search(for: name, in: $0) })
        case .search(let words):
            uncovered(tabBar) { search(for: words, in: $0) }
        case .scene(let words):
            uncovered(tabBar) { search(for: words, isDescription: true, in: $0) }
        case .page(let page):
            uncovered(tabBar) { open(page, in: $0) }
        case .pro:
            uncovered(tabBar) { _ in ProAccess.shared.requestUnlock(.widget) }
        }
    }

    private static func search(for words: String?, isDescription: Bool = false, in tabBar: TabBarController) {
        guard let screen = tabBar.open(.search)?.topViewController as? SearchViewController else { return }
        if let words { screen.search(for: words, isDescription: isDescription) } else { screen.activateSearchField() }
    }

    private static func open(_ page: OutsidePage, in tabBar: TabBarController) {
        switch page {
        case .home: tabBar.open(.home)
        case .library: tabBar.open(.library)
        case .guide: tabBar.openLiveTV()
        case .downloads: tabBar.open(.downloads)
        case .statistics: tabBar.openStatistics()
        case .search: search(for: nil, in: tabBar)
        }
    }

    /// Runs `action` once nothing covers the window.
    private static func uncovered(_ tabBar: TabBarController, _ action: @escaping @MainActor (TabBarController) -> Void) {
        Task { [weak tabBar] in
            guard let tabBar else { return }
            await RemoteStart.setAside(over: tabBar)
            action(tabBar)
        }
    }
}
