import Foundation
import Testing
@testable import CrucibleWeb

@Suite struct WebLiveChatSettingsTests {
    private func expectShare(_ share: Float, _ expected: Float) {
        #expect(abs(share - expected) < 0.000_1, "\(share) instead of \(expected)")
    }

    @Test func theDefaultsDockChatOnTheRightAtTheStandardShares() {
        let settings = WebLiveChatSettings.standard
        #expect(settings == WebLiveChatSettings())
        #expect(settings.placement == .automatic)
        #expect(settings.side == .right)
        #expect(settings.sideShare == WebLiveChatSettings.defaultSideShare)
        #expect(settings.stackShare == WebLiveChatSettings.defaultStackShare)
        #expect(settings.pinsPicture)
        #expect(settings.displaySides.isEmpty)
        #expect(settings.displays.isEmpty)
    }

    @Test func aDisplayKeepsASideUntilItIsGivenBackTheDefault() {
        var settings = WebLiveChatSettings()
        #expect(settings.side(for: "DP-2") == .right)
        settings.setSide(.left, for: "DP-2")
        #expect(settings.side(for: "DP-2") == .left)
        #expect(settings.side(for: "DP-1") == .right)
        #expect(settings.side(for: nil) == .right)

        settings.setSide(.left, for: nil)
        #expect(settings.side == .left)
        #expect(settings.side(for: nil) == .left)
        #expect(settings.side(for: "") == .left)
        #expect(settings.side(for: "DP-1") == .left)
        #expect(settings.side(for: "DP-2") == .left)

        settings.setSide(.right, for: "")
        #expect(settings.side == .right)
        #expect(settings.side(for: nil) == .right)
        #expect(settings.side(for: "DP-2") == .left)

        settings.useDefaultSide(for: "DP-2")
        #expect(settings.side(for: "DP-2") == .right)
        #expect(settings.displaySides.isEmpty)
        settings.useDefaultSide(for: "DP-9")
        #expect(settings.displaySides.isEmpty)
    }

    @Test func notingADisplayRenamesItAndDropsTheOldest() {
        var settings = WebLiveChatSettings()
        settings.noteDisplay("DP-1", name: "Studio Display")
        settings.noteDisplay("DP-1", name: "LG UltraFine")
        settings.noteDisplay("", name: "No Display")
        #expect(settings.displays == [WebLiveChatSettings.Display(id: "DP-1", name: "LG UltraFine")])

        for index in 2...20 {
            settings.noteDisplay("DP-\(index)", name: "Display \(index)")
        }
        #expect(settings.displays.count == WebLiveChatSettings.mostDisplays)
        #expect(settings.displays.first?.id == "DP-5")
        #expect(settings.displays.last?.id == "DP-20")

        settings.noteDisplay("DP-20", name: "Renamed")
        #expect(settings.displays.count == WebLiveChatSettings.mostDisplays)
        #expect(settings.displays.last?.name == "Renamed")
    }

    @Test func theSharesAreHeldToTheirRangesAndRoundedToAThousandth() {
        let loose = WebLiveChatSettings(sideShare: 0.87, stackShare: 0.03).sanitized()
        #expect(loose.sideShare == WebLiveChatSettings.sideShareRange.upperBound)
        #expect(loose.stackShare == WebLiveChatSettings.stackShareRange.lowerBound)

        let tight = WebLiveChatSettings(sideShare: 0.09, stackShare: 0.91).sanitized()
        #expect(tight.sideShare == WebLiveChatSettings.sideShareRange.lowerBound)
        #expect(tight.stackShare == WebLiveChatSettings.stackShareRange.upperBound)

        let rounded = WebLiveChatSettings(sideShare: 0.4326, stackShare: 0.1844).sanitized()
        expectShare(rounded.sideShare, 0.433)
        expectShare(rounded.stackShare, 0.184)

        let downward = WebLiveChatSettings(sideShare: 0.2074, stackShare: 0.3196).sanitized()
        expectShare(downward.sideShare, 0.207)
        expectShare(downward.stackShare, 0.32)
    }

    @Test func aShareThatIsNotANumberBecomesItsDefault() {
        let clean = WebLiveChatSettings(sideShare: .nan, stackShare: .infinity).sanitized()
        #expect(clean.sideShare == WebLiveChatSettings.defaultSideShare)
        #expect(clean.stackShare == WebLiveChatSettings.defaultStackShare)

        let negative = WebLiveChatSettings(sideShare: -Float.infinity, stackShare: .nan).sanitized()
        #expect(negative.sideShare == WebLiveChatSettings.defaultSideShare)
        #expect(negative.stackShare == WebLiveChatSettings.defaultStackShare)
    }

