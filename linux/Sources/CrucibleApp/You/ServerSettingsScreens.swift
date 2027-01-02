import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// Server & Connection (`TVServerSettingsViewController`): the server card on the left; every known route with its
/// measured latency, Test Connection, the connection preferences, the servers of the library and the ways to add or change one on the right.
@MainActor
final class ServerConnectionScreen: SettingsScaffold {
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

    private let model = ServerConnectionModel()
    private let servers = ServerListModel()
    private let card = ContextPanel(content: .init(symbol: "server.rack", title: ""))

    init() {
        super.init(title: String(localized: "Server & Connection"))
        installContext(card)
        model.onChange = { [weak self] in self?.render() }
        servers.onChange = { [weak self] in self?.render() }
        servers.onRoster = { [weak self] in self?.rootView?.onReconnect?() }
        render()
    }

    override func screenDidAppear() {
        render()
        model.startIfNeeded()
        servers.start()
    }

    override func screenWillDisappear() {
        model.stop()
        servers.stop()
    }

    override func rowSelected(_ id: String) {
        switch id {
        case RowID.test:
            if !model.isTesting { model.runTest() }
            render()
        case RowID.preferLocal:
            flip(.preferLocalConnection)
        case RowID.allowRelay:
            flip(.allowRelayConnection)
        case RowID.inStep:
            servers.setInStep(servers.step?.isOn == false)
        case RowID.invite:
            invite()
        case RowID.addServer:
            rootView?.onAddServer?()
        case RowID.moveHouse:
            guard let api = rootView?.payload.api else { return }
            navigation?.push(MoveHouseScreen(api: api))
        case RowID.switchServer:
            rootView?.onSwitchServer?()
        default:
            if let joined = servers.rows.first(where: { RowID.joinedPrefix + $0.id == id }) { return joined.isGuest ? askAboutGuest(joined) : askToRemove(joined) }
            guard id.hasPrefix(RowID.routePrefix), let url = URL(string: String(id.dropFirst(RowID.routePrefix.count))) else { return }
            use(url)
        }
    }

    /// Copies the link to one of the viewer's servers, asking which where there are several.
    private func invite() {
        let invites = HouseInvite.offered()
        guard invites.count > 1, let window else { return invites.first.map(copyLink(to:)) ?? () }
        let choices = invites.map { invite in AlertView.Action(invite.name) { [weak self] in self?.copyLink(to: invite) } }
        AlertView(title: InviteCopy.which, message: nil, actions: choices + [AlertView.Action(String(localized: "Cancel"), role: .cancel)]).present(in: window)
    }

    /// Copies the link, after saying what whoever gets it will need when it does not work for everyone.
    private func copyLink(to invite: HouseInvite) {
        guard let window else { return }
        guard let note = InviteCopy.note(invite) else { return ShareLinks.copy(invite, in: window) }
        ShareLinks.offer(invite, title: InviteCopy.title, message: note, in: window)
    }

    /// A server that only took part in a move joins the others or leaves.
    private func askAboutGuest(_ row: ServerListModel.Row) {
        guard let window else { return }
        AlertView(title: row.name, message: row.detail, actions: [
            AlertView.Action(ServerListCopy.keep) { [weak self] in self?.servers.keep(row.id) },
            AlertView.Action(ServerListCopy.remove, role: .destructive) { [weak self] in self?.servers.leave(row.id) },
            AlertView.Action(String(localized: "Cancel"), role: .cancel),
        ]).present(in: window)
    }

    private func askToRemove(_ row: ServerListModel.Row) {
        guard let window else { return }
        AlertView(title: ServerListCopy.removeTitle(row.name), message: ServerListCopy.removeBody, actions: [
            AlertView.Action(ServerListCopy.remove, role: .destructive) { [weak self] in self?.servers.leave(row.id) },
            AlertView.Action(String(localized: "Cancel"), role: .cancel),
        ]).present(in: window)
    }

