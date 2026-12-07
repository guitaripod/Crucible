import Foundation
import Testing
@testable import Kiln

@Suite("Launch size")
struct LaunchSizeTests {
    private let desk = LaunchSize(widthShare: 0.75, heightShare: 0.8, minimum: Size(width: 1000, height: 700), margin: 40)

    /// A launch window takes its share of the screen's points, which a scaled screen reports already divided by its
    /// scale, so a 4K screen at 200% opens the window a 1080p one does.
    @Test func takesItsShareOfTheScreen() {
        let size = desk.size(for: Size(width: 2000, height: 1200))
        #expect(abs(size.width - 1500) < 0.001)
        #expect(abs(size.height - 960) < 0.001)
    }

    /// A screen small enough that the share falls under the minimum opens the minimum, still inside the margins.
    @Test func opensNoSmallerThanItsMinimum() {
        let size = desk.size(for: Size(width: 1200, height: 900))
        #expect(size.width == 1000)
        #expect(abs(size.height - 720) < 0.001)
    }

    /// A screen too small for the minimum and the margin takes the margin: the window never touches the screen's edges.
    @Test func keepsItsMarginOnATinyScreen() {
        let size = desk.size(for: Size(width: 800, height: 600))
        #expect(size.width == 760)
        #expect(size.height == 560)
    }

    /// A screen that reports no size still gets a window, never one of nothing.
    @Test func opensSomethingOnAScreenOfNothing() {
        let size = desk.size(for: .zero)
        #expect(size.width > 0)
        #expect(size.height > 0)
    }
}
