import CrucibleCore
import CrucibleDesign
import CrucibleStats
import MidgarBoardUI
import MidgarCore
import MidgarPortal
@preconcurrency import UIKit

/// The first Settings screen: a search field that finds any setting by name or by what it does, the cards that open my
/// other apps and, in the builds that have it, the bug board, Crucible Pro, one row per
/// category with the value that matters most in it, and signing out.
final class SettingsViewController: UICollectionViewController {
    enum Section: Int, CaseIterable {
        case midgar, pro, categories, account
    }

    enum Item: Hashable {
        case moreApps, bugBoard
        case pro
        case category(SettingsCategory)
        case signOut, leaveDemo
    }

    private let api: APIClient
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var proObservation: ProObservation?
    private var demoObservation: DemoObservation?
    private lazy var navigator = SettingsNavigator(api: api, host: self)
    private lazy var results = SettingsSearchResultsViewController(api: api)
    private lazy var searchController = UISearchController(searchResultsController: results)

    init(api: APIClient) {
        self.api = api
        super.init(collectionViewLayout: UICollectionViewLayout())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Settings")
        navigationController?.navigationBar.prefersLargeTitles = true
        navigationItem.largeTitleDisplayMode = .always
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.allowsKeyboardFocus()
        collectionView.showsVerticalScrollIndicator = false
        collectionView.accessibilityIdentifier = "settings.root"
        collectionView.collectionViewLayout = makeLayout()
        configureSearch()
        configureDataSource()
        applySnapshot()
        proObservation = ProObservation { [weak self] in self?.reconfigure([.pro]) }
        demoObservation = DemoObservation { [weak self] in self?.demoChanged() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("settings")
    }

    /// Categories can arrive after launch, as Translation once the device has reported its languages, so a changed list is
    /// laid out again; otherwise each row's summary is refreshed in place.
    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        let categories = SettingsCatalog.categories(on: .phone).map(Item.category)
        guard dataSource.snapshot().itemIdentifiers(inSection: .categories) == categories else { return applySnapshot() }
        reconfigure(categories)
    }

    private func configureSearch() {
        searchController.searchResultsUpdater = results
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.keepBarsOnPad()
        searchController.searchBar.placeholder = String(localized: "Search Settings", comment: "Placeholder of the Settings search field")
        searchController.searchBar.searchTextField.accessibilityIdentifier = "settings.search"
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false
        navigationItem.preferredSearchBarPlacement = .stacked
        definesPresentationContext = true
        results.openEntry = { [weak self] entry, source in self?.open(entry, source: source) }
    }

    /// A search result: a row that leads somewhere opens that screen, any other opens its category with the row highlighted.
    private func open(_ entry: SettingsEntry, source: UIView?) {
        searchController.isActive = false
        if case .destination(let destination) = entry.item {
            navigator.open(destination, source: source)
        } else {
            navigationController?.pushViewController(SettingsCategoryViewController(api: api, category: entry.category, highlighting: entry.id), animated: true)
        }
    }