    @Test func sanitizingDropsRecordsWithoutAnIdAndKeepsTheFirstOfADuplicate() {
        var settings = WebLiveChatSettings(displays: [
            .init(id: "", name: "Nowhere"),
            .init(id: "DP-1", name: "First"),
            .init(id: "DP-1", name: "Second"),
            .init(id: "DP-2", name: "Elsewhere"),
        ])
        settings.displaySides = ["": .left, "DP-1": .left]
        let clean = settings.sanitized()
        #expect(clean.displays == [WebLiveChatSettings.Display(id: "DP-1", name: "First"),
                                   WebLiveChatSettings.Display(id: "DP-2", name: "Elsewhere")])
        #expect(clean.displaySides == ["DP-1": .left])
    }

    @Test func sanitizingKeepsTheOldestSixteenDisplays() {
        let many = (1...20).map { WebLiveChatSettings.Display(id: "DP-\($0)", name: "Display \($0)") }
        let clean = WebLiveChatSettings(displays: many).sanitized()
        #expect(clean.displays.count == WebLiveChatSettings.mostDisplays)
        #expect(clean.displays.first?.id == "DP-1")
        #expect(clean.displays.last?.id == "DP-16")
    }

    @Test func sanitizingKeepsThePicturePinnedAsItWas() {
        #expect(WebLiveChatSettings(pinsPicture: false).sanitized().pinsPicture == false)
        #expect(WebLiveChatSettings(pinsPicture: true).sanitized().pinsPicture)
    }

    @Test func anEmptyOrPartialBlobStillLoads() throws {
        let empty = try JSONDecoder().decode(WebLiveChatSettings.self, from: Data("{}".utf8))
        #expect(empty == WebLiveChatSettings.standard)
        #expect(empty.pinsPicture)

        let json = """
        {
            "placement": "beside",
            "sideShare": 0.46,
            "displaySides": { "DP-1": "left" },
            "displays": [{ "id": "DP-1", "name": "Studio" }]
        }
        """
        let partial = try JSONDecoder().decode(WebLiveChatSettings.self, from: Data(json.utf8))
        #expect(partial.placement == .beside)
        #expect(partial.side == .right)
        expectShare(partial.sideShare, 0.46)
        #expect(partial.stackShare == WebLiveChatSettings.defaultStackShare)
        #expect(partial.pinsPicture)
        #expect(partial.side(for: "DP-1") == .left)
        #expect(partial.displays == [WebLiveChatSettings.Display(id: "DP-1", name: "Studio")])
    }

    @Test func aBlobThatTurnsPinningOffKeepsItOff() throws {
        let json = """
        { "pinsPicture": false }
        """
        let unpinned = try JSONDecoder().decode(WebLiveChatSettings.self, from: Data(json.utf8))
        #expect(unpinned.pinsPicture == false)
        #expect(unpinned == WebLiveChatSettings(pinsPicture: false))

        let unreadable = """
        { "pinsPicture": "no" }
        """
        let read = try JSONDecoder().decode(WebLiveChatSettings.self, from: Data(unreadable.utf8))
        #expect(read.pinsPicture)
    }

    @Test func aBadFieldTakesItsDefault() throws {
        let json = """
        {
            "placement": "sideways",
            "side": 7,
            "sideShare": "wide",
            "stackShare": null,
            "displaySides": { "DP-1": "up" },
            "displays": "none"
        }
        """
        let settings = try JSONDecoder().decode(WebLiveChatSettings.self, from: Data(json.utf8))
        #expect(settings == WebLiveChatSettings.standard)
    }

    @Test func aBlobWithSharesOutsideTheirRangesIsSanitizedAsItLoads() throws {
        let json = """
        { "sideShare": 0.99, "stackShare": 0.01 }
        """
        let read = try JSONDecoder().decode(WebLiveChatSettings.self, from: Data(json.utf8))
        #expect(read.sideShare == WebLiveChatSettings.sideShareRange.upperBound)
        #expect(read.stackShare == WebLiveChatSettings.stackShareRange.lowerBound)
    }

    @Test func aDisplayWithNoNameTakesItsId() throws {
        let json = """
        { "displays": [{ "id": "DP-1" }, { "name": "No Id" }] }
        """
        let read = try JSONDecoder().decode(WebLiveChatSettings.self, from: Data(json.utf8))
        #expect(read.displays == [WebLiveChatSettings.Display(id: "DP-1", name: "DP-1")])
    }

    @Test func savedSettingsReadBackAsTheyWereLeft() throws {
        var settings = WebLiveChatSettings(placement: .below, side: .left, sideShare: 0.44, stackShare: 0.25,
                                           pinsPicture: false)
        settings.setSide(.right, for: "DP-2")
        settings.noteDisplay("DP-2", name: "Living Room")

        let data = try JSONEncoder().encode(settings)
        let read = try JSONDecoder().decode(WebLiveChatSettings.self, from: data)
        #expect(read == settings.sanitized())
        #expect(read.pinsPicture == false)
        #expect(read.displaySides == ["DP-2": .right])
        #expect(read.displays.first?.name == "Living Room")
    }
}
