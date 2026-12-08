import Foundation
import Kiln

/// Which edge of a Desktop layout window the sidebar stands on.
public enum SidebarSide: String, CaseIterable, Sendable {
    case left, right

    @MainActor public var title: String {
        switch self {
        case .left: Strings.text("Left")
        case .right: Strings.text("Right")
        }
    }

    public var isTrailing: Bool { self == .right }
}

/// Where the sidebar and the page column stand in a Desktop layout window. The sidebar keeps its width and the page
/// takes what is left; a window narrower than the sidebar gives the column the window and the page nothing, so a
/// restored or live-resized size can never place either outside the glass.
public enum SidebarLayout {
    public static func frames(in bounds: Rect, sidebarWidth: Float, side: SidebarSide) -> (sidebar: Rect, content: Rect) {
        let width = min(max(sidebarWidth, 0), bounds.width)
        let contentWidth = max(bounds.width - width, 0)
        let sidebar = Rect(x: side.isTrailing ? bounds.maxX - width : bounds.minX, y: bounds.minY, width: width, height: bounds.height)
        let content = Rect(x: side.isTrailing ? bounds.minX : bounds.minX + width, y: bounds.minY, width: contentWidth, height: bounds.height)
        return (sidebar, content)
    }
}
