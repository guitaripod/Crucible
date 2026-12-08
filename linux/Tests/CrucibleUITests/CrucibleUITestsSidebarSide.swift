import Foundation
import Testing
@testable import CrucibleUI
@testable import Kiln

@MainActor
@Suite(.serialized) struct SidebarSideTests {
    @Test func aSidebarOnTheLeftLeavesThePageTheRest() {
        let bounds = Rect(x: 0, y: 0, width: 1280, height: 720)
        let columns = SidebarLayout.frames(in: bounds, sidebarWidth: 258, side: .left)
        #expect(columns.sidebar == Rect(x: 0, y: 0, width: 258, height: 720))
        #expect(columns.content == Rect(x: 258, y: 0, width: 1022, height: 720))
    }

    @Test func aSidebarOnTheRightTakesTheTrailingEdge() {
        let bounds = Rect(x: 0, y: 0, width: 1280, height: 720)
        let columns = SidebarLayout.frames(in: bounds, sidebarWidth: 258, side: .right)
        #expect(columns.sidebar == Rect(x: 1022, y: 0, width: 258, height: 720))
        #expect(columns.content == Rect(x: 0, y: 0, width: 1022, height: 720))
    }

    @Test func aWindowNarrowerThanTheSidebarKeepsBothInsideTheGlass() {
        let bounds = Rect(x: 0, y: 0, width: 40, height: 720)
        for side in SidebarSide.allCases {
            let columns = SidebarLayout.frames(in: bounds, sidebarWidth: 258, side: side)
            #expect(columns.sidebar.x == 0)
            #expect(columns.sidebar.width == 40)
            #expect(columns.content.width == 0)
        }
    }

    @Test func theDividerFacesThePageOnEitherSide() throws {
        let window = try Window(offscreen: Size(width: 1280, height: 720), scale: 1, gpu: SharedGPU.gpu)
        let sidebar = SidebarView()
        sidebar.sections = [.init(items: [.init(id: "home", title: "Home", symbol: "house")])]
        sidebar.frame = Rect(x: 0, y: 0, width: 258, height: 720)
        window.contentView.addSubview(sidebar)
        window.render()
        let leading = window.capture()
        func red(_ capture: (width: Int, height: Int, pixels: [Float]), _ x: Int, _ y: Int) -> Float {
            capture.pixels[(y * capture.width + x) * 4]
        }
        #expect(abs(red(leading, 0, 20) - red(leading, 257, 20)) > 0.01, "the rule is on the sidebar's trailing edge")
        let plain = red(leading, 0, 20)
        sidebar.side = .right
        window.render()
        let trailing = window.capture()
        #expect(abs(red(trailing, 0, 20) - red(trailing, 257, 20)) > 0.01, "the rule moves to the page-facing edge")
        #expect(abs(red(trailing, 257, 20) - plain) < 0.01, "and the window edge keeps the plain panel")
        sidebar.removeFromSuperview()
    }
}
