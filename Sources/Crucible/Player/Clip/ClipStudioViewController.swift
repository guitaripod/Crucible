import AVFoundation
import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import MidgarCore
@preconcurrency import UIKit

/// The clip editor over the paused player: the clip as it will look, the scene to cut it from, what can be done to it, and where it
/// goes. A tall window stacks them; a wide one puts the tools beside the picture.
@MainActor
final class ClipStudioViewController: UIViewController {
    var onClose: (() -> Void)?
    /// A clip went where its maker wanted it: into Photos, or to somebody.
    var onDelivered: (() -> Void)?

    let studio: ClipStudio
    private let stills: (any ScrubStillSource)?
    let stage: ClipStageView
    let timeline = ClipTimelineView()
    private let tools: ClipToolsView
    private let header = UIStackView()
    private let transport = UIStackView()
    private let actions = UIStackView()
    private let left = UIStackView()
    private let right = UIStackView()
    private let root = UIStackView()
    private let hint = UILabel()
    private let progress = UIProgressView(progressViewStyle: .bar)
    private let closeButton = ThemeButton.icon(symbol: "xmark", label: String(localized: "Close"))
    private let playButton = ThemeButton.icon(symbol: "play.fill", label: String(localized: "Play"))
    private let earlierButton = ThemeButton.icon(symbol: "backward.end.fill", label: ClipStudioCopy.earlier)
    private let laterButton = ThemeButton.icon(symbol: "forward.end.fill", label: ClipStudioCopy.later)
    private let saveButton = UIButton(configuration: ThemeButton.glassConfiguration(title: String(localized: "Save"), symbol: "square.and.arrow.down"))
    private let shareButton = ThemeButton.primary(title: String(localized: "Share"), symbol: "square.and.arrow.up")
    private var sideWidth: NSLayoutConstraint?
    private var stageHeight: NSLayoutConstraint?
    private var margins: [NSLayoutConstraint] = []
    private var exporting: Task<Void, Never>?
    private var samples: Task<Void, Never>?
    private var sampledAt: Double?
    private var gripStart = ClipPlacement()
    private var isExpanded = false
    private var hinted: ClipShape?
    private var hinting: Task<Void, Never>?
    private var arranged: Arrangement?

    private struct Arrangement: Equatable {
        let size: CGSize
        let safe: UIEdgeInsets
        let crease: CGRect?
        let isExpanded: Bool
    }

    init(studio: ClipStudio, film: AVPlayer?, stills: (any ScrubStillSource)?) {
        self.studio = studio
        self.stills = stills
        stage = ClipStageView(preview: studio.preview, film: film)
        tools = ClipToolsView(offersSubtitles: studio.offersSubtitles)
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
        modalPresentationCapturesStatusBarAppearance = true
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var prefersStatusBarHidden: Bool { traitCollection.verticalSizeClass == .compact }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { presentingViewController?.supportedInterfaceOrientations ?? .all }
    override var canBecomeFirstResponder: Bool { true }

    // MARK: - Building

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.accessibilityIdentifier = "clip.studio"
        view.accessibilityViewIsModal = true
        buildParts()
        buildColumns()
        connect()
        timeline.show(scene: studio.window)
        timeline.show(trim: studio.trim)
        timeline.show(position: studio.preview.position)
        stage.show(studio.phase)
        tools.show(studio.recipe)
        showFormat()
        refreshSteps()
        refreshSamples()
        studio.open()
    }

    private func buildParts() {
        let heading = UILabel()
        heading.text = ClipStudioCopy.make
        heading.font = Theme.Font.scaled(.headline, 17, .semibold, maximum: 24)
        heading.textColor = Theme.Color.label
        heading.textAlignment = .center
        heading.accessibilityTraits = .header
        let balance = UIView()
        balance.widthAnchor.constraint(equalToConstant: Theme.Size.iconButton).isActive = true
        header.addArrangedSubview(closeButton)
        header.addArrangedSubview(heading)
        header.addArrangedSubview(balance)
        header.alignment = .center

        hint.font = Theme.Font.footnote
        hint.textColor = Theme.Color.labelSecondary
        hint.textAlignment = .center
        hint.text = ClipStudioCopy.moveHint
        hint.adjustsFontSizeToFitWidth = true
        hint.minimumScaleFactor = 0.7
        hint.numberOfLines = 2
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for button in [earlierButton, playButton, laterButton] { button.setContentHuggingPriority(.required, for: .horizontal) }
        let center = UIStackView(arrangedSubviews: [hint])
        transport.addArrangedSubview(playButton)
        transport.addArrangedSubview(center)
        transport.addArrangedSubview(earlierButton)
        transport.addArrangedSubview(laterButton)
        transport.alignment = .center
        transport.spacing = Theme.Space.xs

        for button in [saveButton, shareButton] { button.isPointerInteractionEnabled = true }
        saveButton.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Size.primaryButtonHeight).isActive = true
        actions.addArrangedSubview(saveButton)
        actions.addArrangedSubview(shareButton)
        actions.distribution = .fillEqually
        actions.spacing = Theme.Space.s
        progress.progressTintColor = Theme.Color.accent
        progress.trackTintColor = Theme.Color.surfaceHigh
        progress.alpha = 0

