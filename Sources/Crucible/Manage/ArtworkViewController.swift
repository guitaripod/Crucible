import CrucibleCore
import CrucibleDesign
import MidgarCore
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

/// Everything the server offers for one of a title's pictures, as a grid under the places it may be for. A tap opens a
/// picture full screen (`ArtworkViewer`), where it is used, saved or shared; a held finger offers the same from the grid,
/// and Select takes several at once.
final class ArtworkViewController: UIViewController {
    private let chooser: ArtworkChooser
    private let exporter: ArtworkExporter
    private let heading: String
    private let onApplied: @MainActor () -> Void
    private let placeControl: UISegmentedControl
    private let placeBar = UIView()
    private var grid: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private lazy var selection = MultiSelectController(collectionView: grid, host: self)
    /// The same two buttons for as long as the screen lives, so the share sheet has one to point at when the files are here.
    private lazy var share = makeShareItem()
    private lazy var save = makeSaveItem()
    private var shownPlace: ArtworkPlace?
    private var isApplying = false
    private var exported: (done: Int, total: Int)?

    init(chooser: ArtworkChooser, heading: String, onApplied: @escaping @MainActor () -> Void) {
        self.chooser = chooser
        self.heading = heading
        self.onApplied = onApplied
        exporter = ArtworkExporter(chooser: chooser, heading: heading)
        placeControl = UISegmentedControl(items: chooser.places.map(\.title))
        super.init(nibName: nil, bundle: nil)
        title = heading
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.Color.canvas
        view.accessibilityIdentifier = "artwork"
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        configureGrid()
        configurePlaces()
        configureSelection()
        chooser.onChange = { [weak self] in self?.render() }
        chooser.load()
        render()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let top = placeBar.isHidden ? 0 : placeBar.bounds.height
        guard grid.contentInset.top != top else { return }
        grid.contentInset.top = top
        grid.verticalScrollIndicatorInsets.top = top
        grid.contentOffset.y = -grid.adjustedContentInset.top
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if navigationController?.isBeingDismissed == true { chooser.stop() }
    }

