import Foundation

/// One thing a show or movie can do its own way, as the iPhone, iPad and Apple TV show it in the player's This Show menu,
/// on the title's Playback Settings page and in Settings' Shows & Movies: a kind of stretch to skip, or a show's autoplay
/// or Up Next countdown. Its choices start with Settings' own, named, which drops the title's.
package struct TitleRule: Identifiable, Sendable {
    package enum ID: Hashable, Sendable {
        case skip(SkipKind)
        case autoplay
        case countdown

        /// The kind of stretch a skip rule is about.
        package var kind: SkipKind? {
            if case .skip(let kind) = self { return kind }
            return nil
        }

        /// A stable name for a row and its tests: "skip.intro", "autoplay", "countdown".
        package var identifier: String {
            switch self {
            case .skip(let kind): "skip.\(kind.rawValue)"
            case .autoplay: "autoplay"
            case .countdown: "countdown"
            }
        }
    }

    /// One choice: its name, a line under it where the name alone does not say it, whether the title follows it now, and
    /// what choosing it changes.
    package struct Choice: Sendable {
        package let title: String
        package let detail: String?
        package let isSelected: Bool
        package let apply: @Sendable (inout TitlePlaybackRules) -> Void
    }

    package let id: ID
    package let title: String
    package let explanation: String?
    package let symbol: String
    /// The title's own choice, or Settings' named ("Default (Show Button)").
    package let value: String
    /// Whether the title keeps a choice of its own here.
    package let isOwn: Bool
    package let choices: [Choice]

    /// The rules a title offers: a row for each kind of stretch worth one (`kinds(isShow:present:rules:)`), then a show's
    /// autoplay and countdown.
    @MainActor
    package static func all(for rules: TitlePlaybackRules, isShow: Bool, present: Set<SkipKind> = []) -> [TitleRule] {
        var all = kinds(isShow: isShow, present: present, rules: rules).map { skip($0, in: rules) }
        if isShow {
            all.append(autoplay(in: rules))
            all.append(countdown(in: rules))
        }
        return all
    }

    /// A show's intros, recaps, credits and previews, a movie's credits, and any other kind the title has (`present`) or
    /// already keeps a rule for.
    package static func kinds(isShow: Bool, present: Set<SkipKind>, rules: TitlePlaybackRules) -> [SkipKind] {
        let usual: Set<SkipKind> = isShow ? [.intro, .recap, .credits, .preview] : [.credits]
        return SkipKind.allCases.filter { usual.contains($0) || present.contains($0) || rules[$0] != nil }
    }

    @MainActor
    private static func skip(_ kind: SkipKind, in rules: TitlePlaybackRules) -> TitleRule {
        let own = rules[kind]
        let settings = TitleRulesCopy.followingSettings(SkipSettings.mode(for: kind).title)
        let following = Choice(title: settings, detail: nil, isSelected: own == nil) { $0[kind] = nil }
        let modes = kind.modes.map { mode in
            Choice(title: mode.title, detail: mode.detail, isSelected: own == mode) { $0[kind] = mode }
        }
        return TitleRule(id: .skip(kind), title: kind.title, explanation: kind.explanation, symbol: kind.symbol, value: own?.title ?? settings,
                         isOwn: own != nil, choices: [following] + modes)
    }

    @MainActor
    private static func autoplay(in rules: TitlePlaybackRules) -> TitleRule {
        let own = rules.autoplay
        let settings = TitleRulesCopy.followingSettings(TitleRulesCopy.onOff(Preferences.autoplayNextEpisode))
        let choices = [
            Choice(title: settings, detail: nil, isSelected: own == nil) { $0.autoplay = nil },
            Choice(title: TitleRulesCopy.onOff(true), detail: nil, isSelected: own == true) { $0.autoplay = true },
            Choice(title: TitleRulesCopy.onOff(false), detail: nil, isSelected: own == false) { $0.autoplay = false },
        ]
        let setting = PreferenceSetting.autoplayNextEpisode
        return TitleRule(id: .autoplay, title: setting.title, explanation: setting.explanation, symbol: setting.symbol,
                         value: own.map(TitleRulesCopy.onOff) ?? settings, isOwn: own != nil, choices: choices)
    }

    @MainActor
    private static func countdown(in rules: TitlePlaybackRules) -> TitleRule {
        let own = rules.upNextCountdown.flatMap { Preferences.upNextCountdownChoices.contains($0) ? $0 : nil }
        let following = Choice(title: TitleRulesCopy.countdownDetail(nil), detail: nil, isSelected: own == nil) { $0.upNextCountdown = nil }
        let lengths = Preferences.upNextCountdownChoices.map { seconds in
            Choice(title: PreferenceSetting.upNextCountdownTitle(seconds), detail: nil, isSelected: own == seconds) { $0.upNextCountdown = seconds }
        }
        let setting = PreferenceSetting.upNextCountdown
        return TitleRule(id: .countdown, title: setting.title, explanation: setting.explanation, symbol: setting.symbol,
                         value: TitleRulesCopy.countdownDetail(own), isOwn: own != nil, choices: [following] + lengths)
    }
}
