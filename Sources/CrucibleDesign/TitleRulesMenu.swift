import CrucibleCore
import UIKit

/// The player menu's This Show (or This Movie): for each kind of stretch worth a row, Settings' choice named in full and
/// each mode the player can follow, with the title's own choice checked; then going back to Settings for everything. A
/// show offers its intros, recaps, credits and previews, a movie its credits, and either any other kind it has or already
/// has a rule for. After the First Episode is left out: the iPhone, iPad and Apple TV players start each episode afresh.
@MainActor
package enum TitleRulesMenu {
    package static func menu(
        mediaType: String,
        rules: TitlePlaybackRules,
        presentKinds: Set<SkipKind>,
        set: @escaping @MainActor (SkipKind, SkipMode?) -> Void,
        reset: @escaping @MainActor () -> Void
    ) -> UIMenu {
        let usual: Set<SkipKind> = mediaType == "episode" ? [.intro, .recap, .credits, .preview] : [.credits]
        let kinds = SkipKind.allCases.filter { usual.contains($0) || presentKinds.contains($0) || rules[$0] != nil }
        var children: [UIMenuElement] = kinds.map { kindMenu($0, own: rules[$0], set: set) }
        if rules.hasRules {
            let action = UIAction(title: TitleRulesCopy.useSettingsForAll, image: UIImage(systemName: "arrow.counterclockwise")) { _ in reset() }
            children.append(UIMenu(options: .displayInline, children: [action]))
        }
        let menu = UIMenu(title: TitleRulesCopy.menuTitle(mediaType: mediaType), image: UIImage(systemName: "slider.horizontal.3"), children: children)
        menu.subtitle = rules.hasRules ? TitleRulesCopy.ownRules : nil
        return menu
    }

    private static func kindMenu(_ kind: SkipKind, own: SkipMode?, set: @escaping @MainActor (SkipKind, SkipMode?) -> Void) -> UIMenu {
        let settings = TitleRulesCopy.followingSettings(SkipSettings.mode(for: kind).title)
        let following = UIAction(title: settings, state: own == nil ? .on : .off) { _ in set(kind, nil) }
        let modes = kind.modes.filter { $0 != .afterFirstEpisode }.map { mode in
            UIAction(title: mode.title, state: own == mode ? .on : .off) { _ in set(kind, mode) }
        }
        let menu = UIMenu(title: kind.title, image: UIImage(systemName: kind.symbol), children: [following] + modes)
        menu.subtitle = own?.title ?? settings
        return menu
    }
}
