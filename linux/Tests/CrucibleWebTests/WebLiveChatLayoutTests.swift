import Testing
@testable import CrucibleWeb

@Suite struct WebLiveChatLayoutTests {
    private func window(_ width: Float, _ height: Float, x: Float = 0, y: Float = 0) -> WebLiveChatBox {
        WebLiveChatBox(x: x, y: y, width: width, height: height)
    }

    private func settings(placement: WebLiveChatSettings.Placement = .automatic,
                          side: WebLiveChatSettings.Side = .right,
                          sideShare: Float = WebLiveChatSettings.defaultSideShare,
                          stackShare: Float = WebLiveChatSettings.defaultStackShare,
                          pinsPicture: Bool = true) -> WebLiveChatSettings {
        WebLiveChatSettings(placement: placement, side: side, sideShare: sideShare, stackShare: stackShare,
                            pinsPicture: pinsPicture)
    }

    private func isClose(_ box: WebLiveChatBox, _ other: WebLiveChatBox) -> Bool {
        abs(box.x - other.x) < 0.01 && abs(box.y - other.y) < 0.01
            && abs(box.width - other.width) < 0.01 && abs(box.height - other.height) < 0.01
    }

    private func expectClose(_ box: WebLiveChatBox, _ expected: WebLiveChatBox) {
        #expect(isClose(box, expected), "\(box) instead of \(expected)")
    }

    private func overlaps(_ box: WebLiveChatBox, _ other: WebLiveChatBox) -> Bool {
        box.x < other.x + other.width && other.x < box.x + box.width
            && box.y < other.y + other.height && other.y < box.y + box.height
    }

    /// Checks that a shown arrangement fills `window`, keeps its origin, never overlaps, and holds both rooms to their
    /// leasts; a hidden one gives the picture the whole window and the chat nothing.
    private func expectFilled(_ layout: WebLiveChatLayout, in window: WebLiveChatBox) {
        let video = layout.video
        let chat = layout.chat
        guard layout.place != .hidden else {
            #expect(video == window)
            #expect(chat == .zero)
            return
        }
        #expect(!overlaps(video, chat))
        switch layout.place {
        case .left:
            #expect(window.width >= WebLiveChatSettings.leastWindowWidth)
            #expect(chat.width >= WebLiveChatSettings.leastChatWidth)
            #expect(video.width >= WebLiveChatSettings.leastVideoWidth)
            expectClose(chat, WebLiveChatBox(x: window.x, y: window.y, width: chat.width, height: window.height))
            expectClose(video, WebLiveChatBox(x: window.x + chat.width, y: window.y,
                                              width: window.width - chat.width, height: window.height))
        case .right:
            #expect(window.width >= WebLiveChatSettings.leastWindowWidth)
            #expect(chat.width >= WebLiveChatSettings.leastChatWidth)
            #expect(video.width >= WebLiveChatSettings.leastVideoWidth)
            expectClose(video, WebLiveChatBox(x: window.x, y: window.y, width: video.width, height: window.height))
            expectClose(chat, WebLiveChatBox(x: window.x + video.width, y: window.y,
                                             width: window.width - video.width, height: window.height))
        case .above:
            #expect(window.height >= WebLiveChatSettings.leastWindowHeight)
            #expect(chat.height >= WebLiveChatSettings.leastChatHeight)
            #expect(video.height >= WebLiveChatSettings.leastVideoHeight)
            expectClose(chat, WebLiveChatBox(x: window.x, y: window.y, width: window.width, height: chat.height))
            expectClose(video, WebLiveChatBox(x: window.x, y: window.y + chat.height, width: window.width,
                                              height: window.height - chat.height))
        case .below:
            #expect(window.height >= WebLiveChatSettings.leastWindowHeight)
            #expect(chat.height >= WebLiveChatSettings.leastChatHeight)
            #expect(video.height >= WebLiveChatSettings.leastVideoHeight)
            expectClose(video, WebLiveChatBox(x: window.x, y: window.y, width: window.width, height: video.height))
            expectClose(chat, WebLiveChatBox(x: window.x, y: window.y + video.height, width: window.width,
                                             height: window.height - video.height))
        case .hidden:
            break
        }
    }

    @Test func aWideWindowPutsChatDownTheRight() {
        let layout = WebLiveChatLayout.arrange(in: window(1920, 1080))
        #expect(layout.place == .right)
        expectClose(layout.chat, WebLiveChatBox(x: 1344, y: 0, width: 576, height: 1080))
        expectClose(layout.video, WebLiveChatBox(x: 0, y: 0, width: 1344, height: 1080))
    }

