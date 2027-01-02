import CrucibleCore
import CrucibleDesign
import UIKit

/// Server & Connection: the server card on the left, every known route with its measured latency,
/// the connection preferences, the servers of the library and the ways to add or change one on the right.
final class TVServerSettingsViewController: TVSettingsScaffold {
    private enum RowID {
        static let test = "server.test"
        static let preferLocal = "server.preferLocal"
        static let allowRelay = "server.allowRelay"
        static let inStep = "server.inStep"
        static let invite = "server.invite"
        static let addServer = "server.addServer"
        static let moveHouse = "server.moveHouse"
        static let switchServer = "server.switchServer"
        static let joinedPrefix = "server.joined."
        static let routePrefix = "server.route."
    }

    private let env: TVAppEnvironment
    private let model = ServerConnectionModel()
    private let servers = ServerListModel()
    private let card = TVServerCardView()

    init(env: TVAppEnvironment) {
        self.env = env
        super.init()
        title = String(localized: "Server & Connection")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        installContext(card)
        model.onChange = { [weak self] in self?.render() }
        servers.onChange = { [weak self] in self?.render() }
        servers.onRoster = { [env] in env.session.reconnect() }
        render()
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        render()
        model.startIfNeeded()
        servers.start()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isMovingFromParent {
            model.stop()
            servers.stop()
        }
    }

    override func rowDidSelect(_ id: String) {
        switch id {
        case RowID.test:
            if !model.isTesting { model.runTest() }
        case RowID.preferLocal:
            flip(.preferLocalConnection)
        case RowID.allowRelay:
            flip(.allowRelayConnection)
        case RowID.inStep:
            flipInStep()
        case RowID.invite:
            invite()
        case RowID.addServer:
            addServer()
        case RowID.moveHouse:
            TVNavigation.push(TVMoveHouseViewController(env: env), from: self)
        case RowID.switchServer:
            env.session.switchServer()
        default:
            if let joined = servers.rows.first(where: { RowID.joinedPrefix + $0.id == id }) { return joined.isGuest ? askAboutGuest(joined) : askToRemove(joined) }
            guard id.hasPrefix(RowID.routePrefix), let url = URL(string: String(id.dropFirst(RowID.routePrefix.count))) else { return }
            use(url)
        }
    }

    /// The code a phone scans to send the link of the server on, which is asked for where there are several.
    private func invite() {
        let invites = HouseInvite.offered()
        guard invites.count > 1 else { return invites.first.map(showCode(of:)) ?? () }
        let menu = UIAlertController(title: InviteCopy.which, message: nil, preferredStyle: .actionSheet)
        for invite in invites { menu.addAction(UIAlertAction(title: invite.name, style: .default) { [weak self] _ in self?.showCode(of: invite) }) }
        menu.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(menu, animated: true)
    }

    private func showCode(of invite: HouseInvite) {
        let words = [InviteCopy.scan, InviteCopy.note(invite)].compactMap(\.self).joined(separator: "\n\n")
        TVNavigation.push(TVShareViewController(heading: InviteCopy.title, name: invite.name, instruction: words, link: { invite.url }), from: self)
    }

    /// Several servers in one Home is part of Crucible Pro.
    private func addServer() {
        ProAccess.shared.requestUnlock(.severalServers) { [env] isUnlocked in
            if isUnlocked { env.session.addServer() }
        }
    }

    /// Keeping servers in step is part of Crucible Pro like having several of them is.
    private func flipInStep() {
        guard servers.step?.isOn == false else { return servers.setInStep(false) }
        ProAccess.shared.requestUnlock(.severalServers) { [weak self] isUnlocked in
            if isUnlocked { self?.servers.setInStep(true) }
        }
    }

