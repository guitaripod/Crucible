import CrucibleCore
import CrucibleDesign
import UIKit

/// Server & Connection screen: the active server, every known route with its latency, and the
/// connection preferences.
final class ServerDetailViewController: UIViewController {
    private enum Section: Int, CaseIterable {
        case server, servers, connections, preferences, test, actions
    }

    private enum Item: Hashable {
        case server
        case joined(String)
        case inStep
        case invite
        case addServer
        case moveHouse
        case route(URL)
        case preferLocal
        case allowRelay
        case test
        case tailnetAccess
        case switchServer
    }

    private let api: APIClient
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var model: ServerConnectionModel!
    private let servers = ServerListModel()

    init(api: APIClient) {
        self.api = api
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Server")
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = Theme.Color.canvas

        model = ServerConnectionModel()
        model.onChange = { [weak self] in self?.modelChanged() }
        model.onFinish = { [weak self] in self?.finishProbing() }

        servers.onChange = { [weak self] in self?.serversChanged() }
        servers.onRoster = { [weak self] in self?.reconfigureRoot() }

        configureCollectionView()
        configureDataSource()
        applySnapshot()
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        applySnapshot()
        model.startIfNeeded()
        servers.start()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isMovingFromParent || isBeingDismissed {
            model.stop()
            servers.stop()
        }
    }

