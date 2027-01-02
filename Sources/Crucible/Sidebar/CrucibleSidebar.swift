import CrucibleCore
import CrucibleDesign
import CrucibleStats
import MidgarBoardUI
import MidgarCore
import MidgarStage
import MidgarUI
import UIKit

/// What the phone's sidebar lists and where its rows go: `SidebarOutline` as MidgarUI's `MidgarSidebar` draws it, a
/// panel of glass a swipe to the right pulls over the first screen of any tab, from the screen's left edge or from
/// anywhere there that has nothing of its own to scroll that way, and that Home's sidebar button opens too. A screen
/// further into a tab keeps the swipe for going back, and a window the system gives a sidebar of its own, on an iPad or
/// a wide iPhone from iOS 27, has that one instead.
///
/// Crucible decides what it lists, where each row goes and what Pro unlocks; how it looks, moves and reads is
/// MidgarKit's, in Crucible's accent (`MidgarTheme.crucible`). The first time Home rests in front of a viewer who has
/// never opened it, the panel comes a little way out and goes back by itself, once, so the swipe is found untaught.
@MainActor
final class CrucibleSidebar: NSObject {
    private unowned let host: TabBarController
    private let home: UINavigationController
    private let libraries: [LibrarySection]
    private weak var sidebar: MidgarSidebar?
    private var outline = SidebarOutline(SidebarOutline.State())
    private var serverCard: ServerCard?
    private var serverAsked = Date.distantPast
    private var asking: Task<Void, Never>?
    private var stagePosters: [String] = []
    private var postersAsked = Date.distantPast
    private var findingPosters: Task<Void, Never>?
    private var proObserver: ProObservation?
    nonisolated(unsafe) private var companionObserver: (any NSObjectProtocol)?
    nonisolated(unsafe) private var plexObserver: UUID?
    nonisolated(unsafe) private var boardObserver: (any NSObjectProtocol)?

    init(host: TabBarController, home: UINavigationController, libraries: [LibrarySection]) {
        self.host = host
        self.home = home
        self.libraries = libraries
        super.init()
    }

    deinit {
        if let companionObserver { NotificationCenter.default.removeObserver(companionObserver) }
        if let boardObserver { NotificationCenter.default.removeObserver(boardObserver) }
        if let plexObserver { Task { @MainActor in PlexServerWatch.shared.removeObserver(plexObserver) } }
    }

    /// Where Crucible's own sidebar kept what it remembered, so nobody sees the first look twice or loses a fold.
    private static let foundKey = "phone.sidebarFound"
    private static let foldsKey = "phone.sidebarFoldedSections"

    static var configuration: MidgarSidebarConfiguration {
        MidgarSidebarConfiguration(
            foundKey: foundKey, foldsKey: foldsKey, purchaseName: String(localized: "Crucible Pro"),
            isStaged: { CrucibleSidebar.isStaged }, peekStay: peekStay
        )
    }

