import AVFoundation
import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import MidgarCore
import UIKit

/// Clips on the Apple TV: scenes cut from the viewer's own library (`LibraryClips`) filling the screen one at a time, each in
/// a loop. Up and down on the remote move between clips, Play/Pause or Select on the focused button starts the whole title
/// at the moment on screen, and Menu closes the reel. Home plays the title or opens its page once the reel has closed, and
/// every transcode ends when its clip is left.
final class TVClipsViewController: UIViewController {
    private let env: TVAppEnvironment
    private let load: () async -> [LibraryClip]
    private let onPlay: (PlexMetadata, Double) -> Void
    private let onDetails: (PlexMetadata) -> Void
    private var clips: [LibraryClip] = []
    private var players: [String: ClipPlayer] = [:]
    private var source: TopShelfBuilder.Source?
    private var index = 0
    private var loadTask: Task<Void, Never>?
    private var artTask: Task<Void, Never>?
    private let artView = UIImageView()
    private let videoView = TVClipVideoView()
    private let scrim = CAGradientLayer()
    private let progressView = UIProgressView(progressViewStyle: .default)
    private let headerLabel = UILabel()
    private let countLabel = UILabel()
    private let eyebrowLabel = UILabel()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    private lazy var playButton = TVButton.make(.primary, title: ClipsCopy.playFromHere, symbol: "play.fill") { [weak self] in self?.playFromHere() }
    private lazy var detailsButton = TVButton.make(.glass, title: String(localized: "Details"), symbol: "info.circle") { [weak self] in self?.openDetails() }
    private let infoStack = UIStackView()
    private let stateLabel = UILabel()

