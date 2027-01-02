import AVKit
import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import MidgarCore
import UIKit

/// Plays one item, or a run of episodes, in the system `AVPlayerViewController` on top of a
/// `PlaybackSession`. The engine owns the stream, the resume rule, the timeline and the skip and
/// Up Next decisions; this class owns presentation: the pre-roll, the info panel, Skip Intro and
/// Skip Credits as contextual actions, Up Next as a content proposal, the track menus and the
/// error alerts. One playback is on screen at a time and the coordinator keeps itself alive until
/// it has torn that playback down.
@MainActor
final class TVPlayerCoordinator: NSObject, @preconcurrency AVPlayerViewControllerDelegate {
    static private(set) var active: TVPlayerCoordinator?

    #if DEBUG
    /// The playback on screen, for a debug walk.
    static var current: TVPlayerCoordinator? { active }
    #endif

    /// How long after the end of an item the system's Up Next card may still come before the engine's
    /// own answer (play the next episode, or close) takes over; a slow Apple TV can need more than a second.
    static let upNextCardGrace: Duration = .seconds(3)

    /// How long the pre-roll waits for the stream to load before the player shows its own buffering.
    private static let revealTimeout: Duration = .seconds(10)

    /// How long a side of the clickpad set to a hold action has to be held before the action runs; a shorter press is a click.
    static let holdDuration: TimeInterval = 0.6

    /// Plays `asked`. `openPage` opens a page asked for in the player on the screen the player was started from.
    static func start(
        api: APIClient,
        request asked: PlaybackRequest,
        from presenter: UIViewController,
        openPage: TVPlayerPage.Opener? = nil
    ) {
        if !asked.isExtra { ProAccess.shared.notePlay() }
        guard let request = continuing(asked) else { return }
        TVLiveTVPlayer.endActive()
        if let previous = active {
            guard !previous.isStarting(request) else {
                MidgarLog.notice("Play ignored: ratingKey=\(request.ratingKey) is already starting", category: .playback)
                return
            }
            Task { await previous.finish(animated: false) }
        }
        let coordinator = TVPlayerCoordinator(api: api, request: request, openPage: openPage)
        active = coordinator
        coordinator.present(from: presenter)
    }

    /// Called on the main actor when a playback has been taken off screen, with whether the viewer finished at least one item
    /// in it. The app uses it to pick its moment for a Crucible Pro note.
    static var onEnded: (@MainActor (_ finishedAnItem: Bool) -> Void)?

    /// Ends the playback on screen, if any, and waits until it is off screen, for a caller that is about to show something
    /// else. `waitingForStop` also waits, for as long as `stopGrace`, until the server has heard of the end, for one that is
    /// about to leave the server.
    static func endActive(waitingForStop: Bool = false) async {
        guard let active else { return }
        await active.finish(animated: false)
        if waitingForStop, let stop = active.stopTask { await active.waitForStop(stop) }
    }

    /// The longest anything waits for a server that is slow to take the end of a playback.
    private static let stopGrace: Duration = .seconds(3)

