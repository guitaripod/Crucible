#if DEBUG
import CrucibleCore
import CrucibleMedia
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
/// ran on, where the clicks should have put it, and how long after the last one that was. `subtitle=<stream id>|off` picks a
/// subtitle, which the server remembers for the title, and `makesubtitles` asks Crucible Server for them as the menu does
/// (`CRUCIBLE_SUBTITLES` stages the server). `track=<n>|off` picks the title's nth subtitle, `sound=<n>` its nth sound track and
/// `seek=<seconds>` goes to that moment. `markclip` marks the moment on screen for a clip.
/// `showpage` and `person=<n>` go from the player to the show's page and the nth person's, and `episode=<n>` picks the nth episode of the season. `artwork=<rating key>` opens Change Artwork for that title, `artworkplace=<n>` shows
/// its nth place and `artworkpicture=<n>` opens the nth picture there. A step that cannot run where the walk stands says so in the log.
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
        case "makesubtitles":
            guard let player = TVPlayerCoordinator.current else { return false }
            SubtitleMaking.shared.start(ratingKey: player.request.ratingKey)
            return true
        case "markclip":
            guard let player = TVPlayerCoordinator.current else { return false }
            player.markForClip()
            return true
        case "showpage":
            return TVPlayerCoordinator.current?.debugOpenShow() ?? false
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
        case "artwork":
            let env = tabBar.environment
            Task { @MainActor [weak tabBar] in
                guard let item = try? await env.api.requestContainer(.metadata(ratingKey: argument)).Metadata?.first, let tabBar,
                      let chooser = ArtworkChooser(item: item, api: env.api) else { return }
                TVNavigation.push(TVArtworkViewController(chooser: chooser, heading: item.visibleTitle) {}, from: TVNavigation.visibleScreen(under: tabBar))
            }
            return true
        case "artworkplace":
            return Int(argument).flatMap { artwork(on: tabBar)?.debugShow(place: $0) } ?? false
        case "artworkpicture":
            return Int(argument).flatMap { artwork(on: tabBar)?.debugOpen($0) } ?? false
        case "seek":
            guard let session = TVPlayerCoordinator.current?.session, let place = Double(argument) else { return false }
            session.seek(toAbsolute: place)
            return true
        case "track":
            return TVPlayerCoordinator.current?.session?.debugChoose("subtitle", Int(argument)) ?? false
        case "sound":
            return TVPlayerCoordinator.current?.session?.debugChoose("sound", Int(argument)) ?? false
        case "person":
            guard let player = TVPlayerCoordinator.current, let index = Int(argument) else { return false }
            player.panels.people.onPick("cast.\(index)")
            return true
        case "episode":
            return Int(argument).flatMap { TVPlayerCoordinator.current?.debugPickEpisode($0) } ?? false
        case "clicks":
            return click(argument)
        case "subtitle":
            guard let session = TVPlayerCoordinator.current?.session else { return false }
            Task { try? await session.selectStreams(subtitleId: Int(argument), audioStreamId: session.selectedAudioStreamId) }
            return true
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

    private static func artwork(on tabBar: TVRootTabBarController) -> TVArtworkViewController? {
        TVNavigation.visibleScreen(under: tabBar) as? TVArtworkViewController
    }

    private static func click(_ argument: String) -> Bool {
        guard let player = TVPlayerCoordinator.current, let session = player.session else { return false }
        return session.rehearseClicks(argument) { direction in
            if direction == .forward { player.skipToNextItem(for: player.playerVC) } else { player.skipToPreviousItem(for: player.playerVC) }
        }
    }
}
#endif
