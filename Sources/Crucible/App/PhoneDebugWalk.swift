#if DEBUG
import AVFoundation
import CrucibleCore
import CrucibleMedia
import CrucibleStats
import MidgarCore
import QuartzCore
import UIKit

/// Walks the app with no hand on it, for a real iPhone or iPad, where nothing can tap unless UI automation was switched on at the
/// device. `CRUCIBLE_WALK="3:whattowatch,5:ask=1,9:snapshot=taste,10:scroll,13:pro,15:snapshot=opened"` runs each step that many
/// seconds after the main screen appears. While it runs `PhoneFrameWatch` logs every frame the main thread kept the display waiting
/// for, and each `snapshot` writes the window to `Library/Logs/<name>.png` beside the log, so one `devicectl device copy from` of
/// `Library/Logs` brings back what the screen showed and how smoothly it got there.
///
/// The steps:
/// - `whattowatch` opens What to Watch from Home; `ask=<n>` asks its example n, `ask=<words>` those words (a comma ends a step).
/// - `search` puts the cursor in Search, `search=<words>` searches for them and `find` presses the button that has them worked out.
/// - `librarychannels` narrows the guide in front to the channels made from the library.
/// - `show=<rating key>` opens that show's page, `previouslyon` its recap sheet, and `write` has the recap written.
/// - `video=<rating key>` opens that film's or video's page, where a researched sports event carries its fight card.
/// - `unseal` reaches for the sealed part of the answer on screen, which opens the paywall.
/// - `paywall` opens the Crucible Pro sheet over whatever is in front, as the Crucible Pro row of You does.
/// - `pro` has Crucible Pro arrive for this launch, as after a purchase, so a sealed answer opens where it stands.
/// - `eye=off|evening|bedtime` switches Eye Comfort there; the frame watch reports the second after it. A walk on a
///   device in real use ends with `eye=off`.
/// - `light` and `dark` pin the appearance for this launch without touching the viewer's setting.
/// - `scroll` runs the front screen's list to its end and back, and `scroll=<0 to 1>` takes it that far down and stays.
/// - `flick` flings the front screen's list down and back to the top as a thumb does, three times, and `flick=<0 to 1>:<times>` sets
///   how far down and how many times; the frame watch reports each leg (`flick up 2`).
/// - `rush=<points a second>:<seconds>` runs the front screen's list down at that speed (up when negative), following it as pages
///   arrive, and logs the cards without a picture, the flashes, the jumps and the stops on the way.
/// - `clips` opens Clips from Home, `clipnext` moves to the next clip and `clipplay` plays the whole title from the clip's moment.
/// - `pack` opens Pack for a Trip from Downloads, `packfor=<hours>` chooses how long (3, 6, 12 or 24), `packgo` presses Pack and
///   `unpack` deletes every download, so a walk can pack again from empty.
/// - `tonight=<budget>` chooses Tonight I have on Home (`any`, `halfHour`, `hour`, `twoHours`), as a tap on its chip does; end a
///   walk on a device in real use with `tonight=any`, since the choice otherwise holds until five in the morning.
/// - `stage=<position>` holds Home's stage between its pages (`stage=1.5` is halfway from the second to the third) and logs how many
///   pictures it holds and how many of them show; whole numbers turn to that page.
/// - `destination=<identifier>` selects any tab or sidebar entry by its identifier (`crucibleServer`, `you.watchlist`), and
///   `crucibleserver` opens Crucible Server's page on top of You, as Settings does: the guided setup until this device is
///   paired. `companionsetup` opens the guided setup whatever is paired, `companionsetup=found` as it stands once the server
///   answered beside Plex and `companionsetup=paired` as it ends, with the question how it went.
/// - `sidebar` opens the phone's sidebar over Home as its button does and `sidebar=close` shuts it; `sidebar=peek` plays the
///   first-time peek whether or not it was seen and `sidebar=end` scrolls the open panel to its end; `sidebar=drag` pulls it
///   open over the tab in front (over Home where that tab's screen keeps the swipe) and `sidebar=push` pushes it shut the way
///   a finger would, for the frame watch to time; `sidebar=<identifier>` follows one of its rows (`you.watchlist`,
///   `library.2`, `crucibleServer`).
/// - `dismiss` closes whatever is presented, and `snapshot=<name>` writes the window.
/// - `settings` opens Settings on You (optionally `settings=playback`, `notifications` and so on to open that category),
///   and `serverDetail`, `about` and `profiles` open those pages.
/// - `statistics` opens Statistics (optionally `statistics=homeWeek`, `yearInReview`, `weeklyRecap`, `yearRecap` or
///   `tour` to arrive from that place), `journey` opens the guided path over it and `oneview` the shared One View sheet.
/// - `playlead` plays the title Home leads with, `join` joins the first group Home offers, `title=<rating key>` opens a film's, (`title=<rating key>:episode`) an
///   episode's or (`title=<rating key>:show`) a show's page and `play` presses Play on it, `upnext` plays what the show page in front would play, and `close` ends
///   the player. With the log's "ms after Play" lines these time a start; `CRUCIBLE_INSTANT=0` times it without Instant Start.
/// - `scrub=<from>-<to>:<seconds>` drags the player's scrubber between two places along it (0 to 1), as a finger would, and
///   `point=<place>` rests a pointer on it there.
/// - `picturefirst=on|off` switches Picture First for the player on screen (or the next one), `glide=<points>:<seconds>` slides
///   across its picture that far (negative goes back) and lets go, and `tapat=<0 to 1>` taps that far across the picture.
/// - `seek=<seconds>` goes to that moment of what plays, `subtitle=<n>` shows its nth subtitle (`off` for none), `sound=<n>` plays its
///   nth sound track, `window` starts Picture in Picture and `fill` has the picture fill the screen as a pinch does (`fill=off` fits it).
/// - `clicks=back|forward*<count>@<seconds apart>` skips that many times with Settings' distances, as Picture First's taps do, and logs
///   how long after the last one the picture ran where they lead. `CRUCIBLE_WALK_MUTE=1` keeps the player quiet meanwhile.
/// - `afterword=open|close` opens and closes the rating and the comments beside the picture of the player on screen.
/// - `clipmark` opens the clip editor at the newest moment marked on a TV.
/// - `clip` opens the clip editor over the player on screen, and `clip=<what>` works in it (`PhoneDebugWalk+Clip`).
/// - `makesubtitles` asks Crucible Server for the subtitles of what plays, as the menu does (`CRUCIBLE_SUBTITLES` stages the server).
/// - `artwork` opens Change Artwork for what Home leads with, `artwork=<rating key>` for that title. There `artworkplace=<n>` shows
///   its nth place, `artworkpicture=<n>` opens the nth picture full screen, and `artworkfile` fetches the file of the picture looked
///   at as saving does, logs its kind and size, and keeps nothing.
/// - `turn=landscape|portrait` turns the screen as a hand turning the phone would, where the screen in front allows it.
///
/// A step that cannot run where the walk stands says so in the log instead of doing something else.
///
/// A launch slowed for a recording (`MIDGAR_FILM_SLOW`, `MidgarFilmPace`) keeps the walk in the film's time: each step
/// waits that many times longer and the sidebar's drags take that many times longer, so the take played back at life speed
/// runs the walk as written.
@MainActor
enum PhoneDebugWalk {
    private struct Step {
        let delay: TimeInterval
        let action: String
        let argument: String?

