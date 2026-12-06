import CrucibleCore
import CrucibleDesign
import UIKit

final class AboutViewController: UICollectionViewController {
    enum Item: Int, Hashable, CaseIterable {
        case version, build, license, source, support
    }

    private var dataSource: UICollectionViewDiffableDataSource<Int, Item>!

    init() {
        super.init(collectionViewLayout: UICollectionViewLayout())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "About Crucible")
        navigationItem.largeTitleDisplayMode = .never
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.allowsKeyboardFocus()

        collectionView.collectionViewLayout = UICollectionViewCompositionalLayout { _, environment in
            var config = UICollectionLayoutListConfiguration.wellRows()
            config.footerMode = .supplementary
            let listSection = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
            Theme.centerReadable(listSection, environment)
            return listSection
        }
        configureDataSource()

        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        snapshot.appendSections([0])
        snapshot.appendItems(Item.allCases, toSection: 0)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func configureDataSource() {
        let registration = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { cell, _, item in
            var content: IconRowContentConfiguration
            switch item {
            case .version:
                content = IconRowContentConfiguration(symbol: "info.circle", title: String(localized: "Version"), value: AppInfo.versionText)
            case .build:
                content = IconRowContentConfiguration(symbol: "hammer", title: String(localized: "Build", comment: "About row showing the app build number"), value: AppInfo.buildText)
            case .license:
                content = IconRowContentConfiguration(symbol: "doc.text", title: String(localized: "License"), value: AppInfo.licenseName)
            case .source:
                content = IconRowContentConfiguration(symbol: "chevron.left.forwardslash.chevron.right", title: String(localized: "Source Code"), value: "GitHub")
            case .support:
                content = IconRowContentConfiguration(symbol: "envelope", title: String(localized: "Support"), value: AppInfo.supportAddress)
            }
            cell.contentConfiguration = content
            cell.accessories = []
            cell.applyThemedBackground(cornerRadius: Theme.Radius.s)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: item)
        }

        let footer = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionFooter) { cell, _, _ in
            var content = UIListContentConfiguration.groupedFooter().textSized()
            content.text = AppInfo.licenseSummary
            content.textProperties.font = Theme.Font.caption1Regular
            content.textProperties.color = Theme.Color.labelSecondary
            cell.contentConfiguration = content
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: footer, for: indexPath)
        }
    }

    override func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        let item = dataSource.itemIdentifier(for: indexPath)
        return item == .source || item == .support
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch dataSource.itemIdentifier(for: indexPath) {
        case .source:
            if let url = AppInfo.sourceURL { UIApplication.shared.open(url) }
        case .support:
            openSupport()
        default:
            break
        }
    }

    /// Starts an email to support, or copies the address where no mail app can take it.
    private func openSupport() {
        guard let url = AppInfo.supportMailURL else { return }
        UIApplication.shared.open(url) { opened in
            if !opened { UIPasteboard.general.string = AppInfo.supportAddress }
        }
    }
}
