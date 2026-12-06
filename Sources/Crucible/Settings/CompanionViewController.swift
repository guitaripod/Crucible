import CrucibleCore
import CrucibleDesign
import CrucibleStatsUI
@preconcurrency import UIKit

/// Settings › Crucible Server: what it is and how to set it up, or once paired, the server at a glance: whether it
/// answers and with which model, its tallies as tiles, what it does for this device, Library Research, the devices paired
/// with it (the owner unpairs any of them), its details, and the way to unpair this device.
final class CompanionViewController: UICollectionViewController {
    private enum Section: Hashable {
        case setup, status, stats, features, devices, details, manage
    }

    private enum Row: Hashable {
        case status
        case stat(String)
        case feature(String)
        case device(String)
        case detail(String)
        case copyAddress
        case enterCode
        case copyCommand
        case howToInstall
        case unpair
    }

    private static let refreshEvery: Duration = .seconds(20)

    private var dataSource: UICollectionViewDiffableDataSource<Section, Row>!
    private var overview: CrucibleServerOverview?
    private var refreshing: Task<Void, Never>?

    init() {
        super.init(collectionViewLayout: UICollectionViewLayout())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    nonisolated(unsafe) private var changeObserver: (any NSObjectProtocol)?

    override func viewDidLoad() {
        super.viewDidLoad()
        title = CompanionCopy.title
        navigationItem.largeTitleDisplayMode = .never
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.accessibilityIdentifier = "settings.crucibleServer"
        collectionView.collectionViewLayout = makeLayout()
        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self] _ in self?.reload(force: true) }, for: .valueChanged)
        collectionView.refreshControl = refresh
        configureDataSource()
        changeObserver = NotificationCenter.default.addObserver(forName: .companionChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reload(force: true) }
        }
    }

    deinit {
        if let changeObserver { NotificationCenter.default.removeObserver(changeObserver) }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reload(force: false)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        refreshing?.cancel()
        refreshing = nil
    }

    // MARK: - Layout

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] index, environment in
            let section = self?.dataSource?.sectionIdentifier(for: index) ?? .setup
            guard section != .stats else { return Self.tileSection(environment) }
            var config = UICollectionLayoutListConfiguration.wellRows()
            config.headerMode = Self.header(for: section, paired: self?.isPaired ?? false) == nil ? .none : .supplementary
            config.footerMode = Self.footer(for: section, paired: self?.isPaired ?? false) == nil ? .none : .supplementary
            config.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in self?.swipeActions(at: indexPath) }
            let list = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
            Theme.centerReadable(list, environment)
            return list
        }
    }

    /// The tallies: two tiles a row on a phone, four where there is room, edge to edge with the rows around them.
    private static func tileSection(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let rows = NSCollectionLayoutSection.list(using: .wellRows(), layoutEnvironment: environment)
        Theme.centerReadable(rows, environment)
        let columns = Theme.Room(environment) == .compact ? 2 : 4
        let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1 / CGFloat(columns)), heightDimension: .estimated(96)))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(96)),
                                                       repeatingSubitem: item, count: columns)
        group.interItemSpacing = .fixed(10)
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = 10
        section.contentInsetsReference = rows.contentInsetsReference
        section.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: rows.contentInsets.leading, bottom: 8, trailing: rows.contentInsets.trailing)
        return section
    }

    private var isPaired: Bool { CompanionStore.current() != nil }

    private static func header(for section: Section, paired: Bool) -> String? {
        switch section {
        case .setup: CompanionCopy.pitch
        case .features: ServerOverviewCopy.features
        case .devices: ServerOverviewCopy.devices
        case .details: ServerOverviewCopy.details
        case .status, .stats, .manage: nil
        }
    }

    private static func footer(for section: Section, paired: Bool) -> String? {
        switch section {
        case .setup: CompanionCopy.steps
        case .manage: CompanionCopy.addAppleTV
        default: nil
        }
    }

    // MARK: - Cells

    private func configureDataSource() {
        let row = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { [weak self] cell, _, row in
            guard let self else { return }
            cell.contentConfiguration = content(for: row)
            cell.accessories = accessories(for: row)
            cell.applyThemedBackground(cornerRadius: Theme.Radius.s)
            cell.accessibilityIdentifier = "settings.crucibleServer.\(Self.name(of: row))"
        }
        let tile = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            guard let stat = self?.overview?.stats.first(where: { $0.id == id }) else { return }
            let view = StatTileView()
            view.configure(.init(title: stat.label, value: stat.formattedValue, systemImage: stat.symbol, caption: nil))
            Self.host(view, in: cell)
            cell.accessibilityIdentifier = "settings.crucibleServer.stat.\(id)"
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            if case .stat(let id) = item { return collectionView.dequeueConfiguredReusableCell(using: tile, for: indexPath, item: id) }
            return collectionView.dequeueConfiguredReusableCell(using: row, for: indexPath, item: item)
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] cell, _, indexPath in
            guard let self, let section = dataSource.sectionIdentifier(for: indexPath.section) else { return }
            var content = UIListContentConfiguration.groupedHeader().textSized()
            content.text = Self.header(for: section, paired: isPaired)
            if section == .setup {
                content.textProperties.font = Theme.Font.subheadline
                content.textProperties.transform = .none
            } else {
                content.textProperties.font = Theme.Font.footnoteSemibold
                content.textProperties.transform = .uppercase
            }
            content.textProperties.color = Theme.Color.labelSecondary
            cell.contentConfiguration = content
        }
        let footer = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionFooter) { [weak self] cell, _, indexPath in
            guard let self, let section = dataSource.sectionIdentifier(for: indexPath.section) else { return }
            var content = UIListContentConfiguration.groupedFooter().textSized()
            content.text = Self.footer(for: section, paired: isPaired)
            content.textProperties.font = Theme.Font.caption1Regular
            content.textProperties.color = Theme.Color.labelSecondary
            cell.contentConfiguration = content
        }
        dataSource.supplementaryViewProvider = { collectionView, kind, indexPath in
            kind == UICollectionView.elementKindSectionHeader
                ? collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
                : collectionView.dequeueConfiguredReusableSupplementary(using: footer, for: indexPath)
        }
    }

    private static func host(_ view: UIView, in cell: UICollectionViewCell) {
        cell.contentView.subviews.forEach { $0.removeFromSuperview() }
        view.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: cell.contentView.topAnchor),
            view.leadingAnchor.constraint(equalTo: cell.contentView.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: cell.contentView.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor),
        ])
    }

    private static func name(of row: Row) -> String {
        switch row {
        case .stat(let id): "stat.\(id)"
        case .feature(let id): "feature.\(id)"
        case .device(let id): "device.\(id)"
        case .detail(let id): "detail.\(id)"
        default: "\(row)"
        }
    }

    private func content(for row: Row) -> IconRowContentConfiguration {
        switch row {
        case .status:
            let server = CompanionStore.current()
            var content = IconRowContentConfiguration(symbol: "server.rack", title: overview?.hello?.name ?? server?.name ?? CompanionCopy.notSetUp,
                                                      subtitle: overview?.status ?? CompanionCopy.checking)
            content.symbolColor = statusColor
            return content
        case .feature(let id):
            guard let feature = overview?.features.first(where: { $0.id == id }) else { return IconRowContentConfiguration(symbol: "circle", title: "") }
            let opens = id == Self.researchFeature
            var content = IconRowContentConfiguration(symbol: feature.symbol, title: feature.title,
                                                      subtitle: opens ? overview?.sportsSummary ?? ProFeature.sportsResearch.summary : nil,
                                                      value: feature.isOn ? ServerOverviewCopy.on : ServerOverviewCopy.off, isActionable: opens)
            content.symbolColor = feature.isOn ? Theme.Color.statusOK : Theme.Color.labelTertiary
            return content
        case .device(let id):
            guard let overview, let device = overview.devices.first(where: { $0.id == id }) else { return IconRowContentConfiguration(symbol: "circle", title: "") }
            return IconRowContentConfiguration(symbol: device.symbol, title: device.name, subtitle: overview.deviceDetail(device),
                                               isActionable: removable(device))
        case .detail(let id):
            guard let detail = overview?.details().first(where: { $0.id == id }) else { return IconRowContentConfiguration(symbol: "circle", title: "") }
            return IconRowContentConfiguration(symbol: detail.symbol, title: detail.label, subtitle: detail.value)
        case .copyAddress:
            return IconRowContentConfiguration(symbol: "doc.on.doc", title: ServerOverviewCopy.copyAddress, subtitle: overview?.hello?.addresses?.first, isActionable: true)
        case .enterCode:
            return IconRowContentConfiguration(symbol: "keyboard", title: CompanionCopy.enterCode, isActionable: true)
        case .copyCommand:
            return IconRowContentConfiguration(symbol: "terminal", title: CompanionCopy.copyInstallCommand, subtitle: CompanionCopy.installCommand, isActionable: true)
        case .howToInstall:
            return IconRowContentConfiguration(symbol: "safari", title: CompanionCopy.howToInstall, isActionable: true)
        case .unpair:
            var content = IconRowContentConfiguration(symbol: "xmark.circle", title: CompanionCopy.unpair, isActionable: true)
            content.symbolColor = Theme.Color.destructive
            return content
        case .stat:
            return IconRowContentConfiguration(symbol: "circle", title: "")
        }
    }

    private func accessories(for row: Row) -> [UICellAccessory] {
        switch row {
        case .enterCode, .howToInstall, .feature(Self.researchFeature): [.disclosureIndicator()]
        case .copyCommand, .copyAddress: [.customView(configuration: .init(customView: UIImageView(image: UIImage(systemName: "doc.on.doc")), placement: .trailing()))]
        default: []
        }
    }

    /// Green while the server answers with its model, red when it or the model does not, grey while it is being asked.
    private var statusColor: UIColor {
        guard let overview else { return Theme.Color.labelTertiary }
        guard overview.answers else { return Theme.Color.destructive }
        return overview.brain?.model == nil || overview.brain?.reachable == true ? Theme.Color.statusOK : Theme.Color.destructive
    }

    /// The feature row that opens Library Research.
    private static let researchFeature = "sports"

    private func removable(_ device: CompanionDevice) -> Bool {
        guard let overview else { return false }
        return device.id != overview.thisDevice && overview.canRemove(device)
    }

    // MARK: - Snapshot

    private func applySnapshot() {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Row>()
        if !isPaired {
            snapshot.appendSections([.setup])
            snapshot.appendItems([.enterCode, .copyCommand, .howToInstall], toSection: .setup)
        } else {
            snapshot.appendSections([.status])
            snapshot.appendItems([.status], toSection: .status)
            if let overview {
                if !overview.stats.isEmpty {
                    snapshot.appendSections([.stats])
                    snapshot.appendItems(overview.stats.map { .stat($0.id) }, toSection: .stats)
                }
                if !overview.features.isEmpty {
                    snapshot.appendSections([.features])
                    snapshot.appendItems(overview.features.map { .feature($0.id) }, toSection: .features)
                }
            }
            if let overview, !overview.devices.isEmpty {
                snapshot.appendSections([.devices])
                snapshot.appendItems(overview.sortedDevices.map { .device($0.id) }, toSection: .devices)
            }
            if let overview {
                let details = overview.details()
                if !details.isEmpty {
                    snapshot.appendSections([.details])
                    snapshot.appendItems(details.map { .detail($0.id) }, toSection: .details)
                }
            }
            snapshot.appendSections([.manage])
            snapshot.appendItems((overview?.hello?.addresses?.isEmpty == false ? [.copyAddress] : []) + [.unpair], toSection: .manage)
        }
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    /// Asks the server for its overview now and every little while the screen shows; a pairing that went away shows the
    /// setup again.
    private func reload(force: Bool) {
        guard let server = CompanionStore.current() else {
            overview = nil
            refreshing?.cancel()
            refreshing = nil
            applySnapshot()
            collectionView.refreshControl?.endRefreshing()
            return
        }
        if overview?.server.fingerprint != server.fingerprint { overview = nil }
        applySnapshot()
        guard force || refreshing == nil else { return }
        refreshing?.cancel()
        let client = CompanionClient(server: server, plexToken: ServerBootstrap.connection()?.authToken ?? "")
        refreshing = Task { [weak self] in
            while !Task.isCancelled {
                let answer = await CrucibleServerOverview.load(client)
                guard !Task.isCancelled, let self else { return }
                overview = answer
                applySnapshot()
                collectionView.refreshControl?.endRefreshing()
                try? await Task.sleep(for: Self.refreshEvery)
            }
        }
    }

    // MARK: - Actions

    override func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .feature(Self.researchFeature): true
        case .status, .stat, .feature, .detail, nil: false
        case .device(let id): overview?.devices.first { $0.id == id }.map(removable) ?? false
        default: true
        }
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch dataSource.itemIdentifier(for: indexPath) {
        case .enterCode: askForCode()
        case .copyCommand: copyInstallCommand()
        case .howToInstall: UIApplication.shared.open(CompanionCopy.installURL)
        case .unpair: confirmUnpair()
        case .feature(Self.researchFeature): openSports()
        case .copyAddress: copyAddress()
        case .device(let id):
            guard let device = overview?.devices.first(where: { $0.id == id }), removable(device),
                  let cell = collectionView.cellForItem(at: indexPath) else { return }
            confirmRemove(device, from: cell)
        default: break
        }
    }

    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, case .detail(let id)? = dataSource.itemIdentifier(for: indexPath),
              let detail = overview?.details().first(where: { $0.id == id }) else { return nil }
        return UIContextMenuConfiguration(actionProvider: { _ in
            UIMenu(children: [UIAction(title: String(localized: "Copy"), image: UIImage(systemName: "doc.on.doc")) { _ in
                UIPasteboard.general.string = id == "fingerprint" ? self.overview?.hello?.fingerprint : detail.value
                Haptics.light()
            }])
        })
    }

    private func swipeActions(at indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard case .device(let id)? = dataSource.itemIdentifier(for: indexPath),
              let device = overview?.devices.first(where: { $0.id == id }), removable(device) else { return nil }
        let unpair = UIContextualAction(style: .destructive, title: ServerOverviewCopy.unpairDevice) { [weak self] _, _, done in
            self?.remove(device)
            done(true)
        }
        unpair.image = UIImage(systemName: "xmark.circle")
        return UISwipeActionsConfiguration(actions: [unpair])
    }

    private func confirmRemove(_ device: CompanionDevice, from cell: UIView) {
        let sheet = UIAlertController(title: ServerOverviewCopy.unpairQuestion(device.name), message: ServerOverviewCopy.unpairOtherMessage(device.name),
                                      preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: ServerOverviewCopy.unpairDevice, style: .destructive) { [weak self] _ in self?.remove(device) })
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        sheet.popoverPresentationController?.sourceView = cell
        sheet.popoverPresentationController?.sourceRect = cell.bounds
        present(sheet, animated: true)
    }

    /// Unpairs another device on the server, then drops its row.
    private func remove(_ device: CompanionDevice) {
        guard let server = CompanionStore.current() else { return }
        let client = CompanionClient(server: server, plexToken: ServerBootstrap.connection()?.authToken ?? "")
        Task { [weak self] in
            do throws(CompanionError) {
                try await client.removeDevice(id: device.id)
                Haptics.success()
                self?.overview?.devices.removeAll { $0.id == device.id }
                self?.applySnapshot()
            } catch {
                Haptics.error()
                guard let self else { return }
                CompanionPairingFlow.show(error.message, from: self)
            }
        }
    }

    private func copyAddress() {
        guard let address = overview?.hello?.addresses?.first else { return }
        UIPasteboard.general.string = address
        Haptics.light()
    }

    /// Puts the install command on the clipboard, which Universal Clipboard carries to a Mac nearby.
    private func copyInstallCommand() {
        UIPasteboard.general.string = CompanionCopy.installCommand
        Haptics.light()
        let alert = UIAlertController(title: nil, message: CompanionCopy.installCommandCopied, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, animated: true)
    }

    private func openSports() {
        guard let client = PreviouslyOnRequest.client() else { return }
        navigationController?.pushViewController(SportsResearchViewController(source: client), animated: true)
    }

    private func askForCode() {
        let alert = UIAlertController(title: CompanionCopy.enterCode, message: CompanionCopy.steps, preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = CompanionCopy.codePlaceholder
            field.autocapitalizationType = .allCharacters
            field.autocorrectionType = .no
            field.accessibilityIdentifier = "settings.crucibleServer.code"
        }
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: CompanionCopy.pair, style: .default) { [weak self, weak alert] _ in
            guard let self, let code = alert?.textFields?.first?.text else { return }
            guard let invite = PreviouslyOnRequest.invite(code: code) else {
                CompanionPairingFlow.show(CompanionError.codeRefused.message, from: self)
                return
            }
            CompanionPairingFlow.pair(invite, from: self) { [weak self] in self?.reload(force: true) }
        })
        present(alert, animated: true)
    }

    private func confirmUnpair() {
        let alert = UIAlertController(title: CompanionCopy.unpair, message: CompanionCopy.unpairMessage, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: CompanionCopy.unpair, style: .destructive) { [weak self] _ in
            CompanionStore.forget()
            CompanionAdvertiser.shared.refresh()
            Haptics.success()
            self?.reload(force: true)
        })
        present(alert, animated: true)
    }
}