    private func configureCollectionView() {
        let layout = UICollectionViewCompositionalLayout { sectionIndex, environment in
            var config = Theme.groupedListConfiguration()
            let section = Section(rawValue: sectionIndex)
            config.headerMode = section == .connections || section == .servers ? .supplementary : .none
            config.footerMode = section == .connections || section == .servers ? .supplementary : .none
            config.showsSeparators = section != .server && section != .test
            let layoutSection = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
            if section == .test {
                layoutSection.contentInsets.top = Theme.Space.s
            }
            Theme.centerReadable(layoutSection, environment)
            return layoutSection
        }
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.allowsKeyboardFocus()
        collectionView.showsVerticalScrollIndicator = false
        collectionView.delegate = self
        collectionView.alwaysBounceVertical = true
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])

        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self] _ in self?.model.runTest() }, for: .valueChanged)
        collectionView.refreshControl = refresh
    }

    private func configureDataSource() {
        let serverCell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.contentConfiguration = serverCardConfiguration()
            cell.backgroundConfiguration = Theme.groupedCellBackground(cornerRadius: Theme.Radius.s)
        }

        let joinedCell = UICollectionView.CellRegistration<UICollectionViewListCell, String> { [weak self] cell, _, id in
            self?.configure(cell, forServer: id)
        }

        let routeCell = UICollectionView.CellRegistration<UICollectionViewListCell, URL> { [weak self] cell, _, url in
            guard let self else { return }
            cell.contentConfiguration = routeConfiguration(for: url)
            cell.backgroundConfiguration = Theme.groupedCellBackground(cornerRadius: Theme.Radius.s)
        }

        let stepCell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [weak self] cell, _, _ in
            guard let self, let step = servers.step else { return }
            var content = IconRowContentConfiguration(symbol: InStepCopy.symbol, iconTint: .systemTeal, title: InStepCopy.title, subtitle: step.detail)
            content.toggle = .init(isOn: step.isOn) { [weak self] in self?.setInStep($0) }
            cell.contentConfiguration = content
            cell.applyThemedBackground(cornerRadius: Theme.Radius.s)
            cell.accessibilityIdentifier = "server.inStep"
        }

        let toggleCell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { cell, _, item in
            let setting: PreferenceSetting = item == .preferLocal ? .preferLocalConnection : .allowRelayConnection
            var content = IconRowContentConfiguration(symbol: setting.symbol, title: setting.title)
            content.iconTint = SettingsIconStyle.tint(for: setting)
            content.toggle = .init(isOn: setting.isOn) { isOn in
                setting.setOn(isOn)
            }
            cell.contentConfiguration = content
            cell.applyThemedBackground(cornerRadius: Theme.Radius.s)
        }

        let testCell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.contentConfiguration = TestButtonConfiguration(isTesting: model.isTesting) { [weak self] in self?.model.runTest() }
            cell.backgroundConfiguration = .clear()
        }

        let actionCell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { cell, _, item in
            var content: IconRowContentConfiguration
            switch item {
            case .invite:
                content = IconRowContentConfiguration(symbol: InviteCopy.symbol, title: InviteCopy.title, subtitle: InviteCopy.detail)
                content.iconTint = .systemPink
                cell.accessibilityIdentifier = "server.invite"
            case .addServer:
                content = IconRowContentConfiguration(symbol: "plus", title: ServerListCopy.add)
                content.iconTint = .systemBlue
            case .moveHouse:
                content = IconRowContentConfiguration(symbol: MoveHouseCopy.symbol, title: MoveHouseCopy.title, subtitle: MoveHouseCopy.rowDetail)
                content.iconTint = .systemOrange
                cell.accessibilityIdentifier = "server.moveHouse"
            case .tailnetAccess:
                content = IconRowContentConfiguration(symbol: "network", title: String(localized: "Tailscale Search"), value: Self.tailnetAccessValue)
                content.iconTint = .systemBlue
            default:
                content = IconRowContentConfiguration(symbol: "arrow.left.arrow.right", title: String(localized: "Switch Server"))
                content.iconTint = .systemGreen
            }
            content.isActionable = true
            cell.contentConfiguration = content
            cell.accessories = [.disclosureIndicator()]
            cell.applyThemedBackground(cornerRadius: Theme.Radius.s)
        }

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            switch item {
            case .server:
                return collectionView.dequeueConfiguredReusableCell(using: serverCell, for: indexPath, item: item)
            case .joined(let id):
                return collectionView.dequeueConfiguredReusableCell(using: joinedCell, for: indexPath, item: id)
            case .inStep:
                return collectionView.dequeueConfiguredReusableCell(using: stepCell, for: indexPath, item: item)
            case .route(let url):
                return collectionView.dequeueConfiguredReusableCell(using: routeCell, for: indexPath, item: url)
            case .preferLocal, .allowRelay:
                return collectionView.dequeueConfiguredReusableCell(using: toggleCell, for: indexPath, item: item)
            case .test:
                return collectionView.dequeueConfiguredReusableCell(using: testCell, for: indexPath, item: item)
            case .invite, .addServer, .moveHouse, .tailnetAccess, .switchServer:
                return collectionView.dequeueConfiguredReusableCell(using: actionCell, for: indexPath, item: item)
            }
        }

        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { header, _, indexPath in
            var content = UIListContentConfiguration.groupedHeader().textSized()
            content.text = Section(rawValue: indexPath.section) == .servers ? ServerListCopy.title : String(localized: "Connections")
            content.textProperties.font = Theme.Font.footnoteSemibold
            content.textProperties.color = Theme.Color.labelSecondary
            content.textProperties.transform = .uppercase
            header.contentConfiguration = content
            header.accessibilityTraits = .header
        }
        let footer = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionFooter) { footer, _, indexPath in
            var content = UIListContentConfiguration.groupedFooter().textSized()
            content.text = Section(rawValue: indexPath.section) == .servers ? ServerListCopy.footer(hasStep: InStep.shared.isOffered) : ServerConnectionModel.routesFooter
            content.textProperties.color = Theme.Color.labelSecondary
            footer.contentConfiguration = content
        }
        dataSource.supplementaryViewProvider = { collectionView, kind, indexPath in
            kind == UICollectionView.elementKindSectionFooter
                ? collectionView.dequeueConfiguredReusableSupplementary(using: footer, for: indexPath)
                : collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
    }

    /// A server with the state it is in, and a menu that takes it out unless it is the one the app opens with, or keeps a guest.
    private func configure(_ cell: UICollectionViewListCell, forServer id: String) {
        guard let row = servers.rows.first(where: { $0.id == id }) else { return }
        var content = IconRowContentConfiguration(symbol: "server.rack", title: row.name, subtitle: row.detail)
        content.iconTint = row.tone.color
        cell.contentConfiguration = content
        cell.applyThemedBackground(cornerRadius: Theme.Radius.s)
        guard row.canLeave else {
            cell.accessories = []
            return
        }
        let button = UIButton(configuration: .plain())
        button.configuration?.image = UIImage(systemName: "ellipsis")
        button.configuration?.baseForegroundColor = Theme.Color.labelSecondary
        button.accessibilityLabel = String(localized: "More")
        button.showsMenuAsPrimaryAction = true
        let keep = UIAction(title: ServerListCopy.keep, image: UIImage(systemName: "house")) { [weak self] _ in self?.keep(row) }
        let remove = UIAction(title: ServerListCopy.remove, image: UIImage(systemName: "minus.circle"), attributes: .destructive) { [weak self] _ in self?.askToRemove(row) }
        button.menu = UIMenu(children: row.isGuest ? [keep, remove] : [remove])
        cell.accessories = [.customView(configuration: .init(customView: button, placement: .trailing()))]
    }

    /// A server that only took part in a move joins the others, which is part of Crucible Pro like adding one is.
    private func keep(_ row: ServerListModel.Row) {
        ProAccess.shared.requestUnlock(.severalServers) { [weak self] isUnlocked in
            if isUnlocked { self?.servers.keep(row.id) }
        }
    }

    /// Keeping servers in step is part of Crucible Pro like having several of them is.
    private func setInStep(_ isOn: Bool) {
        guard isOn else { return servers.setInStep(false) }
        ProAccess.shared.requestUnlock(.severalServers) { [weak self] isUnlocked in
            if isUnlocked { self?.servers.setInStep(true) } else { self?.reconfigureLive() }
        }
    }

    private func askToRemove(_ row: ServerListModel.Row) {
        let alert = UIAlertController(title: ServerListCopy.removeTitle(row.name), message: ServerListCopy.removeBody, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: ServerListCopy.remove, style: .destructive) { [weak self] _ in self?.servers.leave(row.id) })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(alert, animated: true)
    }

    /// Uses the route picked until the network changes; a route that does not answer as the server is refused with a word why.
    private func use(_ url: URL) {
        Task { [weak self] in
            guard let self else { return }
            if await model.use(url) {
                Haptics.success()
                reconfigureLive()
                return
            }
            Haptics.error()
            let alert = UIAlertController(
                title: String(localized: "Couldn\u{2019}t Use This Connection", comment: "Alert when a picked server connection does not answer"),
                message: String(localized: "It didn\u{2019}t answer as your server, so Crucible stays on the connection it uses now.", comment: "Alert when a picked server connection does not answer"),
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
            present(alert, animated: true)
        }
    }

    private func applySnapshot() {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections(Section.allCases)
        snapshot.appendItems([.server], toSection: .server)
        let rows = servers.rows
        snapshot.appendItems((rows.count > 1 ? rows.map { .joined($0.id) } : []) + (servers.step == nil ? [] : [.inStep]) + (HouseInvite.offered().isEmpty ? [] : [.invite]) + [.addServer] + (MoveHouseModel.isOffered ? [.moveHouse] : []), toSection: .servers)
        snapshot.appendItems(model.routes.map { .route($0) }, toSection: .connections)
        snapshot.appendItems([.preferLocal] + (ServerKind.anyHasRelay ? [.allowRelay] : []), toSection: .preferences)
        snapshot.appendItems([.test], toSection: .test)
        snapshot.appendItems([.tailnetAccess, .switchServer], toSection: .actions)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    /// New, dropped or reordered routes rebuild the list, and every row on screen is drawn again, since a rebuilt list keeps the
    /// cells of the routes it already had as they were.
    private func modelChanged() {
        if dataSource.snapshot().itemIdentifiers(inSection: .connections) != model.routes.map({ .route($0) }) {
            applySnapshot()
        }
        reconfigureLive()
    }

    /// A server answered, or the viewer turned out to run one and can invite somebody to it.
    private func serversChanged() {
        applySnapshot()
        reconfigureLive()
    }

    private func reconfigureLive() {
        var snapshot = dataSource.snapshot()
        let live: [Item] = [.server, .test, .inStep] + model.routes.map { .route($0) } + servers.rows.map { .joined($0.id) }
        snapshot.reconfigureItems(live.filter { snapshot.indexOfItem($0) != nil })
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func serverCardConfiguration() -> ServerCardConfiguration {
        let card = model.card
        return ServerCardConfiguration(name: card.name, subtitle: card.subtitle, status: card.status, statusColor: card.tone.color)
    }

    private func routeConfiguration(for url: URL) -> RouteRowConfiguration {
        let row = model.routeRow(for: url)
        return RouteRowConfiguration(
            kindTitle: row.kindTitle,
            isInUse: row.isInUse,
            detail: row.detail,
            detailIsMonospaced: row.detailIsMonospaced,
            latencyText: row.latencyText,
            showsWarning: row.showsWarning,
            isDimmed: row.isDimmed
        )
    }

    private func finishProbing() {
        if collectionView.refreshControl?.isRefreshing == true {
            collectionView.refreshControl?.endRefreshing()
            Haptics.soft()
        }
    }

    /// Several servers in one Home is part of Crucible Pro.
    private func presentAddServer() {
        ProAccess.shared.requestUnlock(.severalServers) { [weak self] isUnlocked in
            if isUnlocked { self?.presentSetup(.beside) }
        }
    }

    private static var tailnetAccessValue: String {
        switch TailnetAccess.state {
        case .none: return String(localized: "Off")
        case .saved: return String(localized: "On")
        case .rejected: return String(localized: "Needs a new token")
        }
    }

    private func presentTailnetAccess() {
        let sheet = TailnetAccessSheetViewController()
        sheet.onChange = { [weak self] in
            guard let self else { return }
            var snapshot = dataSource.snapshot()
            snapshot.reconfigureItems([.tailnetAccess])
            dataSource.apply(snapshot, animatingDifferences: false)
        }
        present(sheet, animated: true)
    }

    private func presentSetup(_ purpose: ServerPurpose) {
        let setup = ServerSetupViewController(purpose: purpose, allowsCancel: true)
        setup.onConnected = { [weak self] _ in self?.reconfigureRoot() }
        let nav = UINavigationController(rootViewController: setup)
        nav.modalPresentationStyle = .fullScreen
        present(nav, animated: true)
    }

    private func reconfigureRoot() {
        let delegate = (view.window?.windowScene ?? presentedViewController?.view.window?.windowScene)?.delegate
        (delegate as? SceneDelegate)?.reconfigureRoot()
    }
}

extension ServerDetailViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .invite, .addServer, .moveHouse, .tailnetAccess, .switchServer: return true
        case .route: return true
        default: return false
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch dataSource.itemIdentifier(for: indexPath) {
        case .invite: InviteFlow.send(from: self)
        case .addServer: presentAddServer()
        case .moveHouse: navigationController?.pushViewController(MoveHouseViewController(api: api), animated: true)
        case .tailnetAccess: presentTailnetAccess()
        case .switchServer: presentSetup(.first)
        case .route(let url): use(url)
        default: break
        }
    }
}