        /// Reads `seconds:action` or `seconds:action=argument`.
        init?(_ text: Substring) {
            let parts = text.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, let delay = TimeInterval(parts[0].trimmingCharacters(in: .whitespaces)) else { return nil }
            let call = parts[1].split(separator: "=", maxSplits: 1)
            guard let action = call.first else { return nil }
            self.delay = delay
            self.action = action.trimmingCharacters(in: .whitespaces)
            self.argument = call.count == 2 ? String(call[1]) : nil
        }
    }

    private static var hasStarted = false

    /// `CRUCIBLE_WALK_MUTE=1` keeps a walk quiet, for a room where someone sleeps.
    static let isMuted = ProcessInfo.processInfo.environment["CRUCIBLE_WALK_MUTE"] != nil

    /// Starts the walk `CRUCIBLE_WALK` describes, once per launch, when the main screen is up.
    static func startIfRequested(on tabBar: TabBarController) {
        guard !hasStarted, let script = ProcessInfo.processInfo.environment["CRUCIBLE_WALK"] else { return }
        hasStarted = true
        PhoneFrameWatch.shared.start()
        for step in script.split(separator: ",").compactMap(Step.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + MidgarFilmPace.stretched(step.delay)) { [weak tabBar] in
                guard let tabBar else { return }
                let ran = run(step, on: tabBar)
                let name = step.argument.map { "\(step.action)=\($0)" } ?? step.action
                MidgarLog.notice("Debug walk: \(name)\(ran ? "" : " could not run here")", category: .lifecycle)
            }
        }
    }

    /// The screen a person would be looking at: the top of whatever is presented, else the top of the selected tab.
    private static func front(of tabBar: TabBarController) -> UIViewController {
        var top: UIViewController = tabBar
        while let presented = top.presentedViewController { top = presented }
        if top === tabBar { return tabBar.currentNavigation?.topViewController ?? tabBar }
        return (top as? UINavigationController)?.topViewController ?? top
    }

    private static func run(_ step: Step, on tabBar: TabBarController) -> Bool {
        let front = front(of: tabBar)
        switch step.action {
        case "tab":
            guard let name = step.argument, let tab = TabBarController.Tab(identifier: name) else { return false }
            tabBar.select(tab)
        case "destination":
            guard let identifier = step.argument else { return false }
            return tabBar.selectDestination(identifier)
        case "crucibleserver":
            guard tabBar.open(.you) != nil else { return false }
            tabBar.currentNavigation?.pushViewController(CompanionViewController.entry(), animated: true)
        case "companionsetup":
            guard tabBar.open(.you) != nil else { return false }
            let setup = CompanionSetupViewController()
            tabBar.currentNavigation?.pushViewController(setup, animated: false)
            if let state = step.argument { setup.debugShow(found: "arch", paired: state == "paired") }
        case "settings":
            guard tabBar.open(.you) != nil else { return false }
            tabBar.currentNavigation?.pushViewController(SettingsViewController(api: tabBar.api), animated: true)
            if let raw = step.argument, let category = SettingsCategory(rawValue: raw) {
                tabBar.currentNavigation?.pushViewController(SettingsCategoryViewController(api: tabBar.api, category: category), animated: false)
            }
        case "history":
            guard tabBar.open(.you) != nil else { return false }
            tabBar.currentNavigation?.pushViewController(ActivityHistoryViewController(api: tabBar.api), animated: true)
        case "serverDetail":
            guard tabBar.open(.you) != nil else { return false }
            tabBar.currentNavigation?.pushViewController(ServerDetailViewController(api: tabBar.api), animated: true)
        case "about":
            guard tabBar.open(.you) != nil else { return false }
            tabBar.currentNavigation?.pushViewController(AboutViewController(), animated: true)
        case "profiles":
            guard tabBar.open(.you) != nil else { return false }
            tabBar.currentNavigation?.pushViewController(ProfilesViewController(machineIdentifier: ServerBootstrap.savedMachineIdentifier ?? ""), animated: true)
        case "statistics":
            guard tabBar.open(.you) != nil else { return false }
            let entry = step.argument.flatMap(StatsEntryPoint.init(rawValue:)) ?? .statistics
            tabBar.currentNavigation?.pushViewController(StatisticsViewController(api: tabBar.api, entry: entry), animated: true)
        case "journey":
            guard let statistics = front as? StatisticsViewController else { return false }
            statistics.openPath()
        case "oneview":
            guard let statistics = front as? StatisticsViewController else { return false }
            statistics.openOneView()
        case "search":
            guard tabBar.open(.search) != nil, let search = tabBar.currentNavigation?.topViewController as? SearchViewController else { return false }
            if let words = step.argument { search.debugSearch(for: words) } else { search.activateSearchField() }
        case "librarychannels":
            return (front as? LiveTVViewController)?.debugShowLibraryChannels() ?? false
        case "find":
            guard let search = front as? SearchViewController else { return false }
            search.debugSearch(for: nil)
        case "whattowatch":
            tabBar.open(.home)
            tabBar.homeScreen?.openWhatToWatch()
            return tabBar.homeScreen != nil
        case "ask":
            guard let screen = front as? WhatToWatchViewController, let request = request(step.argument) else { return false }
            screen.ask(request)
        case "show":
            guard let key = step.argument, let navigation = tabBar.open(.home) else { return false }
            navigation.pushViewController(ShowDetailViewController(api: tabBar.api, showRatingKey: key), animated: true)
        case "video":
            guard let key = step.argument, let navigation = tabBar.open(.home) else { return false }
            navigation.pushViewController(MediaDetailViewController(api: tabBar.api, ratingKey: key, mediaType: "movie"), animated: true)
        case "previouslyon":
            guard let page = front as? ShowDetailViewController, let model = page.model else { return false }
            PreviouslyOnViewController.present(for: model, from: page)
        case "write":
            guard let sheet = front as? PreviouslyOnViewController else { return false }
            sheet.writeTheRecap()
        case "unseal":
            if let screen = front as? WhatToWatchViewController {
                screen.reachForTheSealedPicks()
            } else if let sheet = front as? PreviouslyOnViewController {
                sheet.reachForTheSealedRecap()
            } else {
                return false
            }
        case "paywall":
            PaywallPresenter.showOffer(from: front)
        case "pro":
            ProAccess.shared.apply(.pro(ProEntitlement(kind: .lifetime, productIdentifier: "debug.walk")))
        case "eye":
            let levels: [String: EyeComfort.Level] = ["off": .off, "evening": .evening, "bedtime": .bedtime]
            guard let level = levels[step.argument ?? "evening"] else { return false }
            PhoneFrameWatch.shared.report("until Eye Comfort")
            EyeComfort.set(level)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { PhoneFrameWatch.shared.report("Eye Comfort \(step.argument ?? "evening")") }
        case "light":
            tabBar.view.window?.overrideUserInterfaceStyle = .light
        case "dark":
            tabBar.view.window?.overrideUserInterfaceStyle = .dark
        case "playlead":
            guard tabBar.open(.home) != nil, let home = tabBar.homeScreen else { return false }
            home.playHighlightedTitle()
        case "join":
            guard let home = tabBar.homeScreen, let group = home.invitations.first else { return false }
            home.join(group.id)
        case "title":
            guard let parts = step.argument?.split(separator: ":"), let key = parts.first, let navigation = tabBar.open(.home) else { return false }
            let kind = parts.count > 1 ? String(parts[1]) : "movie"
            let page: UIViewController = kind == "show"
                ? ShowDetailViewController(api: tabBar.api, showRatingKey: String(key))
                : MediaDetailViewController(api: tabBar.api, ratingKey: String(key), mediaType: kind)
            navigation.pushViewController(page, animated: true)
        case "play":
            guard let page = front as? MediaDetailViewController else { return false }
            page.play()
        case "upnext":
            guard let page = front as? ShowDetailViewController, page.canPerform(.play) else { return false }
            page.perform(.play)
        case "scrub":
            return scrub(step.argument)
        case "point":
            guard let place = step.argument.flatMap(Double.init), let preview = PlayerCoordinator.current?.scrubPreview else { return false }
            return preview.debugPoint(at: place)
        case "makesubtitles":
            guard let player = PlayerCoordinator.current else { return false }
            SubtitleMaking.shared.start(ratingKey: player.request.ratingKey)
        case "close":
            guard let player = PlayerCoordinator.current else { return false }
            player.close()
        case "picturefirst":
            let on = step.argument != "off"
            guard let player = PlayerCoordinator.current else {
                PictureFirst.isEnabled = on
                return true
            }
            player.setPictureFirst(on)
        case "glide":
            let parts = (step.argument ?? "").split(separator: ":").compactMap { Double($0) }
            guard parts.count == 2, let surface = PlayerCoordinator.current?.surface else { return false }
            PhoneFrameWatch.shared.report("until the glide")
            Task {
                await surface.debugSlide(points: parts[0], over: parts[1])
                PhoneFrameWatch.shared.report("the glide")
            }
        case "seek":
            guard let session = PlayerCoordinator.current?.session, let place = step.argument.flatMap(Double.init) else { return false }
            session.seek(toAbsolute: place)
        case "subtitle", "sound":
            guard let session = PlayerCoordinator.current?.session else { return false }
            return session.debugChoose(step.action, step.argument.flatMap(Int.init))
        case "window":
            guard let player = PlayerCoordinator.current else { return false }
            if step.argument == "off" { player.floatingPicture?.close() } else { player.startPictureInPicture() }
        case "fill":
            guard let screen = PlayerCoordinator.current?.playerVC else { return false }
            screen.videoGravity = step.argument == "off" ? .resizeAspect : .resizeAspectFill
        case "clicks":
            guard let session = PlayerCoordinator.current?.session else { return false }
            return session.rehearseClicks(step.argument ?? "") { [weak session] in session?.skip($0) }
        case "afterword":
            guard let player = PlayerCoordinator.current else { return false }
            return step.argument == "close" ? player.closeAfterword() : player.openAfterword()
        case "clipmark":
            guard let clip = ClipMarks.shared.waiting.first, let home = tabBar.homeScreen else { return false }
            home.openClipMark(clip.id)
            return true
        case "clip":
            return clip(step.argument)
        case "tapat":
            guard let along = step.argument.flatMap(Double.init), let surface = PlayerCoordinator.current?.surface else { return false }
            surface.debugTap(along: along)
        case "artwork":
            guard let key = step.argument ?? tabBar.homeScreen?.leadingKey else { return false }
            openArtwork(of: key, on: tabBar)
        case "artworkplace":
            guard let screen = front as? ArtworkViewController else { return false }
            return screen.debugShow(place: step.argument.flatMap(Int.init) ?? 1)
        case "artworkpicture":
            guard let screen = front as? ArtworkViewController else { return false }
            return screen.debugOpen(picture: step.argument.flatMap(Int.init) ?? 1)
        case "artworkfile":
            guard let screen = views(UICollectionView.self, in: tabBar.view.window ?? tabBar.view).lazy.compactMap({ $0.delegate as? ArtworkViewController }).first else { return false }
            screen.debugMeasureOriginal()
        case "turn":
            guard let scene = front.view.window?.windowScene else { return false }
            let mask: UIInterfaceOrientationMask = step.argument == "portrait" ? .portrait : .landscapeRight
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { error in
                MidgarLog.notice("Debug walk: turn refused \(error.localizedDescription)", category: .lifecycle)
            }
        case "scroll":
            return scroll(front, to: step.argument.flatMap(Double.init))
        case "flick":
            guard let list = views(UIScrollView.self, in: front.view).max(by: { $0.bounds.height < $1.bounds.height }) else { return false }
            let parts = (step.argument ?? "0.7:3").split(separator: ":")
            PhoneDebugFlick.run(on: list, to: parts.first.flatMap { Double($0) } ?? 0.7, rounds: parts.last.flatMap { Int($0) } ?? 3)
        case "rush":
            let parts = (step.argument ?? "4000:10").split(separator: ":").compactMap { Double($0) }
            let grids = views(UIScrollView.self, in: front.view).compactMap { $0 as? UICollectionView }
            guard parts.count == 2, let list = grids.max(by: { $0.bounds.height < $1.bounds.height }) else { return false }
            PhoneDebugRush.run(on: list, speed: parts[0], for: parts[1])
        case "clips":
            guard tabBar.open(.home) != nil, let home = tabBar.homeScreen else { return false }
            home.openClips()
        case "clipnext":
            guard let clips = front as? ClipsViewController else { return false }
            clips.move(by: 1)
        case "clipplay":
            guard let clips = front as? ClipsViewController else { return false }
            clips.playFromHere()
        case "pack":
            guard let downloads = tabBar.open(.downloads)?.topViewController as? DownloadsViewController else { return false }
            downloads.openTripPack()
        case "packfor":
            guard let pack = front as? TripPackViewController, let length = step.argument.flatMap(Int.init).flatMap(TripPack.Length.init) else { return false }
            pack.debugChoose(length)
        case "packgo":
            guard let pack = front as? TripPackViewController else { return false }
            pack.debugPack()
        case "download":
            return download(step.argument, on: tabBar)
        case "unpack":
            DownloadManager.shared.deleteAll()
        case "tonight":
            guard let budget = step.argument.flatMap(TonightBudget.init(rawValue:)) else { return false }
            TonightBudgetStore.set(budget)
        case "stage":
            return holdStage(at: step.argument.flatMap(Double.init), on: tabBar)
        case "sidebar":
            return sidebar(step.argument, on: tabBar)
        case "dismiss":
            return dismissTheTop(over: tabBar)
        case "snapshot":
            return snapshot(step.argument ?? "walk", of: tabBar)
        default:
            return false
        }
        return true
    }

    /// Scrubs the player on screen from one place along its scrubber to another: `scrub=0.1-0.9:4` goes from a tenth of the
    /// way to nine tenths over four seconds, pausing and seeking the player to where the scrubber is the way the system
    /// player does under a finger (one seek at a time, each to the newest place) and playing on afterwards.
    /// `scrub=0.1-0.9:4:dry` moves the scrubber and its preview alone, which tells the preview's cost from the player's.
    /// The frame watch reports the stretch before the scrub and the scrub itself.
    private static func scrub(_ argument: String?) -> Bool {
        let parts = (argument ?? "").split(separator: ":")
        let ends = (parts.first ?? "").split(separator: "-").compactMap { Double($0) }
        guard ends.count == 2, let coordinator = PlayerCoordinator.current, let preview = coordinator.scrubPreview,
              let player = coordinator.session.player, let length = player.currentItem?.duration.seconds, length.isFinite else { return false }
        let seconds = parts.count > 1 ? TimeInterval(parts[1]) ?? 3 : 3
        let seeks = !(parts.count > 2 && parts[2] == "dry")
        let wasPlaying = player.rate > 0
        let chase = SeekChase(player: player, length: length)
        PhoneFrameWatch.shared.report("until the scrub")
        let began = preview.debugScrub(from: ends[0], to: ends[1], over: seconds) { place in
            if seeks { chase.go(to: place) }
        }
        guard began else { return false }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 0.05) {
            if seeks, wasPlaying { player.play() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 0.5) {
            PhoneFrameWatch.shared.report("the scrub\(seeks ? ", \(chase.seeks) seeks" : ", no seeks")")
        }
        return true
    }

    /// Seeks a paused player to the newest place asked, one seek at a time, as a scrubber does.
    @MainActor
    private final class SeekChase {
        private let player: AVPlayer
        private let length: Double
        private var wanted: Double?
        private var isSeeking = false
        private(set) var seeks = 0

        init(player: AVPlayer, length: Double) {
            self.player = player
            self.length = length
        }

        func go(to place: Double) {
            wanted = place
            guard !isSeeking else { return }
            player.pause()
            next()
        }

        private func next() {
            guard let place = wanted else { return }
            wanted = nil
            isSeeking = true
            seeks += 1
            player.seek(to: CMTime(seconds: place * length, preferredTimescale: 600)) { @Sendable [weak self] _ in
                Task { @MainActor in
                    self?.isSeeking = false
                    self?.next()
                }
            }
        }
    }

    private static func openArtwork(of key: String, on tabBar: TabBarController) {
        Task {
            guard let item = try? await tabBar.api.requestContainer(.metadata(ratingKey: key)).Metadata?.first,
                  let open = ArtworkMenu.elements(for: item, api: tabBar.api, host: front(of: tabBar), onChange: {}).first as? UIAction else {
                return MidgarLog.notice("Debug walk: no artwork to change", category: .lifecycle)
            }
            open.performWithSender(nil, target: nil)
        }
    }

    private static func sidebar(_ argument: String?, on tabBar: TabBarController) -> Bool {
        let sidebar = tabBar.homeSidebar
        switch argument {
        case nil:
            guard tabBar.open(.home) != nil else { return false }
            sidebar.open()
            return sidebar.headsOpen
        case "close":
            guard sidebar.headsOpen else { return false }
            sidebar.close()
            return true
        case "drag":
            return sidebar.debugDrag(open: true, over: 0.3) || (tabBar.open(.home) != nil && sidebar.debugDrag(open: true, over: 0.3))
        case "push":
            return sidebar.debugDrag(open: false, over: 0.25)
        case "peek":
            guard tabBar.open(.home) != nil else { return false }
            return sidebar.debugPeek()
        case "end":
            return sidebar.debugScrollToEnd()
        case let identifier?:
            return sidebar.debugFollow(identifier)
        }
    }

    /// Closes only what was presented last, so a paywall over a sheet leaves the sheet up.
    private static func dismissTheTop(over tabBar: TabBarController) -> Bool {
        guard var top = tabBar.presentedViewController else { return false }
        while let presented = top.presentedViewController { top = presented }
        top.dismiss(animated: true)
        return true
    }

    private static func holdStage(at position: Double?, on tabBar: TabBarController) -> Bool {
        guard let position, let home = tabBar.homeScreen, let stage = views(HomeStageView.self, in: home.view).first,
              let pager = views(UIScrollView.self, in: stage).first else { return false }
        pager.contentOffset.x = position * pager.bounds.width
        let pictures = views(UIImageView.self, in: home.stageBackdrop)
        let showing = pictures.filter { !$0.isHidden && $0.alpha > 0 }
        MidgarLog.notice("Stage at \(position): \(pictures.count) pictures, \(showing.count) showing", category: .lifecycle)
        return true
    }

    private static func views<Kind: UIView>(_ kind: Kind.Type, in view: UIView) -> [Kind] {
        view.subviews.flatMap { subview in
            [subview as? Kind].compactMap { $0 } + views(kind, in: subview)
        }
    }

    /// The words to ask: the example a number names, else the words themselves.
    private static func request(_ argument: String?) -> String? {
        guard let argument, !argument.isEmpty else { return nil }
        guard let place = Int(argument) else { return argument }
        return WatchCopy.examples.indices.contains(place) ? WatchCopy.examples[place] : nil
    }

    /// Runs the largest list on `screen` to its end and back, the way the scroll view animates a jump, so every row on the way
    /// is built at speed.
    private static func scroll(_ screen: UIViewController, to place: Double?) -> Bool {
        guard let list = views(UIScrollView.self, in: screen.view).max(by: { $0.bounds.height < $1.bounds.height }) else { return false }
        let top = CGPoint(x: list.contentOffset.x, y: -list.adjustedContentInset.top)
        let end = CGPoint(x: top.x, y: max(top.y, list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom))
        if let place {
            list.setContentOffset(CGPoint(x: top.x, y: top.y + (end.y - top.y) * min(max(place, 0), 1)), animated: true)
            return true
        }
        list.setContentOffset(end, animated: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { list.setContentOffset(top, animated: true) }
        return true
    }

    /// Writes the window as it stands to `Library/Logs/<name>.png`. The frame watch reports first and leaves the drawing out
    /// of the next stretch, so it is not held against the app.
    private static func snapshot(_ name: String, of tabBar: TabBarController) -> Bool {
        guard let window = PlayerCoordinator.current?.playerVC?.view.window ?? front(of: tabBar).view.window ?? tabBar.view.window else { return false }
        PhoneFrameWatch.shared.report("until \(name)")
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
        let file = CrucibleLog.directory.appendingPathComponent("\(name).png")
        defer { PhoneFrameWatch.shared.disregardWhatJustRan() }
        do {
            try image.pngData()?.write(to: file, options: .atomic)
            return true
        } catch {
            MidgarLog.error("Debug walk: the snapshot \(name) was not written: \(error)", category: .lifecycle)
            return false
        }
    }
}