    private func configurePlaces() {
        placeControl.selectedSegmentIndex = chooser.places.firstIndex(of: chooser.place) ?? 0
        placeControl.accessibilityIdentifier = "artwork.places"
        placeControl.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            Haptics.selection()
            selection.setEditing(false)
            chooser.show(chooser.places[placeControl.selectedSegmentIndex])
        }, for: .valueChanged)
        placeBar.isHidden = chooser.places.count < 2
        [placeBar, placeControl].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        placeBar.addSubview(placeControl)
        view.addSubview(placeBar)
        NSLayoutConstraint.activate([
            placeBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            placeBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            placeBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            placeControl.topAnchor.constraint(equalTo: placeBar.topAnchor, constant: Theme.Space.xs),
            placeControl.bottomAnchor.constraint(equalTo: placeBar.bottomAnchor, constant: -Theme.Space.s),
            placeControl.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: Theme.Space.m),
            placeControl.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -Theme.Space.m),
        ])
        letTheGridPassUnder(placeBar)
    }

    /// The pictures fade out behind the places as they do behind the navigation bar; before iOS 26 the bar is solid.
    private func letTheGridPassUnder(_ bar: UIView) {
        guard #available(iOS 26.0, *) else {
            bar.backgroundColor = Theme.Color.canvas
            return
        }
        let edge = UIScrollEdgeElementContainerInteraction()
        edge.scrollView = grid
        edge.edge = .top
        bar.addInteraction(edge)
    }

    private func configureGrid() {
        grid = UICollectionView(frame: .zero, collectionViewLayout: gridLayout())
        grid.backgroundColor = .clear
        grid.alwaysBounceVertical = true
        grid.delegate = self
        grid.dragDelegate = self
        grid.accessibilityIdentifier = "artwork.grid"
        grid.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: view.topAnchor),
            grid.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            grid.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let thumbnail = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, indexPath, id in
            guard let self, let choice = chooser.choices.first(where: { $0.id == id }) else { return }
            cell.contentConfiguration = ArtworkThumbnailConfiguration(path: choice.imagePath, isWide: chooser.place.isWide, isInUse: choice.selected == true)
            cell.isAccessibilityElement = true
            let detail = choice.selected == true ? ArtworkCopy.inUse : choice.source
            cell.accessibilityLabel = ["\(chooser.place.title) \(indexPath.item + 1)", detail].compactMap { $0 }.joined(separator: ", ")
            cell.accessibilityTraits = [.button, .image]
            cell.accessibilityIdentifier = "artwork.\(id)"
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: grid) { collectionView, indexPath, id in
            collectionView.dequeueConfiguredReusableCell(using: thumbnail, for: indexPath, item: id)
        }
    }

    /// Three posters or two backgrounds across a phone, and as many more as fit at a size worth looking at.
    private func gridLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] _, environment in
            let isWide = self?.chooser.place.isWide == true
            let width = environment.container.effectiveContentSize.width - Theme.Space.m * 2
            let columns = isWide ? max(2, Int(width / 260)) : max(3, Int(width / 190))
            let spacing: CGFloat = 10
            let side = (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
            let height = (isWide ? side * 9 / 16 : side * 3 / 2).rounded()
            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1 / CGFloat(columns)), heightDimension: .fractionalHeight(1)))
            let row = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height)),
                                                         repeatingSubitem: item, count: columns)
            row.interItemSpacing = .fixed(spacing)
            let section = NSCollectionLayoutSection(group: row)
            section.interGroupSpacing = spacing
            section.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: Theme.Space.m, bottom: Theme.Space.l, trailing: Theme.Space.m)
            return section
        }
    }

    // MARK: - What the server offers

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

    /// In place of the grid; the places stay, so another can be tried.
    private func show(unavailable configuration: UIContentUnavailableConfiguration) {
        contentUnavailableConfiguration = configuration
        shownPlace = nil
        grid.isHidden = true
        navigationItem.rightBarButtonItem = nil
        view.bringSubviewToFront(placeBar)
    }

    private func show(_ choices: [PlexArtworkChoice]) {
        guard shownPlace != chooser.place else { return }
        contentUnavailableConfiguration = nil
        shownPlace = chooser.place
        grid.isHidden = false
        navigationItem.rightBarButtonItem = selection.barButton
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        snapshot.appendItems(choices.map(\.id))
        dataSource.applySnapshotUsingReloadData(snapshot)
        grid.collectionViewLayout.invalidateLayout()
        grid.setContentOffset(CGPoint(x: 0, y: -grid.adjustedContentInset.top), animated: false)
    }

    private func pick(at indexPath: IndexPath) -> ArtworkExporter.Pick? {
        guard let id = dataSource.itemIdentifier(for: indexPath), let choice = chooser.choices.first(where: { $0.id == id }) else { return nil }
        return ArtworkExporter.Pick(choice: choice, number: indexPath.item + 1)
    }

    // MARK: - Looking and using

    private func open(at indexPath: IndexPath) {
        guard let id = dataSource.itemIdentifier(for: indexPath) else { return }
        chooser.look(at: id)
        let viewer = ArtworkViewer(chooser: chooser, exporter: exporter) { [weak self] viewer in await self?.use(from: viewer) }
        if #available(iOS 18.0, *) {
            let options = UIViewController.Transition.ZoomOptions()
            options.interactiveDismissShouldBegin = { [weak viewer] context in
                context.willBegin && viewer?.isZoomed == false && context.velocity.dy > abs(context.velocity.dx)
            }
            viewer.preferredTransition = .zoom(options: options) { [weak self] _ in self?.pictureLookedAt() }
        } else {
            viewer.modalTransitionStyle = .crossDissolve
        }
        present(viewer, animated: true)
    }

    /// The grid's own copy of the picture on screen in the viewer, brought into view so the viewer can shrink into it.
    private func pictureLookedAt() -> UIView? {
        guard let id = chooser.looked?.id, let indexPath = dataSource.indexPath(for: id) else { return nil }
        if !grid.indexPathsForVisibleItems.contains(indexPath) {
            grid.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
            grid.layoutIfNeeded()
        }
        return (grid.cellForItem(at: indexPath)?.contentView as? ArtworkThumbnailView)?.imageView
    }

    /// Makes the picture looked at the title's and closes everything over the title; `screen` tells of a refusal.
    private func use(from screen: UIViewController) async {
        guard !isApplying, chooser.canUse else { return }
        isApplying = true
        defer { isApplying = false }
        do {
            try await chooser.use()
            Haptics.success()
            navigationController?.presentingViewController?.dismiss(animated: true)
            onApplied()
        } catch {
            Haptics.error()
            screen.presentSimpleAlert(title: ManageCopy.failed, message: ConnectionError.message(for: error))
        }
    }

    // MARK: - Several at once

    private func configureSelection() {
        selection.toolbarItemsProvider = { [weak self] count in self?.toolbarItems(picked: count) ?? [] }
    }

    private func makeShareItem() -> UIBarButtonItem {
        let share = UIBarButtonItem(primaryAction: UIAction(image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
            self?.exportPicked { exporter, picks, host, progress in
                await exporter.share(picks, from: host, anchor: { self?.shareAnchor }, progress: progress)
            }
        })
        share.accessibilityLabel = ArtworkCopy.share
        share.accessibilityIdentifier = "artwork.shareSelected"
        return share
    }

    private func makeSaveItem() -> UIBarButtonItem {
        let save = UIBarButtonItem(primaryAction: UIAction(image: UIImage(systemName: "square.and.arrow.down")) { [weak self] _ in
            self?.exportPicked { exporter, picks, host, progress in await exporter.save(picks, from: host, progress: progress) }
        })
        save.accessibilityLabel = ArtworkCopy.save
        save.accessibilityIdentifier = "artwork.saveSelected"
        return save
    }

    /// The bar's share button while the bar is there; picking may have ended before the files arrived.
    private var shareAnchor: UIBarButtonItem? { selection.isEditing ? share : nil }

    private func toolbarItems(picked count: Int) -> [UIBarButtonItem] {
        [share, save].forEach { $0.isEnabled = count > 0 && exported == nil }
        let label = UILabel()
        label.font = Theme.Font.footnoteSemibold
        label.textColor = Theme.Color.labelSecondary
        label.text = exported.map { SelectionCopy.working($0.done, of: $0.total) } ?? SelectionCopy.count(count)
        return [share, .flexibleSpace(), UIBarButtonItem(customView: label), .flexibleSpace(), save]
    }

    private func exportPicked(_ export: @escaping @MainActor (ArtworkExporter, [ArtworkExporter.Pick], UIViewController, @escaping @MainActor (Int) -> Void) async -> Void) {
        let picks = (grid.indexPathsForSelectedItems ?? []).sorted().compactMap(pick(at:))
        guard !picks.isEmpty, exported == nil else { return }
        exported = (0, picks.count)
        selection.selectionChanged()
        Task { [weak self, exporter] in
            guard let self else { return }
            await export(exporter, picks, self) { [weak self] done in
                self?.exported = (done, picks.count)
                self?.selection.selectionChanged()
            }
            exported = nil
            selection.selectionChanged()
        }
    }

    private func menu(for pick: ArtworkExporter.Pick, at indexPath: IndexPath) -> UIMenu {
        let use = UIAction(title: ArtworkCopy.use, image: UIImage(systemName: "checkmark"), attributes: pick.choice.selected == true ? .disabled : []) { [weak self] _ in
            guard let self else { return }
            chooser.look(at: pick.choice.id)
            Task { await self.use(from: self) }
        }
        let save = UIAction(title: ArtworkCopy.save, image: UIImage(systemName: "square.and.arrow.down")) { [weak self] _ in
            guard let self else { return }
            Task { await self.exporter.save([pick], from: self) }
        }
        let share = UIAction(title: ArtworkCopy.share, image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
            guard let self else { return }
            Task { await self.exporter.share([pick], from: self, anchor: { [weak self] in self?.grid.cellForItem(at: indexPath) }) }
        }
        let copy = UIAction(title: ArtworkCopy.copy, image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
            guard let self else { return }
            Task { await self.exporter.copy(pick, from: self) }
        }
        return MenuSections.menu([[use], [save, share, copy]])
    }
}