    let api: APIClient
    var request: PlaybackRequest
    var session: PlaybackSession?
    let playerVC = AVPlayerViewController()
    var preroll: TVPlayerPrerollViewController?
    weak var rootPresenter: UIViewController?
    /// The screen the viewer pressed Play on, which gets to move on before the player leaves it (`TVPlaybackOrigin`).
    weak var origin: UIViewController?
    /// Whether the picture is over the whole screen or in the system's window in a corner (Picture in Picture).
    var window = TVPictureWindow.fullScreen {
        didSet { session?.pictureLeft(isInCorner) }
    }
    /// Draws the subtitles of a file this Apple TV opens itself.
    private var subtitles: DrawnSubtitleView?
    var rateChange = TVRateChange()
    /// Until when a pause is the system's, on the way out of the app with the picture in the corner.
    var playsThroughUntil: ContinuousClock.Instant?
    /// The picture shrank because the app stopped being active, and the viewer has not been seen to leave yet.
    var shrankOnLeaving = false
    /// What started Picture in Picture, when it was Crucible and not the player's own button.
    var pictureController: AVPictureInPictureController?
    var pictureTask: Task<Void, Never>?
    var eventsTask: Task<Void, Never>?
    var prepareTask: Task<Void, Never>?
    var metadataTask: Task<Void, Never>?
    var revealTask: Task<Void, Never>?
    var upNextTask: Task<Void, Never>?
    var stopTask: Task<Void, Never>?
    var lifecycleObservers: [any NSObjectProtocol] = []
    private var eyeComfortWatch: EyeComfortWatch?
    private var togetherWatch: TogetherWatch?
    var infoItems: [AVMetadataItem] = []
    /// The server's full record of the title, read when playback starts: the info panel's section on what the title is.
    var titleDetail: PlexMetadata?
    var upNextOffer: UpNextOffer?
    var upNextPreview: UIImage?
    var upNextCard: TVUpNextViewController?
    var shownMarker: SkipMarker?
    /// What a press does to the playback now: skip this stretch, or undo a skip that ran on its own.
    var playbackOffer: TVPlayerOffer?
    /// The rating and the comments of what is playing, kept while the title plays so they are there when they open again.
    var afterword: Afterword?
    var afterwordScreen: TVAfterwordViewController?
    var creditsWatch = CreditsWatch()
    /// What the title's end asked for while the afterword was open, answered once it closes.
    var heldEnd: (@MainActor () -> Void)?
    var isFinishing = false
    var finishedAnItem = false
    var isAdvancing = false
    var isShowingAlert = false
    var isRevealing = false
    /// The session's player is attached and the pre-roll waits for its item to load.
    var isAwaitingReveal = false
    var chapterTask: Task<Void, Never>?
    var sleepMenuTask: Task<Void, Never>?
    /// The chapter pictures of the item playing, by thumbnail path, kept across the streams a restart or a track change makes.
    var chapterArtwork: [String: Data] = [:]
    var isUpNextCardVisible = false
    var unattendedEpisodes = 0
    /// A timed sleep timer that outlives one session, so it keeps counting into the next episode.
    var carriedSleepTimer: SleepTimer?
    /// The sleep timer ended this playback, so nobody is in front of the screen it closes to.
    var endedBySleepTimer = false
    var viewerActedThisEpisode = true
    #if DEBUG
    var didSimulateSleep = false
    var didPresetSleepTimer = false
    #endif
    var pendingFailure: (message: String, retry: @MainActor () -> Void)?
    var postPlayTask: Task<Void, Never>?
    var postPlay: TVPostPlayViewController?
    /// Runs once the player is off screen, before anything else speaks up: opening a show picked at the end.
    var afterDismiss: (@MainActor () -> Void)?
    let openPage: TVPlayerPage.Opener?
    /// The press-and-hold recognizers for the sides of the clickpad set to a hold action.
    var holdRecognizers: [UIGestureRecognizer] = []
    var jumpIndicator: TVPlayerJumpIndicator?
    var skipRun = SkipRun()
    /// The server's stills of the title, for a jump whose picture is late (`TVPlayerCoordinator+JumpPreview`).
    var jumpStills: (any ServerStills)?
    var jumpPreviewTask: Task<Void, Never>?
    var pictureFirst: TVPictureFirst?
    /// The tabs beside the system's Info under the scrubber.
    let panels = TVPlayerPanels()
    /// The Info tab's own buttons as the system words them.
    private(set) lazy var systemInfoActions: [UIAction] = playerVC.infoViewActions
    /// The page to open once the picture has shrunk into the corner out of its way.
    var pageUnderCorner: TVPlayerPage?
    var subtitleWatch: SubtitleMakingWatch?
    var subtitleCard: SubtitleMakingCard?
    /// The step the Subtitles menu names, so it is rebuilt when that changes and not for every percent.
    var subtitleMenuStep: SubtitleStep.Stage?

    private init(api: APIClient, request: PlaybackRequest, openPage: TVPlayerPage.Opener?) {
        self.api = api
        self.request = request
        self.openPage = openPage
        super.init()
    }

    private func present(from presenter: UIViewController) {
        origin = presenter
        configurePlayerController()
        observeLifecycle()
        #if DEBUG
        presetUnattendedRunForUITests()
        #endif
        var top = presenter
        while let presented = top.presentedViewController { top = presented }
        rootPresenter = top
        startSession()
    }

    private func configurePlayerController() {
        playerVC.delegate = self
        playerVC.modalPresentationStyle = .fullScreen
        playerVC.modalTransitionStyle = .crossDissolve
        playerVC.appliesPreferredDisplayCriteriaAutomatically = true
        playerVC.allowsPictureInPicturePlayback = true
        playerVC.view.accessibilityIdentifier = "player.view"
        subtitles = DrawnSubtitleView.install(in: playerVC)
        hideSystemSubtitleMenu()
        configureSkipping()
        installHoldGestures()
    }

    /// Whether this coordinator is still bringing up `other`'s item behind its pre-roll: a second press of Play that lands while
    /// the first pre-roll is still fading in starts nothing new, instead of stacking a second playback under the first.
    private func isStarting(_ other: PlaybackRequest) -> Bool {
        !isFinishing && !isInCorner && request.ratingKey == other.ratingKey && playerVC.presentingViewController == nil
    }

