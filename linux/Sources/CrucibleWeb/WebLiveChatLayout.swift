import Foundation

/// A rectangle of the player's window, measured in points from the window's own corner.
package struct WebLiveChatBox: Equatable, Sendable {
    package var x: Float
    package var y: Float
    package var width: Float
    package var height: Float

    /// The box a chat that is not shown leaves: no room at the window's corner.
    package static let zero = WebLiveChatBox(x: 0, y: 0, width: 0, height: 0)

    package init(x: Float, y: Float, width: Float, height: Float) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// Where a live broadcast's chat stands against its picture and the room each takes in the window: the chat beside the
/// picture on the right of a wide window, above it in a tall one, or nowhere at all.
package struct WebLiveChatLayout: Equatable, Sendable {
    /// Where the chat stands in the window.
    package enum Place: String, Sendable, Equatable {
        case right, above, hidden
    }

    /// The narrowest and widest the chat docks beside the picture, and the share of the window's width it asks for
    /// before being held to them.
    private static let rightWidthRange: ClosedRange<Float> = 320...460
    private static let rightShare: Float = 0.30

    /// The shortest and tallest the chat docks above the picture, and the share of the window's height it asks for
    /// before being held to them.
    private static let aboveHeightRange: ClosedRange<Float> = 240...480
    private static let aboveShare: Float = 0.36

    /// The least window each dock fits in, and the least room each leaves the picture.
    private static let rightLeastWindowWidth: Float = 800
    private static let rightLeastVideoWidth: Float = 880
    private static let aboveLeastWindowHeight: Float = 600
    private static let aboveLeastVideoHeight: Float = 220

    package let place: Place
    /// The room the picture and its chrome keep.
    package let video: WebLiveChatBox
    /// The room the chat takes, with no width or height when it is hidden.
    package let chat: WebLiveChatBox

    package init(place: Place, video: WebLiveChatBox, chat: WebLiveChatBox) {
        self.place = place
        self.video = video
        self.chat = chat
    }

    /// Lays a live broadcast's chat out in `window`: docked on the right when the window is wide enough for the picture
    /// to keep its room there, above it when the window is tall enough, or hidden and leaving the picture the whole
    /// window. Of the two docks that fit, the one whose picture is closer to `videoAspect` wins, the right one on a tie.
    package static func arrange(in window: WebLiveChatBox, videoAspect: Float = 16.0 / 9.0,
                                shown: Bool = true) -> WebLiveChatLayout {
        let hidden = WebLiveChatLayout(place: .hidden, video: window, chat: .zero)
        guard shown, isUsable(window) else { return hidden }
        let wanted = videoAspect.isFinite && videoAspect > 0 ? videoAspect : 16.0 / 9.0
        let beside = besidePicture(in: window)
        let over = overPicture(in: window)
        if let beside, let over {
            return distance(of: over.video, from: wanted) < distance(of: beside.video, from: wanted) ? over : beside
        }
        return beside ?? over ?? hidden
    }

    /// The window's chat docked beside the picture, when the window is wide enough for the chat and the room the
    /// picture keeps.
    private static func besidePicture(in window: WebLiveChatBox) -> WebLiveChatLayout? {
        guard window.width >= rightLeastWindowWidth else { return nil }
        let chatWidth = clamp(window.width * rightShare, to: rightWidthRange)
        let video = WebLiveChatBox(x: window.x, y: window.y, width: window.width - chatWidth, height: window.height)
        guard video.width >= rightLeastVideoWidth else { return nil }
        let chat = WebLiveChatBox(x: video.x + video.width, y: window.y, width: chatWidth, height: window.height)
        return WebLiveChatLayout(place: .right, video: video, chat: chat)
    }

    /// The window's chat docked above the picture, when the window is tall enough for the chat and the room the
    /// picture keeps.
    private static func overPicture(in window: WebLiveChatBox) -> WebLiveChatLayout? {
        guard window.height >= aboveLeastWindowHeight else { return nil }
        let chatHeight = clamp(window.height * aboveShare, to: aboveHeightRange)
        let chat = WebLiveChatBox(x: window.x, y: window.y, width: window.width, height: chatHeight)
        let video = WebLiveChatBox(x: window.x, y: window.y + chatHeight, width: window.width,
                                   height: window.height - chatHeight)
        guard video.height >= aboveLeastVideoHeight else { return nil }
        return WebLiveChatLayout(place: .above, video: video, chat: chat)
    }

    /// Whether the window has a size and an origin a layout can be measured from.
    private static func isUsable(_ window: WebLiveChatBox) -> Bool {
        window.x.isFinite && window.y.isFinite && window.width.isFinite && window.height.isFinite
            && window.width > 0 && window.height > 0
    }

    /// How far a box's picture is from the aspect wanted: nothing at it and more the further either way.
    private static func distance(of box: WebLiveChatBox, from wanted: Float) -> Float {
        guard box.height > 0 else { return .infinity }
        return abs(box.width / box.height - wanted)
    }

    private static func clamp(_ value: Float, to range: ClosedRange<Float>) -> Float {
        min(max(value, range.lowerBound), range.upperBound)
    }
}
