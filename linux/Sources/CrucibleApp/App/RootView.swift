import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln
import MidgarCore

/// The main UI: one navigation stack per destination, reached in the Steam Deck layout from the floating glass tab bar as
/// on the Apple TV, and in the Desktop layout from a sidebar down either side edge with Back and Forward at its head,
/// every library listed (no More), and Settings and the app's menu at its foot (Settings › Appearance moves it to the
/// trailing edge; Ctrl+B narrows it to a rail of symbols, as does a narrow window). Escape pops the current stack and, at
/// its root, moves focus to the tab bar or the sidebar; Ctrl with a number picks a destination in the order they show, with
/// Ctrl+0 for a tenth.
@MainActor
final class RootView: View, WindowRestoration.Restorable {
    let payload: LaunchPayload
    var onSignOut: (() -> Void)?
    /// Leaves the demo (You's Leave the Demo, the tour).
    var onLeaveDemo: (() -> Void)?
    var onSwitchServer: (() -> Void)?
    var onAddServer: (() -> Void)?
    /// Connects again from the saved server (after Add Server by Address).
    var onReconnect: (() -> Void)?
    /// Quit Crucible from the app's menu.
    var onQuit: (() -> Void)?
    /// Opens a new window (Ctrl+N), on a title's link when one is given (Open in New Window, a middle click).
    var onNewWindow: ((URL?) -> Void)?
    /// Plays what the viewer stopped last, as the launcher's Resume does.
    var onContinueWatching: (() -> Void)?
    /// Closes this window (Ctrl+W).
    var onCloseWindow: (() -> Void)?

    let tabBar = TabBarView()
    let sidebar = SidebarView()
    private var stacks: [String: NavigationView] = [:]
    private(set) var current: NavigationView?
    private var currentID = "home"
    private let libraryLayout: LibraryTabLayout
    private var notificationObservers: [NSObjectProtocol] = []
    private var plexObserver: UUID?

    init(payload: LaunchPayload) {
        self.payload = payload
        libraryLayout = LibraryTabLayout(directories: payload.sections.Directory ?? [])
        super.init()
        var tabs: [TabBarView.Tab] = [.init(id: "home", title: String(localized: "Home"), symbol: "house")]
        tabs.append(.init(id: Self.discoverID, title: String(localized: "Discover", comment: "Discover destination in the Linux tab bar"),
                          symbol: "sparkles"))
        for directory in libraryLayout.tabs {
            guard let key = directory.key, let title = directory.title else { continue }
            tabs.append(.init(id: "library-\(key)", title: title, symbol: directory.type == "show" ? "tv" : "film"))
        }
        if libraryLayout.hasMore {
            tabs.append(.init(id: "more", title: String(localized: "More", comment: "Tab bar title"), symbol: "ellipsis"))
        }
        if Self.showsLiveTV { tabs.append(.init(id: Self.liveID, title: LiveTVCopy.title, symbol: "antenna.radiowaves.left.and.right")) }
        if Self.showsWeb { tabs.append(.init(id: Self.webID, title: WebCopy.destination, symbol: "play.rectangle")) }
        tabs.append(.init(id: "search", title: String(localized: "Search"), symbol: "magnifyingglass"))
        tabs.append(.init(id: "you", title: String(localized: "You"), symbol: "person.crop.circle"))
        tabBar.tabs = tabs
        tabBar.onSelect = { [weak self] tab in self?.select(tab.id) }
        tabBar.menuTitle = AppCommandCopy.menu
        tabBar.onMenu = { [weak self] anchor in self?.presentCommandMenu(anchor: anchor) }
        addSubview(tabBar)
        installSidebar()
        select("home")
        watchNotifications()
    }

    isolated deinit {
        for observer in notificationObservers { NotificationCenter.default.removeObserver(observer) }
        if let plexObserver { PlexServerWatch.shared.removeObserver(plexObserver) }
    }

