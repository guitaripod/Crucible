import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import MidgarCore
import UIKit

/// Clips: one page at a time of scenes cut from the viewer's own library (`LibraryClips`), each playing in a loop, with the
/// whole title one press away from the moment on screen. Opened over Home, which plays the title or opens its page once the
/// feed has closed, so the player docks and a title's page opens where they always do. Home stays in the window underneath, so
/// closing the feed never lays Home out again mid-slide, and `onClose` tells it the feed is gone. The next clip buffers while
/// one plays, and every transcode ends when its clip is left.
final class ClipsViewController: UIViewController, UICollectionViewDelegate {
    private static let mutedKey = "clips.muted"
    private let api: APIClient
    private let load: () async -> [LibraryClip]
    private let onPlay: (PlexMetadata, Double) -> Void
    private let onDetails: (PlexMetadata) -> Void
    private let onClose: () -> Void
    private var clips: [LibraryClip] = []
    private var players: [String: ClipPlayer] = [:]
    private var source: TopShelfBuilder.Source?
    private var currentIndex = 0
    private var laidOutHeight: CGFloat = 0
    private var isMuted = UserDefaults.standard.bool(forKey: ClipsViewController.mutedKey)
    private var loadTask: Task<Void, Never>?
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private let closeButton = ThemeButton.icon(symbol: "xmark", label: String(localized: "Close"))
    private let muteButton = ThemeButton.icon(symbol: "speaker.wave.2.fill", label: ClipsCopy.mute)
    private let titleLabel = UILabel()
    private let noteLabel = UILabel()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: Self.pageLayout())

    init(
        api: APIClient,
        load: @escaping () async -> [LibraryClip],
        onPlay: @escaping (PlexMetadata, Double) -> Void,
        onDetails: @escaping (PlexMetadata) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.api = api
        self.load = load
        self.onPlay = onPlay
        self.onDetails = onDetails
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalPresentationCapturesStatusBarAppearance = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        loadTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .black
        view.accessibilityIdentifier = "clips"
        buildCollection()
        buildHeader()
        contentUnavailableConfiguration = UIContentUnavailableConfiguration.loading()
        loadTask = Task { [weak self] in await self?.loadClips() }
        NotificationCenter.default.addObserver(self, selector: #selector(appWillResignActive), name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appDidBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("clips")
        settle(on: currentIndex)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        hideCoveredScreen(true)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        players.values.forEach { $0.pause() }
        if isBeingDismissed { hideCoveredScreen(false) }
    }

    /// Home stays in the window under the feed, where VoiceOver would still find it: its elements are hidden while the feed
    /// covers it.
    private func hideCoveredScreen(_ hidden: Bool) {
        presentingViewController?.view.accessibilityElementsHidden = hidden
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isBeingDismissed else { return }
        releasePlayers()
        onClose()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let insets = chrome
        collectionView.visibleCells.compactMap { $0 as? ClipPageCell }.forEach { $0.chrome = insets }
        guard collectionView.bounds.height > 0, collectionView.bounds.height != laidOutHeight else { return }
        laidOutHeight = collectionView.bounds.height
        collectionView.collectionViewLayout.invalidateLayout()
        collectionView.layoutIfNeeded()
        scroll(to: currentIndex, animated: false)
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        let index = currentIndex
        coordinator.animate(alongsideTransition: { [weak self] _ in
            self?.collectionView.collectionViewLayout.invalidateLayout()
            self?.scroll(to: index, animated: false)
        })
    }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    // MARK: - Building

    /// One clip fills the page, and the feed moves a whole page at a time.
    /// One clip a page, each page the whole screen edge to edge. The page keeps its picture and words clear of the safe edges
    /// itself (`chrome`), so the layout insets nothing: insetting it too took the camera column off an iPhone Duo's outer
    /// display twice and left the picture a fifth narrower than the room beside it.
    private static func pageLayout() -> UICollectionViewLayout {
        let configuration = UICollectionViewCompositionalLayoutConfiguration()
        configuration.contentInsetsReference = .none
        return UICollectionViewCompositionalLayout(sectionProvider: { _, _ in
            let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(1))
            let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
            let section = NSCollectionLayoutSection(group: group)
            section.contentInsetsReference = .none
            return section
        }, configuration: configuration)
    }

    private func buildCollection() {
        collectionView.backgroundColor = .black
        collectionView.isPagingEnabled = true
        collectionView.showsVerticalScrollIndicator = false
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.delegate = self
        collectionView.accessibilityIdentifier = "clips.feed"
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let registration = UICollectionView.CellRegistration<ClipPageCell, String> { [weak self] cell, _, id in
            guard let self, let clip = clips.first(where: { $0.id == id }) else { return }
            cell.chrome = chrome
            cell.configure(clip, actions: ClipPageCell.Actions(
                play: { [weak self] in self?.playFromHere(clip) },
                details: { [weak self] in self?.openDetails(clip) }
            ))
            cell.attach(players[id])
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, id in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: id)
        }
    }

    private func buildHeader() {
        closeButton.accessibilityIdentifier = "clips.close"
        closeButton.addAction(UIAction { [weak self] _ in self?.close() }, for: .primaryActionTriggered)
        titleLabel.text = ClipsCopy.title
        titleLabel.font = Theme.Font.scaled(.headline, 17, .bold, maximum: 26)
        titleLabel.textColor = .white
        noteLabel.text = ClipsCopy.spoilerNote
        noteLabel.font = Theme.Font.scaled(.caption1, 12, .medium, maximum: 20)
        noteLabel.textColor = UIColor.white.withAlphaComponent(0.7)
        let words = UIStackView(arrangedSubviews: [titleLabel, noteLabel])
        words.axis = .vertical
        words.spacing = 1
        words.isAccessibilityElement = true
        words.accessibilityTraits = .header
        words.accessibilityLabel = "\(ClipsCopy.title). \(ClipsCopy.spoilerNote)"
        let header = UIStackView(arrangedSubviews: [closeButton, words])
        header.spacing = Theme.Space.s
        header.alignment = .center
        header.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(header)
        muteButton.accessibilityIdentifier = "clips.mute"
        muteButton.addAction(UIAction { [weak self] _ in self?.toggleMute() }, for: .primaryActionTriggered)
        muteButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(muteButton)
        showMuted()
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: Theme.Space.xs),
            header.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: Theme.Space.m),
            header.trailingAnchor.constraint(lessThanOrEqualTo: muteButton.leadingAnchor, constant: -Theme.Space.s),
            muteButton.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            muteButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -Theme.Space.m),
        ])
    }

    /// What each page keeps its words clear of: the screen's safe edges, and the close button and title above them.
    private var chrome: UIEdgeInsets {
        let safe = view.safeAreaInsets
        return UIEdgeInsets(top: safe.top + Theme.Size.iconButton + Theme.Space.s, left: safe.left, bottom: max(safe.bottom, Theme.Space.s), right: safe.right)
    }

    // MARK: - Loading

    private func loadClips() async {
        let machine = ServerBootstrap.connection()?.machineIdentifier ?? ""
        let source = await ClipPlayer.source(api: api, machineIdentifier: machine)
        let clips = await load()
        guard !Task.isCancelled else { return }
        self.source = source
        self.clips = clips
        MidgarLog.notice("Clips opened with \(clips.count) scenes", category: .ui)
        guard !clips.isEmpty else {
            var empty = UIContentUnavailableConfiguration.empty()
            empty.image = UIImage(systemName: "film.stack")
            empty.text = ClipsCopy.emptyTitle
            empty.secondaryText = ClipsCopy.emptyMessage
            contentUnavailableConfiguration = empty
            return
        }
        contentUnavailableConfiguration = nil
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        snapshot.appendItems(clips.map(\.id))
        await dataSource.apply(snapshot, animatingDifferences: false)
        settle(on: 0)
    }

    // MARK: - Playing

    /// Plays the clip at `index`, buffers the one after it and lets every other go, ending its transcode.
    private func settle(on index: Int) {
        guard clips.indices.contains(index), let source, view.window != nil, presentedViewController == nil, !isBeingDismissed else { return }
        currentIndex = index
        let kept = [index, index + 1].filter(clips.indices.contains).map { clips[$0] }
        let keptIDs = Set(kept.map(\.id))
        for (id, player) in players where !keptIDs.contains(id) {
            player.release()
            players[id] = nil
        }
        for clip in kept where players[clip.id] == nil {
            players[clip.id] = ClipPlayer(clip: clip, api: api, source: source)
        }
        for (id, player) in players {
            player.isMuted = isMuted
            if id == clips[index].id {
                player.play()
            } else {
                player.prepare()
                player.pause()
            }
        }
        collectionView.visibleCells.compactMap { $0 as? ClipPageCell }.forEach { $0.attach($0.clipID.flatMap { players[$0] }) }
        UIAccessibility.post(notification: .pageScrolled, argument: "\(index + 1) / \(clips.count)")
    }

    private func releasePlayers() {
        players.values.forEach { $0.release() }
        players.removeAll()
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        settle(on: pageIndex)
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        settle(on: pageIndex)
    }

    private var pageIndex: Int {
        let height = max(collectionView.bounds.height, 1)
        return min(max(Int((collectionView.contentOffset.y / height).rounded()), 0), max(clips.count - 1, 0))
    }

    private func scroll(to index: Int, animated: Bool) {
        guard clips.indices.contains(index) else { return }
        collectionView.setContentOffset(CGPoint(x: 0, y: CGFloat(index) * collectionView.bounds.height), animated: animated)
    }

    /// Moves `step` clips along, as a swipe does.
    func move(by step: Int) {
        let target = currentIndex + step
        guard clips.indices.contains(target) else { return }
        scroll(to: target, animated: !UIAccessibility.isReduceMotionEnabled)
        if UIAccessibility.isReduceMotionEnabled { settle(on: target) }
    }

    /// Closes the feed and has Home play the whole title from the moment the clip shows.
    func playFromHere(_ clip: LibraryClip? = nil) {
        guard let clip = clip ?? clips[safe: currentIndex] else { return }
        let position = players[clip.id]?.position ?? clip.start
        MidgarLog.notice("Clips play ratingKey=\(clip.item.id) from \(Int(position)) s (\(clip.origin))", category: .playback)
        Haptics.light()
        releasePlayers()
        let onPlay = onPlay
        dismiss(animated: true) { onPlay(clip.item, position) }
    }

    private func openDetails(_ clip: LibraryClip) {
        Haptics.selection()
        releasePlayers()
        let onDetails = onDetails
        dismiss(animated: true) { onDetails(clip.item) }
    }

    private func toggleMute() {
        isMuted.toggle()
        UserDefaults.standard.set(isMuted, forKey: Self.mutedKey)
        players.values.forEach { $0.isMuted = isMuted }
        showMuted()
    }

    /// The speaker in the header says whether the clips play with sound, the setting every clip shares.
    private func showMuted() {
        var config = muteButton.configuration
        config?.image = UIImage(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium))
        muteButton.configuration = config
        muteButton.accessibilityLabel = isMuted ? ClipsCopy.unmute : ClipsCopy.mute
    }

    func close() {
        releasePlayers()
        dismiss(animated: true)
    }

    @objc private func appWillResignActive() {
        players.values.forEach { $0.pause() }
    }

    @objc private func appDidBecomeActive() {
        guard view.window != nil else { return }
        settle(on: currentIndex)
    }

    // MARK: - Keyboard and VoiceOver

    override var keyCommands: [UIKeyCommand]? {
        let next = UIKeyCommand(title: String(localized: "Next Clip", comment: "Keyboard command in Clips that moves to the next scene"), action: #selector(nextClip), input: UIKeyCommand.inputDownArrow)
        let previous = UIKeyCommand(title: String(localized: "Previous Clip", comment: "Keyboard command in Clips that moves back to the scene before"), action: #selector(previousClip), input: UIKeyCommand.inputUpArrow)
        let play = UIKeyCommand(title: ClipsCopy.playFromHere, action: #selector(playCurrent), input: "\r")
        let close = UIKeyCommand(title: String(localized: "Close"), action: #selector(closeFromKeyboard), input: UIKeyCommand.inputEscape)
        [next, previous].forEach { $0.wantsPriorityOverSystemBehavior = true }
        return [next, previous, play, close]
    }

    @objc private func nextClip() { move(by: 1) }
    @objc private func previousClip() { move(by: -1) }
    @objc private func playCurrent() { playFromHere() }
    @objc private func closeFromKeyboard() { close() }

    override func accessibilityPerformEscape() -> Bool {
        close()
        return true
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