    init(
        env: TVAppEnvironment,
        load: @escaping () async -> [LibraryClip],
        onPlay: @escaping (PlexMetadata, Double) -> Void,
        onDetails: @escaping (PlexMetadata) -> Void
    ) {
        self.env = env
        self.load = load
        self.onPlay = onPlay
        self.onDetails = onDetails
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        loadTask?.cancel()
        artTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.accessibilityIdentifier = "clips"
        buildStage()
        buildInfo()
        addRemoteGestures()
        show(state: String(localized: "Loading…"))
        loadTask = Task { [weak self] in await self?.loadClips() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("clips")
        settle()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        players.values.forEach { $0.pause() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed { releasePlayers() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        scrim.frame = view.bounds
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [playButton] }

    // MARK: - Building

    private func buildStage() {
        artView.contentMode = .scaleAspectFill
        artView.clipsToBounds = true
        artView.alpha = 0.55
        videoView.playerLayer.videoGravity = .resizeAspect
        scrim.colors = [UIColor.black.withAlphaComponent(0.55).cgColor, UIColor.clear.cgColor, UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.85).cgColor]
        scrim.locations = [0, 0.22, 0.5, 1]
        progressView.progressTintColor = Theme.Color.accent
        progressView.trackTintColor = UIColor.white.withAlphaComponent(0.2)
        [artView, videoView].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview($0)
            NSLayoutConstraint.activate([
                $0.topAnchor.constraint(equalTo: view.topAnchor),
                $0.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                $0.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                $0.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
        }
        view.layer.addSublayer(scrim)
        progressView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(progressView)
        NSLayoutConstraint.activate([
            progressView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            progressView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            progressView.heightAnchor.constraint(equalToConstant: 6),
        ])
    }

    private func buildInfo() {
        headerLabel.text = "\(ClipsCopy.title) · \(ClipsCopy.spoilerNote)"
        headerLabel.font = TVFont.control
        headerLabel.textColor = UIColor.white.withAlphaComponent(0.8)
        countLabel.font = TVFont.control
        countLabel.textColor = UIColor.white.withAlphaComponent(0.8)
        eyebrowLabel.font = TVFont.eyebrow
        eyebrowLabel.textColor = Theme.Color.accent
        titleLabel.font = Theme.Font.title1
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 2
        metaLabel.font = TVFont.screenSummary
        metaLabel.textColor = UIColor.white.withAlphaComponent(0.8)
        stateLabel.font = TVFont.screenSummary
        stateLabel.textColor = .white
        stateLabel.textAlignment = .center
        stateLabel.numberOfLines = 0
        playButton.accessibilityIdentifier = "clips.play"
        detailsButton.accessibilityIdentifier = "clips.details"
        let buttons = UIStackView(arrangedSubviews: [playButton, detailsButton])
        buttons.spacing = Theme.Space.m
        buttons.alignment = .center
        infoStack.axis = .vertical
        infoStack.alignment = .leading
        infoStack.spacing = Theme.Space.xs
        [eyebrowLabel, titleLabel, metaLabel, buttons].forEach(infoStack.addArrangedSubview)
        infoStack.setCustomSpacing(Theme.Space.l, after: metaLabel)
        [headerLabel, countLabel, infoStack, stateLabel].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview($0)
        }
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            headerLabel.topAnchor.constraint(equalTo: safe.topAnchor),
            headerLabel.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            countLabel.firstBaselineAnchor.constraint(equalTo: headerLabel.firstBaselineAnchor),
            countLabel.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            infoStack.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            infoStack.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor),
            infoStack.widthAnchor.constraint(lessThanOrEqualToConstant: 1200),
            infoStack.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
            stateLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stateLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stateLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 1100),
        ])
    }

    /// Up and down on the remote's surface or its arrows move between clips; focus moves only across the buttons.
    private func addRemoteGestures() {
        for (direction, step) in [(UISwipeGestureRecognizer.Direction.up, 1), (.down, -1)] {
            let swipe = UISwipeGestureRecognizer(target: self, action: step > 0 ? #selector(nextClip) : #selector(previousClip))
            swipe.direction = direction
            view.addGestureRecognizer(swipe)
        }
        for (press, step) in [(UIPress.PressType.downArrow, 1), (.upArrow, -1)] {
            let tap = UITapGestureRecognizer(target: self, action: step > 0 ? #selector(nextClip) : #selector(previousClip))
            tap.allowedPressTypes = [NSNumber(value: press.rawValue)]
            view.addGestureRecognizer(tap)
        }
        let playPause = UITapGestureRecognizer(target: self, action: #selector(playPausePressed))
        playPause.allowedPressTypes = [NSNumber(value: UIPress.PressType.playPause.rawValue)]
        view.addGestureRecognizer(playPause)
    }

    // MARK: - Loading

    private func loadClips() async {
        let machine = ServerBootstrap.connection()?.machineIdentifier ?? ""
        let source = await ClipPlayer.source(api: env.api, machineIdentifier: machine)
        let clips = await load()
        guard !Task.isCancelled else { return }
        self.source = source
        self.clips = clips
        MidgarLog.notice("Clips opened with \(clips.count) scenes", category: .ui)
        guard !clips.isEmpty else {
            show(state: "\(ClipsCopy.emptyTitle)\n\(ClipsCopy.emptyMessage)")
            return
        }
        show(state: nil)
        settle()
    }

    private func show(state: String?) {
        stateLabel.text = state
        stateLabel.isHidden = state == nil
        infoStack.isHidden = state != nil
        countLabel.isHidden = state != nil
    }

    // MARK: - Playing

    /// Shows and plays the clip at `index`, buffers the next one and lets every other go, ending its transcode.
    private func settle() {
        guard clips.indices.contains(index), let source, view.window != nil, presentedViewController == nil, !isBeingDismissed else { return }
        let clip = clips[index]
        let kept = [index, index + 1].filter(clips.indices.contains).map { clips[$0] }
        let keptIDs = Set(kept.map(\.id))
        for (id, player) in players where !keptIDs.contains(id) {
            player.release()
            players[id] = nil
        }
        for next in kept where players[next.id] == nil {
            players[next.id] = ClipPlayer(clip: next, api: env.api, source: source)
        }
        for (id, player) in players where id != clip.id {
            player.prepare()
            player.pause()
        }
        guard let player = players[clip.id] else { return }
        describe(clip)
        progressView.setProgress(0, animated: false)
        player.onProgress = { [weak self] fraction in
            guard let self, self.clips[safe: self.index]?.id == clip.id else { return }
            self.progressView.setProgress(Float(fraction), animated: false)
        }
        videoView.playerLayer.player = player.player
        player.play()
    }

    private func describe(_ clip: LibraryClip) {
        let model = HomeCardModel(item: clip.item, bucket: Self.bucket(for: clip.origin), layout: .landscape)
        eyebrowLabel.text = ClipsCopy.origin(clip.origin).localizedUppercase
        titleLabel.text = model.title
        metaLabel.text = [model.subtitle, model.trailingText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        countLabel.attributedText = Self.count(index + 1, of: clips.count)
        countLabel.accessibilityLabel = "\(index + 1) / \(clips.count)"
        eyebrowLabel.accessibilityLabel = ClipsCopy.origin(clip.origin)
        titleLabel.accessibilityIdentifier = "clips.title.\(clip.item.id)"
        loadArt(clip.item.art ?? clip.item.grandparentArt ?? model.imagePath)
    }

    /// "1 / 23" after the remote's up and down, which is how the reel moves.
    private static func count(_ number: Int, of total: Int) -> NSAttributedString {
        let text = NSMutableAttributedString()
        if let symbol = UIImage(systemName: "chevron.up.chevron.down", withConfiguration: UIImage.SymbolConfiguration(font: TVFont.control)) {
            text.append(NSAttributedString(attachment: NSTextAttachment(image: symbol.withTintColor(UIColor.white.withAlphaComponent(0.8), renderingMode: .alwaysOriginal))))
            text.append(NSAttributedString(string: "  "))
        }
        text.append(NSAttributedString(string: "\(number) / \(total)"))
        return text
    }

    private static func bucket(for origin: LibraryClip.Origin) -> HomeBucket {
        switch origin {
        case .leftOff: .continueWatching
        case .nextEpisode: .upNext
        case .unwatched: .recentlyAdded
        }
    }

    private func loadArt(_ path: String?) {
        artTask?.cancel()
        artView.image = nil
        guard let path else { return }
        artTask = Task { [weak self] in
            let image = await ImageLoader.shared.loadBackdrop(path: path, width: 1920)
            guard !Task.isCancelled else { return }
            self?.artView.image = image
        }
    }

    private func move(by step: Int) {
        let target = index + step
        guard clips.indices.contains(target) else { return }
        players[clips[index].id]?.pause()
        index = target
        if TVMotion.animationsEnabled {
            UIView.transition(with: view, duration: 0.25, options: [.transitionCrossDissolve, .allowUserInteraction]) { self.settle() }
        } else {
            settle()
        }
    }

    @objc private func nextClip() { move(by: 1) }
    @objc private func previousClip() { move(by: -1) }
    @objc private func playPausePressed() { playFromHere() }

    private func releasePlayers() {
        players.values.forEach { $0.release() }
        players.removeAll()
        videoView.playerLayer.player = nil
    }

    /// Closes the reel and has Home play the whole title from the moment the clip shows.
    private func playFromHere() {
        guard let clip = clips[safe: index] else { return }
        let position = players[clip.id]?.position ?? clip.start
        MidgarLog.notice("Clips play ratingKey=\(clip.item.id) from \(Int(position)) s (\(clip.origin))", category: .playback)
        releasePlayers()
        let onPlay = onPlay
        dismiss(animated: TVMotion.animationsEnabled) { onPlay(clip.item, position) }
    }

    private func openDetails() {
        guard let clip = clips[safe: index] else { return }
        releasePlayers()
        let onDetails = onDetails
        dismiss(animated: TVMotion.animationsEnabled) { onDetails(clip.item) }
    }
}

/// A view whose layer is an `AVPlayerLayer`, so the picture follows the view's size.
final class TVClipVideoView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        // swiftlint:disable:next force_cast
        layer as! AVPlayerLayer
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