    /// Fills `sidebar` from now on, and reloads it when what its rows show changes: Pro coming or going, Crucible Server
    /// being paired or unpaired, the Plex server going away, coming back, working or waiting on an update, and the phone being laid on
    /// its side or stood up.
    func fill(_ sidebar: MidgarSidebar) {
        self.sidebar = sidebar
        sidebar.delegate = self
        proObserver = ProObservation { [weak sidebar] in sidebar?.reload() }
        companionObserver = NotificationCenter.default.addObserver(forName: .companionChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.serverCard = nil
                self?.serverAsked = .distantPast
                self?.sidebar?.reload()
            }
        }
        boardObserver = NotificationCenter.default.addObserver(forName: BugBoardDoor.didChange, object: nil, queue: .main) { [weak sidebar] _ in
            MainActor.assumeIsolated { sidebar?.reload() }
        }
        plexObserver = PlexServerWatch.shared.addObserver { [weak sidebar] _ in sidebar?.reload() }
        host.registerForTraitChanges([UITraitVerticalSizeClass.self]) { [weak sidebar] (_: TabBarController, _: UITraitCollection) in sidebar?.reload() }
    }

    /// A fresh install has not found the sidebar yet.
    static func forgetFirstLook() {
        UserDefaults.standard.removeObject(forKey: foundKey)
    }

    /// Home itself is in front, which is where the first look happens.
    private var homeIsInFront: Bool {
        host.currentNavigation === home && home.viewControllers.count == 1 && home.topViewController is HomeViewController
    }

    /// What Crucible Server's card shows: the paired server as it last answered, an invitation to set one up for the
    /// person who owns the Plex server and so has the computer to put it on, the demo's stand-in in the demo, and
    /// nothing for a guest.
    private var server: SidebarOutline.Server? {
        #if DEBUG
        if let staged = Self.stagedServer { return staged }
        #endif
        guard !DemoCrucibleServer.isShown else { return .paired(ServerCard(DemoCrucibleServer.shownOverview)) }
        guard let paired = CompanionStore.current() else { return ServerOwnership.allows(.crucibleServer) ? .invitation : nil }
        return .paired(serverCard ?? ServerCard(server: paired))
    }

    #if DEBUG
    /// Crucible Server's card as `CRUCIBLE_SIDEBAR_SERVER` stages it for a screenshot or a UI test, whatever is paired:
    /// `invite` for the invitation, `ready` for a server that answers with its model and `trouble` for one that does not.
    private static var stagedServer: SidebarOutline.Server? {
        switch ProcessInfo.processInfo.environment["CRUCIBLE_SIDEBAR_SERVER"] {
        case "invite": .invitation
        case "ready": .paired(ServerCard(name: "arch", health: .ready, status: CompanionCopy.ready(model: "Pennyroyal"), tallies: ["1,284 episodes matched", "37 recaps written"]))
        case "trouble": .paired(ServerCard(name: "arch", health: .trouble, status: ServerCardCopy.notAnswering))
        default: nil
        }
    }
    #endif

    /// Asks the paired server how it is, at most once a minute, and shows the answer on its card.
    private func askTheServer() {
        guard asking == nil, Date().timeIntervalSince(serverAsked) > 60, !DemoMode.shared.isActive, let client = PreviouslyOnRequest.client() else { return }
        serverAsked = Date()
        asking = Task { [weak self] in
            let overview = await CrucibleServerOverview.load(client)
            guard let self else { return }
            asking = nil
            guard CompanionStore.current()?.fingerprint == overview.server.fingerprint else { return }
            serverCard = ServerCard(overview)
            sidebar?.reload()
        }
    }

    /// How long the first look stays out. A UI test that watches it asks for longer with `CRUCIBLE_SIDEBAR_PEEK=<seconds>`,
    /// since it cannot look as fast as a person.
    private static var peekStay: TimeInterval? {
        #if DEBUG
        if let asked = ProcessInfo.processInfo.environment["CRUCIBLE_SIDEBAR_PEEK"].flatMap(TimeInterval.init), asked > 1 { return asked }
        #endif
        return nil
    }

    /// A debug walk drives the sidebar itself, and a UI test sees the first look only when it asks for it with
    /// `CRUCIBLE_SIDEBAR_PEEK`, so no other test has a panel moving over Home.
    nonisolated private static var isStaged: Bool {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if environment["CRUCIBLE_WALK"] != nil { return true }
        return environment["CRUCIBLE_UITEST"] == "1" && environment["CRUCIBLE_SIDEBAR_PEEK"] == nil
        #else
        false
        #endif
    }

    /// Crucible's mark at the foot of the list.
    private static let crystal: UIImage? = CrystalGlyphView.picture(side: 22, scale: 3).map { UIImage(cgImage: $0, scale: 3, orientation: .up) }
    private static let crystalArt = MidgarSidebarArt("crystal")
    private static let backdropPrefix = "backdrop\n"
    /// A row's own picture, such as a library's art.
    private static let artPrefix = "art\n"
    /// A title's poster on the Continue Watching shelf.
    private static let posterPrefix = "poster\n"
    /// The width a shelf's poster is fetched at: four across a phone's panel at three pixels a point, with room.
    private static let posterWidth = 240
}

