import Testing
@testable import CrucibleWeb

@Suite struct WebLiveChatLayoutTests {
    private func window(_ width: Float, _ height: Float, x: Float = 0, y: Float = 0) -> WebLiveChatBox {
        WebLiveChatBox(x: x, y: y, width: width, height: height)
    }

    private func isClose(_ box: WebLiveChatBox, _ other: WebLiveChatBox) -> Bool {
        abs(box.x - other.x) < 0.01 && abs(box.y - other.y) < 0.01
            && abs(box.width - other.width) < 0.01 && abs(box.height - other.height) < 0.01
    }

    private func expectClose(_ box: WebLiveChatBox, _ expected: WebLiveChatBox) {
        #expect(isClose(box, expected), "\(box) instead of \(expected)")
    }

    @Test func aWideWindowPutsChatBesideThePicture() {
        let layout = WebLiveChatLayout.arrange(in: window(1920, 1080))
        #expect(layout.place == .right)
        #expect(layout.video == WebLiveChatBox(x: 0, y: 0, width: 1460, height: 1080))
        #expect(layout.chat == WebLiveChatBox(x: 1460, y: 0, width: 460, height: 1080))
    }

    @Test func aTallWindowPutsChatAboveThePicture() {
        let layout = WebLiveChatLayout.arrange(in: window(800, 1200))
        #expect(layout.place == .above)
        expectClose(layout.chat, WebLiveChatBox(x: 0, y: 0, width: 800, height: 432))
        expectClose(layout.video, WebLiveChatBox(x: 0, y: 432, width: 800, height: 768))
    }

    @Test func aSixteenByTenWindowKeepsChatOnTheRight() {
        let layout = WebLiveChatLayout.arrange(in: window(1280, 800))
        #expect(layout.place == .right)
        #expect(layout.video == WebLiveChatBox(x: 0, y: 0, width: 896, height: 800))
        #expect(layout.chat == WebLiveChatBox(x: 896, y: 0, width: 384, height: 800))
    }

    @Test func aSquareishWindowPutsChatAboveThePicture() {
        let layout = WebLiveChatLayout.arrange(in: window(800, 600))
        #expect(layout.place == .above)
        #expect(layout.chat == WebLiveChatBox(x: 0, y: 0, width: 800, height: 240))
        #expect(layout.video == WebLiveChatBox(x: 0, y: 240, width: 800, height: 360))
    }

    @Test func anUprightWindowPutsChatAboveThePicture() {
        let layout = WebLiveChatLayout.arrange(in: window(900, 1600))
        #expect(layout.place == .above)
        #expect(layout.chat == WebLiveChatBox(x: 0, y: 0, width: 900, height: 480))
        #expect(layout.video == WebLiveChatBox(x: 0, y: 480, width: 900, height: 1120))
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

    @Test func theChatIsHeldToItsWidthAndHeight() {
        let widest = WebLiveChatLayout.arrange(in: window(1920, 1080))
        #expect(widest.chat.width == 460)
        let narrowest = WebLiveChatLayout.arrange(in: window(1280, 800))
        #expect(narrowest.place == .right)
        #expect(narrowest.chat.width == 384)
        let shortest = WebLiveChatLayout.arrange(in: window(800, 600))
        #expect(shortest.chat.height == 240)
        let tallest = WebLiveChatLayout.arrange(in: window(900, 1600))
        #expect(tallest.chat.height == 480)
    }

    @Test func aWindowTooNarrowForTheWatchBarPutsChatAbove() {
        let layout = WebLiveChatLayout.arrange(in: window(1000, 800))
        #expect(layout.place == .above)
        #expect(layout.video.width == 1000)
    }

    @Test func theWindowOriginIsKept() {
        let beside = WebLiveChatLayout.arrange(in: window(1600, 900, x: 120, y: 48))
        #expect(beside.place == .right)
        #expect(beside.video == WebLiveChatBox(x: 120, y: 48, width: 1140, height: 900))
        #expect(beside.chat == WebLiveChatBox(x: 1260, y: 48, width: 460, height: 900))

        let over = WebLiveChatLayout.arrange(in: window(900, 1600, x: -40, y: 75))
        #expect(over.place == .above)
        #expect(over.chat == WebLiveChatBox(x: -40, y: 75, width: 900, height: 480))
        #expect(over.video == WebLiveChatBox(x: -40, y: 555, width: 900, height: 1120))
    }

    @Test func resizingTheWindowMovesTheChat() {
        let wide = WebLiveChatLayout.arrange(in: window(1600, 900))
        #expect(wide.place == .right)
        let tall = WebLiveChatLayout.arrange(in: window(900, 1600))
        #expect(tall.place == .above)
        let wideAgain = WebLiveChatLayout.arrange(in: window(1600, 900))
        #expect(wideAgain.place == .right)
    }

    @Test func everyLayoutFillsTheWindowWithoutOverlap() {
        let windows = [
            window(1920, 1080), window(2560, 1080), window(1600, 900), window(1280, 800),
            window(1000, 500), window(800, 600), window(800, 1200), window(900, 1600),
            window(700, 900), window(500, 400), window(799, 599),
        ]
        for window in windows {
            let layout = WebLiveChatLayout.arrange(in: window)
            let video = layout.video
            let chat = layout.chat
            switch layout.place {
            case .right:
                #expect(window.width >= 800)
                #expect(video.width >= 880)
                #expect(video.x == window.x && video.y == window.y && video.height == window.height)
                #expect(chat.x == video.x + video.width && chat.y == window.y && chat.height == window.height)
                #expect(chat.x + chat.width == window.x + window.width)
            case .above:
                #expect(window.height >= 600)
                #expect(video.height >= 220)
                #expect(chat.x == window.x && chat.y == window.y && chat.width == window.width)
                #expect(abs(video.y - (chat.y + chat.height)) < 0.01)
                #expect(abs((video.y + video.height) - (window.y + window.height)) < 0.01)
            case .hidden:
                #expect(video == window)
                #expect(chat == .zero)
            }
        }
    }
}
