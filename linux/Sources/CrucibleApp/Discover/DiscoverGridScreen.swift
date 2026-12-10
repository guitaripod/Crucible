import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// One Trakt chart seen whole, reached from a chart shelf's See All. The next step fills it with the paged poster grid and
/// its ranks; for now it holds the chart's name and says the grid is not here yet.
@MainActor
final class DiscoverGridScreen: ScreenView {
    private let api: APIClient
    private let kind: DiscoveryKind
    private let chart: DiscoveryChart
    private let filters: DiscoveryFilters
    private let page = PageView()
    private let state = StateView()

    init(api: APIClient, title: String, kind: DiscoveryKind, chart: DiscoveryChart, filters: DiscoveryFilters) {
        self.api = api
        self.kind = kind
        self.chart = chart
        self.filters = filters
        super.init()
        let heading = ScreenTitleView(title: title, summary: chart.subtitle)
        page.setSections([heading])
        [page, state].forEach(addSubview)
        state.show(.empty(title: DiscoveryCopy.emptyTitle, message: nil, symbol: "chart.bar", action: nil))
    }

    override var preferredFocusView: View? { state }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        page.frame = bounds
        page.topInset = metrics.tabBarClearance
        state.frame = bounds
    }

    override func draw(_ context: inout DrawContext) {
        context.fill(bounds, color: Theme.current.palette.canvas)
    }
}
