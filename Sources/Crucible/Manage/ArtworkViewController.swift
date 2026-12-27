import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// Change Artwork in a title's menu, for its owner only: the posters and backgrounds the server offers for it, each seen
/// large before it is used.
@MainActor
enum ArtworkMenu {
    /// Nothing when the signed-in account may not change the title's pictures. `asPoster` is for a card that stands for an
    /// episode with its show's poster.
    static func elements(for item: PlexMetadata, asPoster: Bool = false, api: APIClient, host: UIViewController?,
                         onChange: @escaping @MainActor () -> Void) -> [UIMenuElement] {
        guard !ArtworkPlace.places(of: item).isEmpty else { return [] }
        let action = UIAction(title: ArtworkCopy.menuTitle, image: UIImage(systemName: ArtworkCopy.symbol)) { [weak host] _ in
            guard let host, let chooser = ArtworkChooser(item: item, asPoster: asPoster, api: api) else { return }
            present(ArtworkViewController(chooser: chooser, heading: item.visibleTitle, onApplied: onChange), from: host)
        }
        action.accessibilityIdentifier = "artwork.open"
        return [action]
    }

    private static func present(_ screen: ArtworkViewController, from host: UIViewController) {
        let navigation = UINavigationController(rootViewController: screen)
        navigation.modalPresentationStyle = .pageSheet
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        host.present(navigation, animated: true)
    }
}

/// The picture looked at, as large as the screen allows, over the places it may be for and a strip of everything the server
/// offers for the one chosen. A tap in the strip only looks; the button makes the picture the title's.
final class ArtworkViewController: UIViewController {
    private let chooser: ArtworkChooser
    private let onApplied: @MainActor () -> Void
    private let placeControl: UISegmentedControl
    private let stage = UIView()
    private let frameView = UIView()
    private let imageView = UIImageView()
    private let captionLabel = UILabel()
    private let useButton = ThemeButton.primary(title: ArtworkCopy.use)
    private let columns = UIStackView()
    private let panel = UIStackView()
    private var strip: UICollectionView!
    private var stripHeight: NSLayoutConstraint!
    private var aspect: NSLayoutConstraint?
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private var shownPlace: ArtworkPlace?
    private var shownPath: String?
    private var imageTask: Task<Void, Never>?
    private var isApplying = false

    init(chooser: ArtworkChooser, heading: String, onApplied: @escaping @MainActor () -> Void) {
        self.chooser = chooser
        self.onApplied = onApplied
        placeControl = UISegmentedControl(items: chooser.places.map(\.title))
        super.init(nibName: nil, bundle: nil)
        title = heading
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { imageTask?.cancel() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.Color.canvas
        view.accessibilityIdentifier = "artwork"
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        configureControls()
        configureStrip()
        layOut()
        chooser.onChange = { [weak self] in self?.render() }
        chooser.load()
        render()
        registerForTraitChanges([UITraitVerticalSizeClass.self]) { (screen: ArtworkViewController, _: UITraitCollection) in screen.arrange() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if navigationController?.isBeingDismissed == true { chooser.stop() }
    }

    private func configureControls() {
        placeControl.selectedSegmentIndex = chooser.places.firstIndex(of: chooser.place) ?? 0
        placeControl.isHidden = chooser.places.count < 2
        placeControl.accessibilityIdentifier = "artwork.places"
        placeControl.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            Haptics.selection()
            chooser.show(chooser.places[placeControl.selectedSegmentIndex])
        }, for: .valueChanged)
        captionLabel.font = Theme.Font.footnote
        captionLabel.adjustsFontForContentSizeCategory = true
        captionLabel.textColor = Theme.Color.labelSecondary
        captionLabel.textAlignment = .center
        useButton.accessibilityIdentifier = "artwork.use"
        useButton.addAction(UIAction { [weak self] _ in self?.use() }, for: .primaryActionTriggered)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        frameView.backgroundColor = Theme.Color.surfaceRaised
        frameView.layer.cornerRadius = Theme.Radius.m
        frameView.layer.cornerCurve = .continuous
        frameView.layer.borderWidth = 1
        frameView.layer.borderColor = Theme.Color.artHairline.cgColor
        frameView.clipsToBounds = true
        frameView.isAccessibilityElement = true
        frameView.accessibilityTraits = .image
        frameView.accessibilityIdentifier = "artwork.preview"
    }