extension CrucibleSidebar: MidgarSidebarDelegate {
    func sidebarContent(_ sidebar: MidgarSidebar) -> MidgarSidebarContent {
        let state = SidebarOutline.State(
            lead: host.homeScreen?.sidebarLead,
            continuing: host.homeScreen?.sidebarContinuing ?? [],
            libraries: libraries,
            showsLiveTV: LiveTVPreferences.showsDestination,
            showsRequests: SeerrAccount.shared.isConnected,
            plexServer: PlexServerCard(PlexServerWatch.shared.status),
            server: server,
            activeDownloads: DownloadManager.shared.items.filter { $0.state != .completed && $0.state != .failed }.count,
            newOnWatchlist: WatchlistReleases.shared.releases().count,
            hasShortcuts: !ProAccess.shared.showsLocks,
            offersResearch: !DemoCrucibleServer.isShown
        )
        outline = SidebarOutline(state)
        askTheServer()
        let connection = ServerBootstrap.connection()
        let server = [connection?.serverName ?? String(localized: "Media Server"), connection.map { HomeServerRoute.classify($0.serverURI).title }]
            .compactMap { $0 }.joined(separator: " · ")
        return MidgarSidebarContent(
            header: MidgarSidebarHeader(
                name: PlexAccountName.stored, subtitle: server,
                spokenLabel: String(localized: "Profile & Settings", comment: "Sidebar row that opens the You page")
            ),
            sections: withProStage(outline.sections.map(section)) + boardSection,
            footer: MidgarSidebarFooter(
                text: "Crucible \(AppInfo.versionSummary)", art: Self.crystalArt,
                spokenLabel: String(localized: "About Crucible"), spokenValue: AppInfo.versionSummary
            ),
            floor: ownedFloor
        )
    }

    func sidebarStandingItem(_ sidebar: MidgarSidebar) -> String? {
        host.placeInFront
    }

    /// The tab in front, when it is at its first screen and at rest: the only place the swipe is the sidebar's, since
    /// any screen after it gives the same swipe to going back.
    func sidebarFront(_ sidebar: MidgarSidebar) -> UIViewController? {
        guard let navigation = host.currentNavigation, navigation.viewControllers.count == 1, navigation.transitionCoordinator == nil else { return nil }
        return navigation.topViewController
    }

    func sidebar(_ sidebar: MidgarSidebar, didSelect item: MidgarSidebarItem) {
        if item.id == Self.proStageID {
            PaywallPresenter.showOffer(from: host, placement: .sidebar)
            return
        }
        guard !MidgarBugBoard.open(sidebarItem: item.id), let destination = outline.row(item.id)?.destination else { return }
        host.go(to: destination)
    }

    /// A shortcut that needs Pro: Pro is offered for the shortcuts, and whoever takes it lands where the row goes.
    func sidebar(_ sidebar: MidgarSidebar, didSelectLocked item: MidgarSidebarItem) {
        guard let destination = outline.row(item.id)?.destination else { return }
        host.goOnceUnlocked(destination)
    }

    /// The head of the sidebar opens You.
    func sidebarDidSelectHeader(_ sidebar: MidgarSidebar) {
        host.open(.you)
    }

    /// The foot of the sidebar opens About Crucible on top of the tab in front.
    func sidebarDidSelectFooter(_ sidebar: MidgarSidebar) {
        host.openAbout()
    }

    func sidebarYieldsToSystem(_ sidebar: MidgarSidebar) -> Bool {
        host.hasSystemSidebar
    }

    func sidebarDidOpen(_ sidebar: MidgarSidebar) {
        DemoTour.shared.record(.sidebar)
    }

    /// The first look waits for Home itself, loaded, with no finger on its list.
    func sidebarCanPeek(_ sidebar: MidgarSidebar) -> Bool {
        guard homeIsInFront, let home = host.homeScreen, !home.isShowingSkeleton, let list = home.collectionView else { return false }
        return !list.isTracking && !list.isDragging && !list.isDecelerating
    }

    func sidebar(_ sidebar: MidgarSidebar, imageFor art: MidgarSidebarArt) async -> UIImage? {
        if art == Self.crystalArt { return Self.crystal }
        if art == Self.stageCrystalArt { return Self.stageCrystal }
        if art.key.hasPrefix(Self.artPrefix) {
            return await ImageLoader.shared.loadIcon(path: String(art.key.dropFirst(Self.artPrefix.count)), width: 96)
        }
        if art.key.hasPrefix(Self.posterPrefix) {
            return await ImageLoader.shared.loadImage(path: String(art.key.dropFirst(Self.posterPrefix.count)), width: Self.posterWidth)
        }
        guard art.key.hasPrefix(Self.backdropPrefix) else { return nil }
        return await ImageLoader.shared.loadBackdrop(path: String(art.key.dropFirst(Self.backdropPrefix.count)), width: 480)
    }

