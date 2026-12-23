import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// Settings' Spoilers & Scores: the ready-made mixes, a rule for each thing that can be blurred, how many shows and movies have
/// an answer of their own, and whether the person's other devices follow.
final class CoverSettingsViewController: UICollectionViewController {
    private enum Item: Hashable {
        case preset(CoverPreset)
        case topic(CoverTopic)
        case exceptions
        case forget
        case devices
    }

    private struct Page {
        var title: String
        var items: [Item]
        var footer: String?
    }

    private var dataSource: UICollectionViewDiffableDataSource<Int, Item>!
    private var pages: [Page] = []
    private var coverWatch: CoverWatch?
    /// Set once on the main actor and removed in deinit, which runs off it; NotificationCenter takes removals from any thread.
    nonisolated(unsafe) private var syncObserver: (any NSObjectProtocol)?

    init() {
        super.init(collectionViewLayout: UICollectionViewLayout())
        title = CoverCopy.title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let syncObserver { NotificationCenter.default.removeObserver(syncObserver) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.allowsKeyboardFocus()
        collectionView.showsVerticalScrollIndicator = false
        collectionView.accessibilityIdentifier = "covers.list"
        collectionView.collectionViewLayout = makeLayout()
        configureDataSource()
        coverWatch = CoverWatch { [weak self] in self?.render() }
        syncObserver = NotificationCenter.default.addObserver(forName: .choiceSyncChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.render() }
        }
        render()
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        render()
    }

    private func render() {
        let hasExceptions = CoverBook.shared.exceptionCount > 0
        pages = [Page(title: CoverCopy.presets, items: CoverPreset.allCases.map(Item.preset))]
        pages += CoverTopic.Group.allCases.map { Page(title: CoverCopy.title($0), items: $0.topics.map(Item.topic)) }
        pages.append(Page(title: CoverCopy.everywhere, items: hasExceptions ? [.exceptions, .forget, .devices] : [.exceptions, .devices], footer: CoverCopy.howTo))
        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        for (index, page) in pages.enumerated() {
            snapshot.appendSections([index])
            snapshot.appendItems(page.items, toSection: index)
        }
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { dataSource.snapshot().indexOfItem($0) != nil })
        dataSource.apply(snapshot, animatingDifferences: view.window != nil && !UIAccessibility.isReduceMotionEnabled)
    }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] index, environment in
            var config = UICollectionLayoutListConfiguration.wellRows()
            config.headerMode = .supplementary
            config.footerMode = self?.pages[safe: index]?.footer == nil ? .none : .supplementary
            let section = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
            Theme.centerReadable(section, environment)
            return section
        }
    }

    private func configureDataSource() {
        let row = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [weak self] cell, _, item in
            cell.applyThemedBackground(cornerRadius: Theme.Radius.s)
            self?.configure(cell, for: item)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            collectionView.dequeueConfiguredReusableCell(using: row, for: indexPath, item: item)
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] cell, _, indexPath in
            var content = UIListContentConfiguration.groupedHeader().textSized()
            content.text = self?.pages[safe: indexPath.section]?.title
            content.textProperties.transform = .uppercase
            content.textProperties.font = Theme.Font.footnoteSemibold
            content.textProperties.color = Theme.Color.labelSecondary
            cell.contentConfiguration = content
            cell.accessibilityTraits = .header
        }
        let footer = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionFooter) { [weak self] cell, _, indexPath in
            var content = UIListContentConfiguration.groupedFooter().textSized()
            content.text = self?.pages[safe: indexPath.section]?.footer
            content.textProperties.font = Theme.Font.caption1Regular
            content.textProperties.color = Theme.Color.labelSecondary
            cell.contentConfiguration = content
        }
        dataSource.supplementaryViewProvider = { collectionView, kind, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: kind == UICollectionView.elementKindSectionHeader ? header : footer, for: indexPath)
        }
    }

    private func configure(_ cell: UICollectionViewListCell, for item: Item) {
        cell.accessories = []
        var content: IconRowContentConfiguration
        switch item {
        case .preset(let preset):
            let isCurrent = CoverBook.shared.preset == preset
            content = IconRowContentConfiguration(symbol: CoverCopy.symbol(preset), title: CoverCopy.title(preset), subtitle: CoverCopy.explanation(preset))
            content.isActionable = true
            cell.accessories = isCurrent ? [.checkmark()] : []
            cell.accessibilityIdentifier = "covers.preset.\(preset.rawValue)"
        case .topic(let topic):
            content = IconRowContentConfiguration(symbol: CoverCopy.symbol(topic), title: CoverCopy.title(topic), subtitle: CoverCopy.explanation(topic))
            content.value = CoverCopy.title(CoverBook.shared.rule(for: topic))
            content.keepsValueUnderText = true
            content.menu = Self.menu(for: topic)
            cell.accessibilityIdentifier = "covers.topic.\(topic.rawValue)"
        case .exceptions:
            content = IconRowContentConfiguration(symbol: "film", title: CoverCopy.exceptions)
            content.value = TitleRulesCopy.listValue(CoverBook.shared.exceptionCount)
            cell.accessibilityIdentifier = "covers.exceptions"
        case .forget:
            content = IconRowContentConfiguration(symbol: "arrow.counterclockwise", title: CoverCopy.forgetExceptions)
            content.isActionable = true
            content.iconTint = .systemRed
            cell.accessibilityIdentifier = "covers.forget"
        case .devices:
            content = IconRowContentConfiguration(symbol: "arrow.triangle.2.circlepath", title: CoverCopy.devices, subtitle: CoverCopy.syncNote())
            cell.accessibilityIdentifier = "covers.devices"
        }
        cell.contentConfiguration = content
    }

    private static func menu(for topic: CoverTopic) -> UIMenu {
        let current = CoverBook.shared.rule(for: topic)
        return UIMenu(title: CoverCopy.title(topic), options: .singleSelection, children: topic.rules.map { rule in
            UIAction(title: CoverCopy.title(rule), state: rule == current ? .on : .off) { _ in
                Haptics.selection()
                CoverBook.shared.set(rule, for: topic)
            }
        })
    }

    private func confirmForgetting() {
        let alert = UIAlertController(title: CoverCopy.forgetExceptions + "?", message: CoverCopy.forgetExceptionsMessage, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: CoverCopy.followSettings, style: .destructive) { _ in
            Haptics.success()
            CoverBook.shared.forgetExceptions()
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(alert, animated: true)
    }

    override func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .preset, .forget: true
        case .topic, .exceptions, .devices, nil: false
        }
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch dataSource.itemIdentifier(for: indexPath) {
        case .preset(let preset):
            Haptics.selection()
            CoverBook.shared.apply(preset)
        case .forget:
            confirmForgetting()
        case .topic, .exceptions, .devices, nil:
            break
        }
    }
}
