import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// Home with each row folded to one wiggling tile, which holding a row's title opens. A tile is dragged to its new place, the
/// eye takes a row off Home or puts it back, and Home behind follows every change at once.
final class HomeArrangeViewController: UICollectionViewController {
    private let artwork: (HomeRow) -> [String]
    private var dataSource: UICollectionViewDiffableDataSource<Int, HomeRow>!
    private let lift = UILongPressGestureRecognizer()
    private lazy var resetItem = UIBarButtonItem(title: ArrangeCopy.reset, primaryAction: UIAction { [weak self] _ in
        HomeLayout.reset()
        Haptics.medium()
        self?.applySnapshot(animated: true)
    })

    private init(artwork: @escaping (HomeRow) -> [String]) {
        self.artwork = artwork
        super.init(collectionViewLayout: UICollectionViewLayout())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The screen over `host`, fading in where Home stands. `artwork` gives the pictures a row shows now.
    static func present(over host: UIViewController, artwork: @escaping (HomeRow) -> [String]) {
        guard host.presentedViewController == nil else { return }
        Haptics.medium()
        let navigation = UINavigationController(rootViewController: HomeArrangeViewController(artwork: artwork))
        navigation.modalPresentationStyle = .overFullScreen
        navigation.modalTransitionStyle = .crossDissolve
        host.present(navigation, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = ArrangeCopy.arrangeRows
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = resetItem
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.rightBarButtonItem?.accessibilityIdentifier = "home.arrange.done"
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.accessibilityIdentifier = "home.arrange"
        collectionView.allowsSelection = false
        installsStandardGestureForInteractiveMovement = false
        collectionView.collectionViewLayout = UICollectionViewCompositionalLayout { _, environment in
            let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(120))
            let section = NSCollectionLayoutSection(group: .vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)]))
            section.interGroupSpacing = Theme.Space.xs
            section.contentInsets = Theme.sideInsets(environment)
            Theme.centerReadable(section, environment)
            section.contentInsets.top = Theme.Space.s
            section.contentInsets.bottom = Theme.Space.l
            return section
        }
        lift.minimumPressDuration = 0.12
        lift.addTarget(self, action: #selector(lifted))
        collectionView.addGestureRecognizer(lift)
        configureDataSource()
        applySnapshot(animated: false)
    }

    override func accessibilityPerformEscape() -> Bool {
        dismiss(animated: true)
        return true
    }

    /// The gesture recogniser's target, which moves the tile under the finger.
    @objc private func lifted() {
        let point = lift.location(in: collectionView)
        switch lift.state {
        case .began:
            guard let indexPath = collectionView.indexPathForItem(at: point) else { return }
            Haptics.light()
            collectionView.beginInteractiveMovementForItem(at: indexPath)
        case .changed:
            collectionView.updateInteractiveMovementTargetPosition(CGPoint(x: collectionView.bounds.midX, y: point.y))
        case .ended:
            collectionView.endInteractiveMovement()
        default:
            collectionView.cancelInteractiveMovement()
        }
    }

    private func configureDataSource() {
        let registration = UICollectionView.CellRegistration<UICollectionViewCell, HomeRow> { [weak self] cell, indexPath, row in
            guard let self else { return }
            cell.contentConfiguration = HomeArrangeTile(row: row, artwork: artwork(row), isOn: HomeLayout.isOn(row), index: indexPath.item) { [weak self] in
                HomeLayout.setOn(row, !HomeLayout.isOn(row))
                self?.applySnapshot(animated: false)
            }
            cell.accessibilityIdentifier = "home.arrange.\(row.rawValue)"
            cell.accessibilityCustomActions = [(ArrangeCopy.moveEarlier, -1), (ArrangeCopy.moveLater, 1)].map { name, offset in
                UIAccessibilityCustomAction(name: name) { [weak self] _ in self?.step(row, by: offset) ?? false }
            }
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, row in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: row)
        }
        dataSource.reorderingHandlers.canReorderItem = { _ in true }
        dataSource.reorderingHandlers.didReorder = { [weak self] transaction in
            let entries = HomeLayout.entries()
            HomeLayout.save(transaction.finalSnapshot.itemIdentifiers.compactMap { row in entries.first { $0.row == row } })
            Haptics.selection()
            self?.updateReset()
        }
    }

    private func step(_ row: HomeRow, by offset: Int) -> Bool {
        let rows = HomeLayout.entries().map(\.row)
        guard let index = rows.firstIndex(of: row), rows.indices.contains(index + offset) else { return false }
        HomeLayout.move(from: index, to: index + offset)
        applySnapshot(animated: true)
        UIAccessibility.post(notification: .announcement, argument: ArrangeCopy.moved(row.title, to: index + offset + 1, of: rows.count))
        return true
    }

    private func applySnapshot(animated: Bool) {
        var snapshot = NSDiffableDataSourceSnapshot<Int, HomeRow>()
        snapshot.appendSections([0])
        snapshot.appendItems(HomeLayout.entries().map(\.row))
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { dataSource.snapshot().indexOfItem($0) != nil })
        dataSource.apply(snapshot, animatingDifferences: animated && !UIAccessibility.isReduceMotionEnabled)
        updateReset()
    }

    private func updateReset() {
        resetItem.isEnabled = HomeLayout.isCustomized
    }
}
