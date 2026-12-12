import Foundation
import Testing
@testable import CrucibleUI
@testable import Kiln

/// The Desktop's own scrollbar: the lane it keeps beside a page, what it draws over, and the wheel that scrolls the
/// page when it is over the bar.
@MainActor
@Suite(.serialized) struct ScrollbarTests {
    let window: Window

    init() throws {
        Theme.current.density = .desk
        window = try Window(offscreen: Size(width: 1280, height: 720), scale: 1, gpu: SharedGPU.gpu)
    }

    private func click(_ point: Point, count: Int = 1) {
        window.handlePointerMoved(to: point)
        for _ in 0..<count {
            window.handlePointerButton(.primary, pressed: true)
            window.handlePointerButton(.primary, pressed: false)
        }
    }

    @Test func aDesktopScrollbarPagesOnAClickAndDragsItsThumb() {
        ScrollView.desktopScrollbars = true
        defer { ScrollView.desktopScrollbars = false }
        let scroller = ScrollView(axis: .vertical)
        scroller.frame = Rect(x: 0, y: 0, width: 400, height: 300)
        scroller.contentLength = 1200
        window.contentView.addSubview(scroller)
        window.render()
        click(Point(x: 392, y: 280))
        window.settle()
        #expect(scroller.offset > 200, "a click below the thumb pages down")
        let before = scroller.offset
        let thumbStart = 4 + 217 * before / 900
        window.handlePointerMoved(to: Point(x: 392, y: thumbStart + 10))
        window.handlePointerButton(.primary, pressed: true)
        window.handlePointerMoved(to: Point(x: 392, y: thumbStart + 60))
        window.handlePointerButton(.primary, pressed: false)
        #expect(scroller.offset > before + 150, "dragging the thumb scrolls")
        scroller.removeFromSuperview()
    }

    @Test func aDesktopScrollbarDrawsOverWhatAPagePutsOverIt() {
        ScrollView.desktopScrollbars = true
        ScrollView.indicatorColor = .white
        defer { ScrollView.desktopScrollbars = false }
        window.background = .black
        let scroller = ScrollView(axis: .vertical)
        scroller.frame = Rect(x: 0, y: 0, width: 400, height: 300)
        scroller.contentLength = 1200
        window.contentView.addSubview(scroller)
        let fade = SolidView(frame: Rect(x: 0, y: 0, width: 400, height: 300))
        window.contentView.addSubview(fade)
        window.render()
        window.handlePointerMoved(to: Point(x: 396, y: 20))
        window.settle()
        let capture = window.capture()
        func red(_ x: Int, _ y: Int) -> Float { capture.pixels[(y * capture.width + x) * 4] }
        #expect(red(394, 20) > 0.1, "the bar shows over the view the page draws above the scroller")
        #expect(red(380, 20) < 0.01, "and takes nothing but its own lane")
        scroller.removeFromSuperview()
        fade.removeFromSuperview()
    }

    @Test func aDesktopScrollbarLivesOnListsThatHideTheTVIndicator() {
        ScrollView.desktopScrollbars = true
        ScrollView.indicatorColor = .white
        defer { ScrollView.desktopScrollbars = false }
        window.background = .black
        let list = ScrollView(axis: .vertical)
        list.showsIndicator = false
        list.frame = Rect(x: 0, y: 0, width: 400, height: 300)
        list.contentLength = 1200
        window.contentView.addSubview(list)
        window.render()
        window.handlePointerMoved(to: Point(x: 396, y: 20))
        window.settle()
        let capture = window.capture()
        #expect(capture.pixels[(20 * capture.width + 394) * 4] > 0.1, "the sidebar and a dialog's list get a bar too")
        list.removeFromSuperview()
    }

    @Test func aDesktopScrollbarSitsClearOfAPagesTrailingEdgeWhenItAsks() {
        ScrollView.desktopScrollbars = true
        ScrollView.indicatorColor = .white
        defer { ScrollView.desktopScrollbars = false }
        window.background = .black
        let scroller = ScrollView(axis: .vertical)
        scroller.frame = Rect(x: 0, y: 0, width: 400, height: 300)
        scroller.contentLength = 1200
        scroller.scrollbarInset = 60
        window.contentView.addSubview(scroller)
        window.render()
        window.handlePointerMoved(to: Point(x: 334, y: 20))
        window.settle()
        let capture = window.capture()
        func red(_ x: Int, _ y: Int) -> Float { capture.pixels[(y * capture.width + x) * 4] }
        #expect(red(334, 20) > 0.1, "the bar moves in beside what takes the trailing edge")
        #expect(red(394, 20) < 0.01, "the edge itself stays free")
        scroller.removeFromSuperview()
    }

