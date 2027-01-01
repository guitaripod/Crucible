import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// One picture of Change Artwork over the whole screen: swipe to the next, pinch or double-tap to look closer, tap to clear
/// the buttons away. Use This Picture makes it the title's, and beside it are Save and Share.
final class ArtworkViewer: UIViewController {
    private let chooser: ArtworkChooser
    private let exporter: ArtworkExporter
    private let onUse: @MainActor (ArtworkViewer) async -> Void
    private let choices: [PlexArtworkChoice]
    private let isWide: Bool
    private let pager = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal, options: [.interPageSpacing: 20])
    private let captionLabel = UILabel()
    private let closeButton = ThemeButton.icon(symbol: "xmark", label: ArtworkCopy.close)
    private let shareButton = ThemeButton.icon(symbol: "square.and.arrow.up", label: ArtworkCopy.share, size: 50)
    private let saveButton = ThemeButton.icon(symbol: "square.and.arrow.down", label: ArtworkCopy.save, size: 50)
    private let useButton = ThemeButton.primary(title: ArtworkCopy.use)
    private let controls = UIStackView()
    private var isBusy = false
    private var showsControls = true

    init(chooser: ArtworkChooser, exporter: ArtworkExporter, onUse: @escaping @MainActor (ArtworkViewer) async -> Void) {
        self.chooser = chooser
        self.exporter = exporter
        self.onUse = onUse
        choices = chooser.choices
        isWide = chooser.place.isWide
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { !showsControls }

    /// Whether the picture is held close, when a downward drag looks around it instead of closing the viewer.
    var isZoomed: Bool { page?.isZoomed ?? false }

    private var page: ArtworkPage? { pager.viewControllers?.first as? ArtworkPage }
    private var index: Int { page?.index ?? 0 }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.accessibilityIdentifier = "artwork.viewer"
        installPager()
        installControls()
        let tap = TapGesture { [weak self] in self?.toggleControls() }
        tap.delegate = self
        view.addGestureRecognizer(tap)
        update()
    }

    private func installPager() {
        pager.dataSource = self
        pager.delegate = self
        let start = choices.firstIndex { $0.id == chooser.looked?.id } ?? 0
        if let first = makePage(start) { pager.setViewControllers([first], direction: .forward, animated: false) }
        addChild(pager)
        pager.view.frame = view.bounds
        pager.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(pager.view)
        pager.didMove(toParent: self)
    }

    private func installControls() {
        closeButton.accessibilityIdentifier = "artwork.close"
        shareButton.accessibilityIdentifier = "artwork.share"
        saveButton.accessibilityIdentifier = "artwork.save"
        useButton.accessibilityIdentifier = "artwork.use"
        closeButton.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .primaryActionTriggered)
        useButton.addAction(UIAction { [weak self] _ in
            self?.run(with: self?.useButton) { viewer, _ in await viewer.onUse(viewer) }
        }, for: .primaryActionTriggered)
        saveButton.addAction(UIAction { [weak self] _ in
            self?.run(with: self?.saveButton) { viewer, pick in await viewer.exporter.save([pick], from: viewer) }
        }, for: .primaryActionTriggered)
        shareButton.addAction(UIAction { [weak self] _ in
            self?.run(with: self?.shareButton) { viewer, pick in await viewer.exporter.share([pick], from: viewer, anchor: { [weak viewer] in viewer?.shareButton }) }
        }, for: .primaryActionTriggered)
        captionLabel.font = Theme.Font.footnoteSemibold
        captionLabel.adjustsFontForContentSizeCategory = true
        captionLabel.textColor = .white
        captionLabel.textAlignment = .center
        captionLabel.layer.shadowOpacity = 0.8
        captionLabel.layer.shadowRadius = 4
        captionLabel.layer.shadowOffset = .zero
        captionLabel.accessibilityIdentifier = "artwork.caption"
        let buttons = UIStackView(arrangedSubviews: [shareButton, useButton, saveButton])
        buttons.spacing = Theme.Space.s
        buttons.alignment = .center
        [captionLabel, buttons].forEach(controls.addArrangedSubview)
        controls.axis = .vertical
        controls.spacing = Theme.Space.s
        [controls, closeButton].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview($0)
        }
        let width = controls.widthAnchor.constraint(equalTo: view.safeAreaLayoutGuide.widthAnchor, constant: -Theme.Space.m * 2)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            closeButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: Theme.Space.xs),
            closeButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: Theme.Space.m),
            controls.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            controls.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -Theme.Space.s),
            controls.widthAnchor.constraint(lessThanOrEqualToConstant: 460),
            width,
        ])
    }

    private func makePage(_ index: Int) -> ArtworkPage? {
        guard choices.indices.contains(index) else { return nil }
        return ArtworkPage(choice: choices[index], index: index, isWide: isWide)
    }

    /// The words and buttons for the picture on screen, which is also the one looked at in the grid behind.
    private func update() {
        guard choices.indices.contains(index) else { return }
        let choice = choices[index]
        chooser.look(at: choice.id)
        let isInUse = choice.selected == true
        let position = "\(index + 1) / \(choices.count)"
        captionLabel.text = [position, choice.source].compactMap { $0 }.joined(separator: " · ")
        var use = isInUse ? Self.inUseConfiguration() : ThemeButton.primaryConfiguration(title: ArtworkCopy.use)
        use.showsActivityIndicator = useButton.configuration?.showsActivityIndicator ?? false
        useButton.configuration = use
        useButton.isEnabled = !isInUse && !isBusy
        [saveButton, shareButton].forEach { $0.isEnabled = !isBusy }
    }

    /// In place of the button on the picture in use, dark enough to be read over any picture though it cannot be pressed.
    private static func inUseConfiguration() -> UIButton.Configuration {
        var inUse = ThemeButton.primaryConfiguration(title: ArtworkCopy.inUse, symbol: "checkmark")
        inUse.background.backgroundColorTransformer = UIConfigurationColorTransformer { _ in UIColor(white: 0.16, alpha: 0.92) }
        inUse.imageColorTransformer = UIConfigurationColorTransformer { _ in Theme.Color.accent }
        inUse.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = Theme.Font.buttonLabel
            outgoing.foregroundColor = .white
            return outgoing
        }
        return inUse
    }

    /// Runs `work` on the picture on screen with `button` turning; swiping on meanwhile does not change what it is about.
    private func run(with button: UIButton?, _ work: @escaping @MainActor (ArtworkViewer, ArtworkExporter.Pick) async -> Void) {
        guard !isBusy, choices.indices.contains(index) else { return }
        let pick = ArtworkExporter.Pick(choice: choices[index], number: index + 1)
        Haptics.light()
        isBusy = true
        button?.configuration?.showsActivityIndicator = true
        update()
        Task { [weak self] in
            guard let self else { return }
            await work(self, pick)
            isBusy = false
            button?.configuration?.showsActivityIndicator = false
            update()
        }
    }

    private func toggleControls() {
        guard !UIAccessibility.isVoiceOverRunning else { return }
        showsControls.toggle()
        UIView.animate(withDuration: 0.2) {
            [self.controls, self.closeButton].forEach { $0.alpha = self.showsControls ? 1 : 0 }
        }
        setNeedsUpdateOfHomeIndicatorAutoHidden()
    }
}

