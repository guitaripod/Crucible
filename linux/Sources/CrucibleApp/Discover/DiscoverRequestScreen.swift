import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// The request sheet for a Discover title: the next step fills it with the TMDB-keyed Seerr state, the seasons and the Trakt
/// watchlist switch. For now it names the title and shows where the sheet and its setup lead.
@MainActor
final class DiscoverRequestScreen: SettingsScaffold {
    static func open(item: DiscoveryItem, api: APIClient, from screen: ScreenView) {
        screen.navigation?.push(DiscoverRequestScreen(item, api: api))
    }

    private let item: DiscoveryItem
    private let api: APIClient

    init(_ item: DiscoveryItem, api: APIClient) {
        self.item = item
        self.api = api
        super.init(title: SeerrCopy.request)
        installContext(ContextPanel(content: .init(symbol: "plus", title: item.title, subtitle: item.metaLine, body: SeerrCopy.tagline)))
        setRows([
            RowItem(id: "request.submit", title: SeerrCopy.request, subtitle: item.metaLine, symbol: "plus", isStatic: true),
            RowItem(id: "request.setup", title: SeerrCopy.setUp, subtitle: SeerrCopy.tagline, symbol: "link", accessory: .chevron),
        ])
    }

    override func rowSelected(_ id: String) {
        guard id == "request.setup" else { return }
        navigation?.push(SeerrSettingsScreen(api: api))
    }
}
