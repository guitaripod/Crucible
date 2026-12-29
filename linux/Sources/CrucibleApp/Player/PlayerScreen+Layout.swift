import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln

/// Where the player's picture, chrome and — for a web video — its watch bar and panel sheet stand in the window. The
/// picture keeps the window unless a live broadcast's chat or the rating and comments are docked, or the viewer has it stand
/// beside the open panels;
/// the chrome gives way to the bar and the sheet.
extension PlayerScreen {
    func layoutPlayer() {
        let metrics = Theme.current.metrics
        for overlay in [skip, card, infoPanel, toast, subtitleCard] as [View?] { overlay?.alpha = isMini ? 0 : 1 }
        transport.alpha = isMini ? 0 : chrome.value
        afterword.button.alpha = isMini ? 0 : 1
        if isMini {
            laidOutSize = nil
            pictureStage = bounds
            watchStage = bounds
            pictureDock.reset(0)
            web?.liveChat?.isHidden = true
            followFullscreen()
            for layer in [videoView, web?.poster, seekVeil, calibration, preroll, postPlay] as [View?] { layer?.frame = bounds }
            pictureFirst?.readout.alpha = 0
            closeWatchPanelIfCovered()
            return
        }
        if let previous = laidOutSize, previous != bounds.size { windowResized() }
        laidOutSize = bounds.size
        followFullscreen()
        closeWatchPanelIfCovered()
        watchStage = afterwordStage(in: liveStage())
        layoutWatchOverlays()
        let picture = dockedPicture(in: watchStage)
        pictureStage = picture
        for layer in [videoView, web?.poster, seekVeil, calibration, preroll, postPlay] as [View?] { layer?.frame = picture }
        let stage = watchChromeStage()
        let desk = Theme.current.density == .desk
        let width = desk ? stage.width - metrics.tv(64) : min(stage.width - metrics.sideMargin * 2, metrics.tv(1600))
        let height = transport.sizeThatFits(Size(width: width, height: 0)).height
        transport.frame = Rect(x: (stage.midX - width / 2).rounded(), y: stage.maxY - height - metrics.tv(desk ? 32 : 48),
                               width: width, height: height)
        transport.isFullscreen = window?.isFullscreen ?? false
        if let infoPanel {
            let room = transport.frame.y - metrics.tv(24) - metrics.tv(desk ? 32 : 48)
            let panelHeight = infoPanel.sizeThatFits(Size(width: width, height: room)).height
            infoPanel.frame = Rect(x: transport.frame.x, y: transport.frame.y - panelHeight - metrics.tv(24), width: width, height: panelHeight)
        }
        layoutToast()
        layoutSubtitleCard()
        placeSubtitles()
        layoutPictureFirst()
        let above = infoPanel?.frame.y ?? transport.frame.y
        let size = skip.sizeThatFits(Size(width: 600, height: 200))
        skip.frame = Rect(x: stage.maxX - metrics.sideMargin - size.width, y: above - size.height - metrics.tv(32),
                          width: size.width, height: size.height)
        layoutAfterwordButton()
        if let card {
            let cardSize = card.sizeThatFits(stage.size)
            card.frame = Rect(x: stage.maxX - metrics.sideMargin - cardSize.width, y: above - cardSize.height - metrics.tv(32),
                              width: cardSize.width, height: cardSize.height)
        }
        if let waiting {
            let waitingSize = waiting.sizeThatFits(stage.size)
            waiting.frame = Rect(x: (stage.midX - waitingSize.width / 2).rounded(), y: (stage.midY - waitingSize.height / 2).rounded(),
                                 width: waitingSize.width, height: waitingSize.height)
        }
    }

    /// Whether the watch bar is the player's to show: a web video, in a window, with the bar turned on.
    var showsWatchBar: Bool {
        guard let watchRoom, !isMini, !(window?.isFullscreen ?? false) else { return false }
        return watchRoom.layout.isShown
    }