    @Test func thePreferredSidePutsChatOnTheLeft() {
        let layout = WebLiveChatLayout.arrange(in: window(1920, 1080), settings: settings(side: .left))
        #expect(layout.place == .left)
        expectClose(layout.chat, WebLiveChatBox(x: 0, y: 0, width: 576, height: 1080))
        expectClose(layout.video, WebLiveChatBox(x: 576, y: 0, width: 1344, height: 1080))
    }

    @Test func aTallWindowPutsChatAboveAPictureAtItsOwnShape() {
        let layout = WebLiveChatLayout.arrange(in: window(800, 1200))
        #expect(layout.place == .above)
        expectClose(layout.chat, WebLiveChatBox(x: 0, y: 0, width: 800, height: 750))
        expectClose(layout.video, WebLiveChatBox(x: 0, y: 750, width: 800, height: 450))
    }

    @Test func aTallerWindowGivesTheChatTheRestOfTheHeight() {
        let layout = WebLiveChatLayout.arrange(in: window(1200, 1600))
        #expect(layout.place == .above)
        expectClose(layout.chat, WebLiveChatBox(x: 0, y: 0, width: 1200, height: 925))
        expectClose(layout.video, WebLiveChatBox(x: 0, y: 925, width: 1200, height: 675))
    }

    @Test func aForcedTopDockStaysAboveAWideWindow() {
        let layout = WebLiveChatLayout.arrange(in: window(1920, 1080), settings: settings(placement: .above))
        #expect(layout.place == .above)
        expectClose(layout.chat, WebLiveChatBox(x: 0, y: 0, width: 1920, height: 389))
        expectClose(layout.video, WebLiveChatBox(x: 0, y: 389, width: 1920, height: 691))
    }

    @Test func aForcedTopDockOnAWindowTooShortToPinTakesTheShare() {
        let layout = WebLiveChatLayout.arrange(in: window(1280, 800), settings: settings(placement: .above))
        #expect(layout.place == .above)
        expectClose(layout.chat, WebLiveChatBox(x: 0, y: 0, width: 1280, height: 288))
        expectClose(layout.video, WebLiveChatBox(x: 0, y: 288, width: 1280, height: 512))
    }

    @Test func aForcedBottomDockPutsChatUnderThePicture() {
        let layout = WebLiveChatLayout.arrange(in: window(1280, 800), settings: settings(placement: .below))
        #expect(layout.place == .below)
        expectClose(layout.chat, WebLiveChatBox(x: 0, y: 512, width: 1280, height: 288))
        expectClose(layout.video, WebLiveChatBox(x: 0, y: 0, width: 1280, height: 512))
    }

    @Test func aForcedBottomDockPinsATallWindowToo() {
        let layout = WebLiveChatLayout.arrange(in: window(900, 1600), settings: settings(placement: .below))
        #expect(layout.place == .below)
        expectClose(layout.video, WebLiveChatBox(x: 0, y: 0, width: 900, height: 506))
        expectClose(layout.chat, WebLiveChatBox(x: 0, y: 506, width: 900, height: 1094))
    }

    @Test func aForcedSideFallsBackToTheTopWhenTheWindowIsNarrow() {
        let layout = WebLiveChatLayout.arrange(in: window(800, 1200), settings: settings(placement: .beside))
        #expect(layout.place == .above)
        expectClose(layout.chat, WebLiveChatBox(x: 0, y: 0, width: 800, height: 750))
        expectClose(layout.video, WebLiveChatBox(x: 0, y: 750, width: 800, height: 450))
    }

    @Test func theSideShareIsHeldToTheRoomThePictureKeeps() {
        let widest = WebLiveChatLayout.arrange(in: window(1280, 800), settings: settings(sideShare: 0.50))
        #expect(widest.place == .right)
        expectClose(widest.chat, WebLiveChatBox(x: 720, y: 0, width: 560, height: 800))
        expectClose(widest.video, WebLiveChatBox(x: 0, y: 0, width: 720, height: 800))

        let least = WebLiveChatLayout.arrange(in: window(1280, 800), settings: settings(sideShare: 0.20))
        #expect(least.place == .right)
        expectClose(least.chat, WebLiveChatBox(x: 980, y: 0, width: 300, height: 800))
        expectClose(least.video, WebLiveChatBox(x: 0, y: 0, width: 980, height: 800))
    }

    @Test func theStackShareIsHeldToTheRoomThePictureKeeps() {
        let layout = WebLiveChatLayout.arrange(in: window(800, 1200),
                                               settings: settings(stackShare: 0.50, pinsPicture: false))
        #expect(layout.place == .above)
        expectClose(layout.chat, WebLiveChatBox(x: 0, y: 0, width: 800, height: 600))
        expectClose(layout.video, WebLiveChatBox(x: 0, y: 600, width: 800, height: 600))
    }

