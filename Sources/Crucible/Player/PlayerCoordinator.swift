import AVKit
import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import MidgarCore
@preconcurrency import UIKit

@MainActor
final class PlayerCoordinator: NSObject {
    private static weak var resolvingCoordinator: PlayerCoordinator?
    /// How long a start may take before a spinner says so: a title that was made ready, or resolves quickly, shows none.
    private static let spinnerDelay: TimeInterval = 0.3
    /// The player that started last. On iPad each window can hold a player; starting one pauses the other, so only one plays at a time.
    private static weak var playingCoordinator: PlayerCoordinator?
    static var current: PlayerCoordinator? { playingCoordinator }

    typealias Metadata = PlaybackMetadata

    let api: APIClient
    /// The item on screen, replaced without taking the player off screen when the next episode starts.
    private(set) var request: PlaybackRequest
    private(set) var session: PlaybackSession

    private(set) var playerVC: AVPlayerViewController?
    private var nowPlaying: NowPlayingBridge?
    private var resolveTask: Task<Void, Never>?
    var titleDetailTask: Task<Void, Never>?
    /// The server's full record of the title, read when playback starts: what the info panel and the deck's line under the title say about the content.
    var titleDetail: PlexMetadata?
    private var eventsTask: Task<Void, Never>?
    private var advanceTask: Task<Void, Never>?
    private var isPresenting = false
    private(set) var isAdvancing = false
    private(set) var upNextOverlay: UpNextOverlayView?
    var postPlay: PostPlayViewController?
    var postPlayTask: Task<Void, Never>?
    /// The rating and comments of what plays: what they hold, the screen that shows them beside the picture while it is up, and
    /// the button over the credits that opens it.
    var afterword: Afterword?
    var afterwordScreen: AfterwordViewController?
    var afterwordPill: AfterwordPillView?
    var afterwordTask: Task<Void, Never>?
    var creditsWatch = CreditsWatch()
    /// What the item asked for while the afterword was up, answered once it closes.
    var heldUpNext: UpNextOffer?
    var heldFinish: PlaybackFinish?
    var pendingUpNext: UpNextOffer?
    private var foregroundObserver: (any NSObjectProtocol)?
    private var suspensionObservers: [any NSObjectProtocol] = []
    private(set) var isFinishing = false
    /// The player is being moved between the system player and the screen that lays the deck under a fold, which is not a dismissal
    /// and must not be read as one.
    var isChangingPresentation = false
    /// Shrunk into the bar above the tab bar, playing on while the viewer browses.
    var isDocked = false
    /// The window's dock that holds this player while it plays.
    weak var dock: MiniPlayerDock?
    private var lastOfflineWrite: Double = 0
    var moreButton: PlayerMoreButton?
    var eyeComfortWatch: EyeComfortWatch?
    var togetherWatch: TogetherWatch?
    weak var togetherCard: TogetherCard?
    var subtitleMaking = SubtitleMakingViews()
    var floatingSkip: SkipPillView?
    var deck: PlayerDeck?
    var surface: PictureFirstSurface?
    var screen: PlayerScreenViewController?
    var deckLink: CADisplayLink?
    /// The window the app's own button opened, for as long as it is open.
    var floatingPicture: FloatingPicture?
    var scrubPreview: ScrubPreview?
    var shownSkip: (title: String, target: Double, kind: SkipKind)?
    var shownUpNext: UpNextOffer?
    private var skipToast: SkipToastView?
    private var advanceIndicator: AdvanceIndicator?
    var isInPiP = false {
        didSet { session.pictureLeft(isInPiP) }
    }
    /// Draws the subtitles of a file this device opens itself.
    private var subtitles: DrawnSubtitleView?
    /// The end of playback under way once the player has closed, which a title about to start waits for.
    private var ending: Task<Void, Never>?
    var pipRestoreInProgress = false
    weak var presentingVC: UIViewController?
    private weak var windowScene: UIWindowScene?
    private weak var spinnerView: UIActivityIndicatorView?
    private(set) var unattendedEpisodes = 0
    private(set) var viewerActedThisEpisode = true

    convenience init(
        api: APIClient,
        ratingKey: String,
        mediaType: String,
        showRatingKey: String?,
        seasonRatingKey: String?,
        resumePosition: Double,
        metadata: Metadata? = nil,
        selectedSubtitleId: Int? = nil,
        selectedAudioStreamId: Int? = nil,
        offlineAsset: OfflineAsset? = nil,
        queue: PlaybackQueue? = nil,
        serverStart: ServerStart? = nil
    ) {
        self.init(
            api: api,
            request: PlaybackRequest(
                ratingKey: ratingKey,
                mediaType: mediaType,
                showRatingKey: showRatingKey,
                seasonRatingKey: seasonRatingKey,
                resumePosition: resumePosition,
                metadata: metadata,
                selectedSubtitleId: selectedSubtitleId,
                selectedAudioStreamId: selectedAudioStreamId,
                offline: offlineAsset.map { Self.offlineSource(from: $0) },
                queue: queue,
                serverStart: offlineAsset == nil ? serverStart : nil
            )
        )
    }

