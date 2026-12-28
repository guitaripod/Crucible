import Foundation
import Testing
@testable import CrucibleCore

struct HomeStageTests {
    private typealias F = HomeFixtures

    private func film(_ key: String, _ fields: F.JSON = [:]) -> PlexMetadata {
        F.item(key, fields: ["duration": 2_400_000, "art": "/art/\(key)"].merging(fields) { _, new in new })
    }

    private func episode(_ key: String, of show: String, _ fields: F.JSON = [:]) -> PlexMetadata {
        F.item(key, type: "episode", fields: [
            "duration": 2_400_000, "grandparentRatingKey": show, "grandparentTitle": "Show \(show)", "grandparentArt": "/art/\(show)",
        ].merging(fields) { _, new in new })
    }

    private func stage(continuing: [PlexMetadata] = [], next: [PlexMetadata] = [], recent: [PlexMetadata] = []) -> [String] {
        HomeStage(arrangement: HomeArrangement(buckets: HomeBuckets(continueWatching: continuing, onDeck: next, recent: recent))).pages.map(\.id)
    }

    @Test func theLeadIsFollowedByTheNextEpisodeTheNewestArrivalsAndAnotherStart() {
        let started = ["1", "2", "3"].map { film($0, ["viewOffset": 60_000]) }
        #expect(stage(continuing: started, next: [film("4"), film("5")], recent: ["6", "7", "8"].map { film($0) }) == ["1", "4", "6", "7", "2"])
    }

    @Test func aTitleWithoutABackdropOnlyLeads() {
        let bare = F.item("1", fields: ["duration": 2_400_000, "viewOffset": 60_000])
        #expect(stage(continuing: [bare], recent: [F.item("2"), film("3")]) == ["1", "3"])
    }

    @Test func aShowStandsOnTheStageOnce() {
        #expect(stage(continuing: [episode("11", of: "1", ["viewOffset": 60_000])], next: [episode("12", of: "1"), episode("21", of: "2")]) == ["11", "21"])
    }

    @Test func watchedArrivalsStayOffIt() {
        #expect(stage(next: [film("1")], recent: [film("2", ["viewCount": 1]), film("3")]) == ["1", "3"])
    }

    @Test func aHomeWithOnlyArrivalsIsLedByOne() {
        #expect(stage(recent: [film("2"), film("3"), film("4")]) == ["2", "3"])
        #expect(stage().isEmpty)
    }

    @Test func theViewerStaysOnTheirPageThroughARedraw() {
        let stage = HomeStage(arrangement: HomeArrangement(buckets: HomeBuckets(onDeck: [film("1"), film("2")], recent: [film("3")])))
        #expect(stage.index(of: "3") == 2)
        #expect(stage.index(of: "gone") == 0)
        #expect(stage.index(of: nil) == 0)
    }
}

struct TitleLightTests {
    private typealias F = HomeFixtures

    private func colours(_ corners: [String]) -> F.JSON {
        ["topLeft": corners[0], "topRight": corners[1], "bottomRight": corners[2], "bottomLeft": corners[3]]
    }

    private func kit(_ fields: F.JSON) -> TitleArtKit? { F.item("1", fields: fields).artKit }

    @Test func readsTheColoursAsAnObjectOrAListOfOne() {
        let corners = colours(["ff0000", "#00ff00", "0000ff", "ffffff"])
        let light = kit(["UltraBlurColors": corners])?.light
        #expect(light?.topLeft == TitleLight.Shade(red: 1, green: 0, blue: 0))
        #expect(light?.topRight == TitleLight.Shade(red: 0, green: 1, blue: 0))
        #expect(light?.bottomLeft == TitleLight.Shade(red: 1, green: 1, blue: 1))
        #expect(kit(["UltraBlurColors": [corners]])?.light == light)
    }

    @Test func readsTheLogoAndTheSquareCut() {
        let kit = kit(["Image": [["type": "coverPoster", "url": "/thumb"], ["type": "clearLogo", "url": "/logo"], ["type": "backgroundSquare", "url": "/square"]]])
        #expect(kit == TitleArtKit(logo: "/logo", square: "/square"))
    }

    @Test func anOlderServerOrABrokenAnswerHasNoKit() {
        #expect(kit([:]) == nil)
        #expect(kit(["Image": [["type": "coverPoster", "url": "/thumb"], ["type": "clearLogo", "url": ""]]]) == nil)
        #expect(kit(["Image": "nonsense", "UltraBlurColors": colours(["ff0000", "zzz", "0000ff", "ffffff"])]) == nil)
    }

    @Test func aWashKeepsTextReadableWhateverThePictureWas() {
        let shades = [0.0, 0.2, 0.5, 0.8, 1.0]
        for red in shades {
            for green in shades {
                for blue in shades {
                    let light = TitleLight.plain(TitleLight.Shade(red: red, green: green, blue: blue))
                    let dark = light.wash(dark: true).topLeft.luminance
                    let pale = light.wash(dark: false).topLeft.luminance
                    #expect(dark <= TitleLight.darkCeiling + 0.001 && dark >= 0.008)
                    #expect(pale >= TitleLight.lightFloor - 0.001)
                }
            }
        }
    }

    @Test func aShadeInsideTheRangeIsLeftAlone() {
        let shade = TitleLight.Shade(red: 0.12, green: 0.16, blue: 0.2)
        #expect(TitleLight.plain(shade).wash(dark: true).topLeft == shade)
    }

