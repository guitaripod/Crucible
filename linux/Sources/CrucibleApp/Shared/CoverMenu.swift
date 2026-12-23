import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// A title's Spoilers & Scores menu: what is blurred about it shown for now or blurred again, and its own answer in place of the
/// settings, which follows the viewer to their other devices.
@MainActor
enum CoverMenu {
    private static let open = "covers.open"
    private static let close = "covers.close"
    private static let answer = "covers.answer."
    private static let answers = "covers.answers"
    private static var symbol: Symbol { Symbol(CoverCopy.symbol(CoverPreset.everythingCovered)) }

    static func action(for subject: CoverSubject, isShow: Bool) -> DetailAction {
        DetailAction(id: "covers", title: CoverCopy.title, symbol: symbol,
                     behaviour: .menu(title: CoverCopy.title, items: momentItems(for: subject) + answerItems(for: subject, isShow: isShow)) {
                         choose($0.id, for: subject)
                     })
    }

    private static func answerItems(for subject: CoverSubject, isShow: Bool) -> [MenuView.Item] {
        let current = CoverBook.shared.exception(for: subject)
        return CoverCopy.answers(isShow: isShow).map { exception in
            MenuView.Item(id: answer + (exception?.rawValue ?? ""), title: CoverCopy.title(exception), detail: CoverCopy.explanation(exception),
                          symbol: Symbol(CoverCopy.symbol(exception)), isChecked: exception == current)
        }
    }

    /// What a card's own menu offers about its title: `momentItems`, and Spoilers & Scores, whose answers `chooseOnCard` opens in a
    /// menu of their own.
    static func cardItems(for subject: CoverSubject) -> [MenuView.Item] {
        momentItems(for: subject) + [MenuView.Item(id: answers, title: CoverCopy.title, symbol: symbol)]
    }

    /// The same for a card of `item`, or nothing for what has neither scores nor episodes, such as a collection.
    static func cardItems(for item: PlexMetadata) -> [MenuView.Item] {
        ["movie", "show", "season", "episode"].contains(item.mediaType) ? cardItems(for: item.coverSubject) : []
    }

    /// Does what the item `id` of `cardItems` says, and whether it was one.
    @discardableResult
    static func chooseOnCard(_ id: String, for subject: CoverSubject, isShow: Bool, anchor: Rect, in window: Window) -> Bool {
        guard id == answers else { return choose(id, for: subject) }
        let menu = MenuView(title: CoverCopy.title, items: answerItems(for: subject, isShow: isShow), anchor: anchor)
        menu.onSelect = { choose($0.id, for: subject) }
        menu.present(in: window)
        return true
    }

    /// Show What's Blurred while something about `subject` is, Blur Again once it was shown for now.
    static func momentItems(for subject: CoverSubject) -> [MenuView.Item] {
        var items: [MenuView.Item] = []
        if CoverBook.shared.coversAnything(of: subject) { items.append(MenuView.Item(id: open, title: CoverCopy.openAll, symbol: "eye")) }
        if CoverBook.shared.isOpenForNow(subject) { items.append(MenuView.Item(id: close, title: CoverCopy.closeAll, symbol: "eye.slash")) }
        return items
    }

    /// Does what the item `id` of this menu says, and whether it was one.
    @discardableResult
    static func choose(_ id: String, for subject: CoverSubject) -> Bool {
        switch id {
        case open: CoverBook.shared.openAll(of: subject)
        case close: CoverBook.shared.close(subject)
        case _ where id.hasPrefix(answer): CoverBook.shared.set(CoverException(rawValue: String(id.dropFirst(answer.count))), for: subject)
        default: return false
        }
        return true
    }
}