    /// The app's own Subtitles menu lists every subtitle the server has, the file's own tracks included, and shows or hides the
    /// one travelling with the stream; the system's menu only knows the tracks in the stream, so a second Subtitles button would
    /// offer less and disagree with the first. The track stays a real subtitle track, so it renders in the viewer's caption style.
    private func hideSystemSubtitleMenu() {
        playerVC.allowedSubtitleOptionLanguages = []
    }

    /// Starts a fresh session for `request` behind the pre-roll.
    func startSession() {
        MidgarLog.notice("Play requested ratingKey=\(request.ratingKey) type=\(request.mediaType) resumeSecs=\(Int(request.resumePosition))", category: .playback)
        isAdvancing = false
        let session = PlaybackWarmUp.shared.take(api: api, request: request) ?? PlaybackSession(api: api, request: request, listensTo: .orders)
        session.askedAt = .now
        session.configureItem = { [weak self] item in self?.configure(item: item) }
        session.adoptSleepTimer(carriedSleepTimer)
        #if DEBUG
        presetSleepTimerForUITests(on: session)
        #endif
        session.drawSubtitles = { [weak self] in self?.subtitles?.draw($0) }
        session.pictureLeft(isInCorner)
        self.session = session
        let picturesAtOnce = session.isLoaded && playerVC.presentingViewController == nil
        if preroll?.presentingViewController == nil, !picturesAtOnce { showPreroll() }
        loadInfo()
        prepareTask = Task { [weak self] in
            do {
                #if DEBUG
                try await self?.prepareForUITests()
                #endif
                _ = try await session.prepare()
            } catch {
                guard !Task.isCancelled else { return }
                self?.presentFailure(error.localizedDescription, retry: { self?.startSession() })
                return
            }
            self?.attach(session)
        }
    }

    #if DEBUG
    private static var failedResolves: Set<String> = []

    /// UI tests keep the pre-roll up by naming a number of seconds in `CRUCIBLE_PLAYER_HOLD`, and make
    /// the first resolve of the item named by `CRUCIBLE_PLAYER_FAIL_RESOLVE_ONCE` fail, so Retry runs
    /// the same path as after a real server error without racing the app's other metadata requests.
    private func prepareForUITests() async throws {
        let environment = ProcessInfo.processInfo.environment
        if let text = environment["CRUCIBLE_PLAYER_HOLD"], let seconds = Double(text) {
            try? await Task.sleep(for: .seconds(seconds))
        }
        let key = request.ratingKey
        guard environment["CRUCIBLE_PLAYER_FAIL_RESOLVE_ONCE"] == key, Self.failedResolves.insert(key).inserted else { return }
        throw URLError(.cannotConnectToHost)
    }
    #endif

    /// Puts the pre-roll on screen: over the presenting screen for the first start, over the
    /// player when the next episode or a retry starts inside an open player.
    /// A picture in the corner keeps its last frame until the next one is there instead.
    private func showPreroll() {
        guard !isInCorner else { return }
        let headline = TVPlayerMetadata.headline(for: request.metadata)
        let preroll = TVPlayerPrerollViewController(
            title: headline.title,
            subtitle: headline.subtitle,
            posterPath: request.metadata?.posterPath
        )
        preroll.onClose = { [weak self] in
            Task { await self?.finish(animated: true) }
        }
        self.preroll = preroll
        if playerVC.presentingViewController != nil {
            topmost(from: playerVC).present(preroll, animated: TVMotion.animationsEnabled)
        } else if let rootPresenter {
            rootPresenter.present(preroll, animated: true)
        }
    }

    /// A stream that failed before the player was revealed and that the session replaced (a direct-play file retried through
    /// the transcoder) reveals the player on its replacement instead of leaving the pre-roll up over it.
    func revealOnReplacement(_ item: AVPlayerItem) {
        guard isAwaitingReveal, preroll != nil, let session else { return }
        revealWhenLoaded(session, item: item)
    }

    private func playerRevealed() {
        isRevealing = false
        prepareToLeave()
        MidgarSignals.noteScreen("player", feature: true)
        guard let pending = pendingFailure else { return }
        pendingFailure = nil
        presentFailure(pending.message, retry: pending.retry)
    }

    func topmost(from controller: UIViewController) -> UIViewController {
        var top = controller
        while let presented = top.presentedViewController { top = presented }
        return top
    }

    /// Dissolves from the pre-roll into the player: the first time the player is presented over the
    /// pre-roll, which then goes clear underneath it, so closing the player later dissolves straight
    /// to the screen it was started from instead of through the poster and spinner; afterwards the
    /// pre-roll just fades away over the open player. There is never a moment with neither on screen.
    private func revealPlayer() {
        guard let preroll else { return }
        self.preroll = nil
        isAwaitingReveal = false
        if playerVC.presentingViewController == nil, preroll.presentingViewController != nil {
            preroll.suppressCloseReport()
            isRevealing = true
            preroll.present(playerVC, animated: !UIAccessibility.isReduceMotionEnabled) { [weak self, weak preroll] in
                preroll?.clearBehindPlayer()
                self?.playerRevealed()
            }
        } else {
            preroll.close(animated: true)
        }
    }

