#if DEBUG
import CrucibleCore
import CrucibleMedia
import MidgarCore
@preconcurrency import UIKit

/// The walk's hand in the clip editor. Nothing it does leaves the editor: a clip it makes is written, measured and thrown away.
extension PhoneDebugWalk {
    /// `clip` opens the editor over the player on screen and `clip=close` shuts it. Inside it `clip=sweep:<seconds>` runs a finger over
    /// the whole scene and back, `clip=play` plays or stops, `clip=earlier` goes to the stretch before, `clip=look:<name>`,
    /// `clip=shape:<name>`, `clip=speed:<n>`, `clip=zoom`, `clip=fit`, `clip=expand`, `clip=pinch:<seconds>`, `clip=title`,
    /// `clip=subtitles` and `clip=words:<words>` change it, `clip=tab:<0 to 3>` turns the tools, `clip=length:<seconds>` sets how much of
    /// the end of the scene it takes, and `clip=export` writes the file.
    static func clip(_ argument: String?) -> Bool {
        guard let argument else {
            guard let player = PlayerCoordinator.current else { return false }
            player.openClipStudio()
            return player.clipStudio != nil
        }
        guard let screen = PlayerCoordinator.current?.clipStudio?.screen ?? ClipMarkStudio.screen else { return false }
        let studio = screen.studio
        let parts = argument.split(separator: ":", maxSplits: 1).map(String.init)
        let value = parts.count > 1 ? parts[1] : ""
        switch parts[0] {
        case "close": screen.onClose?()
        case "play": screen.togglePlayback()
        case "earlier": studio.move(.earlier)
        case "sweep": sweep(screen, over: Double(value) ?? 4)
        case "look": studio.change { $0.look = ClipLook(rawValue: value) ?? .original }
        case "shape": studio.choose(ClipShape(rawValue: value) ?? .original)
        case "speed": studio.change { $0.speed = Double(value).flatMap(ClipSpeed.init(rawValue:)) ?? .normal }
        case "zoom": studio.change { $0.zooms.toggle() }
        case "fit": studio.toggleWhole()
        case "expand": screen.stage.expandButton.sendActions(for: .primaryActionTriggered)
        case "pinch": pinch(screen, over: Double(value) ?? 4)
        case "title": studio.change { $0.showsTitle.toggle() }
        case "subtitles": studio.change { $0.showsSubtitles.toggle() }
        case "words": studio.change { $0.words = value }
        case "tab": screen.debugShow(tab: Int(value) ?? 0)
        case "length":
            _ = studio.moveEnd(to: studio.trim.bounds.upperBound)
            _ = studio.moveStart(to: studio.trim.end - (Double(value) ?? 15))
            studio.settle()
        case "export":
            screen.finish { url in
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                MidgarLog.notice("Debug walk: clip of \(size / 1024) KB written, \(studio.trim.start) to \(studio.trim.end) s of the title", category: .lifecycle)
                keep(url)
            }
        default: return false
        }
        return true
    }

    /// Leaves the last clip beside the log, where one copy of `Library/Logs` brings it back to be looked at.
    private static func keep(_ url: URL) {
        let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs", isDirectory: true)
        let copy = logs.appendingPathComponent("walk-clip.mp4")
        try? FileManager.default.removeItem(at: copy)
        try? FileManager.default.copyItem(at: url, to: copy)
    }

    /// Draws the picture closer and lets it go again while it swings from side to side, as a hand placing it does.
    private static func pinch(_ screen: ClipStudioViewController, over seconds: Double) {
        PhoneFrameWatch.shared.report("until the pinch")
        Task {
            let studio = screen.studio
            let (start, started) = (studio.recipe.placement, ContinuousClock.now)
            var moves = 0
            while true {
                let along = (ContinuousClock.now - started) / .seconds(seconds)
                guard along < 1 else { break }
                let swing = sin(along * .pi * 4)
                _ = studio.grip(from: start, at: CGPoint(x: 0.5, y: 0.5), scale: 1 + sin(along * .pi), moved: CGSize(width: swing * 0.4, height: 0))
                moves += 1
                try? await Task.sleep(for: .milliseconds(8))
            }
            studio.letGo()
            MidgarLog.notice("Debug walk: \(moves) moves of the picture in \(seconds) s, \(studio.preview.drawn) frames drawn", category: .lifecycle)
            PhoneFrameWatch.shared.report("the pinch")
        }
    }

    /// Goes over the scene and back as a quick finger does, asking for another frame with every one the screen draws.
    private static func sweep(_ screen: ClipStudioViewController, over seconds: Double) {
        PhoneFrameWatch.shared.report("until the sweep")
        Task {
            let bounds = screen.studio.trim.bounds
            let started = ContinuousClock.now
            while true {
                let along = (ContinuousClock.now - started) / .seconds(seconds)
                guard along < 1 else { break }
                let place = along < 0.5 ? along * 2 : 2 - along * 2
                screen.studio.scrub(to: bounds.lowerBound + (bounds.upperBound - bounds.lowerBound) * place)
                screen.timeline.show(position: screen.studio.preview.position)
                try? await Task.sleep(for: .milliseconds(8))
            }
            screen.studio.settle()
            PhoneFrameWatch.shared.report("the sweep")
        }
    }
}
#endif