    /// Whether the picture stands beside the watch panels now: the bar is the player's, a panel is open and the viewer
    /// keeps the picture out from under them.
    var docksWatchPicture: Bool {
        guard let watchRoom, showsWatchBar else { return false }
        return watchRoom.layout.docksPicture && watchRoom.hasOpenPanels
    }

    /// The picture's room in `stage`: all of it, or the part beside the open sheet when the viewer has the picture move
    /// aside, eased from one to the other as a panel opens or the last one closes.
    func dockedPicture(in stage: Rect) -> Rect {
        let wanted: Float = docksWatchPicture ? 1 : 0
        if pictureDock.target != wanted {
            pictureDock.set(wanted, animation: .timed(duration: 0.28, curve: .easeInOut))
            startAnimating()
        }
        let amount = min(max(pictureDock.value, 0), 1)
        guard amount > 0.001, let watchRoom else { return stage }
        let sheet = watchRoom.modal.sheet.offsetBy(stage.minX, stage.minY)
        let gap = Theme.current.metrics.tv(24)
        let beside = watchRoom.layout.side == .right
            ? Rect(x: stage.minX, y: stage.minY, width: max(sheet.minX - gap - stage.minX, 1), height: stage.height)
            : Rect(x: sheet.maxX + gap, y: stage.minY, width: max(stage.maxX - sheet.maxX - gap, 1), height: stage.height)
        let x = stage.minX + (beside.minX - stage.minX) * amount
        let width = stage.width + (beside.width - stage.width) * amount
        return Rect(x: x.rounded(), y: stage.minY, width: width.rounded(), height: stage.height)
    }

    /// The bar at the top of the stage and the sheet it opens, if any. Both stand over the picture, or beside it when the
    /// viewer docks it, inside the watch stage.
    func layoutWatchOverlays() {
        guard let watchRoom else { return }
        let metrics = Theme.current.metrics
        let stage = watchStage
        watchRoom.toolbar.isHidden = !showsWatchBar
        watchRoom.toolbar.alpha = isMini ? 0 : max(chrome.value, watchRoom.hasOpenPanels ? 1 : 0)
        guard showsWatchBar else { return }
        let inset = metrics.tv(40)
        watchRoom.toolbar.frame = Rect(x: stage.minX + inset, y: stage.minY + inset, width: max(stage.width - inset * 2, 1),
                                       height: watchRoom.toolbar.sizeThatFits(Size(width: stage.width, height: 0)).height)
        watchRoom.modal.frame = stage
        watchRoom.modal.side = watchRoom.layout.side
        watchRoom.modal.width = watchRoom.layout.width
        watchRoom.modal.topInset = watchRoom.toolbar.frame.maxY - stage.minY + metrics.tv(24)
    }

    /// The room the transport and the menus keep: the picture's stage, less a sheet the viewer has open, so the controls
    /// never sit under it. The picture is not part of this.
    func watchChromeStage() -> Rect {
        let stage = pictureStage
        guard let watchRoom, watchRoom.hasOpenPanels else { return stage }
        let sheet = watchRoom.modal.sheet.offsetBy(watchStage.minX, watchStage.minY)
        let gap = Theme.current.metrics.tv(40)
        if watchRoom.layout.side == .right {
            return Rect(x: stage.minX, y: stage.minY, width: max(min(sheet.minX - gap, stage.maxX) - stage.minX, 1), height: stage.height)
        }
        let x = max(sheet.maxX + gap, stage.minX)
        return Rect(x: x, y: stage.minY, width: max(stage.maxX - x, 1), height: stage.height)
    }

    /// Takes the sheet away when the player goes somewhere it does not belong (full screen, the mini player, the bar
    /// turned off) and brings its panels back when the player returns, as the layout keeps them open meanwhile.
    func closeWatchPanelIfCovered() {
        guard let watchRoom else { return }
        let wanted = showsWatchBar ? watchRoom.layout.openPanels : []
        guard wanted != watchRoom.modal.panels else { return }
        syncWatchSheet(animated: false)
    }
}
