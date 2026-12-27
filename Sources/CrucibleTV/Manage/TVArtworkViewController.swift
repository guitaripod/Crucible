import CrucibleCore
import CrucibleDesign
import UIKit

/// Change Artwork in a title's menu on Apple TV, for its owner only.
@MainActor
enum TVArtworkMenu {
    /// Nothing when the signed-in account may not change the title's pictures. `asPoster` is for a card that stands for an
    /// episode with its show's poster.
    static func elements(for item: PlexMetadata, asPoster: Bool = false, api: APIClient, host: UIViewController?,
                         onChange: @escaping @MainActor () -> Void) -> [UIMenuElement] {
        guard !ArtworkPlace.places(of: item).isEmpty else { return [] }
        return [UIAction(title: ArtworkCopy.menuTitle, image: UIImage(systemName: ArtworkCopy.symbol)) { [weak host] _ in
            guard let host, let chooser = ArtworkChooser(item: item, asPoster: asPoster, api: api) else { return }
            TVNavigation.push(TVArtworkViewController(chooser: chooser, heading: item.visibleTitle, onApplied: onChange), from: host)
        }]
    }
}

/// The picture the focus rests on, a background across the whole screen and a poster at the height of it, beside a
/// shelf of everything the server offers. Resting only looks; Select makes the picture the title's and goes back.
final class TVArtworkViewController: TVScreenViewController {
    private enum Section: Hashable {
        case places
        case choices
    }

    private enum Item: Hashable {
        case place(ArtworkPlace)
        case choice(String)
    }

    private let chooser: ArtworkChooser
    private let onApplied: @MainActor () -> Void
    private let backdrop = TVBackdropView()
    private let posterView = UIImageView()
    private let headingLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let emptyLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var shelfHeight: NSLayoutConstraint?
    private var shelfBesidePoster: NSLayoutConstraint?
    private var shelfAcrossScreen: NSLayoutConstraint?
    private var shownPlace: ArtworkPlace?
    private var shownPath: String?
    private var posterTask: Task<Void, Never>?
    private var isApplying = false

    init(chooser: ArtworkChooser, heading: String, onApplied: @escaping @MainActor () -> Void) {
        self.chooser = chooser
        self.onApplied = onApplied
        super.init(layout: UICollectionViewLayout())
        headingLabel.text = heading
        subtitleLabel.text = ArtworkCopy.title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { posterTask?.cancel() }

    override var hidesBarsWhileScrolling: Bool { false }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.accessibilityIdentifier = "artwork"
        collectionView.setCollectionViewLayout(makeLayout(), animated: false)
        configureDataSource()
        chooser.onChange = { [weak self] in self?.render() }
        chooser.load()
        render()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if navigationController == nil { chooser.stop() }
    }