    /// A server that only took part in a move joins the others, which is part of Crucible Pro like adding one is, or leaves.
    private func askAboutGuest(_ row: ServerListModel.Row) {
        let alert = UIAlertController(title: row.name, message: row.detail, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: ServerListCopy.keep, style: .default) { [weak self] _ in
            ProAccess.shared.requestUnlock(.severalServers) { isUnlocked in
                if isUnlocked { self?.servers.keep(row.id) }
            }
        })
        alert.addAction(UIAlertAction(title: ServerListCopy.remove, style: .destructive) { [weak self] _ in self?.servers.leave(row.id) })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(alert, animated: true)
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
                render()
                return
            }
            let alert = UIAlertController(
                title: String(localized: "Couldn\u{2019}t Use This Connection", comment: "Alert when a picked server connection does not answer"),
                message: String(localized: "It didn\u{2019}t answer as your server, so Crucible stays on the connection it uses now.", comment: "Alert when a picked server connection does not answer"),
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
            present(alert, animated: true)
        }
    }

    private func flip(_ setting: PreferenceSetting) {
        setting.setOn(!setting.isOn)
        render()
    }

    private func render() {
        card.configure(model.card)
        var rows = model.routeRows.map(routeRow)
        rows.append(TVRowItem(
            id: RowID.test,
            title: String(localized: "Test Connection"),
            value: model.isTesting ? String(localized: "Testing…") : nil,
            symbol: "bolt.horizontal"
        ))
        rows.append(toggleRow(RowID.preferLocal, .preferLocalConnection, symbol: "wifi"))
        if ServerKind.anyHasRelay { rows.append(toggleRow(RowID.allowRelay, .allowRelayConnection, symbol: "arrow.triangle.swap")) }
        let joined = servers.rows
        if joined.count > 1 {
            rows += joined.map { TVRowItem(id: RowID.joinedPrefix + $0.id, title: $0.name, subtitle: $0.detail, symbol: "server.rack", isStatic: !$0.canLeave) }
        }
        if let step = servers.step {
            rows.append(TVRowItem(
                id: RowID.inStep, title: InStepCopy.title, subtitle: step.isOn ? step.detail : InStepCopy.footer, value: step.isOn ? String(localized: "On") : String(localized: "Off"), symbol: InStepCopy.symbol
            ))
        }
        if !HouseInvite.offered().isEmpty {
            rows.append(TVRowItem(id: RowID.invite, title: InviteCopy.title, subtitle: InviteCopy.detail, symbol: InviteCopy.symbol, accessory: .chevron))
        }
        rows.append(TVRowItem(id: RowID.addServer, title: ServerListCopy.add, symbol: "plus", accessory: .chevron))
        if MoveHouseModel.isOffered {
            rows.append(TVRowItem(id: RowID.moveHouse, title: MoveHouseCopy.title, subtitle: MoveHouseCopy.rowDetail, symbol: MoveHouseCopy.symbol, accessory: .chevron))
        }
        rows.append(TVRowItem(id: RowID.switchServer, title: String(localized: "Switch Server"), symbol: "arrow.left.arrow.right", accessory: .chevron))
        setRows(rows)
    }

    private func routeRow(_ route: ServerConnectionModel.RouteRow) -> TVRowItem {
        TVRowItem(
            id: RowID.routePrefix + route.url.absoluteString,
            title: route.kindTitle,
            subtitle: route.isInUse ? String(localized: "In use · \(route.detail)") : route.detail,
            value: route.latencyText,
            symbol: route.kind.symbolName,
            accessory: route.isInUse ? .checkmark : .none
        )
    }

    private func toggleRow(_ id: String, _ setting: PreferenceSetting, symbol: String) -> TVRowItem {
        TVRowItem(id: id, title: setting.title, value: setting.valueLabel, symbol: symbol)
    }
}

/// The active server: its name, the Plex Media Server version and ownership, and a status line
/// with a dot coloured by the health of the active route.
final class TVServerCardView: TVReadOnlyPanel {
    private let iconWell = UIImageView(image: UIImage(systemName: "server.rack"))
    private let nameLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let statusDot = TVStatusDot(color: Theme.Color.labelTertiary)
    private let statusLabel = UILabel()
    private let footnoteLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ card: ServerConnectionModel.Card) {
        nameLabel.text = card.name
        subtitleLabel.text = card.subtitle
        statusLabel.text = card.status
        footnoteLabel.text = ServerConnectionModel.routesFooter
        statusDot.setColor(card.tone.color)
        accessibilityLabel = String(localized: "\(card.name), \(card.subtitle), \(card.status)")
    }

    private func build() {
        iconWell.contentMode = .center
        iconWell.tintColor = Theme.Color.accentText
        iconWell.backgroundColor = Theme.Color.accentTint
        iconWell.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 64, weight: .semibold)
        iconWell.layer.cornerRadius = Theme.Radius.l
        iconWell.layer.cornerCurve = .continuous
        iconWell.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconWell.widthAnchor.constraint(equalToConstant: 140),
            iconWell.heightAnchor.constraint(equalToConstant: 140),
        ])

        nameLabel.font = Theme.Font.title2
        nameLabel.textColor = Theme.Color.label
        nameLabel.numberOfLines = 2
        nameLabel.adjustsFontSizeToFitWidth = true
        nameLabel.minimumScaleFactor = 0.6
        subtitleLabel.font = Theme.Font.callout
        subtitleLabel.textColor = Theme.Color.labelSecondary
        subtitleLabel.numberOfLines = 2

        statusLabel.font = Theme.Font.callout
        statusLabel.textColor = Theme.Color.label
        statusLabel.numberOfLines = 0
        let statusRow = UIStackView(arrangedSubviews: [statusDot, statusLabel])
        statusRow.spacing = Theme.Space.xs
        statusRow.alignment = .center

        footnoteLabel.font = Theme.Font.caption1Regular
        footnoteLabel.textColor = Theme.Color.labelSecondary
        footnoteLabel.numberOfLines = 0

        let text = UIStackView(arrangedSubviews: [nameLabel, subtitleLabel, statusRow, footnoteLabel])
        text.axis = .vertical
        text.spacing = Theme.Space.xs
        text.setCustomSpacing(Theme.Space.s, after: subtitleLabel)
        text.setCustomSpacing(Theme.Space.m, after: statusRow)

        let root = UIStackView(arrangedSubviews: [iconWell, text])
        root.axis = .vertical
        root.spacing = Theme.Space.m
        root.alignment = .leading
        root.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: contentView.topAnchor),
            root.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
        accessibilityIdentifier = "server.card"
    }
}