        closeButton.accessibilityIdentifier = "clip.close"
        playButton.accessibilityIdentifier = "clip.play"
        earlierButton.accessibilityIdentifier = "clip.earlier"
        laterButton.accessibilityIdentifier = "clip.later"
        saveButton.accessibilityIdentifier = "clip.save"
        shareButton.accessibilityIdentifier = "clip.share"
    }

    private func buildColumns() {
        for column in [left, right] {
            column.axis = .vertical
            column.spacing = Theme.Space.s
        }
        root.addArrangedSubview(left)
        root.addArrangedSubview(right)
        root.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(root)
        stage.setContentHuggingPriority(.init(1), for: .vertical)
        stage.setContentCompressionResistancePriority(.init(1), for: .vertical)
        margins = [
            root.topAnchor.constraint(equalTo: view.topAnchor),
            root.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            view.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        ]
        NSLayoutConstraint.activate(margins)
        sideWidth = right.widthAnchor.constraint(equalToConstant: 320)
        stageHeight = stage.heightAnchor.constraint(equalToConstant: 200)
    }

    private func connect() {
        studio.onChange = { [weak self] change in self?.studioChanged(change) }
        studio.preview.onTime = { [weak self] seconds in self?.timeline.show(position: seconds) }
        studio.preview.onPlaying = { [weak self] playing in self?.show(playing: playing) }
        studio.preview.onSwitch = { [weak self] in
            guard let self else { return }
            stage.show(quick: studio.preview.showsQuick)
        }
        stage.onTogglePlayback = { [weak self] in self?.togglePlayback() }
        stage.onRetry = { [weak self] in self?.studio.retry() }
        stage.canGrip = { [weak self] in self.map { $0.studio.aspect != nil && $0.exporting == nil } ?? false }
        stage.onGripBegan = { [weak self] in
            guard let self else { return }
            gripStart = studio.recipe.placement
        }
        stage.onGrip = { [weak self] anchor, scale, moved in
            guard let self, studio.grip(from: gripStart, at: anchor, scale: scale, moved: moved) else { return }
            Haptics.selection()
        }
        stage.onGripEnded = { [weak self] in self?.studio.letGo() }
        stage.wholeButton.addAction(UIAction { [weak self] _ in
            Haptics.selection()
            self?.studio.toggleWhole()
        }, for: .primaryActionTriggered)
        stage.expandButton.addAction(UIAction { [weak self] _ in self?.setExpanded(self?.isExpanded == false) }, for: .primaryActionTriggered)
        timeline.standIn = { [weak self] seconds in self?.stills?.still(at: seconds)?.image }
        stills?.onChange = { [weak self] in
            guard let self, studio.thumbs.isEmpty || studio.phase == .loading else { return }
            timeline.refreshStandIns()
            refreshSamples()
        }
        timeline.onGrab = { [weak self] _ in
            guard let self else { return }
            view.endEditing(true)
        }
        timeline.onMove = { [weak self] grab, seconds in self?.move(grab, to: seconds) }
        timeline.onRelease = { [weak self] _ in
            guard let self else { return }
            studio.settle()
            refreshSamples()
        }
        tools.onEdit = { [weak self] edit in self?.studio.change(edit) }
        tools.onShape = { [weak self] shape in self?.studio.choose(shape) }
        closeButton.addAction(UIAction { [weak self] _ in self?.askToClose() }, for: .primaryActionTriggered)
        playButton.addAction(UIAction { [weak self] _ in self?.togglePlayback() }, for: .primaryActionTriggered)
        earlierButton.addAction(UIAction { [weak self] _ in self?.step(.earlier) }, for: .primaryActionTriggered)
        laterButton.addAction(UIAction { [weak self] _ in self?.step(.later) }, for: .primaryActionTriggered)
        saveButton.addAction(UIAction { [weak self] _ in self?.save() }, for: .primaryActionTriggered)
        shareButton.addAction(UIAction { [weak self] _ in self?.share() }, for: .primaryActionTriggered)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
        MidgarSignals.noteScreen("player_clip_studio", feature: true)
    }

    override func accessibilityPerformEscape() -> Bool {
        askToClose()
        return true
    }

    // MARK: - Layout

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        arrange()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        arrange()
    }

    private func arrange() {
        let next = Arrangement(size: view.bounds.size, safe: view.safeAreaInsets, crease: FoldRegion.division(in: view), isExpanded: isExpanded)
        guard next != arranged, next.size.width > 0 else { return }
        arranged = next
        guard !isExpanded else { return fillWindow(with: stage) }
        let laptop = next.crease.flatMap { FoldRegion.isHorizontal($0) && $0.minY > next.size.height * 0.25 && $0.maxY < next.size.height * 0.75 ? $0 : nil }
        let isWide = next.size.width > next.size.height && laptop == nil
        let margin = Theme.Space.m
        let insets = UIEdgeInsets(
            top: max(next.safe.top, isWide ? Theme.Space.s : Theme.Space.xs), left: max(next.safe.left, margin),
            bottom: max(next.safe.bottom, Theme.Space.s), right: max(next.safe.right, margin)
        )
        for (constraint, value) in zip(margins, [insets.top, insets.left, insets.bottom, insets.right]) { constraint.constant = value }
        fill(left, with: isWide ? [stage, transport, timeline] : [header, stage, transport, timeline])
        fill(right, with: isWide ? [header, flexible, tools, progress, actions] : [tools, progress, actions])
        root.axis = isWide ? .horizontal : .vertical
        root.spacing = isWide ? Theme.Space.l : Theme.Space.s
        sideWidth?.isActive = isWide
        stageHeight?.isActive = false
        left.setCustomSpacing(UIStackView.spacingUseDefault, after: stage)
        if isWide {
            let book = next.crease.flatMap { !FoldRegion.isHorizontal($0) && $0.minX > next.size.width * 0.25 && $0.maxX < next.size.width * 0.75 ? $0 : nil }
            sideWidth?.constant = book.map { next.size.width - $0.maxX - insets.right } ?? min(max(next.size.width * 0.36, 290), 420)
            if let book { root.spacing = max(book.width, Theme.Space.l) }
        } else if let laptop {
            stageHeight?.constant = max(laptop.minY - insets.top - Theme.Size.iconButton - Theme.Space.s, 80)
            stageHeight?.isActive = true
            left.setCustomSpacing(laptop.height + Theme.Space.s, after: stage)
        }
        setNeedsStatusBarAppearanceUpdate()
    }

    private func fillWindow(with stage: UIView) {
        margins.forEach { $0.constant = 0 }
        fill(left, with: [stage])
        fill(right, with: [])
        sideWidth?.isActive = false
        stageHeight?.isActive = false
        root.spacing = 0
    }

    private let flexible: UIView = {
        let view = UIView()
        view.setContentHuggingPriority(.init(1), for: .vertical)
        return view
    }()

    private func fill(_ column: UIStackView, with views: [UIView]) {
        guard column.arrangedSubviews != views else { return }
        column.arrangedSubviews.forEach { $0.removeFromSuperview() }
        views.forEach(column.addArrangedSubview)
    }

    // MARK: - Following the studio

    private func studioChanged(_ change: ClipStudio.Change) {
        switch change {
        case .phase:
            stage.show(studio.phase)
            refreshButtons()
        case .trim:
            timeline.show(trim: studio.trim)
        case .recipe:
            tools.show(studio.recipe)
            showFormat()
        case .thumbs:
            timeline.show(thumbs: studio.thumbs)
            showFormat()
            refreshSamples()
        case .interest:
            sampledAt = nil
            refreshSamples()
        case .window:
            timeline.show(thumbs: [])
            timeline.show(scene: studio.window)
            timeline.show(trim: studio.trim)
            timeline.show(position: studio.preview.position)
            sampledAt = nil
            refreshSteps()
        }
    }

    /// Says what the format is for and how the picture is placed in it, and offers the other way to lay it there.
    private func showFormat() {
        let shape = studio.recipe.shape
        stage.shape = shape
        stage.show(canShowWhole: studio.canShowWhole, showsWhole: studio.showsWhole)
        guard hinted != shape else { return }
        hinted = shape
        hinting?.cancel()
        guard let purpose = ClipStudioCopy.purpose(of: shape) else { return say(ClipStudioCopy.moveHint) }
        say(purpose)
        hinting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.say(ClipStudioCopy.moveHint)
        }
    }

    private func say(_ text: String) {
        guard hint.text != text else { return }
        UIView.transition(with: hint, duration: 0.25, options: .transitionCrossDissolve) { [hint] in hint.text = text }
    }

    /// Shows the clip alone on the whole screen, playing, or brings its tools back.
    private func setExpanded(_ expands: Bool) {
        guard expands != isExpanded, exporting == nil else { return }
        Haptics.light()
        view.endEditing(true)
        isExpanded = expands
        stage.show(isExpanded: expands)
        let change = { [self] in
            arrange()
            view.layoutIfNeeded()
        }
        if UIAccessibility.isReduceMotionEnabled { change() } else {
            UIView.animate(withDuration: 0.38, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0, options: .beginFromCurrentState, animations: change)
        }
        if expands, studio.phase == .ready, !studio.preview.isPlaying { studio.preview.play() }
    }

    private func refreshSteps() {
        earlierButton.isEnabled = studio.canMove(.earlier) && exporting == nil
        laterButton.isEnabled = studio.canMove(.later) && exporting == nil
    }

    private func refreshButtons() {
        let canWork = studio.phase == .ready && exporting == nil
        playButton.isEnabled = canWork
        saveButton.isEnabled = canWork
        shareButton.isEnabled = canWork
        refreshSteps()
        for part in [timeline, tools] as [UIView] { part.isUserInteractionEnabled = exporting == nil }
    }

    /// Shows every look on the clip's first frame, again once a nearer picture of it is here or it has moved far enough to look
    /// different. The scrubber's own still stands in for it until the scene has come.
    private func refreshSamples() {
        let place = studio.trim.start
        let nearest = studio.thumbs.map(\.seconds).min { abs($0 - place) < abs($1 - place) }
        let standIn = nearest == nil ? stills?.still(at: place)?.image.cgImage : nil
        guard nearest != nil || standIn != nil else { return }
        if let sampledAt, abs(sampledAt - (nearest ?? sampledAt)) < 1 { return }
        sampledAt = nearest
        samples?.cancel()
        samples = Task { [weak self] in
            var drawn: [ClipLook: CGImage] = [:]
            for look in ClipLook.allCases {
                guard !Task.isCancelled, let self else { return }
                drawn[look] = studio.sample(of: look, standIn: standIn)
                await Task.yield()
            }
            guard !Task.isCancelled, let self else { return }
            tools.show(samples: drawn)
            guard let aspect = studio.aspect ?? standIn.map({ Double($0.width) / Double($0.height) }) else { return }
            var formats: [ClipShape: CGImage] = [:]
            for shape in ClipShape.offered(for: aspect) { formats[shape] = studio.sample(of: shape, standIn: standIn) }
            tools.show(formats: formats, of: aspect)
        }
    }

    // MARK: - Cutting and playing

    private func move(_ grab: ClipTimelineView.Grab, to seconds: Double) -> ClipTrim.Stop? {
        defer { timeline.show(position: studio.preview.position) }
        switch grab {
        case .start: return studio.moveStart(to: seconds)
        case .end: return studio.moveEnd(to: seconds)
        case .whole: return studio.slide(to: seconds)
        case .playhead:
            studio.scrub(to: seconds)
            return nil
        }
    }

    private func step(_ direction: ClipWindow.Direction) {
        Haptics.light()
        studio.move(direction)
    }

    func togglePlayback() {
        guard studio.phase == .ready, exporting == nil else { return }
        Haptics.light()
        studio.preview.toggle()
    }

    private func show(playing: Bool) {
        playButton.configuration?.image = UIImage(systemName: playing ? "pause.fill" : "play.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium))
        playButton.accessibilityLabel = playing ? String(localized: "Pause") : String(localized: "Play")
    }

    // MARK: - Keys

    /// An editor's own keys: the arrows step through frames, I and O put the ends of the clip where the playhead is.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard let key = presses.first?.key, key.modifierFlags.isDisjoint(with: [.command, .control, .alternate]), exporting == nil else {
            return super.pressesBegan(presses, with: event)
        }
        let here = studio.preview.position
        let frame = 1 / (studio.preview.material?.frameRate ?? 24)
        let step = key.modifierFlags.contains(.shift) ? 1 : frame
        switch key.keyCode {
        case .keyboardLeftArrow: nudge(to: here - step)
        case .keyboardRightArrow: nudge(to: here + step)
        case .keyboardI: cut { _ = studio.moveStart(to: here) }
        case .keyboardO: cut { _ = studio.moveEnd(to: here) }
        default: super.pressesBegan(presses, with: event)
        }
    }

    private func nudge(to seconds: Double) {
        studio.scrub(to: seconds)
        studio.settle()
        timeline.show(position: studio.preview.position)
    }

    private func cut(_ change: () -> Void) {
        change()
        studio.settle()
        refreshSamples()
    }

    // MARK: - Where it goes

    private func save() {
        finish { [weak self] url in
            guard let self else { return }
            switch await PhotoLibrarySaver.save(videoAt: url) {
            case .saved:
                Haptics.success()
                onDelivered?()
                TraktToast.show(ClipStudioCopy.saved, symbol: "checkmark", in: view)
                UIAccessibility.post(notification: .announcement, argument: ClipStudioCopy.saved)
            case .denied:
                Haptics.error()
                presentPhotosDenied(ClipStudioCopy.allowPhotos)
            case .failed:
                Haptics.error()
                presentSimpleAlert(title: ClipStudioCopy.saveFailed, message: ClipStudioCopy.saveFailedHint)
            }
        }
    }

    private func share() {
        finish { [weak self] url in
            guard let self else { return }
            let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            sheet.popoverPresentationController?.sourceItem = shareButton
            sheet.completionWithItemsHandler = { [weak self] activity, completed, _, _ in
                if completed { self?.onDelivered?() }
                MidgarLog.notice("Clip: share sheet closed completed=\(completed) activity=\(activity?.rawValue ?? "none")", category: .playback)
            }
            present(sheet, animated: true)
        }
    }

    /// Writes the clip and hands the file to `use`. One that was not changed since is there at once.
    func finish(_ use: @escaping @MainActor (URL) async -> Void) {
        guard exporting == nil, studio.phase == .ready else { return }
        view.endEditing(true)
        Haptics.light()
        progress.setProgress(0, animated: false)
        UIAccessibility.post(notification: .announcement, argument: ClipStudioCopy.making)
        UIView.animate(withDuration: 0.2) { [progress] in progress.alpha = 1 }
        exporting = Task { [weak self] in
            guard let self else { return }
            do {
                let url = try await studio.export { [weak self] part in self?.progress.setProgress(Float(part), animated: true) }
                endExport()
                await use(url)
            } catch {
                endExport()
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                MidgarLog.error("Clip: export failed: \(error.localizedDescription)", category: .playback)
                Haptics.error()
                presentSimpleAlert(title: ClipStudioCopy.makeFailed, message: error.localizedDescription)
            }
        }
        refreshButtons()
    }

    private func endExport() {
        exporting = nil
        refreshButtons()
        UIView.animate(withDuration: 0.2, delay: 0.15) { [progress] in progress.alpha = 0 }
    }

    // MARK: - Closing

    /// Closes the editor, asking first when that loses a clip somebody worked on.
    func askToClose() {
        guard presentedViewController == nil else { return }
        guard !isExpanded else { return setExpanded(false) }
        if let exporting {
            exporting.cancel()
            return
        }
        Haptics.light()
        guard studio.hasUnsavedWork else {
            onClose?()
            return
        }
        studio.preview.pause()
        let question = UIAlertController(title: ClipStudioCopy.discard, message: nil, preferredStyle: .actionSheet)
        question.addAction(UIAlertAction(title: String(localized: "Discard"), style: .destructive) { [weak self] _ in self?.onClose?() })
        question.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        question.popoverPresentationController?.sourceItem = closeButton
        present(question, animated: true)
    }

    /// Lets go of the scene, its files and both players.
    func tearDown() {
        exporting?.cancel()
        samples?.cancel()
        hinting?.cancel()
        stills?.onChange = nil
        studio.close()
    }

    #if DEBUG
    /// Turns the tools to their nth tab, for a walk.
    func debugShow(tab: Int) {
        guard let tab = ClipToolsView.Tab(rawValue: tab) else { return }
        tools.show(tab: tab, animated: false)
    }
    #endif
}
