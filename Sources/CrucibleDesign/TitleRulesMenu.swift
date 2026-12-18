import CrucibleCore
import UIKit

/// A show's or movie's own rules (`TitleRule`) as menus on iPhone, iPad and Apple TV: the player's This Show (or This
/// Movie), each rule's choices on the title's Playback Settings page, and the skip button's long press. Settings' choice
/// comes first, named in full, the title's own is checked, and After the First Episode says what it means under it.
@MainActor
package enum TitleRulesMenu {
    /// Hands a choice's change to whoever keeps the rules: the playing session, or the store from a page.
    package typealias Change = @MainActor (_ edit: @escaping @Sendable (inout TitlePlaybackRules) -> Void) -> Void

    /// This Show, This Movie or This Title: a submenu for each rule worth a row, then going back to Settings for everything.
    package static func menu(mediaType: String, rules: TitlePlaybackRules, presentKinds: Set<SkipKind>, change: @escaping Change) -> UIMenu {
        let isShow = mediaType == "episode" || mediaType == "show"
        var children: [UIMenuElement] = TitleRule.all(for: rules, isShow: isShow, present: presentKinds).map { ruleMenu($0, change: change) }
        if rules.hasRules {
            children.append(UIMenu(options: .displayInline, children: [resetAction(change: change)]))
        }
        let menu = UIMenu(title: TitleRulesCopy.menuTitle(mediaType: mediaType), image: UIImage(systemName: "slider.horizontal.3"), children: children)
        menu.subtitle = rules.hasRules ? TitleRulesCopy.ownRules : nil
        return menu
    }

    /// One rule's choices, under its name with what the title follows now.
    package static func ruleMenu(_ rule: TitleRule, options: UIMenu.Options = [], change: @escaping Change) -> UIMenu {
        let menu = UIMenu(title: rule.title, image: UIImage(systemName: rule.symbol), options: options, children: actions(for: rule, change: change))
        menu.subtitle = rule.value
        return menu
    }

    /// The choices of `rule` as actions, the one followed now checked.
    package static func actions(for rule: TitleRule, change: @escaping Change) -> [UIAction] {
        rule.choices.map { choice in
            let action = UIAction(title: choice.title, state: choice.isSelected ? .on : .off) { _ in change(choice.apply) }
            action.subtitle = choice.detail
            return action
        }
    }

    /// Use Settings for Everything: the title drops every rule of its own.
    package static func resetAction(change: @escaping Change) -> UIAction {
        UIAction(title: TitleRulesCopy.useSettingsForAll, image: UIImage(systemName: "arrow.counterclockwise")) { _ in
            change { $0 = TitlePlaybackRules() }
        }
    }
}
