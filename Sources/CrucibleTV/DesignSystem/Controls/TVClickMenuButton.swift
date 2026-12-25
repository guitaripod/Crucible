import UIKit

/// A button whose menu opens when Select is let go, where a system menu button opens it the moment Select goes down and
/// leaves no time to tell a hold from a click. Before tvOS 17.4 it is a system menu button.
final class TVClickMenuButton: UIButton {
    private var clickMenu: UIMenu?
    private var clickAction: UIAction.Identifier?

    /// Gives the button `menu`, or takes the one it has away.
    func setClickMenu(_ menu: UIMenu?) {
        clickMenu = menu
        guard #available(tvOS 17.4, *) else {
            self.menu = menu
            showsMenuAsPrimaryAction = menu != nil
            return
        }
        self.menu = nil
        showsMenuAsPrimaryAction = false
        if clickAction == nil, menu != nil {
            let action = UIAction { [weak self] _ in self?.openMenu() }
            clickAction = action.identifier
            addAction(action, for: .primaryActionTriggered)
        }
    }

    @available(tvOS 17.4, *)
    private func openMenu() {
        guard let clickMenu, !showsMenuAsPrimaryAction else { return }
        menu = clickMenu
        showsMenuAsPrimaryAction = true
        performPrimaryAction()
    }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willEndFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
        guard #available(tvOS 17.4, *) else { return }
        menu = nil
        showsMenuAsPrimaryAction = false
    }
}
