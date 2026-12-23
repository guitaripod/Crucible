import CrucibleCore
import UIKit

/// A title's Spoilers & Scores menu on iPhone, iPad and Apple TV: what is blurred about it shown for now or blurred again, and its
/// own answer in place of the settings, which follows the viewer to their other devices.
@MainActor
package enum CoverMenu {
    package static func menu(for subject: CoverSubject, isShow: Bool) -> UIMenu {
        let current = CoverBook.shared.exception(for: subject)
        let answers = CoverCopy.answers(isShow: isShow).map { exception in
            let action = UIAction(title: CoverCopy.title(exception), image: UIImage(systemName: CoverCopy.symbol(exception)), state: exception == current ? .on : .off) { _ in
                Haptics.selection()
                CoverBook.shared.set(exception, for: subject)
            }
            action.subtitle = CoverCopy.explanation(exception)
            return action
        }
        var children: [UIMenuElement] = [UIMenu(options: [.displayInline, .singleSelection], children: answers)]
        let now = momentActions(for: subject)
        if !now.isEmpty { children.insert(UIMenu(options: .displayInline, children: now), at: 0) }
        let menu = UIMenu(title: CoverCopy.title, image: UIImage(systemName: "eye.slash"), children: children)
        menu.subtitle = current.map { CoverCopy.title($0) }
        return menu
    }

    /// The menu for a card of `item`, or nothing for what has neither scores nor episodes, such as a collection.
    package static func elements(for item: PlexMetadata) -> [UIMenuElement] {
        guard ["movie", "show", "season", "episode"].contains(item.mediaType) else { return [] }
        return [menu(for: item.coverSubject, isShow: item.mediaType != "movie")]
    }

    package static func menu(for item: DiscoveryItem) -> UIMenu {
        menu(for: CoverSubject(item), isShow: item.kind != .movie)
    }

    /// Show What's Blurred while something about `subject` is, Blur Again once it was shown for now.
    package static func momentActions(for subject: CoverSubject) -> [UIAction] {
        var actions: [UIAction] = []
        if CoverBook.shared.coversAnything(of: subject) {
            actions.append(UIAction(title: CoverCopy.openAll, image: UIImage(systemName: "eye")) { _ in
                Haptics.selection()
                CoverBook.shared.openAll(of: subject)
            })
        }
        if CoverBook.shared.isOpenForNow(subject) {
            actions.append(UIAction(title: CoverCopy.closeAll, image: UIImage(systemName: "eye.slash")) { _ in
                Haptics.selection()
                CoverBook.shared.close(subject)
            })
        }
        return actions
    }
}