    /// Keeps the YouTube destination's badge on the tab bar and the sidebar in step with the inbox, and checks the feeds
    /// while the app runs so it is current without opening the page.
    private func watchNotifications() {
        for name in [WebLibrary.didChange, WebService.notificationsDidChange] {
            notificationObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateWebBadge() }
            })
        }
        guard Self.showsWeb else { return }
        WebService.shared.startNotificationMonitoring()
        WebService.shared.accountHistory.resume()
        Task {
            await WebService.shared.refreshNotificationsIfStale(maxAge: 5 * 60)
            await WebService.shared.syncAccountHistory(force: true)
        }
        updateWebBadge()
    }

    private func updateWebBadge() {
        guard Self.showsWeb else {
            tabBar.setBadge(nil, for: Self.webID)
            sidebar.setBadge(nil, for: WebDestination.notifications.id)
            return
        }
        let unread = WebService.shared.notificationUnreadCount
        tabBar.setBadge(unread, for: Self.webID)
        sidebar.setBadge(unread, for: WebDestination.notifications.id)
    }

    /// The YouTube destination's name among the tabs.
    static let webID = "web"

    /// The Discover destination's name among the tabs.
    static let discoverID = "discover"
    static let requestsID = SidebarOutline.Destination.requests.identifier

    /// Live TV's name among the tabs.
    static let liveID = "livetv"

    /// Whether Live TV is listed: the viewer kept it.
    static var showsLiveTV: Bool { LiveTVPreferences.showsDestination }

    /// Whether the YouTube destination is listed: the viewer kept it, and this is not the demo, whose library is its own
    /// fiction.
    static var showsWeb: Bool { WebSettings.showsDestination && !DemoMode.shared.isActive }

    /// Whether the Desktop layout's sidebar stands in for the tab bar.
    var usesSidebar: Bool { Theme.current.density == .desk }

    /// Every library, the tab bar's and More's, each its own destination in the sidebar.
    private var allLibraries: [PlexDirectory] { libraryLayout.tabs + libraryLayout.overflow }

    /// The destinations in the order the layout shows them, which Ctrl with a number follows: the tab bar's, or the
    /// sidebar's (Home, Search, the libraries, You) without the places that hang under a destination.
    var destinations: [TabBarView.Tab] {
        guard usesSidebar else { return tabBar.tabs }
        return sidebar.sections.flatMap(\.items).filter { $0.level == 0 }.map { TabBarView.Tab(id: $0.id, title: $0.title, symbol: $0.symbol) }
    }

    /// Every destination, the places under a destination included, which the shoulder buttons step through and a window
    /// is restored to.
    private var allDestinations: [TabBarView.Tab] {
        guard usesSidebar else { return tabBar.tabs }
        return sidebar.sections.flatMap(\.items).map { TabBarView.Tab(id: $0.id, title: $0.title, symbol: $0.symbol) }
    }

    /// The sidebar's destinations by section: Home and Search, the libraries, Live TV, YouTube with its places, You with
    /// its pages, the Plex server with how it is, and the paired Crucible Server with Library Research.
    private func sidebarSections() -> [SidebarView.Section] {
        var libraries: [SidebarView.Item] = []
        for directory in allLibraries {
            guard let key = directory.key, let title = directory.title else { continue }
            libraries.append(.init(id: "library-\(key)", title: title, symbol: directory.type == "show" ? "tv" : "film",
                                   art: directory.iconPath.map { .path($0, .icon) }, tint: Brand.plex))
        }
        let top: [SidebarView.Item] = [
            .init(id: "home", title: String(localized: "Home"), symbol: "house"),
            .init(id: Self.discoverID, title: String(localized: "Discover", comment: "Discover destination in the Linux sidebar"),
                  symbol: "sparkles", tint: Brand.trakt),
            .init(id: "search", title: String(localized: "Search"), symbol: "magnifyingglass"),
        ]
        var places = top
        if SeerrAccount.shared.isConnected {
            places.append(.init(id: Self.requestsID, title: SeerrCopy.requests, symbol: "tray.full", tint: Brand.seerr))
        }
        var sections = [SidebarView.Section(items: places)]
        if !libraries.isEmpty { sections.append(.init(title: String(localized: "Libraries"), items: libraries)) }
        if Self.showsLiveTV {
            sections.append(.init(title: LiveTVCopy.title, items: [.init(id: Self.liveID, title: LiveTVCopy.guide, symbol: "antenna.radiowaves.left.and.right", tint: Brand.live)]))
        }
        if Self.showsWeb {
            let places = WebDestination.allCases.map { SidebarView.Item(id: $0.id, title: $0.title, symbol: $0.symbol, level: 1) }
            sections.append(.init(title: String(localized: "Web", comment: "Sidebar section holding video from the web"),
                                  items: [.init(id: Self.webID, title: WebCopy.destination, symbol: "play.rectangle", tint: Brand.youtube)] + places))
        }
        sections.append(.init(title: PlexServerCopy.section, items: [
            .init(id: Self.plexServerID, title: PlexServerCard(PlexServerWatch.shared.status).title, symbol: "server.rack", tint: Brand.plex),
        ], id: Self.plexServerID))
        sections.append(.init(title: String(localized: "You"), items: [.init(id: "you", title: String(localized: "Profile & Settings", comment: "Sidebar row that opens the You page"), symbol: "person.crop.circle")]
            + YouShortcut.allCases.map { .init(id: $0.identifier, title: $0.title, symbol: Symbol($0.symbol), level: 1) }, id: "you"))
        if let server = CompanionStore.current() {
            sections.append(.init(title: CompanionCopy.title, items: [
                .init(id: Self.serverID, title: server.name, symbol: "server.rack"),
                .init(id: Self.serverSportsID, title: SportsCopy.title, symbol: "sportscourt", level: 1),
            ], id: "crucibleServer"))
        }
        return sections
    }

    private func installSidebar() {
        applySidebarSections()
        sidebar.collapsedSections = Set(UserDefaults.standard.stringArray(forKey: Self.sidebarFoldedKey) ?? [])
        sidebar.onCollapseChange = { folded in UserDefaults.standard.set(folded.sorted(), forKey: Self.sidebarFoldedKey) }
        notificationObservers.append(NotificationCenter.default.addObserver(forName: .companionChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applySidebarSections() }
        })
        _ = SeerrAccount.shared.observe { [weak self] in self?.applySidebarSections() }
        plexObserver = PlexServerWatch.shared.addObserver { [weak self] _ in self?.showPlexServer() }
        installSidebarFooter()
        showPlexServer()
    }

    /// Lists the sections again (a pairing came or went), numbering the destinations Ctrl with a number opens.
    private func applySidebarSections() {
        let sections = sidebarSections()
        var numbered = 0
        sidebar.sections = sections.map { section in
            var section = section
            section.items = section.items.map { item in
                var item = item
                guard item.level == 0 else { return item }
                numbered += 1
                var keys = numbered <= 9 ? [KeyName.chord(KeyName.ctrl, "\(numbered)")]
                    : (numbered == 10 ? [KeyName.chord(KeyName.ctrl, "0")] : [])
                if item.id == "search" { keys.append(KeyName.chord(KeyName.ctrl, "F")) }
                item.shortcut = keys.isEmpty ? nil : keys.joined(separator: ", ")
                return item
            }
            return section
        }
        updateSidebar()
    }

    private func installSidebarFooter() {
        showSidebarFooter()
        notificationObservers.append(NotificationCenter.default.addObserver(forName: Preferences.eyeComfortChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.showSidebarFooter() }
        })
        sidebar.isCollapsed = UserDefaults.standard.bool(forKey: Self.sidebarCollapsedKey)
        sidebar.onSelect = { [weak self] item, rect in
            guard let self else { return }
            switch item.id {
            case Self.eyeComfortID: EyeComfort.press()
            case "settings": self.openSettings()
            case "menu": self.presentCommandMenu(anchor: rect)
            default:
                if item.id == self.currentID, let stack = self.current, stack.screens.count > 1 { stack.popToRoot() } else { self.select(item.id) }
            }
        }
        sidebar.onBack = { [weak self] in _ = self?.handleBack() }
        sidebar.onForward = { [weak self] in _ = self?.handleForward() }
        addSubview(sidebar)
    }

    private static let eyeComfortID = "eyeComfort"

    /// Eye Comfort's switch, whose symbol says which light is on, then Settings and the app's menu.
    private func showSidebarFooter() {
        sidebar.footer = [
            .init(id: Self.eyeComfortID, title: EyeComfortCopy.title, symbol: Symbol(EyeComfortCopy.symbol), shortcut: KeyName.chord(KeyName.ctrl, "E")),
            .init(id: "settings", title: String(localized: "Settings"), symbol: "gearshape", shortcut: KeyName.chord(KeyName.ctrl, ",")),
            .init(id: "menu", title: AppCommandCopy.menu, symbol: "line.3.horizontal", shortcut: "F10"),
        ]
    }

    /// The Plex server's row: its name, and under it what matters most now with a dot for whether it answers. The column is
    /// too narrow for the card's tallies, which its dashboard shows.
    private func showPlexServer() {
        let card = PlexServerCard(PlexServerWatch.shared.status)
        if sidebar.sections.flatMap(\.items).first(where: { $0.id == Self.plexServerID })?.title != card.title { applySidebarSections() }
        let health: SidebarView.Health = switch card.health {
        case .asking: .asking
        case .ready: .good
        case .trouble: .trouble
        }
        sidebar.setStatus(.init(line: card.status, health: health), for: Self.plexServerID)
    }

    private static let sidebarCollapsedKey = "linux.sidebarCollapsed"
    private static let sidebarFoldedKey = "linux.sidebarFoldedSections"

    /// The Plex server's dashboard for its owner, or Server & Connection for anyone else, among the destinations.
    static let plexServerID = SidebarOutline.Destination.plexServer.identifier

    /// The paired Crucible Server's overview and its Library Research among the destinations.
    static let serverID = "crucibleServer"
    static let serverSportsID = "crucibleServer.sports"

    /// A window this narrow keeps the sidebar a rail whatever the viewer chose.
    private var isTooNarrowForSidebar: Bool { frame.width < Theme.current.metrics.tv(1900) }

    /// Narrows the sidebar to its rail or widens it again (Ctrl+B), and keeps the choice.
    func toggleSidebar() {
        guard usesSidebar, !playerCovers, !isTooNarrowForSidebar else { return }
        let collapsed = !UserDefaults.standard.bool(forKey: Self.sidebarCollapsedKey)
        UserDefaults.standard.set(collapsed, forKey: Self.sidebarCollapsedKey)
        setNeedsLayout()
    }

    /// The sidebar's Back and Forward follow the current stack, and its selection the destination (Settings while a
    /// settings page is on top of You).
    private func updateSidebar() {
        guard usesSidebar else { return }
        sidebar.canGoBack = (current?.screens.count ?? 0) > 1
        sidebar.canGoForward = current?.canGoForward ?? false
        let inSettings = currentID == "you" && (current?.screens.contains { $0 is SettingsScreen } ?? false)
        sidebar.select(inSettings ? "settings" : currentID)
    }

    /// Opens the tab and title `state` kept (the window's when Crucible last ran on this server), then starts remembering
    /// what this window shows; the demo keeps nothing.
    func restoreWindow(_ state: WindowRestoration.State?) {
        defer {
            remembersWindow = true
            if !DemoMode.shared.isActive { WindowRestoration.track(self) }
        }
        guard !DemoMode.shared.isActive, let state, (tabBar.tabs + allDestinations).contains(where: { $0.id == state.tab }) else { return }
        select(state.tab)
        if let route = state.route { push(DetailScreen.make(api: payload.api, route: route)) }
    }

    /// Off until the last launch's window is back, so opening on Home does not overwrite it first.
    private var remembersWindow = false

    /// The tab and the title on top of it.
    var restorationState: WindowRestoration.State? {
        WindowRestoration.State(tab: currentID, route: (current?.top as? DetailScreen)?.route)
    }

    /// Remembers what every window shows for the next launch.
    private func rememberWindow() {
        guard remembersWindow, !DemoMode.shared.isActive else { return }
        WindowRestoration.saveAll()
    }

    /// The keys a window's app leaves to its main UI: F11, the frame-time HUD, Back and Forward, then the app's commands.
    /// Escape with nothing left to go back from takes the window out of full screen.
    func handleWindowKey(_ event: KeyEvent, in window: Window) -> Bool {
        if event.key == .f11 {
            window.setFullscreen(!window.isFullscreen)
            return true
        }
        if event.key == Key.character("p") && event.modifiers == [.control, .shift] {
            window.showsPerformanceHUD.toggle()
            return true
        }
        guard !window.isUnderModal || Self.reachesPastModal(event) else { return false }
        if event.key == .escape || event.key == .back || (event.key == .left && event.modifiers == .alt) {
            return handleBack() || (event.key == .escape && LinuxDisplay.leaveFullscreen(window))
        }
        if event.key == .forward || (event.key == .right && event.modifiers == .alt) { return handleForward() }
        return handleCommand(event)
    }

    /// The commands that leave the page as it is, so a menu or an alert over it does not hold them back. Every other key waits
    /// for it to close, or typing would search on the pages behind it.
    private static func reachesPastModal(_ event: KeyEvent) -> Bool {
        event.modifiers == .control && [Key.character("e"), .character("n"), .character("w")].contains(event.key)
    }

    override var preferredFocusView: View? { current }

    private func makeStack(for id: String) -> NavigationView {
        if let existing = stacks[id] { return existing }
        let screen: ScreenView
        if let destination = WebDestination(id: id) {
            screen = destination.makeScreen()
        } else if id.hasPrefix("library-"), let directory = allLibraries.first(where: { "library-\($0.key ?? "")" == id }) {
            screen = LibraryScreen(api: payload.api, directory: directory)
        } else if id == "more" {
            screen = MoreScreen(api: payload.api, libraries: libraryLayout.overflow)
        } else if id == Self.webID {
            screen = WebHomeScreen()
        } else if id == Self.liveID {
            screen = LiveTVScreen(payload: payload)
        } else if id == Self.discoverID {
            screen = DiscoverScreen(api: payload.api)
        } else if id == "search" {
            screen = SearchScreen(api: payload.api)
        } else if id == Self.requestsID {
            screen = SeerrRequestsScreen(api: payload.api)
        } else if let shortcut = YouShortcut(identifier: id) {
            screen = shortcut.makeScreen(api: payload.api)
        } else if id == Self.plexServerID {
            screen = ServerOwnership.allows(.dashboard) ? ServerDashboardScreen(api: payload.api) : ServerConnectionScreen()
        } else if id == Self.serverID {
            screen = CrucibleServerScreen()
        } else if id == Self.serverSportsID, let client = PreviouslyOnRequest.client() {
            screen = SportsResearchScreen(source: client)
        } else if id == Self.serverSportsID {
            screen = CrucibleServerScreen()
        } else if id == "you" {
            let you = YouScreen(payload: payload)
            you.onSignOut = { [weak self] in self?.onSignOut?() }
            you.onLeaveDemo = { [weak self] in self?.onLeaveDemo?() }
            screen = you
        } else {
            screen = HomeScreen(payload: payload)
        }
        let stack = NavigationView(root: screen)
        stack.onChange = { [weak self] in self?.navigationChanged() }
        stacks[id] = stack
        return stack
    }

    /// Opens `id`'s tab: its stack keeps the screens it had, and focus goes where it was in it.
    func select(_ id: String) {
        let existed = stacks[id] != nil
        let stack = makeStack(for: id)
        tabBar.select(id, animated: true)
        guard stack !== current else { return }
        current?.top?.screenWillDisappear()
        current?.removeFromSuperview()
        currentID = id
        current = stack
        insertSubview(stack, below: tabBar)
        stack.isHidden = isCovered
        stack.frame = contentFrame
        tabBar.setHidden(false, animated: true)
        window?.focus.focus(stack, animated: false)
        if existed { stack.top?.screenDidAppear() }
        updateSidebar()
        rememberWindow()
    }

    /// The next or the previous tab (a gamepad's shoulder buttons, Ctrl with Page Down or Page Up), stopping at the ends
    /// as the tvOS tab bar does.
    private func stepTab(forward: Bool) {
        let ids = allDestinations.map(\.id)
        guard let index = ids.firstIndex(of: currentID) else { return }
        let next = index + (forward ? 1 : -1)
        guard ids.indices.contains(next) else { return }
        select(ids[next])
        tabBar.setHidden(false, animated: true)
    }

    /// Opens the first library's tab, or More when every library is there (the demo tour's Browse a library).
    func selectFirstLibrary() {
        guard let tab = destinations.first(where: { $0.id.hasPrefix("library-") || $0.id == "more" }) else { return }
        select(tab.id)
    }

    /// Opens Search with `words` in its field, as if they had been typed there, or has a description worked out.
    func search(for words: String, isDescription: Bool = false) {
        select("search")
        (stacks["search"]?.top as? SearchScreen)?.search(for: words, isDescription: isDescription)
    }

    private func navigationChanged() {
        tabBar.setHidden(false, animated: true)
        updateSidebar()
        rememberWindow()
    }

    /// Escape: back out of a pushed screen, or from a root screen up to the tab bar.
    func handleBack() -> Bool {
        if let player, !player.isMini {
            player.close()
            return true
        }
        if let shorts {
            shorts.close()
            return true
        }
        guard let current else { return false }
        if let top = current.top, top.handleBack() { return true }
        if current.pop() { return true }
        let bar: View = usesSidebar ? sidebar : tabBar
        if window?.focusedView?.isDescendant(of: bar) == false {
            tabBar.setHidden(false, animated: true)
            window?.focus.focus(bar, animated: true)
            return true
        }
        return false
    }

    /// Forward: the screen Back last popped on this tab comes back.
    func handleForward() -> Bool {
        guard !isCovered else { return false }
        return current?.goForward() ?? false
    }

    /// Ctrl with the wheel or a touchpad makes the cards bigger or smaller, as Ctrl with plus and minus does; the player
    /// keeps the scroll for itself.
    func zoomScrolled(_ event: ScrollEvent) -> Bool {
        guard !isCovered else { return false }
        if let step = CardZoom.step(for: event) { zoomCards(step) }
        return true
    }

    func zoomCards(_ step: CardZoom.Step) {
        CardZoom.apply(step)
        window?.relayoutEverything()
    }

    /// Opens Settings on the You tab (Ctrl+comma).
    func openSettings() {
        select("you")
        guard let stack = stacks["you"], !(stack.top is SettingsScreen) else { return }
        stack.popToRoot()
        stack.push(SettingsScreen(api: payload.api))
    }

    /// Opens Discover, wherever the window was.
    func openDiscover() {
        closePlayer()
        select(Self.discoverID)
    }

    /// Opens Discover's search, starting it with `query` typed on the feed; taken back to the field when search is already
    /// the page in front.
    func openDiscoverSearch(_ query: String? = nil) {
        closePlayer()
        select(Self.discoverID)
        guard let stack = stacks[Self.discoverID] else { return }
        if let top = stack.top as? DiscoverSearchScreen {
            if let query { top.begin(with: query) }
            return
        }
        stack.push(DiscoverSearchScreen(api: payload.api))
        (stack.top as? DiscoverSearchScreen)?.begin(with: query)
    }

    /// Opens Trakt's settings on the You tab, where Trakt lives, for the welcome's Connect Trakt.
    func openTraktSettings() {
        select("you")
        guard let stack = stacks["you"], !(stack.top is TraktSettingsScreen) else { return }
        stack.popToRoot()
        stack.push(TraktSettingsScreen())
    }

    /// The tvOS app's commands with Ctrl for Command: Ctrl+1 to Ctrl+9 pick tabs and Ctrl+0 the tenth, F10 opens the app's
    /// menu and Ctrl+? lists every shortcut.
    func handleCommand(_ event: KeyEvent) -> Bool {
        if event.key == .f10 && event.modifiers.isEmpty {
            presentCommandMenu()
            return true
        }
        if event.modifiers.contains(.control), event.key == Key.character("?") || (event.key == Key.character("/") && event.modifiers.contains(.shift)) {
            presentShortcuts()
            return true
        }
        if event.key == Key.character("/") && event.modifiers.isEmpty, currentID == Self.discoverID, !isCovered {
            openDiscoverSearch()
            return true
        }
        if (event.key == Key.character("f") && event.modifiers == .control) || (event.key == Key.character("/") && event.modifiers.isEmpty) {
            if !isCovered, let settings = current?.top as? SettingsScreen, settings.focusSearch() { return true }
            if !isCovered, let live = current?.top as? LiveTVScreen, live.focusSearch() { return true }
            if !isCovered, let history = current?.top as? WebHistoryScreen {
                history.beginSearch()
                return true
            }
            select("search")
            return true
        }
        if let typed = event.typedText, !isCovered, !typed.trimmingCharacters(in: .whitespaces).isEmpty {
            if let settings = current?.top as? SettingsScreen, settings.beginSearch(with: typed) { return true }
            if let live = current?.top as? LiveTVScreen, live.beginSearch(with: typed) { return true }
            if let history = current?.top as? WebHistoryScreen {
                history.beginSearch(with: typed)
                return true
            }
            if currentID == Self.discoverID, (current?.screens.count ?? 0) == 1 {
                openDiscoverSearch(typed)
                return true
            }
            select("search")
            (stacks["search"]?.top as? SearchScreen)?.begin(with: typed)
            return true
        }
        if !isCovered, event.modifiers == .control, shorts == nil, event.key == .character("0"), destinations.count >= 10 {
            select(destinations[9].id)
            return true
        }
        if !isCovered, event.modifiers.isSubset(of: [.control, .shift]), event.modifiers.contains(.control), let step = CardZoom.step(for: event.key) {
            zoomCards(step)
            return true
        }
        if event.key == Key.character(",") && event.modifiers == .control, !isCovered {
            openSettings()
            return true
        }
        if event.key == Key.character("r") && event.modifiers == .control, !isCovered {
            (current?.top as? Reloadable)?.reload()
            return true
        }
        if event.key == .tabPrevious || event.key == .tabNext || (event.modifiers == .control && (event.key == .pageUp || event.key == .pageDown)) {
            guard !isCovered else { return false }
            stepTab(forward: event.key == .tabNext || event.key == .pageDown)
            return true
        }
        if event.key == Key.character("e") && event.modifiers == .control {
            EyeComfort.press()
            return true
        }
        if event.key == Key.character("n") && event.modifiers == .control {
            onNewWindow?(nil)
            return true
        }
        if event.key == Key.character("p") && event.modifiers == .control, !isCovered {
            onContinueWatching?()
            return true
        }
        if event.key == Key.character("l") && event.modifiers == .control {
            presentOpenLink()
            return true
        }
        if event.key == Key.character("v") && event.modifiers == .control, let link = window?.pasteboardText().flatMap(WebLink.init) {
            open(link)
            return true
        }
        if event.key == Key.character("w") && event.modifiers == .control {
            onCloseWindow?()
            return true
        }
        if event.key == Key.character("h") && event.modifiers == .control, Self.showsWeb, !isCovered {
            open(.history)
            return true
        }
        if event.key == Key.character("b") && event.modifiers == .control, usesSidebar, !isCovered {
            toggleSidebar()
            return true
        }
        let digit = Int(event.key.rawValue) - 0x30
        let ordered = destinations
        if event.modifiers == .control, shorts == nil {
            if digit >= 1, digit <= min(9, ordered.count) {
                select(ordered[digit - 1].id)
                return true
            }
            if digit == 0, ordered.count >= 10 {
                select(ordered[9].id)
                return true
            }
        }
        return false
    }

    private(set) var player: PlayerScreen?

    /// Plays `item` over everything, from where the viewer left it, in the audio and subtitles a title page chose;
    /// focus returns where it was when the player closes.
    func play(item: PlexMetadata, api: APIClient, from position: Double? = nil, tracks: (audio: Int?, subtitle: Int?)? = nil,
              run: PlayerRun = PlayerRun()) {
        shorts?.close(animated: false)
        if let mini = player, mini.isMini { mini.close() }
        guard player == nil else { return }
        let screen = PlayerScreen(source: .plex(api, item, resume: position ?? item.resumeSecs))
        screen.chosenTracks = tracks
        screen.run = run
        screen.onPlayNext = { [weak self, weak screen] episode, run in
            let wasMini = screen?.isMini == true
            screen?.removeFromSuperview()
            self?.player = nil
            self?.play(item: episode, api: api, from: 0, run: run)
            if wasMini { self?.minimizePlayer(handingOver: true) }
        }
        screen.onPlayTitle = { [weak self, weak screen] title, run in
            let wasMini = screen?.isMini == true
            screen?.removeFromSuperview()
            self?.player = nil
            self?.play(item: title, api: api, run: run)
            if wasMini { self?.minimizePlayer(handingOver: true) }
        }
        screen.onOpenTitle = { [weak self] title in
            self?.push(DetailScreen.make(api: api, item: title))
        }
        present(screen)
    }

    /// Plays a web video over everything, as `play(item:api:)` plays a title of the server; a queue plays on in the
    /// same place.
    func playWeb(_ playback: WebPlayback, run: PlayerRun = PlayerRun()) {
        shorts?.close(animated: false)
        if let mini = player, mini.isMini { mini.close() }
        guard player == nil else { return }
        let screen = PlayerScreen(source: .web(playback))
        screen.run = run
        screen.onPlayWeb = { [weak self, weak screen] next, run in
            let wasMini = screen?.isMini == true
            screen?.removeFromSuperview()
            self?.player = nil
            self?.playWeb(next, run: run)
            if wasMini { self?.minimizePlayer(handingOver: true) }
        }
        present(screen)
    }

    /// Plays a live channel, with the guide it came from for changing channel.
    func playLive(_ channel: LiveChannel, guide: LiveTVGuide?) {
        shorts?.close(animated: false)
        if let current = player {
            guard current.live == nil else {
                current.tune(channel)
                return
            }
            current.close()
        }
        guard player == nil else { return }
        present(PlayerScreen(source: .live(LiveSession(channel: channel, guide: guide))))
    }

    /// Opens Live TV, or offers to add the playlist a link names.
    func openLiveTV(_ link: LiveTVLink) {
        closePlayer()
        if Self.showsLiveTV { select(Self.liveID) }
        guard case .add(let playlist) = link, let window else { return }
        AlertView(title: LiveTVCopy.importQuestion(playlist.name), message: [LiveTVCopy.importText, playlist.address.host ?? ""].joined(separator: "\n\n"), actions: [
            AlertView.Action(LiveTVCopy.add) { [weak self] in
                let screen = LivePlaylistsScreen()
                self?.push(screen)
                screen.add(playlist)
            },
            AlertView.Action(String(localized: "Cancel"), role: .cancel),
        ]).present(in: window)
    }

    /// Where focus was on the pages when the player came over them. A player that hands on to the next title leaves it as it
    /// was, since the focus of that moment is the player's own.
    private weak var pageFocus: View?

    /// Puts focus back where it was on the pages, or on the page showing now when that place is gone.
    private func returnFocusToPage() {
        guard let window else { return }
        if let pageFocus, let current, pageFocus.window != nil, pageFocus.isDescendant(of: current) {
            window.focus.focus(pageFocus, animated: false)
        } else {
            window.focus.focus(current, animated: false)
        }
    }

    /// Puts a player over everything; focus returns where it was when it closes, or where the page moves it (`PlaybackFollower`).
    private func present(_ screen: PlayerScreen) {
        if let focused = window?.focusedView, let current, focused.isDescendant(of: current) { pageFocus = focused }
        screen.onClose = { [weak self, weak screen] in
            let wasMini = screen?.isMini == true
            self?.showUnderPlayer(true)
            if wasMini {
                screen?.removeFromSuperview()
                self?.player = nil
                return
            }
            self?.returnFocusToPage()
            screen?.removeFromSuperview()
            self?.player = nil
            self?.pagesShownAgain()
        }
        screen.onMinimize = { [weak self] in self?.minimizePlayer() }
        screen.onExpand = { [weak self] in self?.expandPlayer() }
        screen.onMiniDrag = { [weak self] delta in self?.dragMiniPlayer(by: delta) }
        player = screen
        addSubview(screen)
        screen.frame = bounds
        window?.focus.focus(screen, animated: false)
        showUnderPlayer(false)
    }

    /// Hides the tab and the tab bar while the opaque player covers them, so every video frame draws only the player, and
    /// shows them again (their animations carry on) when it closes.
    private func showUnderPlayer(_ shown: Bool) {
        current?.isHidden = !shown
        tabBar.isHidden = !shown || usesSidebar
        sidebar.isHidden = !shown || !usesSidebar
    }

    /// Whether a full player covers the pages (a mini player leaves them showing).
    private var playerCovers: Bool { player.map { !$0.isMini } ?? false }

    /// Whether the player or the Shorts player covers the pages, the tab bar and the sidebar.
    var isCovered: Bool { playerCovers || shorts != nil }

    // MARK: Shorts

    private(set) var shorts: WebShortsScreen?

    /// Opens the Shorts player over everything on `feed`; focus returns where it was when it closes. Anything playing
    /// stops first, the mini player too, so two things never sound at once.
    func playShorts(_ feed: WebShortsFeed) {
        closePlayer()
        let returnFocus = window?.focusedView
        let screen = WebShortsScreen(feed: feed)
        screen.onClose = { [weak self, weak screen] in
            guard let self, let screen, self.shorts === screen else { return }
            screen.removeFromSuperview()
            self.shorts = nil
            self.showUnderPlayer(!self.playerCovers)
            guard !self.playerCovers else { return }
            if let returnFocus, returnFocus.window != nil {
                self.window?.focus.focus(returnFocus, animated: false)
            } else {
                self.window?.focus.focus(self.current, animated: false)
            }
            self.pagesShownAgain()
        }
        shorts = screen
        screen.frame = bounds
        addSubview(screen)
        window?.focus.focus(screen, animated: false)
        showUnderPlayer(false)
    }

    /// Shows `item`'s page from anywhere: the player closes, Home's stack unwinds to its root and the page goes on top.
    func showDetail(_ item: PlexMetadata) {
        closePlayer()
        select("home")
        stacks["home"]?.popToRoot()
        push(DetailScreen.make(api: payload.api, item: item))
    }

    /// Whether nothing covers the tabs: no player, alert, menu, sheet or launch gate on its way out.
    var isUnobstructed: Bool {
        (player == nil || player?.isMini == true) && shorts == nil
            && subviews.allSatisfy { $0 === tabBar || $0 === sidebar || $0 === current || $0 === player }
    }

    /// The pages are showing again over nothing (the player shrank to its corner, the Shorts player closed, the window came
    /// back from the background): the screen on top reads what changed while it was covered, as it does when a player closes
    /// over it, and keeps what it has if that read fails.
    func pagesShownAgain() {
        guard !isCovered else { return }
        current?.top?.screenDidAppear()
    }

    // MARK: Mini player

    /// The corner the mini player sits in, kept between plays.
    private static let miniCornerKey = "linux.miniPlayerCorner"
    private var miniCorner: Int {
        get { UserDefaults.standard.object(forKey: Self.miniCornerKey) as? Int ?? 3 }
        set { UserDefaults.standard.set(newValue, forKey: Self.miniCornerKey) }
    }
    /// Where a drag has moved the mini player from its corner, until it is let go.
    private var miniOffset = Point(x: 0, y: 0)

    /// Shrinks the player into a corner of the window so the viewer can browse while it plays on; the pages come back
    /// under it with the keyboard on them, reading again what changed while they were covered. `handingOver` puts the next
    /// title straight into the corner the one before it played in, which leaves the pages where the viewer has them.
    func minimizePlayer(handingOver: Bool = false) {
        guard let player, !player.isMini else { return }
        if !handingOver { player.noteShrank() }
        player.isMini = true
        miniOffset = Point(x: 0, y: 0)
        showUnderPlayer(true)
        layoutSubviews()
        returnFocusToPage()
        pagesShownAgain()
    }

    /// Brings the full player back from the mini player.
    func expandPlayer() {
        guard let player, player.isMini else { return }
        player.isMini = false
        showUnderPlayer(false)
        layoutSubviews()
        window?.focus.focus(player, animated: false)
        player.showChrome(autoHide: true)
    }

    /// Moves the mini player with a drag, and on letting go settles it in the corner nearest where it was dropped.
    private func dragMiniPlayer(by delta: Point?) {
        guard let player, player.isMini else { return }
        guard let delta else {
            let frame = player.frame
            let content = contentFrame
            let right = frame.midX > content.midX
            let bottom = frame.midY > content.midY
            miniCorner = (bottom ? 2 : 0) + (right ? 1 : 0)
            miniOffset = Point(x: 0, y: 0)
            layoutSubviews()
            return
        }
        miniOffset = Point(x: miniOffset.x + delta.x, y: miniOffset.y + delta.y)
        player.frame = miniFrame.offsetBy(miniOffset.x, miniOffset.y)
    }

    /// The mini player's place: a sixteen by nine picture about a quarter of the pages' width, in its corner of them.
    private var miniFrame: Rect {
        let metrics = Theme.current.metrics
        let content = contentFrame
        let width = min(max(content.width * 0.26, metrics.tv(620)), content.width * 0.6).rounded()
        let height = (width * 9 / 16).rounded()
        let margin = metrics.tv(36)
        let right = miniCorner % 2 == 1
        let bottom = miniCorner >= 2
        return Rect(x: right ? content.maxX - margin - width : content.minX + margin, y: bottom ? content.maxY - margin - height : content.minY + margin,
                    width: width, height: height)
    }

    /// Ends playback if a player or the Shorts player is up; the server hears where it stopped.
    func closePlayer() {
        player?.close()
        shorts?.close(animated: false)
    }

    /// Pushes a screen on the current tab's stack.
    func push(_ screen: ScreenView) {
        current?.push(screen)
    }

    /// The tab bar slides away while a screen's content scrolls down, and comes back at the top or when focus reaches it.
    /// The tab bar slides away while content scrolls down, except on Search, where it stays.
    func contentScrolled(offset: Float) {
        guard !usesSidebar else { return }
        tabBar.setHidden(currentID != "search" && offset > Theme.current.metrics.tv(40), animated: true)
    }

    /// Where the current destination's screens go: beside the sidebar, or the whole window under the floating tab bar.
    private var contentFrame: Rect {
        guard usesSidebar else { return bounds }
        return SidebarLayout.frames(in: bounds, sidebarWidth: sidebar.width, side: LinuxDisplay.sidebarSide).content
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        sidebar.isCollapsed = UserDefaults.standard.bool(forKey: Self.sidebarCollapsedKey) || isTooNarrowForSidebar
        let side = LinuxDisplay.sidebarSide
        let columns = SidebarLayout.frames(in: bounds, sidebarWidth: sidebar.width, side: side)
        tabBar.isHidden = usesSidebar || isCovered
        sidebar.isHidden = !usesSidebar || isCovered
        sidebar.side = side
        sidebar.frame = columns.sidebar
        current?.frame = usesSidebar ? columns.content : bounds
        if let player { player.frame = player.isMini ? miniFrame.offsetBy(miniOffset.x, miniOffset.y) : bounds }
        shorts?.frame = bounds
        tabBar.frame = Rect(x: 0, y: 0, width: frame.width, height: metrics.tabBarTop + metrics.tabBarHeight + metrics.tv(20))
        updateSidebar()
    }
}

/// A screen Ctrl+R refreshes.
@MainActor
protocol Reloadable: AnyObject {
    func reload()
}

extension View {
    /// The root view of the main UI this view is in.
    @MainActor var rootView: RootView? {
        var view: View? = self
        while let current = view {
            if let root = current as? RootView { return root }
            view = current.superview
        }
        return nil
    }
}