    /// The colour that marks a row as the service it stands for.
    private static func tint(_ brand: SidebarOutline.Brand) -> MidgarColor {
        switch brand {
        case .plex: plex
        case .youtube: youtube
        case .live: live
        case .downloads: downloads
        case .trakt: trakt
        case .seerr: seerr
        }
    }

    private static let plex = MidgarColor(hex: 0xE5A00D)
    private static let youtube = MidgarColor(hex: 0xFF0000)
    private static let live = MidgarColor(hex: 0xE50914)
    private static let downloads = MidgarColor(hex: 0x30D158)
    private static let trakt = MidgarColor(hex: 0x6438D0)
    private static let seerr = MidgarColor(hex: 0x6366F1)

    /// The pages of You and Settings stand on tiles as Settings marks its rows, in the colours Settings gives the same
    /// things: the watchlist purple as its arrivals, Settings grey.
    private static let tiles: [String: (symbol: String, tint: MidgarColor)] = [
        YouShortcut.watchlist.identifier: ("bookmark.fill", MidgarColor(.systemPurple)),
        YouShortcut.history.identifier: ("clock.fill", MidgarColor(.systemBlue)),
        YouShortcut.statistics.identifier: ("chart.bar.fill", MidgarColor(.systemIndigo)),
        YouShortcut.playlists.identifier: ("list.bullet.rectangle.fill", MidgarColor(.systemPink)),
        SidebarOutline.Destination.settings.identifier: ("gearshape.fill", MidgarColor(.systemGray)),
    ]

    /// A section as the shared sidebar lists it; Continue Watching stands as a shelf of posters.
    private func section(_ section: SidebarOutline.Section) -> MidgarSidebarSection {
        let id = section.kind.rawValue
        let items = section.rows.map(item)
        guard section.kind == .continuing, let title = section.title else {
            return MidgarSidebarSection(id: id, title: section.title, items: items)
        }
        return MidgarSidebarSection(id: id, title: title, items: [.shelf(id, title: title, items: items)])
    }

    /// The row as the shared sidebar draws it: the title Home leads with as the lead card, Crucible Server as its card,
    /// everything else as a row, with a lock where it is a shortcut Pro adds.
    private func item(_ row: SidebarOutline.Row) -> MidgarSidebarItem {
        let id = row.destination.identifier
        let access: MidgarSidebarItem.Access = row.isLocked ? .locked(feature: "shortcuts") : .open
        switch (row.destination, outline.server) {
        case (.resume, _):
            guard let lead = outline.lead else { break }
            let card = MidgarSidebarLead(
                action: lead.action, title: lead.title, detail: lead.detail, progress: lead.progress,
                art: lead.artPath.map { MidgarSidebarArt(Self.backdropPrefix + $0) }, spokenLabel: lead.spokenLabel
            )
            return MidgarSidebarItem(id: id, kind: .lead(card), access: access)
        case (.serverSetup, _):
            let offer = MidgarSidebarOffer(
                symbol: "server.rack", title: ServerCardCopy.invitationTitle, body: ServerCardCopy.invitationBody,
                action: ServerCardCopy.invitationAction, spokenLabel: ServerCardCopy.setUp
            )
            return MidgarSidebarItem(id: id, kind: .offer(offer), access: access)
        case (.plexServer, _):
            guard let card = outline.plexServer else { break }
            let status = MidgarSidebarStatus(
                symbol: "server.rack", health: Self.health(card.health), title: card.title, status: card.status,
                isAlarming: card.isAlarming, tallies: card.tallies, spokenLabel: card.spokenLabel
            )
            return MidgarSidebarItem(id: id, kind: .status(status), access: access)
        case (.server, .paired(let card)):
            let status = MidgarSidebarStatus(
                symbol: "server.rack", health: Self.health(card.health), title: card.name.isEmpty ? CompanionCopy.title : card.name,
                status: card.status, isAlarming: card.health == .trouble, tallies: card.tallies, spokenLabel: card.spokenLabel
            )
            return MidgarSidebarItem(id: id, kind: .status(status), access: access)
        default:
            break
        }
        if case .play = row.destination {
            return .row(
                id, title: row.title, symbol: row.symbol, art: row.artPath.map { MidgarSidebarArt(Self.posterPrefix + $0, shape: .poster) },
                access: access, subtitle: row.subtitle
            )
        }
        if let tile = Self.tiles[id] {
            return .row(id, title: row.title, symbol: tile.symbol, badge: row.badge, access: access, tint: tile.tint, symbolStyle: .tile)
        }
        return .row(
            id, title: row.title, symbol: row.symbol, badge: row.badge, art: row.artPath.map { MidgarSidebarArt(Self.artPrefix + $0) },
            access: access, tint: row.brand.map(Self.tint), isLive: row.isLive
        )
    }