    @Test func aStackWithoutPinningTakesTheShareOfTheWindow() {
        let layout = WebLiveChatLayout.arrange(in: window(800, 1200), settings: settings(pinsPicture: false))
        #expect(layout.place == .above)
        expectClose(layout.chat, WebLiveChatBox(x: 0, y: 0, width: 800, height: 432))
        expectClose(layout.video, WebLiveChatBox(x: 0, y: 432, width: 800, height: 768))
    }

    @Test func pinningThePictureLeavesTheSideDockAlone() {
        let beside = WebLiveChatLayout.arrange(in: window(1920, 1080))
        let unpinned = WebLiveChatLayout.arrange(in: window(1920, 1080), settings: settings(pinsPicture: false))
        #expect(beside == unpinned)
    }

    @Test func eachDisplayKeepsItsOwnSide() {
        var preferences = WebLiveChatSettings()
        preferences.setSide(.left, for: "DP-2")

        let second = WebLiveChatLayout.arrange(in: window(1920, 1080), settings: preferences, display: "DP-2")
        #expect(second.place == .left)
        expectClose(second.chat, WebLiveChatBox(x: 0, y: 0, width: 576, height: 1080))

        let first = WebLiveChatLayout.arrange(in: window(1920, 1080), settings: preferences, display: "DP-1")
        #expect(first.place == .right)

        let anywhere = WebLiveChatLayout.arrange(in: window(1920, 1080), settings: preferences)
        #expect(anywhere.place == .right)
    }

    @Test func hidingTheChatGivesThePictureTheWholeWindow() {
        let window = window(1920, 1080, x: 64, y: 32)
        let layout = WebLiveChatLayout.arrange(in: window, shown: false)
        #expect(layout.place == .hidden)
        #expect(layout.video == window)
        #expect(layout.chat == .zero)
    }

    @Test func aWindowTooSmallForEitherDockHidesTheChat() {
        let window = window(500, 400)
        let layout = WebLiveChatLayout.arrange(in: window)
        #expect(layout.place == .hidden)
        #expect(layout.video == window)
        #expect(layout.chat == .zero)
    }

    @Test func theWindowOriginIsKeptInEveryDock() {
        let place = window(1600, 900, x: 120, y: 48)

        let left = WebLiveChatLayout.arrange(in: place, settings: settings(side: .left))
        #expect(left.place == .left)
        expectClose(left.chat, WebLiveChatBox(x: 120, y: 48, width: 480, height: 900))
        expectClose(left.video, WebLiveChatBox(x: 600, y: 48, width: 1120, height: 900))

        let right = WebLiveChatLayout.arrange(in: place)
        #expect(right.place == .right)
        expectClose(right.video, WebLiveChatBox(x: 120, y: 48, width: 1120, height: 900))
        expectClose(right.chat, WebLiveChatBox(x: 1240, y: 48, width: 480, height: 900))

        let above = WebLiveChatLayout.arrange(in: window(900, 1600, x: -40, y: 75))
        #expect(above.place == .above)
        expectClose(above.chat, WebLiveChatBox(x: -40, y: 75, width: 900, height: 1094))
        expectClose(above.video, WebLiveChatBox(x: -40, y: 1169, width: 900, height: 506))

        let below = WebLiveChatLayout.arrange(in: window(1280, 800, x: -200, y: -30),
                                              settings: settings(placement: .below))
        #expect(below.place == .below)
        expectClose(below.video, WebLiveChatBox(x: -200, y: -30, width: 1280, height: 512))
        expectClose(below.chat, WebLiveChatBox(x: -200, y: 482, width: 1280, height: 288))
    }

    @Test func aWideWindowChoosesTheSideAndANarrowOneTheTop() {
        let wide = WebLiveChatLayout.arrange(in: window(1280, 800))
        #expect(wide.place == .right)

        let narrow = WebLiveChatLayout.arrange(in: window(1000, 800))
        #expect(narrow.place == .above)
        expectClose(narrow.chat, WebLiveChatBox(x: 0, y: 0, width: 1000, height: 237))
        expectClose(narrow.video, WebLiveChatBox(x: 0, y: 237, width: 1000, height: 563))
    }

    @Test func aWindowWithoutRoomToPinKeepsTheSide() {
        let wide = WebLiveChatLayout.arrange(in: window(1280, 800))
        #expect(wide.place == .right)
        expectClose(wide.chat, WebLiveChatBox(x: 896, y: 0, width: 384, height: 800))
        expectClose(wide.video, WebLiveChatBox(x: 0, y: 0, width: 896, height: 800))

        let highDefinition = WebLiveChatLayout.arrange(in: window(1920, 1080))
        #expect(highDefinition.place == .right)
        expectClose(highDefinition.chat, WebLiveChatBox(x: 1344, y: 0, width: 576, height: 1080))
        expectClose(highDefinition.video, WebLiveChatBox(x: 0, y: 0, width: 1344, height: 1080))
    }

