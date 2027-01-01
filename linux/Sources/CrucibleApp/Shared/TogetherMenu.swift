import CrucibleCore
import CrucibleUI
import Kiln

/// Watch Together in a title's menus: starts a group and plays the title.
@MainActor
enum TogetherMenu {
    static var item: MenuView.Item { MenuView.Item(id: "together", title: TogetherCopy.title, symbol: Symbol(TogetherCopy.symbol)) }

    static func begin(_ media: PlexMetadata, at place: Double? = nil, api: APIClient, from view: View) {
        Together.shared.begin(media, at: place ?? media.resumeSecs, api: api) { [weak view] in failed($0, over: view) }
    }

    static func join(_ group: TogetherGroup, api: APIClient, from view: View) {
        Together.shared.enter(group, api: api) { [weak view] in failed($0, over: view) }
    }

    private static func failed(_ message: String, over view: View?) {
        guard let window = view?.window else { return }
        AlertView.notice(title: TogetherCopy.title, message: message, in: window)
    }
}