    override func installViews() {
        super.installViews()
        headingLabel.font = Theme.Font.title3
        headingLabel.textColor = Theme.Color.label
        subtitleLabel.font = Theme.Font.callout
        subtitleLabel.textColor = Theme.Color.labelSecondary
        emptyLabel.font = Theme.Font.headline
        emptyLabel.textColor = Theme.Color.labelSecondary
        emptyLabel.text = ArtworkCopy.empty
        emptyLabel.isHidden = true
        posterView.contentMode = .scaleAspectFill
        posterView.clipsToBounds = true
        posterView.backgroundColor = Theme.Color.surfaceRaised
        posterView.layer.cornerRadius = Theme.Radius.s
        posterView.layer.cornerCurve = .continuous
        posterView.isAccessibilityElement = true
        posterView.accessibilityTraits = .image
        posterView.accessibilityIdentifier = "artwork.preview"
        let words = UIStackView(arrangedSubviews: [headingLabel, subtitleLabel])
        words.axis = .vertical
        words.spacing = Theme.Space.xxs
        [backdrop, posterView, words, emptyLabel, spinner].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.insertSubview($0, belowSubview: collectionView)
        }
        backdrop.darkensTextSide = false
        view.constraints.filter { $0.firstItem === collectionView && [.top, .trailing].contains($0.firstAttribute) }.forEach { $0.isActive = false }
        shelfBesidePoster = collectionView.trailingAnchor.constraint(equalTo: posterView.leadingAnchor, constant: -Theme.Space.l)
        shelfAcrossScreen = collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        let stage = UILayoutGuide()
        view.addLayoutGuide(stage)
        let height = collectionView.heightAnchor.constraint(equalToConstant: 520)
        shelfHeight = height
        NSLayoutConstraint.activate([
            height,
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            words.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            words.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            words.trailingAnchor.constraint(lessThanOrEqualTo: posterView.leadingAnchor, constant: -Theme.Space.l),
            stage.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            stage.bottomAnchor.constraint(equalTo: collectionView.topAnchor),
            stage.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stage.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            posterView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            posterView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            posterView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            posterView.widthAnchor.constraint(equalTo: posterView.heightAnchor, multiplier: 2.0 / 3.0),
            emptyLabel.centerXAnchor.constraint(equalTo: stage.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: stage.centerYAnchor),
            spinner.centerXAnchor.constraint(equalTo: stage.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: stage.centerYAnchor),
        ])
    }

    /// The shelf stands on the bottom of the screen exactly as tall as it is, and the rest is the preview's.
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard shownPlace != nil else { return }
        let needed = collectionView.collectionViewLayout.collectionViewContentSize.height + view.safeAreaInsets.bottom
        if needed > view.safeAreaInsets.bottom, shelfHeight?.constant != needed { shelfHeight?.constant = needed }
    }

    /// Smaller than a library's cards, since the picture to look at is the large one.
    private static func style(isWide: Bool) -> TVCardStyle {
        let size = isWide ? CGSize(width: 284, height: 160) : CGSize(width: 140, height: 210)
        return TVCardStyle(artworkSize: size, itemWidth: size.width, kind: isWide ? .backdrop : .poster, shape: .rounded, titleLines: 1,
                           showsEyebrow: false, centersCaption: false, scrimsArtwork: false)
    }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] index, _ in
            guard let self, dataSource?.sectionIdentifier(for: index) == .choices else { return TVShelf.chips() }
            return TVShelf.cards(Self.style(isWide: chooser.place.isWide), header: false)
        }
    }

    private func configureDataSource() {
        let chip = TVChipCell.registration { [weak self] item in
            guard let self, let place = chooser.places.first(where: { $0.id == item.id }) else { return }
            chooser.show(place)
        }
        let card = TVPosterCell.registration { [weak self] in Self.style(isWide: self?.chooser.place.isWide == true) }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
            switch item {
            case .place(let place):
                let content = TVChipItem(id: place.id, title: place.title, isSelected: self?.chooser.place == place)
                return collectionView.dequeueConfiguredReusableCell(using: chip, for: indexPath, item: content)
            case .choice(let id):
                let choice = self?.chooser.choices.first { $0.id == id }
                let title = choice?.selected == true ? ArtworkCopy.inUse : choice?.source ?? ""
                let content = TVCardItem(id: id, artworkPath: choice?.imagePath, title: title, placeholderSymbol: "photo", accessibilityHint: ArtworkCopy.use)
                let cell = collectionView.dequeueConfiguredReusableCell(using: card, for: indexPath, item: content)
                cell.accessibilityIdentifier = "artwork.\(id)"
                return cell
            }
        }
        adopt(dataSource)
    }

    /// The focus starts on the picture in use, under the places.
    override func initialFocusIndexPath() -> IndexPath? {
        dataSource.snapshot().indexOfSection(.choices).map { IndexPath(item: 0, section: $0) }
    }

    private func render() {
        switch chooser.phase {
        case .loading:
            if shownPlace == nil, dataSource.snapshot().numberOfItems == 0 { return show(state: .loading(title: nil)) }
            fill([])
            spinner.startAnimating()
        case .failed(let message):
            spinner.stopAnimating()
            shownPlace = nil
            show(state: .error(title: ManageCopy.failed, message: message, retryTitle: String(localized: "Try Again"), retry: { [weak self] in
                self?.chooser.load()
                self?.render()
            }))
        case .ready(let choices):
            spinner.stopAnimating()
            if shownPlace != chooser.place || isShowingState {
                fill(choices)
                showContent()
            }
            emptyLabel.isHidden = !choices.isEmpty
            preview()
        }
    }

    private func fill(_ choices: [PlexArtworkChoice]) {
        shownPlace = choices.isEmpty && chooser.phase == .loading ? nil : chooser.place
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        if chooser.places.count > 1 {
            snapshot.appendSections([.places])
            snapshot.appendItems(chooser.places.map(Item.place))
            snapshot.reconfigureItems(dataSource.snapshot().itemIdentifiers.filter { if case .place = $0 { true } else { false } })
        }
        if !choices.isEmpty {
            snapshot.appendSections([.choices])
            snapshot.appendItems(choices.map { .choice($0.id) })
        }
        dataSource.apply(snapshot, animatingDifferences: false)
        let isWide = chooser.place.isWide
        (isWide ? shelfBesidePoster : shelfAcrossScreen)?.isActive = false
        (isWide ? shelfAcrossScreen : shelfBesidePoster)?.isActive = true
        collectionView.clipsToBounds = !isWide
        if choices.isEmpty { preview() }
        view.setNeedsLayout()
    }

    private func preview() {
        let looked = chooser.looked
        let isWide = chooser.place.isWide
        let path = looked?.fullPath ?? looked?.imagePath
        posterView.isHidden = isWide || path == nil
        posterView.accessibilityLabel = [chooser.place.title, looked?.selected == true ? ArtworkCopy.inUse : looked?.source ?? ""].joined(separator: ", ")
        backdrop.show(path: isWide ? path : nil)
        guard path != shownPath else { return }
        shownPath = path
        posterTask?.cancel()
        guard !isWide, let path else { return }
        posterTask = Task { [weak self] in
            if self?.posterView.image != nil { try? await Task.sleep(for: .milliseconds(120)) }
            guard !Task.isCancelled, let image = await TVImagePipeline.load(path: path, pointWidth: 600, scale: 2, kind: .poster), !Task.isCancelled,
                  let self else { return }
            TVMotion.dissolve(posterView) { self.posterView.image = image }
        }
    }

    override func collectionView(_ collectionView: UICollectionView, didUpdateFocusIn context: UICollectionViewFocusUpdateContext,
                                 with coordinator: UIFocusAnimationCoordinator) {
        super.collectionView(collectionView, didUpdateFocusIn: context, with: coordinator)
        guard let next = context.nextFocusedIndexPath, case .choice(let id)? = dataSource.itemIdentifier(for: next) else { return }
        chooser.look(at: id)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard !isApplying, case .choice(let id)? = dataSource.itemIdentifier(for: indexPath) else { return }
        chooser.look(at: id)
        guard chooser.canUse else {
            TVNavigation.pop(from: self)
            return
        }
        isApplying = true
        Task { [weak self] in
            guard let self else { return }
            do {
                try await chooser.use()
                TVNavigation.pop(from: self)
                onApplied()
            } catch {
                isApplying = false
                presentAlert(title: ManageCopy.failed, message: ConnectionError.message(for: error))
            }
        }
    }
}