    private func configureStrip() {
        strip = UICollectionView(frame: .zero, collectionViewLayout: stripLayout())
        strip.backgroundColor = .clear
        strip.alwaysBounceVertical = false
        strip.delegate = self
        strip.accessibilityIdentifier = "artwork.strip"
        let thumbnail = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            guard let self, let choice = chooser.choices.first(where: { $0.id == id }) else { return }
            cell.contentConfiguration = ArtworkThumbnailConfiguration(
                path: choice.imagePath, isWide: chooser.place.isWide, isInUse: choice.selected == true, isLooked: chooser.looked?.id == id
            )
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = choice.selected == true ? ArtworkCopy.inUse : choice.source ?? chooser.place.title
            cell.accessibilityTraits = chooser.looked?.id == id ? [.button, .selected] : .button
            cell.accessibilityIdentifier = "artwork.\(id)"
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: strip) { collectionView, indexPath, id in
            collectionView.dequeueConfiguredReusableCell(using: thumbnail, for: indexPath, item: id)
        }
    }

    private static let thumbnailHeight: CGFloat = 108

    private func stripLayout() -> UICollectionViewLayout {
        let configuration = UICollectionViewCompositionalLayoutConfiguration()
        configuration.scrollDirection = .horizontal
        return UICollectionViewCompositionalLayout(sectionProvider: { [weak self] _, _ in
            let height = Self.thumbnailHeight
            let width = self?.chooser.place.isWide == true ? height * 16 / 9 : height * 2 / 3
            let size = NSCollectionLayoutSize(widthDimension: .absolute(width.rounded()), heightDimension: .absolute(height))
            let section = NSCollectionLayoutSection(group: .horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)]))
            section.interGroupSpacing = 10
            section.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: Theme.Space.m, bottom: 4, trailing: Theme.Space.m)
            return section
        }, configuration: configuration)
    }

    private func layOut() {
        imageView.translatesAutoresizingMaskIntoConstraints = false
        frameView.translatesAutoresizingMaskIntoConstraints = false
        frameView.addSubview(imageView)
        stage.addSubview(frameView)
        [placeControl, captionLabel, useButton].forEach {
            $0.setContentHuggingPriority(.required, for: .vertical)
            $0.setContentCompressionResistancePriority(.required, for: .vertical)
        }
        panel.axis = .vertical
        panel.spacing = Theme.Space.s
        [Self.inset([placeControl]), strip, Self.inset([captionLabel, useButton])].forEach(panel.addArrangedSubview)
        [stage, panel].forEach(columns.addArrangedSubview)
        columns.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(columns)
        stripHeight = strip.heightAnchor.constraint(equalToConstant: Self.thumbnailHeight + 8)
        let fill = [frameView.widthAnchor.constraint(equalTo: stage.widthAnchor), frameView.heightAnchor.constraint(equalTo: stage.heightAnchor)]
        fill.forEach { $0.priority = .fittingSizeLevel }
        stage.setContentHuggingPriority(.defaultLow, for: .vertical)
        NSLayoutConstraint.activate(fill + [
            columns.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: Theme.Space.xs),
            columns.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            columns.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            columns.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -Theme.Space.s),
            stripHeight,
            frameView.centerXAnchor.constraint(equalTo: stage.centerXAnchor),
            frameView.centerYAnchor.constraint(equalTo: stage.centerYAnchor),
            frameView.widthAnchor.constraint(lessThanOrEqualTo: stage.widthAnchor, constant: -Theme.Space.m * 2),
            frameView.heightAnchor.constraint(lessThanOrEqualTo: stage.heightAnchor),
            imageView.topAnchor.constraint(equalTo: frameView.topAnchor),
            imageView.leadingAnchor.constraint(equalTo: frameView.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: frameView.trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: frameView.bottomAnchor),
        ])
        arrange()
    }

    /// `views` one under the other, kept off the sides of the sheet that the strip runs to.
    private static func inset(_ views: [UIView]) -> UIStackView {
        let stack = UIStackView(arrangedSubviews: views)
        stack.axis = .vertical
        stack.spacing = Theme.Space.s
        stack.isHidden = views.allSatisfy(\.isHidden)
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: Theme.Space.m, bottom: 0, trailing: Theme.Space.m)
        return stack
    }

    /// The preview over the strip, or beside it when the screen is too short for both.
    private func arrange() {
        let isShort = traitCollection.verticalSizeClass == .compact
        columns.axis = isShort ? .horizontal : .vertical
        columns.alignment = isShort ? .center : .fill
        columns.distribution = isShort ? .fillEqually : .fill
        columns.spacing = Theme.Space.m
        stageHeight?.isActive = false
        stageHeight = isShort ? stage.heightAnchor.constraint(equalTo: columns.heightAnchor) : nil
        stageHeight?.isActive = true
    }

    private var stageHeight: NSLayoutConstraint?

    private func render() {
        switch chooser.phase {
        case .loading: show(unavailable: .loading())
        case .failed(let message):
            var failed = UIContentUnavailableConfiguration.empty()
            failed.text = ManageCopy.failed
            failed.secondaryText = message
            failed.button = ThemeButton.primaryConfiguration(title: String(localized: "Try Again"))
            failed.buttonProperties.primaryAction = UIAction { [weak self] _ in
                self?.chooser.load()
                self?.render()
            }
            show(unavailable: failed)
        case .ready(let choices) where choices.isEmpty:
            var empty = UIContentUnavailableConfiguration.empty()
            empty.image = UIImage(systemName: "photo")
            empty.text = ArtworkCopy.empty
            show(unavailable: empty)
        case .ready(let choices): show(choices)
        }
    }

    /// In place of the preview and its strip; the places stay, so another can be tried.
    private func show(unavailable configuration: UIContentUnavailableConfiguration) {
        contentUnavailableConfiguration = configuration
        shownPlace = nil
        shownPath = nil
        [stage, strip, captionLabel, useButton].forEach { $0?.alpha = 0 }
        useButton.isEnabled = false
    }

    private func show(_ choices: [PlexArtworkChoice]) {
        contentUnavailableConfiguration = nil
        [stage, strip, captionLabel, useButton].forEach { $0?.alpha = 1 }
        let isNewPlace = shownPlace != chooser.place
        shownPlace = chooser.place
        if isNewPlace {
            strip.setCollectionViewLayout(stripLayout(), animated: false)
            var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
            snapshot.appendSections([0])
            snapshot.appendItems(choices.map(\.id))
            dataSource.applySnapshotUsingReloadData(snapshot)
            strip.setContentOffset(.zero, animated: false)
            frame(aspect: chooser.place.isWide ? 16 / 9 : 2 / 3)
        } else {
            var snapshot = dataSource.snapshot()
            snapshot.reconfigureItems(snapshot.itemIdentifiers)
            dataSource.apply(snapshot, animatingDifferences: false)
        }
        useButton.isEnabled = chooser.canUse && !isApplying
        guard let looked = chooser.looked else { return }
        captionLabel.text = looked.selected == true ? ArtworkCopy.inUse : looked.source ?? " "
        frameView.accessibilityLabel = [chooser.place.title, captionLabel.text ?? ""].joined(separator: ", ")
        preview(looked, crossfades: !isNewPlace)
    }

    private func frame(aspect ratio: CGFloat) {
        aspect?.isActive = false
        aspect = frameView.widthAnchor.constraint(equalTo: frameView.heightAnchor, multiplier: ratio)
        aspect?.isActive = true
    }

    /// The thumbnail at once, then the picture at the size it is shown.
    private func preview(_ choice: PlexArtworkChoice, crossfades: Bool) {
        guard let path = choice.fullPath ?? choice.imagePath, path != shownPath else { return }
        shownPath = path
        imageTask?.cancel()
        let isWide = chooser.place.isWide
        let thumbnail = choice.imagePath.flatMap { ArtworkThumbnailView.cached($0, isWide: isWide) }
        swap(to: thumbnail, crossfades: crossfades)
        imageTask = Task { [weak self] in
            let image = isWide
                ? await ImageLoader.shared.loadBackdrop(path: path, width: 1600)
                : await ImageLoader.shared.loadImage(path: path, width: 1000)
            guard let self, !Task.isCancelled, let image else { return }
            swap(to: image, crossfades: thumbnail == nil)
        }
    }

    private func swap(to image: UIImage?, crossfades: Bool) {
        guard crossfades, !UIAccessibility.isReduceMotionEnabled else {
            imageView.image = image
            return
        }
        UIView.transition(with: imageView, duration: 0.2, options: [.transitionCrossDissolve, .allowUserInteraction, .beginFromCurrentState]) {
            self.imageView.image = image
        }
    }

    private func use() {
        guard !isApplying, chooser.canUse else { return }
        isApplying = true
        useButton.isEnabled = false
        useButton.configuration?.showsActivityIndicator = true
        Task { [weak self] in
            guard let self else { return }
            do {
                try await chooser.use()
                Haptics.success()
                dismiss(animated: true)
                onApplied()
            } catch {
                isApplying = false
                useButton.isEnabled = true
                useButton.configuration?.showsActivityIndicator = false
                Haptics.error()
                presentSimpleAlert(title: ManageCopy.failed, message: ConnectionError.message(for: error))
            }
        }
    }
}

extension ArtworkViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        guard !isApplying, let id = dataSource.itemIdentifier(for: indexPath), chooser.looked?.id != id else { return }
        Haptics.selection()
        chooser.look(at: id)
        collectionView.scrollToItem(at: indexPath, at: .centeredHorizontally, animated: true)
    }
}
