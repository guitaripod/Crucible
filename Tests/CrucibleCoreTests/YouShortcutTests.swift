import Testing
@testable import CrucibleCore

struct YouShortcutTests {
    @Test func identifiersRoundTripUnderYou() {
        for shortcut in YouShortcut.allCases {
            #expect(shortcut.identifier.hasPrefix("you."))
            #expect(YouShortcut(identifier: shortcut.identifier) == shortcut)
        }
        #expect(YouShortcut(identifier: "you") == nil)
        #expect(YouShortcut(identifier: "watchlist") == nil)
        #expect(YouShortcut(identifier: "you.section") == nil)
    }
}