    @Test func aGuideScrollsItsChannelsWithADesktopScrollbar() {
        ScrollView.desktopScrollbars = true
        ScrollView.indicatorColor = .white
        defer { ScrollView.desktopScrollbars = false }
        window.background = .black
        let guide = GuideGridView()
        guide.rows = (0..<30).map { GuideRow(id: "r\($0)", number: "\($0)", title: "Channel \($0)", logo: nil, isFavorite: false, cells: nil) }
        guide.frame = Rect(x: 0, y: 0, width: 800, height: 400)
        var seen: [[String]] = []
        var refreshed: [String] = []
        guide.onVisibleRows = { seen.append($0) }
        guide.onRefreshVisibleRows = { refreshed = $0 }
        window.contentView.addSubview(guide)
        window.render()
        func red(_ capture: (width: Int, height: Int, pixels: [Float]), _ x: Int, _ y: Int) -> Float { capture.pixels[(y * capture.width + x) * 4] }
        let rest = window.capture()
        window.handlePointerMoved(to: Point(x: 400, y: 200))
        window.handleScroll(ScrollEvent(dx: 0, dy: 15, notchesY: 1, source: .wheel))
        window.advance(by: 0.3)
        let scrolling = window.capture()
        #expect(red(scrolling, 796, 60) > red(rest, 796, 60) + 0.1, "the channels show a scrollbar down the guide's trailing edge while they scroll")
        window.advance(by: 2)
        #expect(red(window.capture(), 796, 60) < red(scrolling, 796, 60) - 0.1, "and it fades at rest")
        window.handlePointerMoved(to: Point(x: 792, y: 300))
        window.settle()
        let hovered = window.capture()
        #expect(red(hovered, 792, 60) > red(scrolling, 792, 60) + 0.05, "the bar shows and widens under the pointer")
        window.handlePointerMoved(to: Point(x: 792, y: 380))
        window.handlePointerButton(.primary, pressed: true)
        window.handlePointerButton(.primary, pressed: false)
        window.settle()
        #expect(seen.last?.first != "r0", "a click below the thumb pages the channels")
        guide.refreshVisibleRows()
        #expect(refreshed == (seen.last ?? []), "a manual refresh asks for the airings of the rows on screen again")
        ScrollView.desktopScrollbars = false
        window.render()
        #expect(red(window.capture(), 794, 60) < red(hovered, 794, 60) - 0.1, "the Steam Deck layout keeps no bar")
        guide.removeFromSuperview()
    }

    @Test func aDesktopScrollbarHidesAtRestAndShowsWhileThePageScrolls() {
        ScrollView.desktopScrollbars = true
        ScrollView.indicatorColor = .white
        defer { ScrollView.desktopScrollbars = false }
        window.background = .black
        let scroller = ScrollView(axis: .vertical)
        scroller.frame = Rect(x: 0, y: 0, width: 400, height: 300)
        scroller.contentLength = 1200
        window.contentView.addSubview(scroller)
        window.handlePointerMoved(to: Point(x: 200, y: 150))
        window.settle()
        func red(_ x: Int, _ y: Int) -> Float { let capture = window.capture(); return capture.pixels[(y * capture.width + x) * 4] }
        #expect(red(396, 60) < 0.01, "no bar at rest, even with the pointer over the page")
        window.handleScroll(ScrollEvent(dx: 0, dy: 15, notchesY: 1, source: .wheel))
        window.advance(by: 0.3)
        #expect(red(396, 60) > 0.1, "the bar shows while the page scrolls")
        #expect(red(392, 60) < 0.01, "as a hairline away from the pointer")
        window.advance(by: 2)
        #expect(red(396, 60) < 0.01, "and fades a moment after it stops")
        scroller.removeFromSuperview()
    }

    @Test func theWheelOverADesktopScrollbarsLaneScrollsThePage() {
        ScrollView.desktopScrollbars = true
        defer { ScrollView.desktopScrollbars = false }
        let scroller = ScrollView(axis: .vertical)
        scroller.frame = Rect(x: 0, y: 0, width: 400, height: 300)
        scroller.contentLength = 1200
        window.contentView.addSubview(scroller)
        window.render()
        window.handlePointerMoved(to: Point(x: 392, y: 150))
        window.handleScroll(ScrollEvent(dx: 0, dy: 15, notchesY: 1, source: .wheel))
        window.settle()
        #expect(abs(scroller.offset - scroller.wheelStep) < 0.5, "the wheel over the bar scrolls the page, not nothing")
        scroller.removeFromSuperview()
    }
}
