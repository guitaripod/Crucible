import CrucibleCore
import CrucibleDesign
import UIKit

/// One picture of Change Artwork over the whole screen: left and right (or a swipe) go through the rest, Select makes the
/// picture shown the title's, and Menu goes back to the grid with the focus on it.
final class TVArtworkViewer: UIViewController {
    private let chooser: ArtworkChooser
    private let choices: [PlexArtworkChoice]
    private let isWide: Bool
    private let onUse: @MainActor (TVArtworkViewer) async -> Void
    private let onClose: @MainActor () -> Void
    private var index: Int
    private let stage = UIView()
    private var picture = UIImageView()
    private var loads: [Task<Void, Never>] = []
    private let scrim = TVGradientView()
    private let captionLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)
    private lazy var useButton: UIButton = TVButton.make(.primary, title: ArtworkCopy.use) { [weak self] in self?.use() }
    private var isApplying = false

    init(chooser: ArtworkChooser, onUse: @escaping @MainActor (TVArtworkViewer) async -> Void, onClose: @escaping @MainActor () -> Void) {
        self.chooser = chooser
        self.onUse = onUse
        self.onClose = onClose
        choices = chooser.choices
        isWide = chooser.place.isWide
        index = choices.firstIndex { $0.id == chooser.looked?.id } ?? 0
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        modalTransitionStyle = .crossDissolve
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { loads.forEach { $0.cancel() } }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.accessibilityIdentifier = "artwork.viewer"
        view.accessibilityViewIsModal = true
        install()
        view.addGestureRecognizer(TVSwipeGesture(.left) { [weak self] in self?.step(1) })
        view.addGestureRecognizer(TVSwipeGesture(.right) { [weak self] in self?.step(-1) })
        view.addGestureRecognizer(TVPressGesture(.rightArrow) { [weak self] in self?.step(1) })
        view.addGestureRecognizer(TVPressGesture(.leftArrow) { [weak self] in self?.step(-1) })
        view.addGestureRecognizer(TVPressGesture(.menu) { [weak self] in self?.close() })
        picture = makePicture()
        stage.addSubview(picture)
        load(into: picture)
        update()
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [useButton] }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        stage.subviews.forEach { $0.bounds.size = stage.bounds.size }
        picture.center = CGPoint(x: stage.bounds.midX, y: stage.bounds.midY)
    }

    /// The words and the button stand at the bottom left: beside a poster, and on a background over a scrim of their own.
    private func install() {
        captionLabel.font = TVFont.control
        captionLabel.textColor = UIColor.white.withAlphaComponent(0.85)
        captionLabel.accessibilityIdentifier = "artwork.caption"
        useButton.accessibilityIdentifier = "artwork.use"
        spinner.color = .white
        spinner.hidesWhenStopped = true
        scrim.setColors([UIColor.black.withAlphaComponent(0), UIColor.black.withAlphaComponent(0.8)], from: CGPoint(x: 0.5, y: 0), to: CGPoint(x: 0.5, y: 1))
        scrim.isHidden = !isWide
        let controls = UIStackView(arrangedSubviews: [captionLabel, useButton])
        controls.axis = .vertical
        controls.alignment = .leading
        controls.spacing = Theme.Space.m
        [stage, scrim, spinner, controls].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview($0)
        }
        NSLayoutConstraint.activate([
            stage.topAnchor.constraint(equalTo: view.topAnchor),
            stage.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stage.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stage.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrim.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrim.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrim.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrim.heightAnchor.constraint(equalToConstant: 380),
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            controls.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            controls.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            controls.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
        ])
    }

    private func makePicture() -> UIImageView {
        let view = UIImageView(frame: stage.bounds)
        view.contentMode = .scaleAspectFit
        view.isAccessibilityElement = true
        view.accessibilityTraits = .image
        view.accessibilityIdentifier = "artwork.picture"
        return view
    }

    // MARK: - Going through them

    private func step(_ distance: Int) {
        let next = index + distance
        guard !isApplying, choices.indices.contains(next) else { return }
        index = next
        chooser.look(at: choices[next].id)
        turn(forward: distance > 0)
        update()
        UIAccessibility.post(notification: .announcement, argument: spokenPicture)
    }

    /// The next picture comes in from the side the viewer went to as the last one leaves by the other. A press while they
    /// still move finishes that turn at once.
    private func turn(forward: Bool) {
        let leaving = picture
        stage.subviews.filter { $0 !== leaving }.forEach { $0.removeFromSuperview() }
        let arriving = makePicture()
        picture = arriving
        load(into: arriving)
        stage.addSubview(arriving)
        let width = stage.bounds.width * (forward ? 1 : -1)
        let middle = CGPoint(x: stage.bounds.midX, y: stage.bounds.midY)
        leaving.layer.removeAllAnimations()
        leaving.center = middle
        arriving.center = CGPoint(x: middle.x + width, y: middle.y)
        TVMotion.animate(0.32, options: [.curveEaseOut, .allowUserInteraction]) {
            leaving.center.x = middle.x - width
            arriving.center = middle
        } completion: { _ in
            leaving.removeFromSuperview()
        }
    }

    /// The grid's copy at once, then the picture at the size of the screen, and its neighbours made ready behind it.
    private func load(into view: UIImageView) {
        loads.forEach { $0.cancel() }
        loads = []
        let choice = choices[index]
        view.accessibilityLabel = spokenPicture
        spinner.startAnimating()
        loads.append(Task { [weak self, weak view, isWide] in
            if let path = choice.imagePath, let small = await Self.image(at: path, isWide: isWide, isFull: false), !Task.isCancelled, view?.image == nil {
                view?.image = small
                self?.spinner.stopAnimating()
            }
        })
        loads.append(Task { [weak self, weak view, isWide] in
            guard let path = choice.fullPath ?? choice.imagePath else { return }
            let full = await Self.image(at: path, isWide: isWide, isFull: true)
            guard !Task.isCancelled else { return }
            if let full { view?.image = full }
            self?.spinner.stopAnimating()
        })
        let neighbours = [index + 1, index - 1].filter(choices.indices.contains).compactMap { choices[$0].fullPath }
        loads.append(Task { [isWide] in
            for path in neighbours where !Task.isCancelled { _ = await Self.image(at: path, isWide: isWide, isFull: true) }
        })
    }

    /// A poster stands as tall as the screen here, larger than any card asks for.
    private static func image(at path: String, isWide: Bool, isFull: Bool) async -> UIImage? {
        if isWide { return await TVImagePipeline.provider(path, isFull ? TVMetrics.Backdrop.maximumPixelWidth : 600, .backdrop) }
        return await TVImagePipeline.provider(path, isFull ? 1440 : 400, .poster)
    }

    private var spokenPicture: String {
        [chooser.place.title, choices[index].selected == true ? ArtworkCopy.inUse : nil, position].compactMap { $0 }.joined(separator: ", ")
    }

    private var position: String { "\(index + 1) / \(choices.count)" }

    private func update() {
        let choice = choices[index]
        let isInUse = choice.selected == true
        captionLabel.text = [position, choice.source].compactMap { $0 }.joined(separator: " · ")
        var configuration = TVButton.configuration(isInUse ? .glass : .primary, title: isInUse ? ArtworkCopy.inUse : ArtworkCopy.use, symbol: isInUse ? "checkmark" : nil)
        configuration.showsActivityIndicator = isApplying
        useButton.configuration = configuration
        useButton.accessibilityLabel = configuration.title
    }

    // MARK: - Using and closing

    /// Select on the picture already in use only goes back.
    private func use() {
        guard !isApplying else { return }
        guard chooser.canUse else { return close() }
        isApplying = true
        update()
        Task { [weak self] in
            guard let self else { return }
            await onUse(self)
            isApplying = false
            update()
        }
    }

    private func close() {
        guard !isApplying, presentingViewController != nil, !isBeingDismissed else { return }
        onClose()
        dismiss(animated: TVMotion.animationsEnabled)
    }
}