    init(api: APIClient, request: PlaybackRequest) {
        self.api = api
        self.request = request
        self.session = Self.makeSession(api: api, request: request, takesWarm: true)
    }

    /// A session whose every item carries the title and episode line the system player shows above the video. The first one
    /// of a playback is the one Instant Start made ready for the title, when it did.
    private static func makeSession(api: APIClient, request: PlaybackRequest, takesWarm: Bool = false) -> PlaybackSession {
        let session = (takesWarm ? PlaybackWarmUp.shared.take(api: api, request: request) : nil) ?? PlaybackSession(api: api, request: request)
        let titles = titleMetadata(for: request.metadata)
        session.configureItem = { item in item.externalMetadata = titles }
        return session
    }

    private static func titleMetadata(for metadata: PlaybackMetadata?) -> [AVMetadataItem] {
        guard let metadata else { return [] }
        let line = metadata.showName.map { show in
            [show, Formatters.episodeCode(metadata.seasonNumber, metadata.episodeNumber)].compactMap { $0 }.joined(separator: " · ")
        }
        return [(AVMetadataIdentifier.commonIdentifierTitle, metadata.title), (.iTunesMetadataTrackSubTitle, line)].compactMap { identifier, value in
            guard let value, !value.isEmpty else { return nil }
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = value as NSString
            item.extendedLanguageTag = "und"
            return item
        }
    }

    static func offlineSource(from asset: OfflineAsset, resumeSecs: Double = 0) -> OfflinePlaybackSource {
        OfflinePlaybackSource(
            fileURL: asset.fileURL,
            markers: asset.markers,
            durationSecs: asset.durationSecs,
            resumeSecs: resumeSecs
        )
    }

