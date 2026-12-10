import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// The Discover filter sheet's place for the next step: it returns the filters it was opened with, or none after Reset,
/// through Apply. The genre, decade, rating, runtime, language, country and network controls replace this body next.
@MainActor
final class DiscoverFilterScreen: ScreenView {
    private let api: APIClient
    private let kind: DiscoveryKind
    private let options: DiscoveryOptions?
    private var filters: DiscoveryFilters
    private let onApply: (DiscoveryFilters) -> Void
    private let page = PageView()
    private let actions = DetailActionRow()

    init(kind: DiscoveryKind, filters: DiscoveryFilters, options: DiscoveryOptions?, api: APIClient,
         onApply: @escaping (DiscoveryFilters) -> Void) {
        self.kind = kind
        self.options = options
        self.api = api
        self.filters = filters
        self.onApply = onApply
        super.init()
        actions.tint = Brand.trakt
        actions.setActions([
            DetailAction(id: "filter.reset", title: DiscoveryCopy.reset, symbol: "arrow.clockwise",
                         behaviour: .run { [weak self] in self?.filters = DiscoveryFilters() }),
            DetailAction(id: "filter.apply", title: DiscoveryCopy.apply, symbol: "checkmark", isPrimary: true,
                         behaviour: .run { [weak self] in self?.apply() }),
        ])
        page.setSections([ScreenTitleView(title: DiscoveryCopy.filters), actions])
        addSubview(page)
    }

    override var preferredFocusView: View? { actions.preferredFocusView }

    override var remembersFocus: Bool { true }

    private func apply() {
        onApply(filters)
        navigation?.pop()
    }

    override func layoutSubviews() {
        page.frame = bounds
        page.topInset = Theme.current.metrics.tabBarClearance
    }

    override func draw(_ context: inout DrawContext) {
        context.fill(bounds, color: Theme.current.palette.canvas)
    }
}