    /// Uses the route picked until the network changes; a route that does not answer as the server is refused with a word why.
    private func use(_ url: URL) {
        Task { [weak self] in
            guard let self else { return }
            if await self.model.use(url) {
                self.render()
                return
            }
            guard let window = self.window else { return }
            AlertView.notice(title: String(localized: "Couldn’t Use This Connection", comment: "Alert when a picked server connection does not answer"),
                             message: String(localized: "It didn’t answer as your server, so Crucible stays on the connection it uses now.",
                                             comment: "Alert when a picked server connection does not answer"),
                             in: window)
        }
    }

    private func flip(_ setting: PreferenceSetting) {
        setting.setOn(!setting.isOn)
        render()
    }

    private func render() {
        let summary = model.card
        let palette = Theme.current.palette
        let tone: Color
        switch summary.tone {
        case .ok: tone = palette.statusOK
        case .failure: tone = palette.destructive
        case .neutral: tone = palette.labelTertiary
        }
        card.content = .init(symbol: "server.rack", title: summary.name, subtitle: summary.subtitle, status: summary.status, statusColor: tone,
                             body: ServerConnectionModel.routesFooter)
        var items = model.routeRows.map { route in
            RowItem(id: RowID.routePrefix + route.url.absoluteString, title: route.kindTitle,
                    subtitle: route.isInUse ? String(localized: "In use · \(route.detail)") : route.detail, value: route.latencyText,
                    symbol: Symbol(route.kind.symbolName), accessory: route.isInUse ? .checkmark : .none)
        }
        items.append(RowItem(id: RowID.test, title: String(localized: "Test Connection"), value: model.isTesting ? String(localized: "Testing…") : nil,
                             symbol: "bolt.horizontal"))
        items.append(toggle(RowID.preferLocal, .preferLocalConnection, symbol: "wifi"))
        if ServerKind.anyHasRelay { items.append(toggle(RowID.allowRelay, .allowRelayConnection, symbol: "arrow.triangle.swap")) }
        let joined = servers.rows
        if joined.count > 1 {
            items += joined.map { RowItem(id: RowID.joinedPrefix + $0.id, title: $0.name, subtitle: $0.detail, symbol: "server.rack", isStatic: !$0.canLeave) }
        }
        if let step = servers.step {
            items.append(.onOff(id: RowID.inStep, title: InStepCopy.title, subtitle: step.isOn ? step.detail : InStepCopy.footer, isOn: step.isOn, symbol: Symbol(InStepCopy.symbol)))
        }
        if !HouseInvite.offered().isEmpty {
            items.append(RowItem(id: RowID.invite, title: InviteCopy.title, subtitle: InviteCopy.detail, symbol: Symbol(InviteCopy.symbol), accessory: .chevron))
        }
        items.append(RowItem(id: RowID.addServer, title: ServerListCopy.add, symbol: "plus", accessory: .chevron))
        if MoveHouseModel.isOffered {
            items.append(RowItem(id: RowID.moveHouse, title: MoveHouseCopy.title, subtitle: MoveHouseCopy.rowDetail, symbol: Symbol(MoveHouseCopy.symbol), accessory: .chevron))
        }
        items.append(RowItem(id: RowID.switchServer, title: String(localized: "Switch Server"), symbol: "arrow.left.arrow.right", accessory: .chevron))
        setRows(items)
    }

    private func toggle(_ id: String, _ setting: PreferenceSetting, symbol: Symbol) -> RowItem {
        RowItem(id: id, title: setting.title, value: setting.valueLabel, symbol: symbol)
    }
}

/// About Crucible (`TVAboutViewController`): the app's identity on the left; version, build, licence, source, the support
/// address and the open-source credits on the right.
@MainActor
final class AboutScreen: SettingsScaffold {
    private struct Credit {
        let name: String
        let license: String
        let url: URL
    }

    /// Core's credits and what the Linux client is built on.
    private static var credits: [Credit] {
        AppInfo.acknowledgements.map { Credit(name: $0.name, license: $0.license, url: $0.url) } + linuxCredits
    }

