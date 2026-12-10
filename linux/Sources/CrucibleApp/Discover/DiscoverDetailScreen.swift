import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// A Discover title's page: the next step fills it with the hero, the facts, the cast and the community. For now it names the
/// title and opens the request sheet, so the feed's actions have their destination.
@MainActor
final class DiscoverDetailScreen: ScreenView {
    private let item: DiscoveryItem
    private let api: APIClient
    private let page = PageView()
    private let heading: ScreenTitleView
    private let actions = DetailActionRow()

    init(_ item: DiscoveryItem, api: APIClient) {
        self.item = item
        self.api = api
        heading = ScreenTitleView(title: item.title, summary: item.metaLine)
        super.init()
        addSubview(page)
        page.setSections([heading, actions])
        actions.setActions([
            DetailAction(id: "detail.request", title: SeerrCopy.request, symbol: "plus", isPrimary: true, behaviour: .run { [weak self] in
                guard let self else { return }
                DiscoverActions.request(item, api: api, from: self)
            }),
        ])
    }

    override var preferredFocusView: View? { actions }

    override func layoutSubviews() {
        page.topInset = Theme.current.metrics.tabBarClearance
        page.frame = bounds
    }
}
