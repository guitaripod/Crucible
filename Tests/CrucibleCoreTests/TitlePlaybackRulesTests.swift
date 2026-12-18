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

    @MainActor @Test func aShowsCountdownKeptOnAppleDevicesBeforeMovesIntoItsRulesOnce() throws {
        let defaults = try #require(UserDefaults(suiteName: "show-countdown-\(UUID().uuidString)"))
        defaults.set(["a|42": 0, "b|42": 15, "a|": 5, "broken": 5], forKey: "showUpNextCountdown.v1")
        TitleRulesStore.update("a/7", in: defaults) { $0[.intro] = .off }
        #expect(TitleRulesStore.rules(for: "a/42", in: defaults).countdown(settings: 10) == 0)
        #expect(TitleRulesStore.rules(for: "a/42", in: defaults).isShow == true)
        #expect(TitleRulesStore.rules(for: "b/42", in: defaults).upNextCountdown == 15)
        #expect(TitleRulesStore.rules(for: "a/7", in: defaults)[.intro] == .off)
        #expect(Set(TitleRulesStore.all(in: defaults).map(\.key)) == ["a/7", "a/42", "b/42"])
        #expect(defaults.object(forKey: "showUpNextCountdown.v1") == nil)
        TitleRulesStore.update("a/42", in: defaults) { $0.upNextCountdown = nil }
        #expect(Set(TitleRulesStore.all(in: defaults).map(\.key)) == ["a/7", "b/42"])
    }

    @MainActor @Test func aShowOffersEveryKindItSkipsAndItsUpNextWhileAMovieOffersItsCredits() throws {
        var rules = TitlePlaybackRules()
        rules[.commercial] = .off
        rules.autoplay = false
        let show = TitleRule.all(for: rules, isShow: true)
        #expect(show.map(\.id) == [.skip(.intro), .skip(.recap), .skip(.credits), .skip(.preview), .skip(.commercial), .autoplay, .countdown])
        let movie = TitleRule.all(for: TitlePlaybackRules(), isShow: false, present: [.intro])
        #expect(movie.map(\.id) == [.skip(.intro), .skip(.credits)])
        let intro = try #require(show.first)
        #expect(intro.choices.map(\.title).dropFirst() == ["Show Button", "Skip Automatically", "After the First Episode", "Off"])
        #expect(intro.choices.first?.isSelected == true)
        #expect(!intro.isOwn)
        let credits = show[2]
        #expect(!credits.choices.contains { $0.title == SkipMode.afterFirstEpisode.title })
        let autoplay = show[5]
        #expect(autoplay.isOwn)
        #expect(autoplay.value == "Off")
        var changed = rules
        intro.choices[2].apply(&changed)
        #expect(changed[.intro] == .automatic)
        show[6].choices[1].apply(&changed)
        #expect(changed.upNextCountdown == 0)
        show[4].choices[0].apply(&changed)
        #expect(changed[.commercial] == nil)
    }

    @MainActor @Test func aRowSumsUpWhatTheTitleDoesItsOwnWay() {
        var rules = TitlePlaybackRules()
        rules[.intro] = .automatic
        rules.autoplay = false
        rules.upNextCountdown = 0
        #expect(TitleRulesCopy.summaryParts(of: rules) == ["Intros: Skip Automatically", "Autoplay Next Episode: Off", "Up Next Countdown: Instant"])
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

    @MainActor @Test func forgettingEveryTitleLeavesNothingToReadInAgain() throws {
        let defaults = try #require(UserDefaults(suiteName: "title-rules-\(UUID().uuidString)"))
        TitleRulesStore.update("server-a/3052", name: "The Office (US)", isShow: true, in: defaults) { $0[.intro] = .off }
        defaults.set(["server-a/1"], forKey: "player.matchContentTitles")
        defaults.set(["server-a|2": 0], forKey: "showUpNextCountdown.v1")
        TitleRulesStore.forgetAll(in: defaults)
        #expect(TitleRulesStore.all(in: defaults).isEmpty)
    }

    @MainActor @Test func anEpisodesPageSetsItsShowsRulesAndAClipsSetsNone() throws {
        func item(_ json: String) throws -> PlexMetadata { try JSONDecoder().decode(PlexMetadata.self, from: Data(json.utf8)) }
        let episode = try item(#"{"ratingKey":"3100","type":"episode","title":"Diversity Day","grandparentRatingKey":"3052","grandparentTitle":"The Office (US)"}"#)
        #expect(TitleRulesStore.owner(of: episode) == TitleRulesStore.Owner(ratingKey: "3052", name: "The Office (US)", isShow: true))
        let show = try item(#"{"ratingKey":"3052","type":"show","title":"The Office (US)"}"#)
        #expect(TitleRulesStore.owner(of: show) == TitleRulesStore.Owner(ratingKey: "3052", name: "The Office (US)", isShow: true))
        let movie = try item(#"{"ratingKey":"77","type":"movie","title":"Heat"}"#)
        #expect(TitleRulesStore.owner(of: movie) == TitleRulesStore.Owner(ratingKey: "77", name: "Heat", isShow: false))
        let orphan = try item(#"{"ratingKey":"3101","type":"episode","title":"Lost"}"#)
        #expect(TitleRulesStore.owner(of: orphan) == nil)
        let clip = try item(#"{"ratingKey":"9","type":"clip","title":"Trailer"}"#)
        #expect(TitleRulesStore.owner(of: clip) == nil)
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