    /// Crucible Pro's light at the sidebar's floor, for someone who bought it in the App Store build.
    private var ownedFloor: MidgarHeroLook? {
        ProAccess.shared.isStoreBacked && ProAccess.shared.hasFullAccess ? PaywallStage.look : nil
    }

    /// The way to the bug board, last, in the builds that have one: a card that stays at the panel's foot, or on a phone on its side, where
    /// that card would cover a third of the list, a row that scrolls with the others.
    private var boardSection: [MidgarSidebarSection] {
        guard let door = BugBoardDoor.current else { return [] }
        let isLow = host.traitCollection.verticalSizeClass == .compact
        let item = isLow
            ? MidgarSidebarItem.row(
                MidgarBugBoard.sidebarID, title: door.title, symbol: "ladybug.fill", badge: door.status(), tint: MidgarColor(.systemRed), symbolStyle: .tile
            )
            : MidgarBugBoard.sidebarItem()
        return [MidgarSidebarSection(id: MidgarBugBoard.sidebarID, items: [item])]
    }

    /// The sections with Crucible Pro on the paywall's stage, which the sidebar fuses into its top, for a free install of
    /// the App Store build.
    private func withProStage(_ sections: [MidgarSidebarSection]) -> [MidgarSidebarSection] {
        guard ProAccess.shared.showsLocks else { return sections }
        findPosters()
        let stage = MidgarSidebarSection(id: Self.proStageID, items: [MidgarSidebarItem(id: Self.proStageID, kind: .premium(proStage))])
        var listed = sections
        let places = listed.firstIndex { $0.id == SidebarOutline.Section.Kind.places.rawValue }.map { $0 + 1 } ?? listed.endIndex
        listed.insert(stage, at: places)
        return listed
    }

    /// Crucible Pro as its sheet opens: the posters of the titles watched last fanned in the crucible's molten light, each
    /// naming one thing Pro adds as it comes to the front, or the crystal alone over what Pro unlocks before any is known.
    private var proStage: MidgarSidebarPremium {
        let features = ProFeature.listedHere()
        let cards = stagePosters.enumerated().map { index, path in
            MidgarSidebarPremium.Card(MidgarSidebarArt(Self.posterPrefix + path, shape: .poster), caption: features.isEmpty ? nil : features[index % features.count].title)
        }
        return MidgarSidebarPremium(
            name: String(localized: "Crucible Pro"), symbol: "flame.fill",
            title: ProPersonalDetails.headline(ProViewerFacts.live) ?? String(localized: "Go further with Crucible Pro"),
            body: DemoPhoneCopy.unlockProDetail, action: WelcomeCopy.seePro,
            look: PaywallStage.look, cards: cards.isEmpty ? [MidgarSidebarPremium.Card(Self.stageCrystalArt, isCutout: true)] : cards
        )
    }

    /// Reads the posters of the titles watched last, as the sheet's stage does, at most once a minute, and shows them on
    /// the stage when they differ from the ones it hangs.
    private func findPosters() {
        guard findingPosters == nil, Date().timeIntervalSince(postersAsked) > 60, let store = StatsManager.shared.store else { return }
        postersAsked = Date()
        findingPosters = Task { [weak self] in
            let paths = await store.lastWatchedPostersOrEmpty(limit: Self.stagePosterCount)
            guard let self else { return }
            findingPosters = nil
            guard paths != stagePosters else { return }
            stagePosters = paths
            sidebar?.reload()
        }
    }

    private static let proStageID = "crucible.pro"
    private static let stagePosterCount = 5
    /// The crystal that hangs alone on Crucible Pro's stage until a poster is known.
    private static let stageCrystalArt = MidgarSidebarArt("stage.crystal")
    private static let stageCrystal: UIImage? = CrystalGlyphView.picture().map { UIImage(cgImage: $0) }

    private static func health(_ health: ServerCard.Health) -> MidgarSidebarStatus.Health {
        switch health {
        case .asking: .asking
        case .ready: .good
        case .trouble: .trouble
        }
    }
}