/// Says how long the main thread kept the display waiting while a debug walk runs. A display link notes every frame that came
/// later than the one before it should have let it, logs each wait of 50 ms or more as it happens, and `report` logs the worst
/// wait and the late frames of the stretch since the last report.
@MainActor
final class PhoneFrameWatch: NSObject {
    static let shared = PhoneFrameWatch()

    private static let noticeable: CFTimeInterval = 0.05
    private static let lateBy = 1.5

    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var worst: CFTimeInterval = 0
    private var frames = 0
    private var late = 0
    private var longWaits = 0
    private var disregarded = 0

    func start() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = MidgarFrameRate.follow.range()
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Logs the stretch that just ended and begins the next.
    func report(_ stretch: String) {
        guard link != nil else { return }
        let summary = "\(frames) frames, worst wait \(Self.milliseconds(worst)) ms, \(late) late, \(longWaits) of 50 ms or more"
        MidgarLog.notice("Frame watch, \(stretch): \(summary)", category: .lifecycle)
        worst = 0
        frames = 0
        late = 0
        longWaits = 0
    }

    /// Leaves out the wait that work the walk itself just did on the main thread, drawing a snapshot, is about to show
    /// up as. The first frame after such work can still carry the time it was due at, so the two that follow are not counted.
    func disregardWhatJustRan() {
        disregarded = 2
    }

    private static func milliseconds(_ time: CFTimeInterval) -> Int {
        Int((time * 1000).rounded())
    }

    @objc private func tick(_ link: CADisplayLink) {
        defer { last = link.timestamp }
        guard last > 0 else { return }
        guard disregarded == 0 else {
            disregarded -= 1
            return
        }
        let wait = link.timestamp - last
        frames += 1
        worst = max(worst, wait)
        if wait > (link.targetTimestamp - link.timestamp) * Self.lateBy { late += 1 }
        guard wait >= Self.noticeable else { return }
        longWaits += 1
        MidgarLog.notice("Frame wait \(Self.milliseconds(wait)) ms", category: .lifecycle)
    }
}
#endif