    @Test func aPlaceOnThePageMixesItsCorners() {
        let black = TitleLight.Shade(red: 0, green: 0, blue: 0)
        let white = TitleLight.Shade(red: 1, green: 1, blue: 1)
        let light = TitleLight(topLeft: black, topRight: white, bottomRight: white, bottomLeft: black)
        #expect(light.shade(x: 0, y: 0.5) == black)
        #expect(light.shade(x: 1, y: 0.5) == white)
        #expect(abs(light.shade(x: 0.5, y: 0.3).red - 0.5) < 0.001)
        #expect(light.mixed(with: .plain(white), 1) == .plain(white))
    }

    @Test func theKitSurvivesASnapshot() {
        let film = F.item("1", fields: [
            "duration": 2_400_000, "art": "/art", "UltraBlurColors": colours(["112233", "445566", "778899", "aabbcc"]),
            "Image": [["type": "clearLogo", "url": "/logo"]],
        ])
        let cards = HomeBuckets(onDeck: [film]).snapshotCards()
        let restored = HomeBuckets(snapshot: HomeSnapshot(schema: HomeSnapshotStore.schemaVersion, machineIdentifier: "m", savedAt: 1, cards: cards))
        #expect(restored.onDeck.first?.artKit == film.artKit)
        #expect(film.artKit?.light != nil)
    }
}

struct TitleLogoTests {
    private func ink(width: Int, height: Int, premultiplied: Bool = true, _ pixel: (Int, Int) -> (UInt8, UInt8, UInt8, UInt8)) -> TitleLogo.Ink? {
        var bytes: [UInt8] = []
        for row in 0..<height {
            for column in 0..<width {
                let (red, green, blue, alpha) = pixel(column, row)
                bytes += [red, green, blue, alpha]
            }
        }
        return bytes.withUnsafeBytes { TitleLogo.Ink(pixels: $0, width: width, height: height, bytesPerRow: width * 4, premultiplied: premultiplied) }
    }

    @Test func aLogoStaysInItsBoxAndKeepsItsShape() {
        for aspect in [0.4, 1, 2.5, 9] {
            let size = TitleLogo.size(aspect: aspect, boxWidth: 300, boxHeight: 120)
            #expect(size.width <= 300.001 && size.height <= 120.001)
            #expect(abs(size.width / size.height - aspect) < 0.001)
        }
        #expect(TitleLogo.size(aspect: 0, boxWidth: 300, boxHeight: 120).width == 0)
    }

    @Test func wideAndTallLogosTakeAboutTheSameArea() {
        let wide = TitleLogo.size(aspect: 4, boxWidth: 300, boxHeight: 120)
        let tall = TitleLogo.size(aspect: 1.2, boxWidth: 300, boxHeight: 120)
        #expect(abs(wide.width * wide.height - tall.width * tall.height) < 1)
    }

    @Test func theEmptyMarginsAreCutAway() {
        let ink = ink(width: 20, height: 10) { column, row in (5..<15).contains(column) && (2..<6).contains(row) ? (255, 255, 255, 255) : (0, 0, 0, 0) }
        #expect(ink?.x == 5 && ink?.y == 2 && ink?.width == 10 && ink?.height == 4)
        #expect(self.ink(width: 4, height: 4) { _, _ in (0, 0, 0, 0) } == nil)
    }

    @Test func onlyALogoThatWouldBeLostIsTinted() {
        let black = ink(width: 6, height: 6) { _, _ in (10, 10, 10, 255) }
        let white = ink(width: 6, height: 6) { _, _ in (250, 250, 250, 255) }
        let red = ink(width: 6, height: 6) { _, _ in (220, 40, 30, 255) }
        #expect(black?.tint(onDark: true) == .light && black?.tint(onDark: false) == nil)
        #expect(white?.tint(onDark: true) == nil && white?.tint(onDark: false) == .dark)
        #expect(red?.tint(onDark: true) == nil && red?.tint(onDark: false) == nil)
    }

    @Test func halfClearWhiteReadsAsWhiteEitherWayItIsStored() {
        let stored = ink(width: 6, height: 6) { _, _ in (128, 128, 128, 128) }
        let straight = ink(width: 6, height: 6, premultiplied: false) { _, _ in (255, 255, 255, 128) }
        #expect((stored?.luminance ?? 0) > 0.98 && (straight?.luminance ?? 0) > 0.98)
    }
}

struct StageFocusTests {
    @Test func aWideEnoughRoomOrAnEvenPictureKeepsTheMiddle() {
        #expect(StageFocus.offset(weights: [1, 1, 1, 1], shownShare: 1) == 0.5)
        #expect(StageFocus.offset(weights: Array(repeating: 1, count: 40), shownShare: 0.4) == 0.5)
        #expect(StageFocus.offset(weights: [], shownShare: 0.4) == 0.5)
    }

    @Test func aSubjectAtTheSideIsKept() {
        var weights = Array(repeating: 0.1, count: 40)
        weights.replaceSubrange(32..<38, with: Array(repeating: 1, count: 6))
        #expect(StageFocus.offset(weights: weights, shownShare: 0.4) > 0.8)
        #expect(StageFocus.offset(weights: weights.reversed(), shownShare: 0.4) < 0.2)
    }
}

@Suite(.serialized)
struct CornerPlaybackTests {
    @Test func itIsOnTheAppleTVOnlyAndFoundByItsWords() {
        #expect(SettingsCatalog.entries(on: .tv).contains { $0.item == .preference(.cornerPlayback) })
        #expect(!SettingsCatalog.entries(on: .phone).contains { $0.item == .preference(.cornerPlayback) })
        #expect(SettingsCatalog.search("pip", on: .tv).contains { $0.item == .preference(.cornerPlayback) })
    }

    @Test func eachChoiceAddsAWayIn() {
        #expect(CornerPlayback.allCases.map(\.shrinksOnBack) == [false, true, true])
        #expect(CornerPlayback.allCases.map(\.shrinksOnLeaving) == [false, false, true])
    }
}