/// Pairing with Crucible Server from wherever an invite arrives: a scanned code that opened Crucible, or a typed one.
@MainActor
enum CompanionPairingFlow {
    /// Asks before pairing from a link, since a link can come from anywhere.
    static func confirm(_ invite: CompanionInvite, from host: UIViewController, completion: @escaping @MainActor () -> Void = {}) {
        let alert = UIAlertController(title: CompanionCopy.pairQuestion(invite.name), message: CompanionCopy.pitch, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: CompanionCopy.pair, style: .default) { _ in pair(invite, from: host, completion: completion) })
        host.present(alert, animated: true)
    }

    static func pair(_ invite: CompanionInvite, from host: UIViewController, completion: @escaping @MainActor () -> Void) {
        let progress = UIAlertController(title: CompanionCopy.pairing, message: nil, preferredStyle: .alert)
        host.present(progress, animated: true)
        Task { @MainActor in
            let message: String
            do throws(CompanionError) {
                let server = try await PreviouslyOnRequest.pair(invite, deviceName: UIDevice.current.name, platform: UIDevice.current.userInterfaceIdiom == .pad ? "ipados" : "ios") // duo-audit:ignore the platform Crucible Server lists, not layout
                Haptics.success()
                message = CompanionCopy.paired(server.name)
            } catch {
                Haptics.error()
                message = error.message
            }
            CompanionAdvertiser.shared.refresh()
            progress.dismiss(animated: true) {
                show(message, from: host)
                completion()
            }
        }
    }

    /// Hands the server the secret an Apple TV shows as a QR code, after asking, so that Apple TV can finish pairing.
    static func confirmAdd(_ device: CompanionDeviceInvite, from host: UIViewController) {
        guard let client = PreviouslyOnRequest.client() else {
            show(CompanionCopy.pairThisIPhoneFirst, from: host)
            return
        }
        guard !device.isExpired() else {
            show(CompanionCopy.tvCodeExpired, from: host)
            return
        }
        let alert = UIAlertController(title: CompanionCopy.addQuestion(device: device.name, server: client.server.name), message: CompanionCopy.addWarning, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: CompanionCopy.allow, style: .default) { _ in
            guard !device.isExpired() else {
                show(CompanionCopy.tvCodeExpired, from: host)
                return
            }
            Task { @MainActor in
                do throws(CompanionError) {
                    try await client.addDevice(secret: device.secret)
                    Haptics.success()
                    show(CompanionCopy.added(device.name), from: host)
                } catch {
                    Haptics.error()
                    show(error.message, from: host)
                }
            }
        })
        host.present(alert, animated: true)
    }

    static func show(_ message: String, from host: UIViewController) {
        let alert = UIAlertController(title: CompanionCopy.title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        host.present(alert, animated: true)
    }
}
