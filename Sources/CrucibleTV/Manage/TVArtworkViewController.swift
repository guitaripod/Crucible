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

/// Everything the server offers for a title's picture in a grid across the screen, the one in use first, with the one the
/// focus rests on faint behind it. Select opens it over the whole screen, where it can be used; holding Select uses it from
/// here.
final class TVArtworkViewController: TVScreenViewController {
    private enum Section: Hashable {
        case title
        case places
        case choices
    }

    private enum Item: Hashable {
        case title
        case place(ArtworkPlace)
        case choice(String)
    }

    private let chooser: ArtworkChooser
    private let heading: String
    private let onApplied: @MainActor () -> Void
    private let backdrop = TVBackdropView()
    private let emptyLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var shownPlace: ArtworkPlace?
    private var isApplying = false

    init(chooser: ArtworkChooser, heading: String, onApplied: @escaping @MainActor () -> Void) {
        self.chooser = chooser
        self.heading = heading
        self.onApplied = onApplied
        super.init(layout: UICollectionViewLayout())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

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
        emptyLabel.font = Theme.Font.headline
        emptyLabel.textColor = Theme.Color.labelSecondary
        emptyLabel.text = ArtworkCopy.empty
        emptyLabel.isHidden = true
        backdrop.darkensTextSide = false
        backdrop.dimming = 0.8
        [backdrop, emptyLabel, spinner].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.insertSubview($0, belowSubview: collectionView)
        }
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }

    private var style: TVCardStyle { .grid(aspect: chooser.place.isWide ? 9.0 / 16 : ArtworkAspect.poster) }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] index, _ in
            switch self?.dataSource?.sectionIdentifier(for: index) {
            case .choices: TVShelf.grid(self?.style ?? .poster)
            case .places: TVShelf.chips()
            default: TVScreenTitleView.section()
            }
        }
    }

    private func configureDataSource() {
        let title = TVScreenTitleView.registration()
        let chip = TVChipCell.registration { [weak self] item in
            guard let self, let place = chooser.places.first(where: { $0.id == item.id }) else { return }
            chooser.show(place)
        }
        let card = TVPosterCell.registration { [weak self] in self?.style ?? .poster }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
            switch item {
            case .title:
                let content = TVScreenTitleContent(title: self?.heading ?? "", summary: ArtworkCopy.title)
                return collectionView.dequeueConfiguredReusableCell(using: title, for: indexPath, item: content)
            case .place(let place):
                let content = TVChipItem(id: place.id, title: place.title, isSelected: self?.chooser.place == place)
                return collectionView.dequeueConfiguredReusableCell(using: chip, for: indexPath, item: content)
            case .choice(let id):
                let choice = self?.chooser.choices.first { $0.id == id }
                let title = choice?.selected == true ? ArtworkCopy.inUse : choice?.source ?? ""
                let content = TVCardItem(id: id, artworkPath: choice?.imagePath, title: title, placeholderSymbol: "photo")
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
            emptyLabel.isHidden = true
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
        }
        let looked = chooser.looked
        backdrop.show(path: looked?.fullPath ?? looked?.imagePath, kind: chooser.place.isWide ? .backdrop : .poster)
    }

    private func fill(_ choices: [PlexArtworkChoice]) {
        shownPlace = choices.isEmpty && chooser.phase == .loading ? nil : chooser.place
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.title])
        snapshot.appendItems([.title])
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
        collectionView.collectionViewLayout.invalidateLayout()
    }

    private func choice(at indexPath: IndexPath) -> PlexArtworkChoice? {
        guard case .choice(let id)? = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return chooser.choices.first { $0.id == id }
    }

    override func collectionView(_ collectionView: UICollectionView, didUpdateFocusIn context: UICollectionViewFocusUpdateContext,
                                 with coordinator: UIFocusAnimationCoordinator) {
        super.collectionView(collectionView, didUpdateFocusIn: context, with: coordinator)
        guard let choice = context.nextFocusedIndexPath.flatMap(choice(at:)) else { return }
        chooser.look(at: choice.id)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let choice = choice(at: indexPath) else { return }
        open(choice)
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard let choice = indexPaths.first.flatMap(choice(at:)), choice.selected != true else { return nil }
        let use = UIAction(title: ArtworkCopy.use, image: UIImage(systemName: "checkmark")) { [weak self] _ in
            guard let self else { return }
            chooser.look(at: choice.id)
            Task { await self.use(from: nil) }
        }
        return TVContextMenu.configuration(menu: UIMenu(children: [use]))
    }

    private func open(_ choice: PlexArtworkChoice) {
        guard !isApplying, presentedViewController == nil else { return }
        chooser.look(at: choice.id)
        present(TVArtworkViewer(chooser: chooser) { [weak self] viewer in
            await self?.use(from: viewer)
        } onClose: { [weak self] in
            guard let self, let looked = self.chooser.looked else { return }
            self.landFocus(on: Item.choice(looked.id))
        }, animated: TVMotion.animationsEnabled)
    }

    /// Makes the picture looked at the title's and goes back to the title, straight from `viewer` when it is up; the
    /// server's refusal is told over what is on screen.
    private func use(from viewer: TVArtworkViewer?) async {
        guard !isApplying, chooser.canUse else { return }
        isApplying = true
        defer { isApplying = false }
        do {
            try await chooser.use()
            if let viewer {
                navigationController?.popViewController(animated: false)
                viewer.dismiss(animated: TVMotion.animationsEnabled)
            } else {
                TVNavigation.pop(from: self)
            }
            onApplied()
        } catch {
            (viewer ?? self).presentAlert(title: ManageCopy.failed, message: ConnectionError.message(for: error))
        }
    }
}

#if DEBUG
extension TVArtworkViewController {
    /// Opens the picture at `number` over the screen for `TVDebugWalk`; false when there is none.
    func debugOpen(_ number: Int) -> Bool {
        guard chooser.choices.indices.contains(number - 1) else { return false }
        open(chooser.choices[number - 1])
        return true
    }

    func debugShow(place number: Int) -> Bool {
        guard chooser.places.indices.contains(number - 1) else { return false }
        chooser.show(chooser.places[number - 1])
        return true
    }
}
#endif
