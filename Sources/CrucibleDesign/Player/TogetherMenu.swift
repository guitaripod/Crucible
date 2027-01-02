import CrucibleCore
import UIKit

/// Watch Together in the menus of iPhone, iPad and Apple TV.
@MainActor
package enum TogetherMenu {
    /// The player's own entry: who is in the group and the way out of it, or the start of one. Nil where the title's server keeps none.
    package static func player(for request: PlaybackRequest, api: APIClient, alerting: @escaping @MainActor () -> UIViewController?) -> UIMenuElement? {
        let image = UIImage(systemName: TogetherCopy.symbol)
        guard let status = Together.shared.status else {
            guard Together.canStart(request) else { return nil }
            return UIAction(title: TogetherCopy.title, image: image) { _ in
                Together.shared.beginHere(request.metadata, api: api) { alert($0, over: alerting()) }
            }
        }
        let leave = UIAction(title: TogetherCopy.leave, image: UIImage(systemName: "rectangle.portrait.and.arrow.right"), attributes: .destructive) { _ in Together.shared.leave() }
        let people = UIAction(title: status, attributes: .disabled) { _ in }
        return UIMenu(title: TogetherCopy.title, image: image, children: [people, leave])
    }

    /// The entry in a title's own menu, which starts a group and plays the title. Nil for one no group can watch.
    package static func title(_ item: PlexMetadata, api: APIClient, alerting: @escaping @MainActor () -> UIViewController?) -> UIAction? {
        guard Together.canStart(item) else { return nil }
        return UIAction(title: TogetherCopy.title, image: UIImage(systemName: TogetherCopy.symbol)) { _ in begin(item, api: api, alerting: alerting) }
    }

    package static func begin(_ item: PlexMetadata, api: APIClient, alerting: @escaping @MainActor () -> UIViewController?) {
        Together.shared.begin(item, at: item.resumeSecs, api: api) { alert($0, over: alerting()) }
    }

    package static func alert(_ message: String, over host: UIViewController?) {
        let alert = UIAlertController(title: TogetherCopy.title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        host?.present(alert, animated: true)
    }
}