extension ArtworkViewer: UIPageViewControllerDataSource, UIPageViewControllerDelegate {
    func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
        (viewController as? ArtworkPage).flatMap { makePage($0.index - 1) }
    }

    func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
        (viewController as? ArtworkPage).flatMap { makePage($0.index + 1) }
    }

    func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController],
                            transitionCompleted completed: Bool) {
        if completed { update() }
    }
}

extension ArtworkViewer: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !(touch.view is UIControl)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        (other as? UITapGestureRecognizer)?.numberOfTapsRequired == 2
    }
}

/// One page of the viewer: the grid's small copy at once, then the picture at a size worth zooming into.
private final class ArtworkPage: UIViewController, UIScrollViewDelegate {
    let index: Int
    private let choice: PlexArtworkChoice
    private let isWide: Bool
    private let zoom = UIScrollView()
    private let imageView = UIImageView()
    private lazy var doubleTap = TapGesture { [weak self] in self?.toggleZoom() }
    private var load: Task<Void, Never>?
    private var fittedSize = CGSize.zero

    init(choice: PlexArtworkChoice, index: Int, isWide: Bool) {
        self.choice = choice
        self.index = index
        self.isWide = isWide
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { load?.cancel() }

    var isZoomed: Bool { zoom.zoomScale > 1.01 }

    override func viewDidLoad() {
        super.viewDidLoad()
        zoom.delegate = self
        zoom.maximumZoomScale = 5
        zoom.showsVerticalScrollIndicator = false
        zoom.showsHorizontalScrollIndicator = false
        zoom.contentInsetAdjustmentBehavior = .never
        zoom.frame = view.bounds
        zoom.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(zoom)
        imageView.contentMode = .scaleAspectFit
        imageView.isAccessibilityElement = true
        imageView.accessibilityTraits = .image
        imageView.accessibilityIdentifier = "artwork.picture"
        imageView.accessibilityLabel = ["\(index + 1)", choice.selected == true ? ArtworkCopy.inUse : choice.source].compactMap { $0 }.joined(separator: ", ")
        zoom.addSubview(imageView)
        doubleTap.numberOfTapsRequired = 2
        zoom.addGestureRecognizer(doubleTap)
        show()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        fit()
    }

    private func show() {
        imageView.image = choice.imagePath.flatMap { ArtworkThumbnailView.cached($0, isWide: isWide) }
        guard let path = choice.fullPath else { return }
        load = Task { [weak self, isWide] in
            let image = isWide
                ? await ImageLoader.shared.loadBackdrop(path: path, width: 2560)
                : await ImageLoader.shared.loadImage(path: path, width: 1600)
            guard let self, !Task.isCancelled, let image else { return }
            imageView.image = image
            fit()
        }
    }

    /// The picture as large as the page allows, laid out again only when the page or the picture's shape changed, so a
    /// finer copy arriving never undoes a zoom.
    private func fit() {
        let room = zoom.bounds.size
        guard room.width > 0, room.height > 0 else { return }
        let shape = imageView.image?.size ?? (isWide ? CGSize(width: 16, height: 9) : CGSize(width: 2, height: 3))
        let scale = min(room.width / shape.width, room.height / shape.height)
        let size = CGSize(width: shape.width * scale, height: shape.height * scale)
        if abs(size.width - fittedSize.width) > 1 || abs(size.height - fittedSize.height) > 1 {
            fittedSize = size
            zoom.zoomScale = 1
            imageView.frame = CGRect(origin: .zero, size: size)
            zoom.contentSize = size
        }
        center()
    }

    private func center() {
        let across = max(0, (zoom.bounds.width - zoom.contentSize.width) / 2)
        let down = max(0, (zoom.bounds.height - zoom.contentSize.height) / 2)
        zoom.contentInset = UIEdgeInsets(top: down, left: across, bottom: down, right: across)
    }

    /// A double tap goes close to the point tapped, or back out.
    private func toggleZoom() {
        guard !isZoomed else { return zoom.setZoomScale(1, animated: true) }
        let point = doubleTap.location(in: imageView)
        let size = CGSize(width: zoom.bounds.width / 2.5, height: zoom.bounds.height / 2.5)
        zoom.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { center() }
}
