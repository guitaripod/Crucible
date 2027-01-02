import Testing
@testable import CrucibleCore

struct SettingsGistTests {
    @Test func aSentenceThatFitsIsShownWhole() {
        #expect(SettingsGist.of("Skip Intro can show a button, skip automatically, or stay out of the way.")
            == "Skip Intro can show a button, skip automatically, or stay out of the way.")
    }

    @Test func onlyTheFirstSentenceIsShown() {
        #expect(SettingsGist.of("The quality new downloads start at. You can still pick another one for each download.")
            == "The quality new downloads start at.")
        #expect(SettingsGist.of("表示するライブラリを選択します。ホームと検索に反映されます。") == "表示するライブラリを選択します。")
    }

    @Test func aListOpenedByAColonIsLeftOutAsAWhole() {
        #expect(SettingsGist.of(LibrariesSettings.homeFooterText) == "Choose which libraries Crucible brings up.")
        #expect(SettingsGist.of("Choisissez les bibliothèques que Crucible vous présente\u{a0}: sur l’accueil, dans la recherche, les suggestions, les rappels de notation et les notifications.")
            == "Choisissez les bibliothèques que Crucible vous présente.")
    }

    @Test func aLongSentenceEndsAtItsLastClauseWithinReach() {
        let long = "Fetches the pictures of your whole server ahead of time, so that Home and every library open with each poster already in its place."
        #expect(SettingsGist.of(long) == "Fetches the pictures of your whole server ahead of time.")
    }

    @Test func nothingToSayStaysNothing() {
        #expect(SettingsGist.of(nil) == nil)
        #expect(SettingsGist.of("") == nil)
    }

    @Test @MainActor func aPhoneIsNeverToldAboutTheAppleTVRemote() {
        guard !AppPlatform.isTV else { return }
        for setting in PreferenceSetting.allCases where setting != .holdLeft && setting != .holdRight {
            let text = setting.explanation ?? ""
            #expect(!text.contains("remote.") && !text.contains("clickpad"), "\(setting) speaks of the Apple TV remote")
        }
    }
}
