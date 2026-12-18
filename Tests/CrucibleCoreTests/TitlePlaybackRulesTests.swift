import Foundation
import Testing
@testable import CrucibleCore

struct TitlePlaybackRulesTests {
    @Test func aShowsOwnCountdownWinsOverSettingsAndOldDataFollowsSettings() throws {
        var rules = TitlePlaybackRules()
        #expect(rules.countdown(settings: 10) == 10)
        rules.upNextCountdown = 0
        #expect(rules.hasRules)
        #expect(rules.countdown(settings: 10) == 0)
        rules.upNextCountdown = 7
        #expect(rules.countdown(settings: 15) == 15)
        let old = try JSONDecoder().decode(TitlePlaybackRules.self, from: Data(#"{"skips":{},"matchContent":false,"autoplay":true}"#.utf8))
        #expect(old.upNextCountdown == nil)
        #expect(old.countdown(settings: 5) == 5)
    }

    @Test func aShowOnAppleDevicesKeepsItsOwnCountdownPerServer() throws {
        let defaults = try #require(UserDefaults(suiteName: "show-countdown-\(UUID().uuidString)"))
        #expect(ShowUpNextCountdown.seconds(forShow: "42", server: "a", defaults: defaults) == nil)
        #expect(ShowUpNextCountdown.choices(forShow: "42", server: "a", defaults: defaults).first?.isSelected == true)
        ShowUpNextCountdown.set(0, forShow: "42", server: "a", defaults: defaults)
        #expect(ShowUpNextCountdown.effective(forShow: "42", server: "a", defaults: defaults) == 0)
        #expect(ShowUpNextCountdown.seconds(forShow: "42", server: "b", defaults: defaults) == nil)
        #expect(ShowUpNextCountdown.choices(forShow: "42", server: "a", defaults: defaults).first { $0.isSelected }?.seconds == 0)
        #expect(ShowUpNextCountdown.menuTitle(forShow: "42", server: "a", defaults: defaults) == "Up Next: Instant")
        ShowUpNextCountdown.set(7, forShow: "42", server: "a", defaults: defaults)
        #expect(ShowUpNextCountdown.seconds(forShow: "42", server: "a", defaults: defaults) == nil)
        ShowUpNextCountdown.set(nil, forShow: "42", server: "a", defaults: defaults)
        #expect(ShowUpNextCountdown.seconds(forShow: "42", server: "a", defaults: defaults) == nil)
    }

    @MainActor @Test func aShowsRulesAreKeptPerServerAndDroppedOnceTheyFollowSettingsAgain() throws {
        let defaults = try #require(UserDefaults(suiteName: "title-rules-\(UUID().uuidString)"))
        let show = "server-a/3052"
        #expect(TitleRulesStore.rules(for: show, in: defaults) == TitlePlaybackRules())
        TitleRulesStore.update(show, name: "The Office (US)", isShow: true, in: defaults) { $0[.intro] = .off }
        #expect(TitleRulesStore.rules(for: show, in: defaults)[.intro] == .off)
        #expect(TitleRulesStore.rules(for: "server-b/3052", in: defaults) == TitlePlaybackRules())
        #expect(TitleRulesStore.all(in: defaults).map(\.ratingKey) == ["3052"])
        TitleRulesStore.update(show, in: defaults) { $0[.intro] = nil }
        #expect(TitleRulesStore.all(in: defaults).isEmpty)
    }

    @Test func theMenuIsNamedForTheKindOfTitle() {
        #expect(TitleRulesCopy.menuTitle(mediaType: "episode") == "This Show")
        #expect(TitleRulesCopy.menuTitle(mediaType: "movie") == "This Movie")
        #expect(TitleRulesCopy.menuTitle(mediaType: "clip") == "This Title")
    }

    @Test func everyMarkerKindHasASetting() {
        #expect(SkipKind(.intro) == .intro)
        #expect(SkipKind(.recap) == .recap)
        #expect(SkipKind(.credits) == .credits)
        #expect(SkipKind(.ending) == .credits)
        #expect(SkipKind(.preview) == .preview)
        #expect(SkipKind(.commercial) == .commercial)
    }

    @Test func creditsHaveNoAfterTheFirstEpisode() {
        #expect(!SkipKind.credits.modes.contains(.afterFirstEpisode))
        #expect(SkipKind.intro.modes == SkipMode.allCases)
        #expect(SkipMode.afterFirstEpisode.creditsMode == .button)
        #expect(SkipMode.automatic.creditsMode == .automatic)
        #expect(SkipMode.off.creditsMode == .off)
    }

    private func marker(_ kind: SkipMarker.Kind) -> SkipMarker {
        SkipMarker(kind: kind, startSecs: 10, endSecs: 60)
    }

    @Test func afterTheFirstEpisodeOffersInTheOneStartedAndSkipsInTheOnesAfter() {
        #expect(SkipDecision.decide(.afterFirstEpisode, for: marker(.intro), titlesBefore: 0) == .offer)
        #expect(SkipDecision.decide(.afterFirstEpisode, for: marker(.intro), titlesBefore: 1) == .skip)
        #expect(SkipDecision.decide(.afterFirstEpisode, for: marker(.recap), titlesBefore: 3) == .skip)
    }

    @Test func closingCreditsAreOfferedNeverSkippedOnTheirOwn() {
        #expect(SkipDecision.decide(.automatic, for: marker(.credits), titlesBefore: 0) == .offer)
        #expect(SkipDecision.decide(.afterFirstEpisode, for: marker(.credits), titlesBefore: 2) == .offer)
        #expect(SkipDecision.decide(.off, for: marker(.credits), titlesBefore: 0) == .ignore)
        #expect(SkipDecision.decide(.automatic, for: marker(.ending), titlesBefore: 0) == .skip)
    }

    @Test func theOtherModesMeanWhatTheySay() {
        for kind in [SkipMarker.Kind.intro, .recap, .preview, .commercial] {
            #expect(SkipDecision.decide(.automatic, for: marker(kind), titlesBefore: 0) == .skip)
            #expect(SkipDecision.decide(.button, for: marker(kind), titlesBefore: 4) == .offer)
            #expect(SkipDecision.decide(.off, for: marker(kind), titlesBefore: 4) == .ignore)
        }
    }

    @Test func aTitlesRulesWinOverSettingsAndFollowThemOtherwise() {
        var rules = TitlePlaybackRules(name: "The Show", isShow: true)
        #expect(!rules.hasRules)
        #expect(rules.mode(for: .intro, settings: .button) == .button)
        #expect(rules.autoplays(settings: true))
        rules[.intro] = .automatic
        rules.autoplay = false
        #expect(rules.hasRules)
        #expect(rules.mode(for: .intro, settings: .button) == .automatic)
        #expect(rules.mode(for: .credits, settings: .off) == .off)
        #expect(!rules.autoplays(settings: true))
        rules[.intro] = nil
        rules.autoplay = nil
        #expect(!rules.hasRules)
        rules.matchContent = true
        #expect(rules.hasRules)
    }

    @Test func rulesSurviveBeingKept() throws {
        var rules = TitlePlaybackRules(name: "A Film", isShow: false)
        rules[.credits] = .off
        rules[.recap] = .afterFirstEpisode
        rules.matchContent = true
        let kept = try JSONDecoder().decode(TitlePlaybackRules.self, from: JSONEncoder().encode(rules))
        #expect(kept == rules)
        #expect(kept[.recap] == .afterFirstEpisode)
    }

    @Test func aShowKeepsItsOwnSoundAndDropsItOnceItFollowsSettingsAgain() throws {
        var rules = TitlePlaybackRules(name: "The Show", isShow: true)
        #expect(!rules.hasRules)
        rules.setSound { $0.dialogue = .clearSpeech }
        #expect(rules.hasRules)
        #expect(rules.sound?.dialogue == .clearSpeech)
        #expect(rules.sound?.volumeBoost == nil)
        rules.setSound { $0.volumeBoost = true; $0.audioDelay = 0.2 }
        #expect(rules.sound == TitleSound(dialogue: .clearSpeech, volumeBoost: true, audioDelay: 0.2))
        let kept = try JSONDecoder().decode(TitlePlaybackRules.self, from: JSONEncoder().encode(rules))
        #expect(kept.sound == rules.sound)
        rules.setSound { $0.dialogue = nil; $0.volumeBoost = nil; $0.audioDelay = 0 }
        #expect(rules.sound == nil)
        #expect(!rules.hasRules)
    }

    @Test func titlesKeptBeforeShowsHadSoundReadAsFollowingSettings() throws {
        let old = try JSONDecoder().decode(TitlePlaybackRules.self, from: Data(#"{"skips":{"intro":"automatic"},"matchContent":false}"#.utf8))
        #expect(old.sound == nil)
        #expect(old[.intro] == .automatic)
    }

    @Test func theSharedSkipSettingsMapOntoModes() {
        #expect(SkipMode(Preferences.SkipIntroMode.automatic) == .automatic)
        #expect(SkipMode(Preferences.SkipIntroMode.off) == .off)
        #expect(SkipMode(Preferences.SkipOutroMode.button) == .button)
    }
}