    private func demoChanged() {
        guard DemoMode.shared.isActive else { return }
        reconfigure([.pro])
    }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] index, environment in
            var config = UICollectionLayoutListConfiguration.wellRows()
            let section = self?.dataSource?.sectionIdentifier(for: index)
            config.headerMode = .none
            config.footerMode = .none
            if section == .account { config.itemSeparatorHandler = nil }
            if section == .midgar { config.showsSeparators = false }
            let listSection = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
            Theme.centerReadable(listSection, environment)
            return listSection
        }
    }

    private func applySnapshot() {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        let cards: [Item] = BugBoardDoor.current == nil ? [.moreApps] : [.moreApps, .bugBoard]
        snapshot.appendSections(Section.allCases.filter { $0 != .pro || ProAccess.shared.isStoreBacked })
        snapshot.appendItems(cards, toSection: .midgar)
        if ProAccess.shared.isStoreBacked { snapshot.appendItems([.pro], toSection: .pro) }
        snapshot.appendItems(SettingsCatalog.categories(on: .phone).map(Item.category), toSection: .categories)
        snapshot.appendItems([DemoMode.shared.isActive ? .leaveDemo : .signOut], toSection: .account)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func reconfigure(_ items: [Item]) {
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(items.filter { snapshot.indexOfItem($0) != nil })
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func configureDataSource() {
        let cellRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { cell, _, item in
            cell.accessories = []
            cell.applyThemedBackground(cornerRadius: Theme.Radius.s)
            switch item {
            case .moreApps, .bugBoard:
                break
            case .pro:
                var content = IconRowContentConfiguration(symbol: "sparkles", title: Self.proTitle(), subtitle: Self.proSubtitle())
                content.iconTint = .systemOrange
                cell.contentConfiguration = content
                cell.accessories = [.disclosureIndicator()]
            case .category(let category):
                var content = IconRowContentConfiguration(
                    symbol: category.symbol,
                    title: category.title(on: .phone)
                )
                content.iconTint = SettingsIconStyle.tint(for: category)
                cell.contentConfiguration = content
                cell.accessories = [.disclosureIndicator()]
                cell.accessibilityIdentifier = "settings.category.\(category.rawValue)"
            case .signOut, .leaveDemo:
                var content = UIListContentConfiguration.cell().textSized()
                content.text = item == .leaveDemo ? DemoPhoneCopy.leaveTitle : String(localized: "Sign Out")
                content.textProperties.color = Theme.Color.destructive
                content.textProperties.font = Theme.Font.body
                content.textProperties.alignment = .center
                content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
                cell.contentConfiguration = content
            }
        }
        let moreApps = cardRegistration("settings.moreApps") {
            MidgarEntryView(config: MidgarConfig(placement: "settings", account: MidgarAccount.client)).embed(in: $0, verticalInset: 4)
        }
        let bugBoard = cardRegistration("settings.bugBoard") { MidgarFeedbackView(appStoreID: AppInfo.appStoreID).embed(in: $0, verticalInset: 4) }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            switch item {
            case .moreApps, .bugBoard:
                collectionView.dequeueConfiguredReusableCell(using: item == .moreApps ? moreApps : bugBoard, for: indexPath, item: item)
            default:
                collectionView.dequeueConfiguredReusableCell(using: cellRegistration, for: indexPath, item: item)
            }
        }
    }

    /// A cell that is nothing but the card `make` draws, which answers taps itself.
    private func cardRegistration(_ identifier: String, _ make: @escaping @MainActor (UIView) -> Void) -> UICollectionView.CellRegistration<UICollectionViewListCell, Item> {
        UICollectionView.CellRegistration { cell, _, _ in
            cell.backgroundConfiguration = .clear()
            cell.accessibilityIdentifier = identifier
            guard cell.contentView.subviews.isEmpty else { return }
            make(cell.contentView)
        }
    }

    private static func proTitle() -> String {
        showsDemoOffer ? DemoPhoneCopy.unlockProTitle : "Crucible Pro"
    }

    /// The plan for a Pro user, the days left while the Pro Week runs, and what Pro unlocks for everyone else.
    private static func proSubtitle() -> String {
        if let entitlement = ProAccess.shared.status.entitlement { return entitlement.summary() }
        guard let endsAt = ProAccess.shared.proWeekEndsAt, !showsDemoOffer else { return DemoPhoneCopy.unlockProDetail }
        return ProWeek.daysLeftText(until: endsAt)
    }

    /// While the demo runs everything is unlocked, but the row still offers Pro, so it reads as the offer instead of a status. A
    /// preview of the free version reads as a free install does.
    private static var showsDemoOffer: Bool {
        DemoMode.shared.isActive && !DemoMode.shared.previewsFreeVersion && !ProAccess.shared.isPro
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .moreApps, .bugBoard:
            break
        case .pro:
            openPro()
        case .category(let category):
            navigationController?.pushViewController(SettingsCategoryViewController(api: api, category: category), animated: true)
        case .signOut:
            confirmSignOut()
        case .leaveDemo:
            DemoCoordinator.shared.confirmLeaving(from: self)
        }
    }

    private func openPro() {
        guard ProAccess.shared.isPro else {
            PaywallPresenter.showOffer(from: self, placement: .settings)
            return
        }
        navigationController?.pushViewController(ProStatusViewController(), animated: true)
    }

    private func confirmSignOut() {
        let alert = UIAlertController(title: String(localized: "Sign Out"), message: String(localized: "Are you sure you want to sign out?"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Sign Out"), style: .destructive) { [weak self] _ in
            guard let self else { return }
            AccountSessionReset.signOut(.phone)
            if let scene = view.window?.windowScene?.delegate as? SceneDelegate {
                scene.reconfigureRoot()
            }
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(alert, animated: true)
    }
}
