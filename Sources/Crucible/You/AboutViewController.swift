import CrucibleCore
import CrucibleDesign
import UIKit

final class AboutViewController: UICollectionViewController {
    enum Item: Hashable {
        case version, build, license, source, support
        case credit(String)
    }

    private static let app = 0
    private static let openSource = 1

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

        collectionView.collectionViewLayout = UICollectionViewCompositionalLayout { section, environment in
            var config = UICollectionLayoutListConfiguration.wellRows()
            config.headerMode = section == Self.openSource ? .supplementary : .none
            config.footerMode = section == Self.app ? .supplementary : .none
            let listSection = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
            Theme.centerReadable(listSection, environment)
            return listSection
        }
        configureDataSource()

        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        snapshot.appendSections([Self.app, Self.openSource])
        snapshot.appendItems([.version, .build, .license, .source] + (BugBoardDoor.current == nil ? [.support] : []), toSection: Self.app)
        snapshot.appendItems(AppInfo.acknowledgements.map { .credit($0.name) }, toSection: Self.openSource)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func configureDataSource() {
        let registration = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { cell, _, item in
            cell.contentConfiguration = Self.content(of: item)
            cell.accessories = Self.opens(item) ? [.disclosureIndicator()] : []
            cell.applyThemedBackground(cornerRadius: Theme.Radius.s)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: item)
        }

        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { cell, _, _ in
            var content = UIListContentConfiguration.groupedHeader().textSized()
            content.text = String(localized: "Open Source", comment: "Heading over the open source software the app is built with")
            cell.contentConfiguration = content
        }
        let footer = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionFooter) { cell, _, _ in
            var content = UIListContentConfiguration.groupedFooter().textSized()
            content.text = AppInfo.licenseSummary
            content.textProperties.font = Theme.Font.caption1Regular
            content.textProperties.color = Theme.Color.labelSecondary
            cell.contentConfiguration = content
        }
        dataSource.supplementaryViewProvider = { collectionView, kind, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: kind == UICollectionView.elementKindSectionHeader ? header : footer, for: indexPath)
        }
    }

    private static func content(of item: Item) -> IconRowContentConfiguration {
        switch item {
        case .version:
            IconRowContentConfiguration(symbol: "info.circle", title: String(localized: "Version"), value: AppInfo.versionText)
        case .build:
            IconRowContentConfiguration(symbol: "hammer", title: String(localized: "Build", comment: "About row showing the app build number"), value: AppInfo.buildText)
        case .license:
            IconRowContentConfiguration(symbol: "doc.text", title: String(localized: "License"), value: AppInfo.licenseName)
        case .source:
            IconRowContentConfiguration(symbol: "chevron.left.forwardslash.chevron.right", title: String(localized: "Source Code"), value: "GitHub")
        case .support:
            IconRowContentConfiguration(symbol: "questionmark.bubble", title: String(localized: "Support"), value: "GitHub")
        case .credit(let name):
            IconRowContentConfiguration(symbol: "shippingbox", title: name, value: AppInfo.acknowledgements.first { $0.name == name }?.license)
        }
    }

    /// Whether the row leads to a screen of the app, as the licences do.
    private static func opens(_ item: Item) -> Bool {
        switch item {
        case .license, .credit: true
        case .version, .build, .source, .support: false
        }
    }

    override func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .version, .build, nil: false
        case .license, .source, .support, .credit: true
        }
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch dataSource.itemIdentifier(for: indexPath) {
        case .license:
            navigationController?.pushViewController(LicenseViewController(title: AppInfo.licenseName, text: AppInfo.licenseText, source: AppInfo.sourceURL), animated: true)
        case .credit(let name):
            guard let credit = AppInfo.acknowledgements.first(where: { $0.name == name }) else { return }
            navigationController?.pushViewController(LicenseViewController(title: credit.name, text: credit.text, source: credit.url), animated: true)
        case .source:
            if let url = AppInfo.sourceURL { UIApplication.shared.open(url) }
        case .support:
            if let url = AppInfo.issuesURL { UIApplication.shared.open(url) }
        case .version, .build, nil:
            break
        }
    }
}