    @Test func aShareThatIsNotANumberFallsBackToTheStandardOne() {
        let beside = WebLiveChatLayout.arrange(in: window(1920, 1080),
                                               settings: settings(sideShare: .nan, stackShare: .infinity))
        #expect(beside.place == .right)
        expectClose(beside.chat, WebLiveChatBox(x: 1344, y: 0, width: 576, height: 1080))

        let above = WebLiveChatLayout.arrange(in: window(1280, 800),
                                              settings: settings(placement: .above, stackShare: .nan))
        #expect(above.place == .above)
        expectClose(above.chat, WebLiveChatBox(x: 0, y: 0, width: 1280, height: 288))
        expectClose(above.video, WebLiveChatBox(x: 0, y: 288, width: 1280, height: 512))
    }

    @Test func aShareBeyondItsRangeStillKeepsEveryLeast() {
        let widest = WebLiveChatLayout.arrange(in: window(1280, 800), settings: settings(sideShare: 4))
        #expect(widest.place == .right)
        expectClose(widest.chat, WebLiveChatBox(x: 720, y: 0, width: 560, height: 800))

        let least = WebLiveChatLayout.arrange(in: window(1280, 800), settings: settings(sideShare: -3))
        #expect(least.place == .right)
        expectClose(least.chat, WebLiveChatBox(x: 980, y: 0, width: 300, height: 800))

        let tallest = WebLiveChatLayout.arrange(in: window(800, 1200),
                                                settings: settings(placement: .above, stackShare: 9,
                                                                   pinsPicture: false))
        #expect(tallest.place == .above)
        expectClose(tallest.chat, WebLiveChatBox(x: 0, y: 0, width: 800, height: 980))
        expectClose(tallest.video, WebLiveChatBox(x: 0, y: 980, width: 800, height: 220))
    }

    @Test func automaticWeighsBothDocksByThePictureTheyLeave() {
        let above = WebLiveChatLayout.arrange(in: window(1200, 1600))
        #expect(above.place == .above)
        expectClose(above.chat, WebLiveChatBox(x: 0, y: 0, width: 1200, height: 925))
        expectClose(above.video, WebLiveChatBox(x: 0, y: 925, width: 1200, height: 675))

        let beside = WebLiveChatLayout.arrange(in: window(1920, 1080))
        #expect(beside.place == .right)
    }

    @Test func aPortraitVideoKeepsItsOwnShapeInATallWindow() {
        let layout = WebLiveChatLayout.arrange(in: window(900, 1800), videoAspect: 9.0 / 16.0)
        #expect(layout.place == .above)
        expectClose(layout.chat, WebLiveChatBox(x: 0, y: 0, width: 900, height: 200))
        expectClose(layout.video, WebLiveChatBox(x: 0, y: 200, width: 900, height: 1600))
        #expect(abs(layout.video.width / layout.video.height - 9.0 / 16.0) < 0.000_1)
    }

    @Test func anAspectThatCannotBeReadFallsBackToTheShare() {
        for aspect in [Float.nan, 0, -1, .infinity] {
            let layout = WebLiveChatLayout.arrange(in: window(800, 1200), videoAspect: aspect)
            #expect(layout.place == .above)
            expectClose(layout.chat, WebLiveChatBox(x: 0, y: 0, width: 800, height: 432))
            expectClose(layout.video, WebLiveChatBox(x: 0, y: 432, width: 800, height: 768))
        }
    }

    @Test func everyArrangementFillsTheWindowWithoutOverlap() {
        let windows = [
            window(2560, 1080), window(1920, 1080), window(1600, 900), window(1280, 800),
            window(1200, 600), window(1180, 600), window(1179, 1200), window(1000, 500),
            window(800, 1200), window(900, 1600), window(700, 900), window(600, 900),
            window(500, 400), window(300, 300),
        ]
        var seen: [WebLiveChatLayout.Place] = []
        for frame in windows {
            for placement in WebLiveChatSettings.Placement.allCases {
                for side in WebLiveChatSettings.Side.allCases {
                    for pinsPicture in [true, false] {
                        let layout = WebLiveChatLayout.arrange(
                            in: frame,
                            settings: WebLiveChatSettings(placement: placement, side: side,
                                                          pinsPicture: pinsPicture))
                        expectFilled(layout, in: frame)
                        if !seen.contains(layout.place) {
                            seen.append(layout.place)
                        }
                    }
                }
            }
        }
        #expect(seen.count == 5)
        for place in [WebLiveChatLayout.Place.left, .right, .above, .below, .hidden] {
            #expect(seen.contains(place))
        }
    }
}
