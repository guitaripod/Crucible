#if DEBUG
import CrucibleCore
import MidgarCore
import UIKit

/// Presses the remote on a real Apple TV with no hand on it, where nothing else can: `CRUCIBLE_WALK="8:land,12:select,20:close"`
/// runs each step that many seconds after the main screen appears. `land` has focus come to rest on the first Continue
/// Watching card, `select` clicks that card, and `close` ends the player. With the log's "ms after Play" lines these time a
/// start; `CRUCIBLE_INSTANT=0` times it without Instant Start. `play=<rating key>` plays that title from its start, or from
/// where `play=<rating key>@<seconds>` says, `picturefirst=on|off` switches Picture First for the player on screen (or the next
/// one), `glide=<points>:<seconds>` swipes across the clickpad that far (negative goes back) and lifts, and
/// `press=select|playpause|menu|up|down|left|right` presses the remote for it. `afterword=open|close` opens and closes the rating
/// and the comments beside the picture. `shrink` puts the player in the corner, `grow` brings it back, and `next` goes on to the
/// episode Up Next holds; `corner=<0|1|2>` sets when that happens by itself (`CornerPlayback`).
/// `clicks=back|forward*<count>@<seconds apart>` clicks a side that many times and logs where the playhead stood once the picture
/// ran on, where the clicks should have put it, and how long after the last one that was. A step that cannot run where the walk stands says so in the log.
@MainActor
enum TVDebugWalk {
    /// `CRUCIBLE_WALK_MUTE=1` keeps a walk quiet, for a television in a room where someone sleeps.
    static let isMuted = ProcessInfo.processInfo.environment["CRUCIBLE_WALK_MUTE"] != nil

    static func startIfRequested(on tabBar: TVRootTabBarController) {
        guard let script = ProcessInfo.processInfo.environment["CRUCIBLE_WALK"] else { return }
        for step in script.split(separator: ",") {
            let parts = step.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, let delay = TimeInterval(parts[0].trimmingCharacters(in: .whitespaces)) else { continue }
            let action = parts[1].trimmingCharacters(in: .whitespaces)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak tabBar] in
                guard let tabBar else { return }
                let ran = run(action, on: tabBar)
                MidgarLog.notice("Debug walk: \(action)\(ran ? "" : " could not run here")", category: .lifecycle)
            }
        }
    }

    private static func home(of tabBar: TVRootTabBarController) -> TVHomeViewController? {
        tabBar.showHome().viewControllers.lazy.compactMap { $0 as? TVHomeViewController }.first
    }

    private static func run(_ action: String, on tabBar: TVRootTabBarController) -> Bool {
        switch action {
        case "land":
            guard let home = home(of: tabBar) else { return false }
            return home.landOnFirstCard()
        case "select":
            guard let home = home(of: tabBar) else { return false }
            return home.selectFirstCard()
        case "shrink":
            return TVPlayerCoordinator.current?.shrinkToCorner() ?? false
        case "grow":
            guard let player = TVPlayerCoordinator.current else { return false }
            return TVPlayerCoordinator.continuing(player.request.resuming(at: 1)) == nil
        case "next":
            guard let player = TVPlayerCoordinator.current, let offer = player.upNextOffer else { return false }
            player.advance(to: offer)
            return true
        case "close":
            Task { await TVPlayerCoordinator.endActive() }
            return true
        default:
            return runPictureFirst(action, on: tabBar)
        }
    }

    private static func runPictureFirst(_ action: String, on tabBar: TVRootTabBarController) -> Bool {
        let call = action.split(separator: "=", maxSplits: 1).map(String.init)
        guard call.count == 2 else { return false }
        let argument = call[1]
        switch call[0] {
        case "play":
            let env = tabBar.environment
            let title = argument.split(separator: "@").map(String.init)
            Task { @MainActor [weak tabBar] in
                guard let key = title.first, let item = try? await env.api.requestContainer(.metadata(ratingKey: key)).Metadata?.first, let tabBar else { return }
                TVScreens.playTitle(env, item: item, resumeSeconds: title.dropFirst().first.flatMap { Double($0) } ?? 0, from: tabBar)
            }
            return true
        case "clicks":
            return click(argument)
        case "corner":
            guard let when = Int(argument).flatMap(CornerPlayback.init(rawValue:)) else { return false }
            Preferences.cornerPlayback = when
            return true
        case "picturefirst":
            guard let player = TVPlayerCoordinator.current else {
                PictureFirst.isEnabled = argument != "off"
                return true
            }
            player.setPictureFirst(argument != "off")
            return true
        case "glide":
            let parts = argument.split(separator: ":").compactMap { Double($0) }
            guard parts.count == 2, let pictureFirst = TVPlayerCoordinator.current?.pictureFirst else { return false }
            Task { await pictureFirst.debugGlide(points: parts[0], over: parts[1]) }
            return true
        case "afterword":
            guard let player = TVPlayerCoordinator.current else { return false }
            guard argument != "close" else {
                player.closeAfterword()
                return true
            }
            return player.openAfterword()
        case "press":
            return TVPlayerCoordinator.current?.pictureFirst?.debugPress(argument) ?? false
        default:
            return false
        }
    }

    private static func click(_ argument: String) -> Bool {
        let parts = argument.split(whereSeparator: { "*@".contains($0) }).map(String.init)
        guard parts.count == 3, let count = Int(parts[1]), let gap = Double(parts[2]), let player = TVPlayerCoordinator.current,
              let start = player.session?.absolutePosition else { return false }
        let forward = parts[0] == "forward"
        let step = Double(forward ? Preferences.skipForwardSeconds : -Preferences.skipBackSeconds)
        Task { @MainActor in
            for index in 0..<count {
                if index > 0 { try? await Task.sleep(for: .seconds(gap)) }
                if forward { player.skipToNextItem(for: player.playerVC) } else { player.skipToPreviousItem(for: player.playerVC) }
            }
            await logLanding(of: player, expected: start + step * Double(count), clicks: count)
        }
        return true
    }

    /// Waits for the picture to run where the clicks put it: the old place may play on until the server has the new one. Reads the
    /// player's clock as the item's, which it is on a Plex server and for a file played as it is.
    private static func logLanding(of player: TVPlayerCoordinator, expected: Double, clicks: Int) async {
        let began = ContinuousClock.now
        var last = -1.0
        var moving = 0
        while began.duration(to: .now) < .seconds(8), moving < 4 {
            try? await Task.sleep(for: .milliseconds(10))
            let now = player.playerVC.player?.currentTime().seconds ?? -1
            let runs = player.playerVC.player?.timeControlStatus == .playing && now > last && now - last < 0.1
            let settled = runs && abs(now - expected) < 3
            moving = settled ? moving + 1 : 0
            last = now
        }
        let waited = began.duration(to: .now)
        MidgarLog.notice("Clicks clicks=\(clicks) expected=\(Int(expected)) landed=\(Int(player.session?.absolutePosition ?? -1)) after=\(waited)", category: .playback)
        try? await Task.sleep(for: .seconds(1.5))
        MidgarLog.notice("Clicks a moment later at=\(Int(player.session?.absolutePosition ?? -1)) clock=\(Int(player.playerVC.player?.currentTime().seconds ?? -1))", category: .playback)
    }
}
#endif