    private static let linuxCredits = [
        Credit(name: "mpv", license: "LGPL-2.1+", url: URL(string: "https://mpv.io")!),
        Credit(name: "libplacebo", license: "LGPL-2.1+", url: URL(string: "https://code.videolan.org/videolan/libplacebo")!),
        Credit(name: "FFmpeg", license: "LGPL-2.1+", url: URL(string: "https://ffmpeg.org")!),
        Credit(name: "Inter", license: "OFL-1.1", url: URL(string: "https://rsms.me/inter")!),
        Credit(name: "Lucide", license: "ISC", url: URL(string: "https://lucide.dev")!),
        Credit(name: "Pango", license: "LGPL-2.1+", url: URL(string: "https://gitlab.gnome.org/GNOME/pango")!),
        Credit(name: "librsvg", license: "LGPL-2.1+", url: URL(string: "https://gitlab.gnome.org/GNOME/librsvg")!),
        Credit(name: "libsecret", license: "LGPL-2.1+", url: URL(string: "https://gitlab.gnome.org/GNOME/libsecret")!),
        Credit(name: "libqrencode", license: "LGPL-2.1+", url: URL(string: "https://github.com/fukuchi/libqrencode")!),
        Credit(name: "swift-crypto", license: "Apache-2.0", url: URL(string: "https://github.com/apple/swift-crypto")!),
    ]

    private var updateObserver: UUID?

    init() {
        super.init(title: String(localized: "About Crucible"))
        let panel = ContextPanel(content: .init(symbol: "sparkles", title: "Crucible", subtitle: String(localized: "Version \(AppInfo.versionSummary)"),
                                                body: AppInfo.licenseSummary))
        panel.wellView = CrystalGlyphView()
        installContext(panel)
        updateObserver = SoftwareUpdate.shared.observe { [weak self] in self?.refreshRows() }
        refreshRows()
    }

    deinit {
        let observer = updateObserver
        Task { @MainActor in observer.map(SoftwareUpdate.shared.stopObserving) }
    }

    /// Software Update first, saying when a newer release is out, then the facts and the credits.
    private func refreshRows() {
        var items = [
            RowItem(id: "about.update", title: String(localized: "Software Update"),
                    value: SoftwareUpdate.shared.hasUpdate ? String(localized: "Update Available") : nil, symbol: "arrow.down.circle", accessory: .chevron),
            RowItem(id: "about.version", title: String(localized: "Version"), value: AppInfo.versionText, symbol: "info.circle"),
            RowItem(id: "about.build", title: String(localized: "Build", comment: "Build number of the app"), value: AppInfo.buildText, symbol: "hammer"),
            RowItem(id: "about.license", title: String(localized: "License"), value: AppInfo.licenseName, symbol: "doc.text"),
        ]
        if let source = AppInfo.sourceURL {
            items.append(RowItem(id: "about.source", title: String(localized: "Source Code"), subtitle: (source.host ?? "") + source.path,
                                 symbol: "chevron.left.forwardslash.chevron.right", accessory: .chevron))
        }
        if let issues = AppInfo.issuesURL {
            items.append(RowItem(id: "about.support", title: String(localized: "Support"), subtitle: (issues.host ?? "") + issues.path,
                                 symbol: "questionmark.bubble", accessory: .chevron))
        }
        for credit in Self.credits {
            items.append(RowItem(id: "about.credit.\(credit.name)", title: credit.name, subtitle: (credit.url.host ?? "") + credit.url.path,
                                 value: credit.license, symbol: "shippingbox"))
        }
        setRows(items)
    }

    override func rowSelected(_ id: String) {
        switch id {
        case "about.update": navigation?.push(SoftwareUpdateScreen())
        case "about.source": AppInfo.sourceURL.map(Browser.open)
        case "about.support": AppInfo.issuesURL.map(Browser.open)
        default:
            guard let credit = Self.credits.first(where: { "about.credit.\($0.name)" == id }) else { return }
            Browser.open(credit.url)
        }
    }
}
