import Foundation

/// The share of the screen a window opens on: how much of the screen's width and height it takes, the least it opens
/// at, and how much of the screen it leaves along each edge, all in points.
///
/// Points, not pixels, so a scaled screen gets the window an unscaled one of the same size gets: a 4K screen at 200%
/// opens the window a 1080p screen does.
public struct LaunchSize: Sendable, Equatable {
    /// The share of the screen's width and height the window takes.
    public var widthShare: Float
    public var heightShare: Float
    /// The smallest the window opens at, on a screen too small to give that share room.
    public var minimum: Size
    /// What the window leaves along each edge of the screen.
    public var margin: Float

    public init(widthShare: Float, heightShare: Float, minimum: Size, margin: Float) {
        self.widthShare = widthShare
        self.heightShare = heightShare
        self.minimum = minimum
        self.margin = margin
    }

    /// The window's size on a screen of `screen` points: the share, no less than `minimum`, and never within `margin` of
    /// the screen's edges, where a screen too small for the minimum takes the margin over it.
    public func size(for screen: Size) -> Size {
        let inside = Size(width: max(screen.width - margin, 1), height: max(screen.height - margin, 1))
        return Size(width: min(max(screen.width * widthShare, minimum.width), inside.width),
                    height: min(max(screen.height * heightShare, minimum.height), inside.height))
    }
}

extension Window {
    /// Grows the window to its launch size once the display server has said how big the screen is. Asked once only, so a
    /// move to a screen of another size later leaves the window as the viewer has it; a window that opens in full screen
    /// keeps the size the compositor restores when it leaves it.
    func applyLaunchSize() {
        guard let launchSize, !launchSizeAsked, canvas == nil else { return }
        guard !isFullscreen else {
            launchSizeAsked = true
            return
        }
        guard let screen = screenSize else { return }
        launchSizeAsked = true
        let target = launchSize.size(for: screen)
        guard abs(target.width - size.width) > 0.5 || abs(target.height - size.height) > 0.5 else { return }
        resize(to: target)
    }
}