    func present(from viewController: UIViewController) {
        guard !isPresenting else { return }
        if let docked = Self.docked(playing: request, near: viewController) {
            docked.session.expectPictureAgain()
            docked.expand()
            return
        }
        if !request.isExtra { ProAccess.shared.notePlay() }
        isPresenting = true
        presentingVC = viewController
        if let resolving = Self.resolvingCoordinator, resolving !== self {
            resolving.cancel()
        }
        MidgarLog.notice("Play requested ratingKey=\(request.ratingKey) type=\(request.mediaType) resumeSecs=\(Int(request.resumePosition))", category: .playback)
        session.askedAt = .now
        loadTitleDetail()

        if request.offline != nil {
            MidgarLog.notice("Playing offline asset for ratingKey=\(request.ratingKey)", category: .playback)
            startPlayback(from: viewController)
            return
        }

        let spinner = UIActivityIndicatorView(style: .large)
        spinner.color = .white
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.startAnimating()
        spinner.alpha = 0
        viewController.view.addSubview(spinner)
        spinnerView = spinner
        UIView.animate(withDuration: 0.2, delay: Self.spinnerDelay) { spinner.alpha = 1 }
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: viewController.view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: viewController.view.centerYAnchor),
        ])

        Self.resolvingCoordinator = self
        resolveTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if Self.resolvingCoordinator === self { Self.resolvingCoordinator = nil }
            }
            do {
                let stream = try await session.prepare()
                MidgarLog.notice("Stream resolved directPlay=\(stream.isDirectPlay) subs=\(stream.subtitles.count) audio=\(stream.audioTracks.count)", category: .playback)
                await endOtherPlayback(before: viewController)
                guard !Task.isCancelled else { return session.discard() }
                startPlayback(from: viewController)
            } catch {
                spinnerView?.removeFromSuperview()
                isPresenting = false
                guard !Task.isCancelled else { return }
                Self.reportFailure(MidgarSignal.FaultCode.of(error), "Stream resolve failed for ratingKey=\(request.ratingKey): \(error.localizedDescription)")
                let alert = UIAlertController(title: String(localized: "Playback Error"), message: error.localizedDescription, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                Self.host(over: viewController).present(alert, animated: true)
            }
        }
    }

    /// What the player opens over: `viewController`, or its search field while that is in use, which UIKit presents over it.
    private static func host(over viewController: UIViewController) -> UIViewController {
        viewController.presentedViewController as? UISearchController ?? viewController
    }

    /// Aborts a resolve that has not yet produced a player, so a coordinator replaced
    /// mid-resolve does not leak a detached AVPlayer or a live transcode session.
    func cancel() {
        guard session.player == nil else { return }
        resolveTask?.cancel()
        resolveTask = nil
        spinnerView?.removeFromSuperview()
        isPresenting = false
        if Self.resolvingCoordinator === self { Self.resolvingCoordinator = nil }
    }

    /// Ends a title still playing in the bar or in Picture in Picture before this one's stream starts. Plex keeps one stream per
    /// device and ends it on any stop report the device sends, so the title before, stopped once this one played, would take
    /// this one's stream down with it. A title shown full screen is left alone: this one could not be presented over it anyway.
    private func endOtherPlayback(before viewController: UIViewController) async {
        guard Self.host(over: viewController).presentedViewController == nil, viewController.view.window != nil else { return }
        for other in [Self.playingCoordinator, MiniPlayerDock.of(viewController)?.active] where other !== self {
            await other?.dismissPlayer()
        }
    }

    private func startPlayback(from viewController: UIViewController) {
        spinnerView?.removeFromSuperview()

        guard Self.host(over: viewController).presentedViewController == nil, viewController.view.window != nil else {
            MidgarLog.error("Presentation unavailable for ratingKey=\(request.ratingKey); abandoning playback", category: .playback)
            isPresenting = false
            session.discard()
            return
        }

        guard let player = session.begin() else {
            MidgarLog.error("Playback session unusable for ratingKey=\(request.ratingKey); abandoning playback", category: .playback)
            isPresenting = false
            return
        }
        #if DEBUG
        player.isMuted = PhoneDebugWalk.isMuted
        #endif
        if let other = Self.playingCoordinator, other !== self {
            other.session.player?.pause()
        }
        Self.playingCoordinator = self
        dock = MiniPlayerDock.of(viewController)
        dock?.adopt(self)

        let playerVC = makePlayerController(for: player)
        self.playerVC = playerVC
        subtitles = DrawnSubtitleView.install(in: playerVC)
        session.drawSubtitles = { [weak self] in self?.subtitles?.draw($0) }
        installControls(on: playerVC)
        followTogether(on: playerVC)

        updateNowPlaying()
        windowScene = viewController.view.window?.windowScene
        setupForegroundObserver()
        observeSuspension()
        observeEvents()

        if let title = request.metadata?.title {
            windowScene?.title = title
        }
        let presented = presentation(of: playerVC, in: viewController)
        if presented === playerVC, screen == nil {
            stopDeckClock()
            installMoreButton(on: playerVC)
        }
        Self.host(over: viewController).present(presented, animated: true) {
            DemoTour.shared.record(.play)
            MidgarSignals.noteScreen("player", feature: true)
        }
    }

    /// The system player, with Picture in Picture and the speed menu. Now Playing is left to `NowPlayingBridge`: the system
    /// player would publish the item's own clock, which on a stream converted from a resume position starts at zero.
    ///
    /// On an iPhone the deck owns the controls, so the system player draws none: the picture keeps the top region the system
    /// player gives it, and the rows under it are Crucible's own.
    private func makePlayerController(for player: AVPlayer) -> AVPlayerViewController {
        let playerVC = FoldAwarePlayerViewController()
        playerVC.onLayout = { [weak self] in self?.adoptFoldIfNeeded() }
        playerVC.player = player
        playerVC.updatesNowPlayingInfoCenter = false
        playerVC.allowsPictureInPicturePlayback = true
        playerVC.canStartPictureInPictureAutomaticallyFromInline = true
        playerVC.modalPresentationStyle = .fullScreen
        playerVC.delegate = self
        if playerVC.traitCollection.userInterfaceIdiom == .phone {
            playerVC.showsPlaybackControls = false
        }
        return playerVC
    }

    private func observeEvents() {
        followSubtitleMaking()
        eventsTask?.cancel()
        let events = session.events
        eventsTask = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                handle(event)
            }
        }
    }

    private func updateNowPlaying() {
        nowPlaying?.clear()
        let bridge = NowPlayingBridge()
        nowPlaying = bridge
        guard let meta = request.metadata else { return }
        bridge.update(
            title: meta.title,
            showName: meta.showName,
            seasonNumber: meta.seasonNumber,
            episodeNumber: meta.episodeNumber,
            duration: meta.duration ?? 0,
            elapsed: request.resumePosition,
            rate: 1.0,
            posterPath: meta.posterPath
        )
    }

    private func handle(_ event: PlaybackEvent) {
        guard !isAdvancing else { return }
        switch event {
        case .position(let absolute, let rate):
            nowPlaying?.updateElapsed(absolute, rate: rate)
            afterwordFollows(absolute)
            recordOfflineProgress(at: absolute)
            dock?.showPosition(of: self, at: absolute)
            (scrubPreview?.stills ?? surface?.stills)?.playheadMoved(to: absolute)
        case .viewerActed:
            viewerActed()
            removePostPlay()
        case .skipAvailable(let marker, let progress):
            showSkipButton(for: marker, progress: progress)
        case .skipHidden:
            removeSkipButton()
        case .autoSkipped(_, let position):
            removeSkipButton()
            Haptics.light()
            showSkipToast(returningTo: position)
        case .autoSkipUndoExpired:
            removeSkipToast(animated: true)
        case .upNext(let offer):
            if offer.reason == .requested { viewerActed() }
            presentUpNext(offer)
        case .failed(let message):
            Self.reportFailure(.unknown, "Playback failed for ratingKey=\(request.ratingKey): \(message)")
            showPlaybackError(message, endsPlayback: true)
        case .pictureTrouble(let trouble):
            showPictureTrouble(trouble)
        case .finished(let finish):
            guard !isInPiP else { return }
            guard !isDocked else {
                close()
                return
            }
            guard afterwordScreen == nil else {
                heldFinish = finish
                return
            }
            offerWhatsNext(after: finish)
        case .sleepTimerFired:
            Haptics.soft()
            upNextOverlay?.setCountdownHeld(true)
            pendingUpNext = pendingUpNext?.withoutAutoplay()
            heldUpNext = heldUpNext?.withoutAutoplay()
            moreButton?.refreshMenu()
        case .finishedElsewhere, .stoppedElsewhere:
            close()
        case .tracksChanged:
            moreButton?.refreshMenu()
            refreshDeck()
            followScrubStills()
        case .clockRemapped:
            break
        }
    }

    // MARK: - Player menu

    func setSleepTimer(_ choice: SleepTimerChoice?) {
        session.setSleepTimer(choice)
        upNextOverlay?.setCountdownHeld(session.stopsAtEndOfItem)
        moreButton?.refreshMenu()
        refreshDeck()
    }

    private func recordOfflineProgress(at absolute: Double) {
        guard request.offline != nil, abs(absolute - lastOfflineWrite) >= 10 else { return }
        lastOfflineWrite = absolute
        DownloadManager.shared.recordOfflineProgress(
            ratingKey: request.ratingKey,
            positionSecs: absolute,
            finished: session.hasFinished(at: absolute)
        )
    }

    /// A failure the viewer runs into while watching, logged as one so no rating is asked while it stings; a cancelled
    /// request (no code) is only logged.
    private static func reportFailure(_ code: MidgarSignal.FaultCode?, _ message: String) {
        guard let code else {
            MidgarLog.error(message, category: .playback)
            return
        }
        MidgarLog.failure(.playback, code, message, category: .playback)
    }

    /// Tells the viewer what went wrong. A failure that `endsPlayback` leaves nothing to play, so its only answer closes the
    /// player rather than leaving a dead picture whose own controls may be out of reach.
    func showPlaybackError(_ message: String, endsPlayback: Bool = false) {
        let alert = UIAlertController(title: String(localized: "Playback Error"), message: message, preferredStyle: .alert)
        if endsPlayback {
            alert.addAction(UIAlertAction(title: String(localized: "Close Player"), style: .default) { [weak self] _ in self?.close() })
        } else {
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        }
        alertHost?.present(alert, animated: true)
    }

    /// The server's conversion has no picture in it, only a flat colour (`PictureTrouble`). Playback is left as it is: what
    /// fixes it is an action on the server, so the viewer is told that, once, instead of being shown a green screen in silence.
    /// The title also offered a way out: marking it incompatible leaves it out of the app on every device of the server.
    private func showPictureTrouble(_ trouble: PictureTrouble) {
        Self.reportFailure(.unsupported, "Picture trouble for ratingKey=\(request.ratingKey): \(trouble.title)")
        guard !isInPiP else { return }
        let alert = UIAlertController(title: trouble.title, message: trouble.explanation, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: IncompatibleCopy.hideThisTitle, style: .default) { [weak self] _ in
            self?.hideThisTitle()
        })
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        alertHost?.present(alert, animated: true)
    }

    /// Marks the title this playback was asked for, which takes it out of Home, search and the libraries everywhere.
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

    private func setupForegroundObserver() {
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIScene.didActivateNotification,
            object: windowScene,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isInPiP else { return }
                self.flushPendingUpNext()
            }
        }
    }

    /// A paused player is held at its position while its window is away and put back there on return, which
    /// rebuilds a transcode the server reaped meanwhile; one that plays on in the background (audio,
    /// Picture-in-Picture) is only saved and reported. These follow the player's own window, so on iPad
    /// that window going to the background counts as leaving even while another Crucible window stays
    /// up, and closing the window ends playback.
    private func observeSuspension() {
        followEyeComfort()
        let center = NotificationCenter.default
        suspensionObservers = [
            center.addObserver(forName: UIScene.didEnterBackgroundNotification, object: windowScene, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.session.noteLifecycle("background")
                    self?.session.isInForeground = false
                    self?.suspendSession()
                }
            },
            center.addObserver(forName: UIScene.willEnterForegroundNotification, object: windowScene, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.session.noteLifecycle("foreground")
                    self?.session.isInForeground = true
                    self?.session.recoverAfterSuspension()
                }
            },
            center.addObserver(forName: UIScene.didDisconnectNotification, object: windowScene, queue: .main) { [weak self] _ in
                guard let self else { return }
                Task { @MainActor in await self.windowClosed() }
            },
        ]
    }

    /// A closed window takes its player with it: the session is stopped and reported like a dismissal, so the server
    /// ends the transcode and keeps the position.
    private func windowClosed() async {
        MidgarLog.notice("Player window closed ratingKey=\(request.ratingKey)", category: .playback)
        isInPiP = false
        await dismissPlayer()
    }

    /// Saves at once, inside the notification, then reports inside a background task, so the system lets the
    /// report leave before it suspends the app.
    private func suspendSession() {
        let application = UIApplication.shared
        let task = application.beginBackgroundTask(withName: "playback-suspend")
        let report = session.suspendNow(pausing: false)
        let session = session
        Task {
            if let report { await session.reportSuspension(report) }
            if task != .invalid { application.endBackgroundTask(task) }
        }
    }

    private func showSkipToast(returningTo position: Double) {
        guard let host = playerVC?.contentOverlayView else { return }
        removeSkipToast(animated: false)
        let toast = SkipToastView(message: String(localized: "Skipped intro")) { [weak self] in
            Haptics.light()
            self?.viewerActed()
            self?.undoSkip(returningTo: position)
        }
        toast.present(in: host, above: deck)
        skipToast = toast
    }

    private func undoSkip(returningTo position: Double) {
        removeSkipToast(animated: true)
        removeSkipButton()
        session.undoAutoSkip(returnTo: position)
    }

    func removeSkipToast(animated: Bool) {
        skipToast?.dismiss(animated: animated)
        skipToast = nil
    }

    private func showSkipButton(for marker: SkipMarker, progress: Double) {
        let target = marker.endSecs
        shownSkip = (marker.title, target, SkipKind(marker.kind))
        deck?.show(skip: PlayerDeck.Skip(
            title: marker.title,
            compactTitle: Self.compactSkipTitle(marker.title),
            progress: progress
        ))
        showFloatingSkip(title: marker.title, progress: progress)
    }

    /// Where no deck is on screen, on an iPad and on an iPhone held flat, the skip floats over the system player above its
    /// transport, as it did before the deck: the deck is only laid out under a fold.
    private func showFloatingSkip(title: String, progress: Double) {
        guard screen == nil || surface != nil, let host = playerVC?.contentOverlayView else { return }
        let pill: SkipPillView
        if let floatingSkip {
            pill = floatingSkip
        } else {
            pill = SkipPillView()
            pill.onTap = { [weak self] in self?.performShownSkip() }
            pill.menuElements = { [weak self] in self?.skipRuleMenu() ?? [] }
            pill.onMenu = { [weak self] open in self?.surface?.menuIs(open: open) }
            pill.present(in: host)
            floatingSkip = pill
        }
        pill.update(title: title, accessibilityTitle: title, progress: progress)
    }

    /// The short word the skip falls back to on a narrow deck: "Skip Intro" becomes "Skip".
    private static func compactSkipTitle(_ title: String) -> String {
        title.split(separator: " ").first.map(String.init) ?? title
    }

    func skip(to target: Double) {
        removeSkipButton()
        session.seek(toAbsolute: target)
    }

    func removeSkipButton() {
        shownSkip = nil
        deck?.show(skip: nil)
        floatingSkip?.dismiss(animated: true)
        floatingSkip = nil
    }

    func presentUpNext(_ offer: UpNextOffer) {
        guard !isFinishing, !isAdvancing else { return }
        guard afterwordScreen == nil else { return holdUpNext(offer) }
        removeAfterwordPill()
        if let overlay = upNextOverlay {
            guard offer.playbackEnded else { return }
            overlay.markPlaybackEnded()
            shownUpNext = offer
            return
        }
        if isInPiP || UIApplication.shared.applicationState != .active {
            pendingUpNext = offer
            return
        }
        if startsInstantly(offer) {
            autoPlayNext(offer)
            return
        }
        guard let playerVC, let host = playerVC.contentOverlayView else {
            Task { await dismissPlayer() }
            return
        }
        removeSkipToast(animated: false)
        let next = offer.episode
        let overlay = UpNextOverlayView(
            content: UpNextOverlayView.Content(
                seasonNumber: next.parentIndex,
                episodeNumber: next.index,
                episodeTitle: next.visibleTitle,
                thumbPath: next.visibleThumb,
                autoplays: offer.autoplays,
                asksStillWatching: asksStillWatching,
                hasCredits: offer.reason == .credits
            ),
            countdownSeconds: upNextCountdown,
            onPlayNext: { [weak self] byViewer in
                if byViewer { self?.playNext(offer, byViewer: true) } else { self?.autoPlayNext(offer) }
            },
            onRate: canOpenAfterword ? { [weak self] in self?.openAfterword() } : nil,
            onLeave: { [weak self] endsPlayback in
                guard let self else { return }
                self.viewerActed()
                if endsPlayback {
                    Task { await self.dismissPlayer() }
                } else {
                    self.removeUpNextOverlay()
                    self.offerAfterword()
                }
            }
        )
        overlay.present(in: host, above: deck)
        upNextOverlay = overlay
        shownUpNext = offer
        session.setUpNextVisible(true)
        overlay.begin()
    }

    /// How long the Up Next card counts down for this show: its own choice, or Settings'.
    private var upNextCountdown: Int {
        session.titleRules.countdown(settings: UpNextOffer.countdownSeconds)
    }

    /// Whether the countdown is set to Instant and the card would count, so the next episode starts without it.
    private func startsInstantly(_ offer: UpNextOffer) -> Bool {
        upNextCountdown == 0 && offer.autoplays && !asksStillWatching && !session.stopsAtEndOfItem
    }

    func flushPendingUpNext() {
        guard let pending = pendingUpNext, !isFinishing, !isAdvancing else { return }
        pendingUpNext = nil
        if pending.playbackEnded, pending.autoplays {
            autoPlayNext(pending)
        } else {
            presentUpNext(pending)
        }
    }

    /// Whatever the viewer does while an episode plays ends a run of episodes nobody watched.
    func viewerActed() {
        viewerActedThisEpisode = true
    }

    /// The viewer chose what plays now, so the count of episodes that started on their own begins again.
    func startsNewRun() {
        unattendedEpisodes = 0
        viewerActedThisEpisode = true
    }

    /// Whether the Up Next card asks "Still watching?" instead of counting down: a run of episodes has
    /// started on its own with nobody touching the player.
    private var asksStillWatching: Bool {
        !viewerActedThisEpisode && StillWatchingRule.asks(unattended: unattendedEpisodes, limit: Preferences.stillWatchingAfter)
    }

    /// Plays the next episode without the viewer asking for it (the countdown ran out, or the item ended).
    /// Once the card must ask first it asks instead and nothing plays.
    private func autoPlayNext(_ offer: UpNextOffer) {
        guard session.isAtCreditsOrEnd else {
            MidgarLog.notice("Up Next countdown ended away from the credits ratingKey=\(request.ratingKey); staying on this episode", category: .playback)
            removeUpNextOverlay()
            return
        }
        guard asksStillWatching else {
            playNext(offer, byViewer: false)
            return
        }
        removeUpNextOverlay()
        presentUpNext(offer)
    }

    /// Goes on to `ratingKey` when that is the episode this player has next, and says whether it does.
    func goesOn(to ratingKey: String) -> Bool {
        guard let offer = shownUpNext ?? pendingUpNext, offer.episode.id == ratingKey else { return false }
        playNext(offer, byViewer: true)
        return true
    }

    /// Starts the next episode in this player. One the viewer chose (or asked for with a next-track command)
    /// starts a new run of unattended episodes; one that started on its own adds to the run, unless the
    /// viewer touched this episode. The player stays on screen and swaps its item, so there is no dismissal
    /// in between, the screen underneath is not reloaded, and the subtitle and audio chosen on the episode
    /// before carry over.
    func playNext(_ offer: UpNextOffer, byViewer: Bool) {
        guard !isFinishing, !isAdvancing else { return }
        let startedByViewer = byViewer || offer.reason == .requested
        unattendedEpisodes = startedByViewer ? 0 : (viewerActedThisEpisode ? 0 : unattendedEpisodes) + 1
        viewerActedThisEpisode = startedByViewer
        removeUpNextOverlay()
        let offline = DownloadManager.shared.offlineAsset(for: offer.episode.id).map {
            Self.offlineSource(from: $0, resumeSecs: DownloadManager.shared.item(for: offer.episode.id)?.resumeSecs ?? 0)
        }
        let next = offer.nextRequest(
            showRatingKey: request.showRatingKey,
            offline: offline,
            trackLanguages: session.trackLanguages,
            titlesBefore: request.titlesBefore + 1
        )
        advance(to: next, announcing: Self.indicatorTitle(for: offer))
    }

    /// Swaps `next` in for the item on screen. The item before is stopped first, its last frame kept under the advance card:
    /// Plex keeps one stream per device and ends it on any stop report the device sends, so a stop that landed after the next
    /// item's stream had started would end that stream instead, leaving the next episode frozen after its first seconds.
    func advance(to next: PlaybackRequest, announcing title: String) {
        guard !isFinishing, !isAdvancing else { return }
        isAdvancing = true
        Together.shared.turns(to: next.ratingKey, at: next.resumePosition)
        dropAfterword()
        removeSkipToast(animated: false)
        removeSkipButton()
        let previous = session
        let previousPlayer = previous.player
        previousPlayer?.pause()
        let indicator = showAdvanceIndicator(title: title)
        MidgarLog.notice("Advancing ratingKey=\(previous.request.ratingKey) -> \(next.ratingKey) byViewer=\(viewerActedThisEpisode)", category: .playback)

        advanceTask?.cancel()
        advanceTask = Task { [weak self] in
            guard let self else { return }
            noteLeft()
            await previous.stop(keepsLastFrame: true)
            guard !Task.isCancelled, !isFinishing else { return await abandonAdvance() }
            let nextSession = Self.makeSession(api: api, request: next)
            do {
                _ = try await nextSession.prepare()
            } catch {
                nextSession.discard()
                guard !Task.isCancelled else {
                    await abandonAdvance()
                    return
                }
                Self.reportFailure(MidgarSignal.FaultCode.of(error), "Next episode stream failed ratingKey=\(next.ratingKey): \(error.localizedDescription)")
                await abandonAdvance()
                return
            }
            guard !Task.isCancelled, !isFinishing, let player = nextSession.begin(autoplay: false) else {
                await nextSession.stop()
                await abandonAdvance()
                return
            }
            await Self.waitUntilReady(player.currentItem)
            guard !Task.isCancelled, !isFinishing else {
                await nextSession.stop()
                await abandonAdvance()
                return
            }
            attach(nextSession, player: player, request: next)
            indicator?.hide()
            advanceIndicator = nil
            nextSession.startWhenResumed()
            previousPlayer?.replaceCurrentItem(with: nil)
        }
    }

    /// Puts the new session on screen: its player replaces the old one in the same `AVPlayerViewController`,
    /// and everything that describes the item follows it.
    private func attach(_ next: PlaybackSession, player: AVPlayer, request: PlaybackRequest) {
        next.continueSleepTimer(from: session)
        next.pictureLeft(isInPiP)
        next.drawSubtitles = { [weak self] in self?.subtitles?.draw($0) }
        self.request = request
        self.session = next
        titleDetail = nil
        loadTitleDetail()
        if isDocked {
            dock?.follow(self, to: player)
        } else if let floatingPicture {
            floatingPicture.follow(player)
        } else {
            playerVC?.player = player
        }
        updateNowPlaying()
        followScrubStills()
        isAdvancing = false
        observeEvents()
        if let title = request.metadata?.title {
            windowScene?.title = title
        }
        windowTabBar?.updateWindowTitle()
        Self.playingCoordinator = self
    }

    /// Waits for the new item to have a picture before it replaces the old one on screen, so the swap does
    /// not land on a black player. A slow or failed item is swapped anyway after the timeout and the
    /// session's own buffering and failure handling takes over.
    private static func waitUntilReady(_ item: AVPlayerItem?, timeout: Duration = .seconds(3)) async {
        guard let item else { return }
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while item.status == .unknown, ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private func showAdvanceIndicator(title: String) -> AdvanceIndicator? {
        guard let host = playerVC?.contentOverlayView else { return nil }
        advanceIndicator?.hide()
        let indicator = AdvanceIndicator()
        advanceIndicator = indicator
        indicator.show(in: host, title: title)
        return indicator
    }

    /// Gives up on an advance that never reached the screen. The item before has already stopped, so all that is left on screen
    /// is its last frame and the player closes. A dismissal already under way owns the teardown and needs nothing from here.
    private func abandonAdvance() async {
        guard !isFinishing else { return }
        isAdvancing = false
        advanceIndicator?.hide()
        advanceIndicator = nil
        await dismissPlayer()
    }

    /// Closes the player at once, to screens that already show where the viewer left off (`PlaybackSession.noteLeft`), and
    /// returns once the server has heard of it, which nobody but a title about to start waits for.
    func dismissPlayer() async {
        guard !isFinishing else {
            await ending?.value
            return
        }
        isFinishing = true
        advanceTask?.cancel()
        advanceTask = nil
        session.player?.pause()
        noteLeft()
        if !isDocked {
            let shown: UIViewController? = screen ?? playerVC
            (shown?.presentingViewController ?? shown)?.dismiss(animated: true)
        }
        await end()
    }

    /// Tells the screens under the player where the viewer leaves the title playing now, and lets the one it was opened from
    /// follow them while it is still covered.
    func noteLeft() {
        let covers = coversScreens
        session.noteLeft(landsCursor: covers)
        guard covers else { return }
        (presentingVC as? any PlaybackOrigin)?.playerMovedOn(self)
    }

    /// Whether the player is over the screens it was opened from, so the viewer comes back to them when it goes. A player in
    /// the bar, or one left in Picture in Picture after its full screen closed, covers nothing.
    var coversScreens: Bool {
        !isDocked && (screen ?? playerVC)?.presentingViewController != nil
    }

    func removeUpNextOverlay() {
        upNextOverlay?.dismiss()
        upNextOverlay = nil
        shownUpNext = nil
        session.setUpNextVisible(false)
    }

    /// Ends playback once the full screen has gone without docking. The system player's own dismissal has already happened by the
    /// time this runs; a screen of the app's own that was still up has not, so it is taken away here rather than left emptied out
    /// with nothing to close it.
    func finishAfterDismissal() async {
        guard !isFinishing else { return }
        isFinishing = true
        session.noteLeft()
        let candidate: UIViewController? = screen ?? playerVC
        candidate?.presentingViewController?.dismiss(animated: true)
        await end()
    }

    /// Takes the controls down now and ends the playback behind them.
    private func end() async {
        tearDown()
        let ending = Task { await stopPlayback() }
        self.ending = ending
        await ending.value
    }

    private func tearDown() {
        isDocked = false
        dock?.release(self)
        removeUpNextOverlay()
        removePostPlay(dismissing: false)
        dropAfterword(dismissing: false)
        stopDeck()
        dropFloatingPicture()
        moreButton?.remove()
        moreButton = nil
        floatingSkip?.dismiss(animated: false)
        floatingSkip = nil
        scrubPreview?.remove()
        scrubPreview = nil
        surface?.tearDown()
        surface = nil
        shownSkip = nil
        removeSkipToast(animated: false)
        advanceIndicator?.hide()
        advanceIndicator = nil
        pendingUpNext = nil
        titleDetailTask?.cancel()
        eventsTask?.cancel()
        eventsTask = nil
        if let foregroundObserver {
            NotificationCenter.default.removeObserver(foregroundObserver)
        }
        foregroundObserver = nil
        suspensionObservers.forEach { NotificationCenter.default.removeObserver($0) }
        suspensionObservers.removeAll()
    }

    /// Stops the session and reports where it ended. The last frame stays on the player until the player has left the screen.
    private func stopPlayback() async {
        let player = session.player
        let finalPosition = await session.stop(keepsLastFrame: true)
        Self.release(player, from: playerVC)

        if request.offline != nil, let finalPosition {
            DownloadManager.shared.recordOfflineProgress(
                ratingKey: request.ratingKey,
                positionSecs: finalPosition,
                finished: session.hasFinished(at: finalPosition),
                deleteIfWatched: true
            )
        }

        nowPlaying?.clear()
        nowPlaying = nil

        playerVC = nil
        screen = nil
        isPresenting = false
        windowTabBar?.updateWindowTitle()
        if !request.isExtra {
            PlaybackOffer.playerClosed(finished: finalPosition.map(session.hasFinished(at:)) ?? false, over: presentingVC)
        }
    }

    /// Empties `player` once `screen` has gone, so the picture does not turn black on its way out.
    private static func release(_ player: AVPlayer?, from screen: AVPlayerViewController?) {
        Task {
            for _ in 0..<40 where screen?.viewIfLoaded?.window != nil {
                try? await Task.sleep(for: .milliseconds(50))
            }
            screen?.player = nil
            player?.replaceCurrentItem(with: nil)
        }
    }

    /// The main screen of the window this player plays in, whose title follows what it shows.
    private var windowTabBar: TabBarController? {
        dock?.tabBarController ?? presentingVC?.tabBarController as? TabBarController
    }
}

/// A screen the player opens over that moves on with the viewer: an episode's page follows them to the next one.
@MainActor
protocol PlaybackOrigin: UIViewController {
    /// The viewer left a title of the player covering this screen, for the next one or for good (`RecentPlayback` has it).
    func playerMovedOn(_ coordinator: PlayerCoordinator)
}

/// The system player, which says when its window has been given a new shape: a phone folded open while something plays hands the
/// picture to the screen that lays the deck under the crease, so the controls and the letterboxing follow the hand that holds it.
private final class FoldAwarePlayerViewController: AVPlayerViewController {
    var onLayout: (() -> Void)?

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        onLayout?()
    }
}
