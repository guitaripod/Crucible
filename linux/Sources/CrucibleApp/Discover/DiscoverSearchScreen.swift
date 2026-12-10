import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// Discover's Trakt search, in place for the feed's magnifier and the letters typed on the feed while it is in front. The
/// next step fills it with Trakt's results, scopes, filters, recents and paging; for now the field takes a query and says
/// what it will find.
@MainActor
final class DiscoverSearchScreen: ScreenView {
    private let api: APIClient
    private let field = TextFieldView(placeholder: DiscoveryCopy.searchPlaceholder)
    private let state = StateView()

    init(api: APIClient) {
        self.api = api
        super.init()
        [field, state].forEach(addSubview)
        state.show(.empty(title: DiscoveryCopy.searchTitle, message: DiscoveryCopy.searchHint, symbol: "magnifyingglass", action: nil))
    }

    override var preferredFocusView: View? { field }

    /// Starts a search with `text` typed on the feed, appended to whatever the field already holds.
    func begin(with text: String?) {
        window?.focus.focus(field, animated: false)
        guard let text, !text.isEmpty else { return }
        field.setText(field.text + text)
    }

    override func handleBack() -> Bool {
        guard !field.text.isEmpty else { return false }
        field.setText("")
        window?.focus.focus(field, animated: false)
        return true
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        let width = min(frame.width - metrics.sideMargin * 2, metrics.tv(1200))
        field.frame = Rect(x: ((frame.width - width) / 2).rounded(), y: metrics.tabBarClearance, width: width,
                           height: metrics.primaryControlHeight)
        let top = field.frame.maxY + metrics.tv(24)
        state.frame = Rect(x: 0, y: top, width: frame.width, height: max(frame.height - top, 0))
    }

    override func draw(_ context: inout DrawContext) {
        context.fill(bounds, color: Theme.current.palette.canvas)
    }
}
