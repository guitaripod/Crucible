import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln

/// Where the player's picture, chrome and — for a web video — its watch room stand in the window: the rail of panels on
/// one side, the title and actions under the picture, and the transport above both.
extension PlayerScreen {
    func layoutPlayer() {
        let metrics = Theme.current.metrics
        for overlay in [skip, card, infoPanel, toast] as [View?] { overlay?.alpha = isMini ? 0 : 1 }
        transport.alpha = isMini ? 0 : chrome.value
        if isMini {
            laidOutSize = nil
            followFullscreen()
            for layer in [videoView, web?.poster, seekVeil, calibration, preroll, postPlay] as [View?] { layer?.frame = bounds }
            return
        }
        if let previous = laidOutSize, previous != bounds.size { windowResized() }
        laidOutSize = bounds.size
        followFullscreen()
        let stage = layoutWatchRoom()
        let picture = layoutWatchPicture(in: stage)
        if let reveal = watchRoom?.reveal {
            let side = metrics.tv(76)
            reveal.isHidden = showsWatchRoom || isMini || (window?.isFullscreen ?? false)
            reveal.alpha = chrome.value
            reveal.frame = Rect(x: stage.maxX - metrics.tv(56) - side, y: stage.minY + metrics.tv(56), width: side, height: side)
        }
        for layer in [videoView, web?.poster, seekVeil, calibration, preroll, postPlay] as [View?] { layer?.frame = picture }
        let desk = Theme.current.density == .desk
        let width = desk ? stage.width - metrics.tv(64) : min(stage.width - metrics.sideMargin * 2, metrics.tv(1600))
        let height = transport.sizeThatFits(Size(width: width, height: 0)).height
        var bottom = stage.maxY - metrics.tv(desk ? 32 : 48)
        if let head = watchRoom?.head, !head.isHidden {
            bottom = min(bottom, head.frame.minY - metrics.tv(24))
        }
        bottom = max(bottom, stage.minY + height + metrics.tv(16))
        transport.frame = Rect(x: (stage.midX - width / 2).rounded(), y: bottom - height, width: width, height: height)
        transport.isFullscreen = window?.isFullscreen ?? false
        if let infoPanel {
            let room = transport.frame.y - metrics.tv(24) - metrics.tv(desk ? 32 : 48)
            let panelHeight = infoPanel.sizeThatFits(Size(width: width, height: room)).height
            infoPanel.frame = Rect(x: transport.frame.x, y: transport.frame.y - panelHeight - metrics.tv(24), width: width, height: panelHeight)
        }
        layoutToast()
        placeSubtitles()
        let above = infoPanel?.frame.y ?? transport.frame.y
        let size = skip.sizeThatFits(Size(width: 600, height: 200))
        skip.frame = Rect(x: stage.maxX - metrics.sideMargin - size.width, y: above - size.height - metrics.tv(32),
                          width: size.width, height: size.height)
        if let card {
            let cardSize = card.sizeThatFits(stage.size)
            card.frame = Rect(x: stage.maxX - metrics.sideMargin - cardSize.width, y: above - cardSize.height - metrics.tv(32),
                              width: cardSize.width, height: cardSize.height)
        }
    }

    /// Whether the watch room has the room it needs: the rail shown, not in full screen or the mini player, and a stage
    /// wide and tall enough for the picture and the panels beside it.
    var showsWatchRoom: Bool {
        watchRoomFits && (watchRoom?.layout.isShown ?? false)
    }

    /// Whether the window has room for the rail at all, whatever the viewer last chose.
    var watchRoomFits: Bool {
        guard let watchRoom, !isMini, !(window?.isFullscreen ?? false), !bounds.isEmpty else { return false }
        let metrics = Theme.current.metrics
        guard bounds.height >= metrics.tv(900) else { return false }
        return watchRoom.layout.fits(inWidth: bounds.width, gap: metrics.tv(40))
    }

    /// Places the rail, its resize handle and the head, and hands back the stage the picture lives in: the window, less
    /// the rail and the gaps around it.
    @discardableResult
    func layoutWatchRoom() -> Rect {
        guard let watchRoom else { return bounds }
        let metrics = Theme.current.metrics
        let visible = showsWatchRoom
        watchRoom.rail.isHidden = !visible
        watchRoom.head.isHidden = !visible
        watchRoom.edge.isHidden = !visible
        if !visible, watchRoomContainsFocus { window?.focus.focus(self, animated: false) }
        guard visible else { return bounds }
        let gap = metrics.tv(40)
        let width = watchRoom.layout.width
        let x = watchRoom.layout.side == .right ? bounds.maxX - gap - width : gap
        let rail = Rect(x: x, y: gap, width: width, height: bounds.height - gap * 2)
        watchRoom.rail.frame = rail
        let edgeWidth = metrics.tv(20)
        watchRoom.edge.frame = Rect(x: watchRoom.layout.side == .right ? rail.minX - edgeWidth : rail.maxX,
                                    y: rail.minY, width: edgeWidth, height: rail.height)
        return watchRoom.layout.side == .right
            ? Rect(x: 0, y: 0, width: max(rail.minX - gap, 1), height: bounds.height)
            : Rect(x: rail.maxX + gap, y: 0, width: max(bounds.width - rail.maxX - gap, 1), height: bounds.height)
    }

    /// Where the picture stands inside the stage: the video's own shape, at the top, with the title and actions under it.
    func layoutWatchPicture(in stage: Rect) -> Rect {
        guard let watchRoom, !watchRoom.head.isHidden else { return stage }
        let metrics = Theme.current.metrics
        let inner = stage.insetBy(metrics.tv(56), metrics.tv(36))
        let headHeight = watchRoom.head.sizeThatFits(Size(width: inner.width, height: 0)).height
        let gap = metrics.tv(24)
        let room = max(inner.height - headHeight - gap, 1)
        let aspect = videoAspect
        var width = inner.width
        var height = width / aspect
        if height > room {
            height = room
            width = height * aspect
        }
        watchRoom.head.frame = Rect(x: inner.minX, y: inner.minY + height + gap, width: inner.width, height: headHeight)
        return Rect(x: (inner.midX - width / 2).rounded(), y: inner.minY, width: width.rounded(), height: height.rounded())
    }

    /// The shape the picture is drawn in: what mpv says it decoded, else the stream the picker chose, else sixteen by nine.
    var videoAspect: Float {
        if let state = player?.state, state.videoWidth > 0, state.videoHeight > 0 {
            return Float(state.videoWidth) / Float(state.videoHeight)
        }
        if let format = web?.selection?.video, let width = format.width, let height = format.height, width > 0, height > 0 {
            return Float(width) / Float(height)
        }
        return 16.0 / 9.0
    }
}