    /// A title Instant Start had already loaded has its picture waiting, so the player dissolves in straight over the screen
    /// it was started from, with no pre-roll in between.
    private func revealAtOnce() {
        guard let rootPresenter else { return }
        isRevealing = true
        rootPresenter.present(playerVC, animated: !UIAccessibility.isReduceMotionEnabled) { [weak self] in
            self?.playerRevealed()
        }
    }

    /// Holds the pre-roll until the stream has loaded enough to show a picture, so the dissolve lands
    /// on video instead of a black player that is still buffering. A failed or slow load reveals the
    /// player anyway, where the engine's own failure or buffering handling takes over.
    private func revealWhenLoaded(_ session: PlaybackSession, item: AVPlayerItem?) {
        revealTask?.cancel()
        revealTask = Task { [weak self] in
            if let item { await Self.waitForLoad(of: item) }
            await self?.preroll?.waitUntilShown()
            guard let self, !Task.isCancelled, !isFinishing, session === self.session, item?.status != .failed else { return }
            revealPlayer()
        }
    }

    private static func waitForLoad(of item: AVPlayerItem) async {
        guard item.status == .unknown else { return }
        var observation: NSKeyValueObservation?
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let gate = ResumeGate(continuation)
            observation = item.observe(\.status, options: [.new]) { @Sendable observed, _ in
                guard observed.status != .unknown else { return }
                Task { @MainActor in gate.resume() }
            }
            Task {
                try? await Task.sleep(for: revealTimeout)
                gate.resume()
            }
        }
        observation?.invalidate()
    }

    private func attach(_ session: PlaybackSession) {
        guard !isFinishing, session === self.session else {
            session.discard()
            return
        }
        guard let player = session.begin() else {
            presentFailure(String(localized: "Playback could not start."), retry: { [weak self] in self?.startSession() })
            return
        }
        player.preventsDisplaySleepDuringVideoPlayback = true
        hand(player)
        installControls()
        DemoTour.shared.record(.play)
        if isInCorner {
            isAwaitingReveal = false
        } else if preroll == nil, playerVC.presentingViewController == nil {
            revealAtOnce()
        } else {
            isAwaitingReveal = true
            revealWhenLoaded(session, item: player.currentItem)
        }
        observeEvents(of: session)
        session.describesDisplay = { [weak self] in self?.displayNote }
        refreshTrackMenus()
        followSubtitleMaking()
        prepareUpNext(for: session)
    }

    /// Gives the player on screen the next session's player. The old one is emptied first, except in the corner, where a moment
    /// with nothing to show would close the window.
    private func hand(_ player: AVPlayer) {
        let old = playerVC.player
        if !isInCorner { old?.replaceCurrentItem(with: nil) }
        playerVC.player = player
        #if DEBUG
        player.isMuted = TVDebugWalk.isMuted
        #endif
        noteRate()
        if isInCorner, old !== player { old?.replaceCurrentItem(with: nil) }
    }

    /// What can be read of the television for the log's picture line: whether Match Content is on in Settings, whether the
    /// output is still switching, and the headroom above SDR white the screen gives now and at most. tvOS does not say which
    /// mode the output is in.
    private var displayNote: String? {
        guard let window = playerVC.viewIfLoaded?.window else { return nil }
        let manager = window.avDisplayManager
        let screen = window.screen
        return "matching=\(manager.isDisplayCriteriaMatchingEnabled) switching=\(manager.isDisplayModeSwitchInProgress) "
            + "criteria=\(manager.preferredDisplayCriteria != nil) "
            + String(format: "headroom=%.2f/%.2f", screen.currentEDRHeadroom, screen.potentialEDRHeadroom)
    }

    private func observeEvents(of session: PlaybackSession) {
        let events = session.events
        eventsTask = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                handle(event)
            }
        }
    }

    private func handle(_ event: PlaybackEvent) {
        switch event {
        case .position(let absolute, _):
            #if DEBUG
            simulateSleepForUITestsIfDue(at: absolute)
            #endif
            afterwordFollows(absolute)
        case .viewerActed:
            viewerActed()
        case .skipAvailable(let marker, _):
            showSkip(marker)
        case .skipHidden, .autoSkipUndoExpired:
            clearContextualActions()
        case .autoSkipped(_, let returnTo):
            showUndo(returningTo: returnTo)
        case .upNext(let offer):
            handle(offer)
        case .failed(let message):
            presentFailure(message, retry: { [weak self] in self?.retryFromPlayhead() })
        case .pictureTrouble(let trouble):
            presentPictureTrouble(trouble)
        case .finished:
            finishedAnItem = finishedAnItem || !request.isExtra
            whenAfterwordCloses { [weak self] in self?.offerWhatsNext() }
        case .sleepTimerFired:
            carriedSleepTimer = nil
            closeForSleep()
        case .finishedElsewhere, .stoppedElsewhere:
            Task { await finish(animated: true) }
        case .tracksChanged:
            refreshTrackMenus()
        case .clockRemapped:
            if let item = session?.player?.currentItem { configure(item: item) }
        }
    }

    /// Alerts with Retry and Close; Menu closes. One alert at a time.
    func presentFailure(_ message: String, retry: @escaping @MainActor () -> Void) {
        guard !isShowingAlert, !isFinishing else { return }
        guard !isInCorner else { return cornerFailed(message) }
        guard !isRevealing else {
            pendingFailure = (message, retry)
            return
        }
        isShowingAlert = true
        let alert = UIAlertController(title: String(localized: "Playback Error"), message: String(localized: "This video couldn't be played.\n\(message)"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Retry"), style: .default) { [weak self] _ in
            self?.isShowingAlert = false
            retry()
        })
        alert.addAction(UIAlertAction(title: String(localized: "Close", comment: "Alert button that dismisses the error"), style: .cancel) { [weak self] _ in
            self?.isShowingAlert = false
            Task { await self?.finish(animated: true) }
        })
        topmost(from: rootPresenter ?? playerVC).present(alert, animated: true)
    }

    /// Alerts what the server's conversion did to the picture and what fixes it. There is no retry: the stream cannot show
    /// a picture until the server is changed, so the alert says so, once, and offers to leave the title out of the app on
    /// every device instead of meeting the same green screen again.
    private func presentPictureTrouble(_ trouble: PictureTrouble) {
        guard !isShowingAlert, !isFinishing else { return }
        guard !isInCorner else { return cornerFailed(trouble.explanation) }
        isShowingAlert = true
        let alert = UIAlertController(title: trouble.title, message: trouble.explanation, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: IncompatibleCopy.hideThisTitle, style: .default) { [weak self] _ in
            self?.isShowingAlert = false
            self?.hideThisTitle()
        })
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default) { [weak self] _ in
            self?.isShowingAlert = false
        })
        topmost(from: rootPresenter ?? playerVC).present(alert, animated: true)
    }

    private func hideThisTitle() {
        Haptics.success()
        Task { [api, request] in
            await IncompatibleTitles.mark(
                ratingKey: request.ratingKey,
                title: request.metadata?.title ?? "",
                type: request.mediaType,
                thumb: request.metadata?.posterPath,
                sectionId: request.metadata?.librarySectionID,
                reason: .deadPicture,
                api: api
            )
        }
    }

    private func retryFromPlayhead() {
        let position = session?.absolutePosition ?? request.resumePosition
        if let session {
            request = request.resuming(
                at: position,
                selectedSubtitleId: .some(session.selectedSubtitleId),
                selectedAudioStreamId: .some(session.selectedAudioStreamId)
            )
        } else {
            request = request.resuming(at: position)
        }
        restartSession()
    }

    /// Ends the current session without leaving the player and starts `request` in its place. The old picture stops at once
    /// and the pre-roll for what comes next dissolves in over it before the old session winds down, so there is neither a
    /// moment of the old sound under a black screen nor a hard cut.
    func restartSession() {
        let old = session
        carriedSleepTimer = old?.sleepTimer
        if old?.request.ratingKey != request.ratingKey {
            chapterArtwork = [:]
            Together.shared.turns(to: request.ratingKey, at: request.resumePosition)
        }
        freezePicture()
        resetPresentationState()
        if preroll?.presentingViewController == nil { showPreroll() }
        let stop = Task { _ = await old?.stop(keepsLastFrame: true) }
        stopTask = stop
        prepareTask = Task { [weak self] in
            await stop.value
            guard let self, !isFinishing, !Task.isCancelled else { return }
            startSession()
        }
    }

    /// Goes on to `ratingKey` when that is the episode this player has next, and says whether it does.
    func goesOn(to ratingKey: String) -> Bool {
        guard let offer = upNextOffer, offer.episode.id == ratingKey, !isAdvancing, !isFinishing else { return false }
        advance(to: offer, byViewer: true)
        return true
    }

    /// Starts the next episode. One the viewer chose starts a new run; one that started on its own adds to
    /// the run of episodes nobody has touched the remote in, which is what "Still watching?" counts. The
    /// subtitle and audio chosen on the episode before carry over.
    func advance(to offer: UpNextOffer, byViewer: Bool = false) {
        guard !isAdvancing, !isFinishing, !endedBySleepTimer else { return }
        unattendedEpisodes = byViewer ? 0 : (viewerActedThisEpisode ? 0 : unattendedEpisodes) + 1
        viewerActedThisEpisode = byViewer
        finishedAnItem = true
        isAdvancing = true
        isUpNextCardVisible = false
        request = offer.nextRequest(
            showRatingKey: request.showRatingKey,
            trackLanguages: session?.trackLanguages,
            titlesBefore: request.titlesBefore + 1
        )
        restartSession()
    }

    /// Clears what belongs to the session on screen. The player itself stays: the next session's player replaces it, and a
    /// finishing playback releases it once the player is off screen, so its last frame shows until then instead of black.
    private func resetPresentationState() {
        pictureFirst?.sessionEnded()
        dropJumpPreview()
        eventsTask?.cancel()
        prepareTask?.cancel()
        metadataTask?.cancel()
        revealTask?.cancel()
        revealTask = nil
        isAwaitingReveal = false
        chapterTask?.cancel()
        chapterTask = nil
        sleepMenuTask?.cancel()
        sleepMenuTask = nil
        upNextTask?.cancel()
        postPlayTask?.cancel()
        postPlayTask = nil
        postPlay = nil
        dropAfterword()
        dropSubtitleCard()
        clearContextualActions()
        playerVC.transportBarCustomMenuItems = []
        infoItems = []
        titleDetail = nil
        upNextOffer = nil
        panels.clear()
        upNextPreview = nil
        upNextCard = nil
        isUpNextCardVisible = false
    }

    /// Pauses at once, tells the screens underneath where the viewer left off (`RecentPlayback`) and, if this is still the
    /// playback on screen, dismisses it to them. The engine stops meanwhile (final timeline report, transcode, cache
    /// invalidation) and never holds the viewer up: the screens are already right, and read the server again once it has the
    /// stop. Then the Top Shelf is refreshed so Continue Watching reflects what was just played.
    func finish(animated: Bool) async {
        guard !isFinishing else { return }
        isFinishing = true
        MidgarLog.notice("Playback finishing ratingKey=\(request.ratingKey) animated=\(animated)", category: .playback)
        pictureTask?.cancel()
        session?.noteLeft()
        freezePicture()
        stopObservingLifecycle()
        let session = self.session
        let earlier = stopTask
        resetPresentationState()
        let stop = Task {
            await earlier?.value
            _ = await session?.stop(keepsLastFrame: true)
        }
        stopTask = stop
        Task {
            await stop.value
            TVTopShelfRefresher.refresh()
        }
        if Self.active === self {
            Self.active = nil
            leave(animated: animated)
        } else {
            await waitForStop(stop)
            releasePlayer()
        }
    }

    private func waitForStop(_ stop: Task<Void, Never>) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let gate = ResumeGate(continuation)
            Task { await stop.value; gate.resume() }
            Task { try? await Task.sleep(for: Self.stopGrace); gate.resume() }
        }
    }

    /// Takes the player off screen, to a page that already shows where the viewer is, and hands on to what comes after it.
    private func leave(animated: Bool) {
        let finishedAnItem = finishedAnItem
        let after = afterDismiss
        afterDismiss = nil
        let endedBySleepTimer = endedBySleepTimer
        if after == nil, let page = origin as? any TVPlaybackOrigin {
            let shown = page.playerWillLeave()
            if rootPresenter === origin { rootPresenter = shown }
        }
        dismissEverything(animated: animated) { [weak self] in
            self?.releasePlayer()
            after?()
            guard !endedBySleepTimer else { return }
            Self.onEnded?(finishedAnItem)
        }
    }

    /// Stops the picture where it is for a playback that is going away, without the transport bar the system player brings up
    /// for a pause: it would flash up just as the next screen dissolves in over it.
    private func freezePicture() {
        playerVC.showsPlaybackControls = false
        session?.player?.pause()
    }

    /// Lets go of the player once nothing shows it any more.
    private func releasePlayer() {
        pictureFirst?.remove()
        pictureFirst = nil
        playerVC.player?.replaceCurrentItem(with: nil)
        playerVC.player = nil
        pictureController = nil
        window = .fullScreen
    }

    /// Closes the player once the sleep timer has paused it, so the stream and the server's transcode stop and the Apple TV is
    /// left idle for its own Sleep After setting: tvOS lets only Apple's software put it to sleep. Nothing speaks up on the
    /// screen underneath, since nobody is watching it.
    private func closeForSleep() {
        endedBySleepTimer = true
        MidgarLog.notice("Sleep timer closing the player ratingKey=\(request.ratingKey)", category: .playback)
        Task { await finish(animated: true) }
    }

    /// Takes the pre-roll and the player off screen, back to the screen that started playback.
    private func dismissEverything(animated: Bool, completion: @escaping @MainActor () -> Void) {
        preroll?.suppressCloseReport()
        preroll = nil
        guard let root = rootPresenter, root.presentedViewController != nil else {
            completion()
            return
        }
        root.dismiss(animated: animated) { completion() }
    }

    /// The snapshot of the viewer's position is taken when the app resigns active, while the player's
    /// clock is still right; going to the background pauses and reports it, coming back puts the player
    /// where the snapshot says. Each handler runs at once, inside the notification, because the system can
    /// suspend the app as soon as it returns; work deferred to a task may not run until the app is back.
    /// An absence no notification announces (an Apple TV that sleeps from its screen saver) is the session
    /// heartbeat's to notice.
    private func observeLifecycle() {
        eyeComfortWatch = EyeComfortWatch { [weak self] in self?.refreshTrackMenus() }
        followTogether()
        lifecycleObservers = [
            observe(UIApplication.willResignActiveNotification) { coordinator in
                coordinator.session?.noteLifecycle("resignActive")
                coordinator.shrinkOnLeaving()
                guard !coordinator.isInCorner else { return coordinator.playThroughLeaving() }
                coordinator.session?.holdPosition()
            },
            observe(UIApplication.didBecomeActiveNotification) { coordinator in
                coordinator.session?.noteLifecycle("becomeActive")
                coordinator.session?.isInForeground = true
                coordinator.session?.releasePositionIfForeground()
                coordinator.undoPlayOnReturn()
                coordinator.settleLeaving()
            },
            observe(AVPlayer.rateDidChangeNotification) { $0.noteRate() },
            observe(UIApplication.didEnterBackgroundNotification) { coordinator in
                coordinator.session?.noteLifecycle("background")
                coordinator.shrankOnLeaving = false
                coordinator.session?.isInForeground = coordinator.isInCorner
                coordinator.suspendSession()
            },
            observe(UIApplication.willEnterForegroundNotification) { coordinator in
                coordinator.session?.noteLifecycle("foreground")
                coordinator.session?.isInForeground = true
                coordinator.session?.recoverAfterSuspension()
            },
        ]
    }

    private func observe(_ name: Notification.Name, _ handler: @escaping @MainActor (TVPlayerCoordinator) -> Void) -> any NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                handler(self)
            }
        }
    }

    /// Pauses and saves at once, then reports inside a background task, so the system lets the report leave
    /// before it suspends the app. A picture in the corner plays on over the Home Screen and other apps, so it is only saved.
    private func suspendSession() {
        guard let session else { return }
        let application = UIApplication.shared
        let task = application.beginBackgroundTask(withName: "playback-suspend")
        let report = session.suspendNow(pausing: !isInCorner)
        #if DEBUG
        resetPlayerClockForUITests()
        stretchAbsenceForUITests()
        #endif
        Task {
            if let report { await session.reportSuspension(report) }
            if task != .invalid { application.endBackgroundTask(task) }
        }
    }

    /// Whatever the viewer does with the remote while an episode plays: it ends a run of unattended episodes.
    func viewerActed() {
        viewerActedThisEpisode = true
    }

    /// Whether the Up Next card asks "Still watching?" instead of counting down.
    var asksStillWatching: Bool {
        !viewerActedThisEpisode && StillWatchingRule.asks(unattended: unattendedEpisodes, limit: Preferences.stillWatchingAfter)
    }

    #if DEBUG
    /// `CRUCIBLE_PLAYER_CLOCK_RESET=1` rewinds the player's own clock to zero right after the app has gone to the
    /// background, the way a player that lost its place while the Apple TV slept reads: zero seconds into its stream.
    private func resetPlayerClockForUITests() {
        guard ProcessInfo.processInfo.environment["CRUCIBLE_PLAYER_CLOCK_RESET"] == "1" else { return }
        MidgarLog.notice("Debug: resetting the player clock to zero", category: .playback)
        session?.player?.seek(to: .zero)
    }

    /// `CRUCIBLE_PLAYER_AWAY_FOR=<seconds>` moves the session's clock that far ahead right after the app has gone to the background, so a
    /// short trip to the Home screen comes back as an absence of that length: paused, and backed up by "Rewind After a Break".
    private func stretchAbsenceForUITests() {
        guard let seconds = ProcessInfo.processInfo.environment["CRUCIBLE_PLAYER_AWAY_FOR"].flatMap(Double.init) else { return }
        MidgarLog.notice("Debug: stretching the absence by \(Int(seconds)) s", category: .playback)
        session?.debugAdvanceClock(by: .seconds(seconds))
    }
    #endif

    #if DEBUG
    /// `CRUCIBLE_PLAYER_UNATTENDED=<n>` starts the player as if `n` episodes had already played on their own with nobody at the
    /// remote, so a test reaches "Still watching?" without sitting through them.
    private func presetUnattendedRunForUITests() {
        guard let count = ProcessInfo.processInfo.environment["CRUCIBLE_PLAYER_UNATTENDED"].flatMap(Int.init) else { return }
        unattendedEpisodes = count
        viewerActedThisEpisode = false
    }

    /// `CRUCIBLE_PLAYER_SLEEP_TIMER=<seconds>` starts the first item with a timed sleep timer that runs out that many seconds later, and
    /// `CRUCIBLE_PLAYER_SLEEP_TIMER=end` with one that stops at the end of the item, so a test reaches the end of a timer without the
    /// transport bar's menu or a quarter of an hour of video.
    private func presetSleepTimerForUITests(on session: PlaybackSession) {
        guard !didPresetSleepTimer, let value = ProcessInfo.processInfo.environment["CRUCIBLE_PLAYER_SLEEP_TIMER"] else { return }
        didPresetSleepTimer = true
        if value == "end" {
            session.setSleepTimer(.endOfItem)
        } else if let seconds = Double(value) {
            let minutes = 15
            session.adoptSleepTimer(SleepTimer(choice: .minutes(minutes), now: Date().addingTimeInterval(seconds - Double(minutes * 60))))
        }
        carriedSleepTimer = session.sleepTimer
    }

    /// `CRUCIBLE_PLAYER_SLEEP_AT=<seconds>` with `CRUCIBLE_PLAYER_SLEEP_FOR=<seconds>` acts out an Apple TV that falls asleep without
    /// telling the app: once the playhead passes SLEEP_AT the player pauses, the mock drops the transcode session (`/mock/reap`), and
    /// the session's clock jumps SLEEP_FOR seconds ahead, as it reads after a night asleep. No lifecycle notification is sent.
    private func simulateSleepForUITestsIfDue(at absolute: Double) {
        let environment = ProcessInfo.processInfo.environment
        guard !didSimulateSleep,
              let sleepAt = environment["CRUCIBLE_PLAYER_SLEEP_AT"].flatMap(Double.init), absolute >= sleepAt,
              let length = environment["CRUCIBLE_PLAYER_SLEEP_FOR"].flatMap(Double.init),
              let session else { return }
        didSimulateSleep = true
        MidgarLog.notice("Debug: simulating \(Int(length)) s asleep without lifecycle notifications", category: .playback)
        session.player?.pause()
        let reap = environment["CRUCIBLE_MOCK"].flatMap { mock in
            session.stream.flatMap { URL(string: "\(mock)/mock/reap?session=\($0.sessionId)") }
        }
        Task {
            if let reap { _ = try? await URLSession.shared.data(from: reap) }
            session.debugAdvanceClock(by: .seconds(length))
        }
    }
    #endif

    /// Shows what the group says over the picture, and keeps the transport bar on who is in it.
    private func followTogether() {
        togetherWatch = TogetherWatch { [weak self] change in
            guard change != .waiting else { return }
            self?.refreshTrackMenus()
            self?.offerSpeeds()
        }
        offerSpeeds()
        playerVC.loadViewIfNeeded()
        playerVC.contentOverlayView.map { _ = TogetherCard.install(in: $0) }
    }

    /// The system player's own speed menu, which a group does without.
    private func offerSpeeds() { playerVC.speeds = session?.isTogether == true ? [] : AVPlaybackSpeed.systemDefaultSpeeds }

    private func stopObservingLifecycle() {
        lifecycleObservers.forEach { NotificationCenter.default.removeObserver($0) }
        lifecycleObservers.removeAll()
        eyeComfortWatch = nil
        togetherWatch = nil
        subtitleWatch = nil
    }

    func playerViewControllerShouldDismiss(_ playerViewController: AVPlayerViewController) -> Bool {
        MidgarLog.notice("Player asked to dismiss (finishing=\(isFinishing))", category: .playback)
        if isFinishing || isInCorner { return true }
        if Preferences.cornerPlayback.shrinksOnBack, shrinkToCorner() { return false }
        Task { await finish(animated: true) }
        return false
    }
}

/// Resumes a continuation exactly once, whichever of two racing tasks gets there first.
@MainActor
private final class ResumeGate {
    private var continuation: CheckedContinuation<Void, Never>?

    init(_ continuation: CheckedContinuation<Void, Never>) {
        self.continuation = continuation
    }

    func resume() {
        continuation?.resume()
        continuation = nil
    }
}