extension ArtworkViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard !selection.isEditing else { return selection.selectionChanged() }
        collectionView.deselectItem(at: indexPath, animated: false)
        guard !isApplying else { return }
        open(at: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
        if selection.isEditing { selection.selectionChanged() }
    }

    func collectionView(_ collectionView: UICollectionView, shouldBeginMultipleSelectionInteractionAt indexPath: IndexPath) -> Bool { true }

    func collectionView(_ collectionView: UICollectionView, didBeginMultipleSelectionInteractionAt indexPath: IndexPath) {
        selection.setEditing(true)
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard !selection.isEditing, let indexPath = indexPaths.first, let pick = pick(at: indexPath) else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in self?.menu(for: pick, at: indexPath) })
    }
}

extension ArtworkViewController: UICollectionViewDragDelegate {
    func collectionView(_ collectionView: UICollectionView, itemsForBeginning session: any UIDragSession, at indexPath: IndexPath) -> [UIDragItem] {
        pick(at: indexPath).map { [UIDragItem(itemProvider: exporter.itemProvider(for: $0))] } ?? []
    }
}

#if DEBUG
/// `PhoneDebugWalk`'s hands on the screen.
extension ArtworkViewController {
    func debugShow(place number: Int) -> Bool {
        guard chooser.places.indices.contains(number - 1) else { return false }
        placeControl.selectedSegmentIndex = number - 1
        chooser.show(chooser.places[number - 1])
        return true
    }

    func debugOpen(picture number: Int) -> Bool {
        guard chooser.choices.indices.contains(number - 1) else { return false }
        open(at: IndexPath(item: number - 1, section: 0))
        return true
    }

    func debugMeasureOriginal() {
        guard let looked = chooser.looked else { return }
        Task { [chooser] in
            do {
                let original = try await chooser.original(of: looked)
                let size = UIImage(data: original.data)?.size ?? .zero
                MidgarLog.notice("Artwork original \(original.format.rawValue) \(original.data.count) bytes \(Int(size.width))x\(Int(size.height)) of \(chooser.choices.count)", category: .lifecycle)
            } catch {
                MidgarLog.error("Artwork original failed: \(error.localizedDescription)", category: .lifecycle)
            }
        }
    }
}
#endif
