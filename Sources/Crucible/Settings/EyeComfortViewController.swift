import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// Settings' Eye Comfort: the switch, the two lights with a warmth and a brightness each, what one press goes between, and
/// whether the sleep timer brings Bedtime. The light lies over this page too, so a slider shows what it does as it moves.
final class EyeComfortViewController: UICollectionViewController {
    private enum Item: Hashable {
        case level
        case slider(EyeComfort.Part, EyeComfort.Level)
        case press
        case sleepTimer
        case restore
    }

    private struct Page {
        var title: String?
        var items: [Item]
        var footer: String?
    }

    private let pages = [
        Page(title: nil, items: [.level], footer: EyeComfortCopy.explanation),
        Page(title: EyeComfort.Level.evening.title, items: EyeComfort.Part.allCases.map { .slider($0, .evening) }),
        Page(title: EyeComfort.Level.bedtime.title, items: EyeComfort.Part.allCases.map { .slider($0, .bedtime) }, footer: EyeComfortCopy.mixExplanation),
        Page(title: nil, items: [.press, .sleepTimer], footer: EyeComfortCopy.pressExplanation),
        Page(title: nil, items: [.restore]),
    ]
    private var dataSource: UICollectionViewDiffableDataSource<Int, Item>!

    init() {
        super.init(collectionViewLayout: UICollectionViewLayout())
        title = EyeComfortCopy.title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.allowsKeyboardFocus()
        collectionView.showsVerticalScrollIndicator = false
        collectionView.accessibilityIdentifier = "eyeComfort.list"
        collectionView.collectionViewLayout = makeLayout()
        configureDataSource()
        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        for (index, page) in pages.enumerated() {
            snapshot.appendSections([index])
            snapshot.appendItems(page.items, toSection: index)
        }
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func reconfigure(_ items: [Item]) {
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(items)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] index, environment in
            var config = UICollectionLayoutListConfiguration.wellRows()
            config.headerMode = self?.pages[safe: index]?.title == nil ? .none : .supplementary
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
        switch item {
        case .level:
            cell.contentConfiguration = EyeComfortLevelContentConfiguration()
        case .slider(let part, let level):
            cell.contentConfiguration = EyeComfortSliderContentConfiguration(part: part, level: level, value: EyeComfort.value(part, of: level))
        case .press:
            let setting = PreferenceSetting.eyeComfortPress
            var content = IconRowContentConfiguration(symbol: setting.symbol, title: setting.title)
            content.value = setting.valueLabel
            content.menu = pressMenu(setting)
            cell.contentConfiguration = content
            cell.accessibilityIdentifier = "eyeComfort.press"
        case .sleepTimer:
            let setting = PreferenceSetting.eyeComfortSleepTimer
            cell.contentConfiguration = IconRowContentConfiguration(
                symbol: setting.symbol, title: setting.title, subtitle: setting.explanation, toggle: .init(isOn: setting.isOn) { setting.setOn($0) }
            )
            cell.accessibilityIdentifier = "eyeComfort.sleepTimer"
        case .restore:
            var content = IconRowContentConfiguration(symbol: "arrow.counterclockwise", title: EyeComfortCopy.restoreTitle)
            content.isActionable = true
            cell.contentConfiguration = content
            cell.accessibilityIdentifier = "eyeComfort.restore"
        }
    }

    private func pressMenu(_ setting: PreferenceSetting) -> UIMenu {
        UIMenu(options: .singleSelection, children: setting.choices.map { choice in
            UIAction(title: choice.title, state: choice.isSelected ? .on : .off) { [weak self] _ in
                Haptics.selection()
                setting.select(choice)
                self?.reconfigure([.press])
            }
        })
    }

    override func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        dataSource.itemIdentifier(for: indexPath) == .restore
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard dataSource.itemIdentifier(for: indexPath) == .restore else { return }
        Haptics.success()
        EyeComfort.restoreMixes()
        reconfigure(pages.flatMap(\.items).filter { if case .slider = $0 { true } else { false } })
    }
}
