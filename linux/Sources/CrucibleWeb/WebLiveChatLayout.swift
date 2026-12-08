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

/// Where a live broadcast's chat stands against its picture and the room each takes in the window: down one side of a
/// wide window, across the top or the bottom of a tall one, or nowhere at all.
package struct WebLiveChatLayout: Equatable, Sendable {
    /// Where the chat stands in the window.
    package enum Place: String, Sendable, Equatable {
        case left, right, above, below, hidden
    }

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

    /// Lays a live broadcast's chat out in `window`: docked down the side `settings` prefers for `display`, across the
    /// top or the bottom, or hidden and leaving the picture the whole window. A dock takes the share of the window it
    /// asks for in whole points, held so the chat and the picture keep at least their least room whatever share the
    /// settings carry, and a share that is not a number falls back to the standard one. A chat above or below the
    /// picture instead keeps it at `videoAspect`'s own shape when `pinsPicture` is on and the window leaves the chat
    /// its least room under it, so no black bars show.
    package static func arrange(in window: WebLiveChatBox, videoAspect: Float = 16.0 / 9.0, shown: Bool = true,
                                settings: WebLiveChatSettings = .standard, display: String? = nil) -> WebLiveChatLayout {
        let hidden = WebLiveChatLayout(place: .hidden, video: window, chat: .zero)
        guard shown, isUsable(window) else { return hidden }
        let aspect: Float? = videoAspect.isFinite && videoAspect > 0 ? videoAspect : nil
        let wanted = aspect ?? 16.0 / 9.0
        let side = settings.side(for: display)
        let sideShare = settings.sideShare.isFinite ? settings.sideShare : WebLiveChatSettings.defaultSideShare
        let stackShare = settings.stackShare.isFinite ? settings.stackShare : WebLiveChatSettings.defaultStackShare
        let beside = besidePicture(in: window, side: side, share: sideShare)
        let above = stackedPicture(in: window, chatAtTop: true, share: stackShare, aspect: aspect,
                                   pinsPicture: settings.pinsPicture)
        let below = stackedPicture(in: window, chatAtTop: false, share: stackShare, aspect: aspect,
                                   pinsPicture: settings.pinsPicture)
        switch settings.placement {
        case .automatic:
            let startingBeside = besidePicture(in: window, side: side, share: WebLiveChatSettings.defaultSideShare)
            let startingAbove = stackedPicture(in: window, chatAtTop: true,
                                               share: WebLiveChatSettings.defaultStackShare, aspect: aspect,
                                               pinsPicture: settings.pinsPicture)
            guard let startingBeside else { return above ?? hidden }
            guard let startingAbove else { return beside ?? hidden }
            let chosen = distance(of: startingAbove.video, from: wanted) < distance(of: startingBeside.video, from: wanted)
                ? (above ?? beside) : (beside ?? above)
            return chosen ?? hidden
        case .beside:
            return beside ?? above ?? below ?? hidden
        case .above:
            return above ?? beside ?? below ?? hidden
        case .below:
            return below ?? above ?? beside ?? hidden
        }
    }

    /// The window's chat down `side` with the picture beside it, when the window is wide enough for the chat and the room
    /// the picture keeps.
    private static func besidePicture(in window: WebLiveChatBox, side: WebLiveChatSettings.Side,
                                      share: Float) -> WebLiveChatLayout? {
        guard window.width >= WebLiveChatSettings.leastWindowWidth else { return nil }
        let widest = window.width - WebLiveChatSettings.leastVideoWidth
        guard widest >= WebLiveChatSettings.leastChatWidth else { return nil }
        let chatWidth = clamp((window.width * share).rounded(), to: WebLiveChatSettings.leastChatWidth...widest)
        let videoWidth = window.width - chatWidth
        let video = WebLiveChatBox(x: side == .left ? window.x + chatWidth : window.x, y: window.y,
                                   width: videoWidth, height: window.height)
        let chat = WebLiveChatBox(x: side == .left ? window.x : window.x + videoWidth, y: window.y,
                                  width: chatWidth, height: window.height)
        return WebLiveChatLayout(place: side == .left ? .left : .right, video: video, chat: chat)
    }

    /// The window's chat stacked across its full width at the top or the bottom, with the picture below or above it: at
    /// exactly `aspect`'s shape, the chat taking the rest, when it is pinned and the window leaves the chat its least
    /// room; and the share of the window otherwise, when the window is tall enough at all.
    private static func stackedPicture(in window: WebLiveChatBox, chatAtTop: Bool, share: Float, aspect: Float?,
                                       pinsPicture: Bool) -> WebLiveChatLayout? {
        guard window.height >= WebLiveChatSettings.leastWindowHeight else { return nil }
        let tallest = window.height - WebLiveChatSettings.leastVideoHeight
        guard tallest >= WebLiveChatSettings.leastChatHeight else { return nil }
        let pinnedHeight: Float? = pinsPicture ? aspect.flatMap { pinnedVideoHeight(in: window, aspect: $0) } : nil
        let chatHeight = pinnedHeight.map { window.height - $0 }
            ?? clamp((window.height * share).rounded(), to: WebLiveChatSettings.leastChatHeight...tallest)
        let videoHeight = window.height - chatHeight
        let video = WebLiveChatBox(x: window.x, y: chatAtTop ? window.y + chatHeight : window.y,
                                   width: window.width, height: videoHeight)
        let chat = WebLiveChatBox(x: window.x, y: chatAtTop ? window.y : window.y + videoHeight,
                                  width: window.width, height: chatHeight)
        return WebLiveChatLayout(place: chatAtTop ? .above : .below, video: video, chat: chat)
    }

    /// The height a picture at exactly `aspect`'s shape keeps across the window's full width, when it is at least the
    /// least the picture may be and the window leaves the chat its least room under it; nothing when it does not.
    private static func pinnedVideoHeight(in window: WebLiveChatBox, aspect: Float) -> Float? {
        let height = (window.width / aspect).rounded()
        guard height.isFinite, height >= WebLiveChatSettings.leastVideoHeight,
              height + WebLiveChatSettings.leastChatHeight <= window.height else { return nil }
        return height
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
