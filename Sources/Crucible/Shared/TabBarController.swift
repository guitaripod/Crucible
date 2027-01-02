import AVKit
import CrucibleCore
import CrucibleDesign
import CrucibleStats
import MidgarBoardUI
import MidgarUI
import UIKit

final class TabBarController: UITabBarController {
    override var childForStatusBarStyle: UIViewController? { selectedViewController }

    enum Tab: Int, CaseIterable {
        case home, library, downloads, you, search, liveTV, discover

        var identifier: String {
            switch self {
            case .home: return "home"
            case .library: return "library"
            case .downloads: return "downloads"
            case .you: return "you"
            case .search: return "search"
            case .liveTV: return "livetv"
            case .discover: return "discover"
            }
        }

        init?(identifier: String) {
            guard let tab = Self.allCases.first(where: { identifier == $0.identifier || identifier.hasPrefix($0.identifier + ".") }) else {
                return nil
            }
            self = tab
        }
    }

    let api: APIClient
    private let payload: LaunchPayload
    private let libraries: [LibrarySection]
    private let homeNavigation: UINavigationController
    private var libraryScreens: [String: LibraryViewController] = [:]
    private var downloadObserver: UUID?
    private var downloadsTab: AnyObject?
    private var searchTab: AnyObject?
    private var liveTab: AnyObject?
    nonisolated(unsafe) private var liveObserver: NSObjectProtocol?
    nonisolated(unsafe) private var companionObserver: NSObjectProtocol?
    private var serverGroup: AnyObject?
    var plexServerTab: AnyObject?
    var plexServerObserver: UUID?
    private lazy var liveNavigation = ContentNavigationController(rootViewController: LiveTVViewController(context: LiveTVGuide.Context(payload: payload), api: api))
    private lazy var discoverNavigation = ContentNavigationController(rootViewController: DiscoveryViewController(api: api))
    /// The window's player and the bar above the tab bar it shrinks into.
    private(set) lazy var miniPlayer = MiniPlayerDock(tabBar: self)
    /// The sidebar a swipe pulls over any tab's first screen where the window is too narrow for the system's.
    private(set) lazy var homeSidebar: MidgarSidebar = {
        let sidebar = MidgarSidebar(host: self, configuration: CrucibleSidebar.configuration)
        sidebarContent.fill(sidebar)
        return sidebar
    }()
    private lazy var sidebarContent = CrucibleSidebar(host: self, home: homeNavigation, libraries: libraries)
    private lazy var libraryTabMenu = TabHoldMenu(title: String(localized: "Library")) { [weak self] in self?.libraryTabMenuContents() }
    private let youTabMenu = TabHoldMenu(title: String(localized: "You")) { UIMenu(children: [EyeComfortMenu.section()]) }

    /// `preloadsHome` hands Home the shelves the launch fetched; a window opened later passes false so Home loads its own.
    init(payload: LaunchPayload, preloadsHome: Bool = true) {
        self.payload = payload
        self.api = payload.api
        self.libraries = LibrarySection.sections(in: payload.sections)
        self.homeNavigation = ContentNavigationController(
            rootViewController: HomeViewController(api: payload.api, preloaded: preloadsHome ? payload.hubs : nil)
        )
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let downloadObserver {
            Task { @MainActor in DownloadManager.shared.removeObserver(downloadObserver) }
        }
        if let liveObserver { NotificationCenter.default.removeObserver(liveObserver) }
        if let companionObserver { NotificationCenter.default.removeObserver(companionObserver) }
        if let plexServerObserver { Task { @MainActor in PlexServerWatch.shared.removeObserver(plexServerObserver) } }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.tintColor = Theme.Color.accent
        tabBar.tintColor = Theme.Color.accent
        delegate = self

        let downloads = ContentNavigationController(rootViewController: DownloadsViewController(api: api))
        let search = ContentNavigationController(rootViewController: SearchViewController(api: api))

        if #available(iOS 18.0, *) {
            installTabs(downloads: downloads, search: search)
        } else {
            installLegacyTabs(you: ContentNavigationController(rootViewController: YouViewController(api: api)), search: search)
        }

        downloadObserver = DownloadManager.shared.addObserver { [weak self] _ in
            self?.updateDownloadBadge()
        }
        liveObserver = NotificationCenter.default.addObserver(forName: .liveDestinationChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateLiveTab() }
        }
        companionObserver = NotificationCenter.default.addObserver(forName: .companionChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateServerGroup() }
        }
        registerForTraitChanges([UITraitHorizontalSizeClass.self]) { (controller: TabBarController, _: UITraitCollection) in
            controller.homeSidebar.widthChanged()
            controller.offerSidebarButtons()
            guard #available(iOS 18.0, *) else { return }
            controller.updateTabsForWidth()
        }
        updateDownloadBadge()
        homeSidebar.install()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.homeSidebar.warm() }
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        updateWindowTitle()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if !libraries.isEmpty {
            libraryTabMenu.attach(in: tabBar)
        }
        youTabMenu.attach(in: tabBar)
        miniPlayer.layoutFallback()
    }

    /// What holding the Library tab offers, as the library title's menu does: every library to switch to, the one the tab is
    /// on ticked, then that library's collections and folders once it has been shown.
    private func libraryTabMenuContents() -> UIMenu? {
        guard #available(iOS 18.0, *), let group = tab(forIdentifier: Tab.library.identifier) as? UITabGroup else { return nil }
        let shownID = (group.selectedChild ?? group.children.first)?.identifier
        let switcher = libraries.map { section in
            UIAction(
                title: section.title,
                image: UIImage(systemName: section.kind == .movie ? "film" : "tv"),
                state: Self.libraryIdentifier(section.id) == shownID ? .on : .off
            ) { [weak self] _ in
                self?.selectLibrary(section.id)
            }
        }
        var children: [UIMenuElement] = [UIMenu(options: .displayInline, children: switcher)]
        if let section = libraries.first(where: { Self.libraryIdentifier($0.id) == shownID }), let screen = libraryScreens[section.id] {
            let collections = UIAction(title: String(localized: "Collections"), image: UIImage(systemName: "rectangle.stack")) { [weak self] _ in
                self?.selectLibrary(section.id)
                screen.openCollections()
            }
            let folders = UIAction(title: String(localized: "Browse Folders"), image: UIImage(systemName: "folder")) { [weak self] _ in
                self?.selectLibrary(section.id)
                screen.openFolderBrowser()
            }
            children.append(UIMenu(options: .displayInline, children: [collections, folders]))
        }
        return UIMenu(children: children)
    }

    private func allLibrariesNavigation() -> UINavigationController {
        ContentNavigationController(rootViewController: LibraryViewController(api: api, preloaded: payload.sections))
    }

    /// Each library keeps its grid, filters and scroll position while another one is shown.
    private func libraryScreen(for section: LibrarySection) -> LibraryViewController {
        if let library = libraryScreens[section.id] { return library }
        let library = LibraryViewController(api: api, preloaded: payload.sections, pinnedSectionID: section.id)
        library.onSelectLibrary = { [weak self] id in self?.selectLibrary(id) }
        libraryScreens[section.id] = library
        return library
    }

    /// The Library tab is a group of the server's libraries: the sidebar lists each one, the tab bar shows a single Library tab whose title
    /// menu moves between them. The group's stack starts at the selected library; the group's own screen is never shown.
    /// Gives a library's tab its own picture once the server's composite of its posters arrives, in place of the film or
    /// television symbol the sidebar would otherwise keep.
    @available(iOS 18.0, *)
    private func loadArt(of section: LibrarySection, into tab: UITab) {
        guard let path = section.artPath else { return }
        Task { @MainActor [weak tab] in
            guard let picture = await ImageLoader.shared.loadIcon(path: path, width: 96) else { return }
            tab?.image = Self.sidebarTile(of: picture)
        }
    }

    /// Redraws a library's composite as a rounded tile the size of the sidebar's symbols, at the screen's full resolution: the
    /// sidebar draws a tab's picture at its point size, so the 96-pixel composite stood 96 points tall and blurred.
    private static func sidebarTile(of picture: UIImage) -> UIImage {
        let side: CGFloat = 24
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = max(picture.size.width * picture.scale / side, 2)
        format.opaque = false
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        let tile = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            UIBezierPath(roundedRect: bounds, cornerRadius: 5.5).addClip()
            picture.draw(in: bounds)
        }
        return tile.withRenderingMode(.alwaysOriginal)
    }

    @available(iOS 18.0, *)
    private func installTabs(downloads: UINavigationController, search: UINavigationController) {
        let home = homeNavigation
        let homeTab = UITab(title: String(localized: "Home"), image: UIImage(systemName: "house"), identifier: Tab.home.identifier) { _ in home }
        let libraryTab: UITab
        if libraries.isEmpty {
            let library = allLibrariesNavigation()
            libraryTab = UITab(title: String(localized: "Library"), image: UIImage(systemName: "rectangle.stack"), identifier: Tab.library.identifier) { _ in library }
        } else {
            let children = libraries.map { section in
                let tab = UITab(
                    title: section.title,
                    image: UIImage(systemName: section.kind == .movie ? "film" : "tv"),
                    identifier: Self.libraryIdentifier(section.id)
                ) { [unowned self] _ in libraryScreen(for: section) }
                tab.allowsHiding = true
                loadArt(of: section, into: tab)
                return tab
            }
            let sections = payload.sections
            let group = UITabGroup(
                title: String(localized: "Library"),
                image: UIImage(systemName: "rectangle.stack"),
                identifier: Tab.library.identifier,
                children: children
            ) { [api] _ in LibraryViewController(api: api, preloaded: sections) }
            group.managingNavigationController = ContentNavigationController()
            libraryTab = group
        }
        let discoverTab = UITab(title: String(localized: "Discover"), image: UIImage(systemName: "binoculars.fill"), identifier: Tab.discover.identifier) { [unowned self] _ in
            discoverNavigation
        }
        discoverTab.accessibilityLabel = String(localized: "Discover")
        discoverTab.allowsHiding = true
        let downloadsTab = UITab(title: String(localized: "Downloads"), image: UIImage(systemName: "arrow.down.circle"), identifier: Tab.downloads.identifier) { _ in downloads }
        downloadsTab.preferredPlacement = .sidebarOnly
        let requestsNavigation = ContentNavigationController(rootViewController: SeerrRequestsViewController(api: api))
        let requestsTab = UITab(title: SeerrCopy.requests, image: UIImage(systemName: "tray.full"),
                                identifier: SidebarOutline.Destination.requests.identifier) { _ in requestsNavigation }
        requestsTab.preferredPlacement = .sidebarOnly
        let showsRequestsTab = showsTabSidebar && SeerrAccount.shared.isConnected
        let youTab = youGroup()
        let searchTab = UISearchTab { _ in search }
        searchTab.title = String(localized: "Search")
        self.downloadsTab = downloadsTab
        self.searchTab = searchTab
        let live = liveNavigationTab()
        self.liveTab = live
        tabs = [homeTab, discoverTab, libraryTab] + (showsLiveTab ? [live] : []) + [youTab, searchTab] + (showsTabSidebar ? [downloadsTab] : []) + (showsRequestsTab ? [requestsTab] : []) + (showsServerGroup ? [crucibleServerGroup()] : [])
        customizationIdentifier = "com.guitaripod.crucible.tabs"
        updateTabsForWidth()
        if #available(iOS 26.0, *) {
            tabBarMinimizeBehavior = .onScrollDown
        }
        if #available(iOS 27.0, *) {
            sidebar.preferredPlacement = .sidebar
        }
        if BugBoardDoor.current != nil {
            sidebar.bottomBarView = MidgarBugBoard.sidebarFoot()
        }
    }

    /// You in the sidebar is a section, as the Library is: You itself, then the pages of it the sidebar opens directly (the
    /// watchlist, watch history, statistics and playlists) on the section's stack. The tab bar shows a single You tab,
    /// which always opens You itself.
    @available(iOS 18.0, *)
    private func youGroup() -> UITabGroup {
        let you = YouViewController(api: api)
        let home = UITab(title: String(localized: "Profile & Settings", comment: "Sidebar row that opens the You page"), image: UIImage(systemName: "person.crop.circle"),
                         identifier: Tab.you.identifier) { _ in you }
        let shortcuts = YouShortcut.allCases.map { shortcut in
            let tab = UITab(title: shortcut.title, image: UIImage(systemName: shortcut.symbol), identifier: shortcut.identifier) { [api] _ in
                shortcut.makeScreen(api: api)
            }
            tab.preferredPlacement = .sidebarOnly
            tab.allowsHiding = true
            return tab
        }
        let group = UITabGroup(title: String(localized: "You"), image: UIImage(systemName: "person.crop.circle"), identifier: Self.youGroupIdentifier,
                               children: [home] + shortcuts) { _ in UIViewController() }
        group.managingNavigationController = ContentNavigationController()
        return group
    }

    /// The paired Crucible Server in the sidebar: its overview by the computer's name, and Library Research. Only while the
    /// window has a sidebar: a narrow phone's bar would count the group as a sixth tab and push You behind More, so there
    /// both are reached through You › Settings.
    @available(iOS 18.0, *)
    private func crucibleServerGroup() -> UITabGroup {
        if let existing = serverGroup as? UITabGroup { return existing }
        let name = CompanionStore.current()?.name ?? DemoCrucibleServer.shownName ?? CompanionCopy.title
        let overview = UITab(title: name, image: UIImage(systemName: "server.rack"), identifier: Self.serverIdentifier) { _ in
            CompanionViewController()
        }
        let research = UITab(title: SportsCopy.title, image: UIImage(systemName: "sportscourt"), identifier: Self.serverSportsIdentifier) { _ in
            PreviouslyOnRequest.client().map { SportsResearchViewController(source: $0) } ?? CompanionViewController()
        }
        let children = DemoCrucibleServer.isShown ? [overview] : [overview, research]
        for tab in children {
            tab.preferredPlacement = .sidebarOnly
            tab.allowsHiding = true
        }
        let group = UITabGroup(title: CompanionCopy.title, image: UIImage(systemName: "server.rack"), identifier: Self.serverGroupIdentifier,
                               children: children) { _ in UIViewController() }
        group.managingNavigationController = ContentNavigationController()
        group.preferredPlacement = .sidebarOnly
        serverGroup = group
        return group
    }

    private var showsServerGroup: Bool {
        showsTabSidebar && (CompanionStore.current() != nil || DemoCrucibleServer.isShown)
    }

    /// Adds the Crucible Server section once this device pairs and the window has a sidebar, and takes it away when it
    /// unpairs or the window narrows to a tab bar.
    private func updateServerGroup() {
        guard #available(iOS 18.0, *), !tabs.isEmpty else { return }
        let wanted = showsServerGroup
        let present = tabs.firstIndex { $0.identifier == Self.serverGroupIdentifier }
        if wanted, present == nil {
            tabs = tabs + [crucibleServerGroup()]
        } else if !wanted, let present {
            if let selected = selectedTab, selected.identifier.hasPrefix(Self.serverIdentifier) { select(.you) }
            var updated = tabs
            updated.remove(at: present)
            tabs = updated
            if CompanionStore.current() == nil { serverGroup = nil }
        } else if wanted, let group = serverGroup as? UITabGroup, let name = CompanionStore.current()?.name ?? DemoCrucibleServer.shownName {
            group.children.first?.title = name
        }
    }

    private static let youGroupIdentifier = "you.section"
    static let serverGroupIdentifier = "crucibleServer.section"
    private static let serverIdentifier = "crucibleServer"
    private static let serverSportsIdentifier = "crucibleServer.sports"

    /// Live TV has a tab wherever there is room for a sidebar, which an iPad and the iPhone Duo's inner display both have.
    /// A narrow phone's bar holds five, and a sixth would push You behind More, so Live TV is reached from You there.
    private var showsLiveTab: Bool {
        LiveTVPreferences.showsDestination && showsTabSidebar
    }

    /// Whether the window has the system's sidebar, which is what decides the sixth tab and the sidebar mode.
    private var showsTabSidebar: Bool {
        hasSystemSidebar
    }

    /// Whether the system gives this window a sidebar: a wide one on an iPad, and from iOS 27 a wide one on an iPhone
    /// too, as a large phone on its side and the iPhone Duo's inner display are. Before iOS 27 a wide iPhone window
    /// keeps the tab bar, so it keeps Crucible's own sidebar as well.
    var hasSystemSidebar: Bool {
        guard traitCollection.horizontalSizeClass == .regular else { return false }
        if #available(iOS 27.0, *) { return true }
        return traitCollection.userInterfaceIdiom == .pad // duo-audit:ignore which windows the system gives a sidebar, not layout
    }

    /// A fold or a split changes the width mid-session, so the tab bar takes the sidebar and gives Live TV its tab only while
    /// the window has the room for them.
    @available(iOS 18.0, *)
    private func updateTabsForWidth() {
        mode = showsTabSidebar ? .tabSidebar : .automatic
        updateLiveTab()
        updateDownloadsTab()
        updatePlexServerTab()
        updateServerGroup()
    }

    /// Downloads is a sidebar tab: a bar with five places cannot hold it beside Discover, You and Search, so a phone
    /// reaches it from You and a window with a sidebar gets it there.
    @available(iOS 18.0, *)
    private func updateDownloadsTab() {
        guard let downloads = downloadsTab as? UITab else { return }
        let present = tabs.contains { $0 === downloads }
        if showsTabSidebar, !present {
            var updated = tabs
            let index = updated.firstIndex { $0.identifier == Tab.library.identifier }.map { $0 + 1 } ?? updated.count
            updated.insert(downloads, at: min(index, updated.count))
            tabs = updated
        } else if !showsTabSidebar, present {
            if selectedTab === downloads { select(.you) }
            tabs = tabs.filter { $0 !== downloads }
        }
    }

    @available(iOS 18.0, *)
    private func liveNavigationTab() -> UITab {
        let tab = UITab(title: LiveTVCopy.title, image: UIImage(systemName: "antenna.radiowaves.left.and.right"), identifier: Tab.liveTV.identifier) { [unowned self] _ in
            liveNavigation
        }
        tab.allowsHiding = true
        return tab
    }

    /// Adds or removes the Live TV tab when the viewer turns it on or off in Settings.
    private func updateLiveTab() {
        guard #available(iOS 18.0, *), let live = liveTab as? UITab else { return }
        let present = tabs.contains { $0 === live }
        if showsLiveTab, !present {
            var updated = tabs
            let index = (updated.firstIndex { $0.identifier == Tab.library.identifier }).map { $0 + 1 } ?? 1
            updated.insert(live, at: min(index, updated.count))
            tabs = updated
        } else if !showsLiveTab, present {
            if selectedTab === live { select(.home) }
            tabs = tabs.filter { $0 !== live }
        }
    }

    /// Opens Live TV: its tab where it has one, otherwise on top of You.
    func openLiveTV() -> LiveTVViewController? {
        if #available(iOS 18.0, *), let live = liveTab as? UITab, tabs.contains(where: { $0 === live }) {
            select(.liveTV)
            liveNavigation.popToRootViewController(animated: false)
            return liveNavigation.viewControllers.first as? LiveTVViewController
        }
        let screen = LiveTVViewController(context: LiveTVGuide.Context(payload: payload), api: api)
        open(.you)?.pushViewController(screen, animated: true)
        return screen
    }

    private static func libraryIdentifier(_ sectionID: String) -> String {
        "\(Tab.library.identifier).\(sectionID)"
    }

    /// The tabs a legacy bar installs, in order. Downloads has no tab there: without a sidebar it would push Discover
    /// behind More, so You carries the row and the bar keeps the five places the system draws.
    private static let legacyOrder: [Tab] = [.home, .library, .discover, .you, .search]

    /// The tab a legacy bar shows at `index`.
    private static func legacyTab(at index: Int) -> Tab? {
        legacyOrder.indices.contains(index) ? legacyOrder[index] : nil
    }

    private func installLegacyTabs(you: UINavigationController, search: UINavigationController) {
        let library = allLibrariesNavigation()
        let discover = discoverNavigation
        homeNavigation.tabBarItem = UITabBarItem(title: String(localized: "Home"), image: UIImage(systemName: "house"), selectedImage: UIImage(systemName: "house.fill"))
        library.tabBarItem = UITabBarItem(title: String(localized: "Library"), image: UIImage(systemName: "rectangle.stack"), selectedImage: UIImage(systemName: "rectangle.stack.fill"))
        you.tabBarItem = UITabBarItem(title: String(localized: "You"), image: UIImage(systemName: "person.crop.circle"), selectedImage: UIImage(systemName: "person.crop.circle.fill"))
        search.tabBarItem = UITabBarItem(tabBarSystemItem: .search, tag: 4)
        discover.tabBarItem = UITabBarItem(title: String(localized: "Discover"), image: UIImage(systemName: "binoculars.fill"), selectedImage: nil)
        discover.tabBarItem.accessibilityLabel = String(localized: "Discover")
        discover.restorationIdentifier = Tab.discover.identifier
        viewControllers = [homeNavigation, library, discover, you, search]
    }

    private func updateDownloadBadge() {
        let active = DownloadManager.shared.items.filter { $0.state != .completed && $0.state != .failed }.count
        let value = active > 0 ? "\(active)" : nil
        if #available(iOS 18.0, *), let tab = downloadsTab as? UITab {
            tab.badgeValue = value
        } else if let item = downloadsTab as? UITabBarItem {
            item.badgeValue = value
        }
    }

    var homeScreen: HomeViewController? {
        homeNavigation.viewControllers.first as? HomeViewController
    }

    /// The name of the tab in front, as the sidebar names its rows: `home`, `search`, `library.3`.
    var placeInFront: String? {
        if #available(iOS 18.0, *), !tabs.isEmpty {
            guard let tab = selectedTab else { return nil }
            if tab === searchTab { return Tab.search.identifier }
            return ((tab as? UITabGroup)?.selectedChild ?? tab).identifier
        }
        return Self.legacyTab(at: selectedIndex)?.identifier
    }

    /// Gives every tab's first screen the sidebar's button, or takes it away, after the window changed width.
    private func offerSidebarButtons() {
        for case let navigation as UINavigationController in viewControllers ?? [] {
            navigation.viewControllers.first.map(homeSidebar.offerButton(on:))
        }
    }

    var currentNavigation: UINavigationController? {
        selectedViewController as? UINavigationController
    }

    // MARK: - Selection

    /// Selects `tab` and returns its navigation stack at the root, for callers that take the user somewhere on purpose.
    @discardableResult
    func open(_ tab: Tab) -> UINavigationController? {
        select(tab)
        let navigation = currentNavigation
        navigation?.popToRootViewController(animated: false)
        return navigation
    }

    /// Selects `tab` and leaves its stack where the user left it.
    func select(_ tab: Tab) {
        select(identifier: tab.identifier)
    }

    /// Selects the tab or sidebar entry `identifier` names, when this window has it.
    @discardableResult
    func selectDestination(_ identifier: String) -> Bool {
        guard #available(iOS 18.0, *), uiTab(for: identifier) != nil else { return false }
        select(identifier: identifier)
        return true
    }

    /// Leaving a tab from the keyboard also ends any typing there, so the keyboard does not stay up over the new tab.
    private func select(identifier: String) {
        homeSidebar.leave()
        view.window?.endEditing(true)
        if #available(iOS 18.0, *), !tabs.isEmpty {
            guard let tab = uiTab(for: identifier) else { return }
            if let group = tab as? UITabGroup {
                select(group)
            } else if let group = tab.parent {
                select(group, child: tab)
            } else {
                selectedTab = tab
            }
        } else if let tab = Tab(identifier: identifier), let index = Self.legacyOrder.firstIndex(of: tab), index < (viewControllers?.count ?? 0) {
            selectedIndex = index
        }
        updateTabTint()
        updateWindowTitle()
    }

    /// A group has no screen of its own: selecting it means selecting the library it was last on, or its first.
    @available(iOS 18.0, *)
    private func select(_ group: UITabGroup) {
        guard let child = group.selectedChild ?? group.children.first else {
            selectedTab = group
            return
        }
        select(group, child: child)
    }

    /// A tab inside a group is shown by selecting that child of the group, not by asking the tab bar for the child alone.
    @available(iOS 18.0, *)
    private func select(_ group: UITabGroup, child: UITab) {
        group.selectedChild = child
        selectedTab = child
    }

    /// The search tab carries a system identifier, so it is matched by reference.
    @available(iOS 18.0, *)
    private func uiTab(for identifier: String) -> UITab? {
        if identifier == Tab.search.identifier, let searchTab = searchTab as? UITab { return searchTab }
        return tab(forIdentifier: identifier)
    }

    private var selectedIdentifier: String {
        if #available(iOS 18.0, *), let selectedTab {
            return selectedTab === searchTab ? Tab.search.identifier : selectedTab.identifier
        }
        return (Self.legacyTab(at: selectedIndex) ?? .home).identifier
    }

    /// Switches the Library tab to another library, crossfading like the switcher always has.
    private func selectLibrary(_ sectionID: String) {
        guard #available(iOS 18.0, *),
              let tab = tab(forIdentifier: Self.libraryIdentifier(sectionID)),
              let group = tab.parent else { return }
        Haptics.selection()
        let duration = UIAccessibility.isReduceMotionEnabled ? 0 : 0.2
        UIView.transition(with: view, duration: duration, options: .transitionCrossDissolve) {
            self.select(group, child: tab)
        }
        updateWindowTitle()
    }

    // MARK: - Sidebar

    /// Goes where a row of the phone's sidebar points, once the sidebar is on its way out. A place with a tab of its own
    /// is shown in that tab; a page of You or of Crucible Server opens on top of the tab in front, so going back lands
    /// where the sidebar was pulled out.
    func go(to destination: SidebarOutline.Destination) {
        let front = currentNavigation ?? homeNavigation
        switch destination {
        case .home: select(.home)
        case .discover: select(.discover)
        case .resume(let id): homeScreen?.playLead(id)
        case .play(let id): homeScreen?.play(id: id)
        case .search: activateSearch()
        case .downloads: openDownloads()
        case .liveTV: _ = openLiveTV()
        case .requests: front.pushViewController(SeerrRequestsViewController(api: api), animated: true)
        case .allLibraries: select(.library)
        case .library(let id): showLibrary(id)
        case .you(let shortcut): front.pushViewController(shortcut.makeScreen(api: api), animated: true)
        case .settings: front.pushViewController(SettingsViewController(api: api), animated: true)
        case .plexServer: front.pushViewController(plexServerScreen(), animated: true)
        case .server: front.pushViewController(CompanionViewController.entry(), animated: true)
        case .serverSetup: front.pushViewController(CompanionViewController.invited(), animated: true)
        case .research:
            let research = PreviouslyOnRequest.client().map { SportsResearchViewController(source: $0) }
            front.pushViewController(research ?? CompanionViewController(), animated: true)
        }
    }

    /// A shortcut that needs Pro: Pro is offered for the shortcuts, and whoever takes it lands where the row goes.
    func goOnceUnlocked(_ destination: SidebarOutline.Destination) {
        ProAccess.shared.requestUnlock(.shortcuts) { [weak self] unlocked in
            guard unlocked else { return }
            self?.go(to: destination)
        }
    }

    /// About Crucible on top of the tab in front, as the foot of the sidebar opens it.
    func openAbout() {
        (currentNavigation ?? homeNavigation).pushViewController(AboutViewController(), animated: true)
    }

    /// Downloads has a tab only where the sidebar can hold it; a phone opens the list on the tab in front instead.
    private func openDownloads() {
        if #available(iOS 18.0, *), showsTabSidebar {
            select(.downloads)
            return
        }
        (currentNavigation ?? homeNavigation).pushViewController(DownloadsViewController(api: api), animated: true)
    }

    private func showLibrary(_ sectionID: String) {
        guard #available(iOS 18.0, *), let tab = tab(forIdentifier: Self.libraryIdentifier(sectionID)), let group = tab.parent else {
            select(.library)
            return
        }
        view.window?.endEditing(true)
        select(group, child: tab)
        updateWindowTitle()
    }

    func openMedia(ratingKey: String, mediaType: String) {
        if presentedViewController != nil {
            dismiss(animated: false)
        }
        open(.home)
        homeNavigation.pushViewController(Self.detail(api: api, ratingKey: ratingKey, mediaType: mediaType), animated: true)
    }

    /// Opens Statistics on the You tab, for the weekly recap and Year in Review notifications.
    func openStatistics(entry: StatsEntryPoint = .statistics) {
        if presentedViewController != nil { dismiss(animated: false) }
        show(StatisticsViewController(api: api, entry: entry), onTopOf: .you)
    }

    /// Opens Rate What You Watched on the Home tab for a rating reminder, with the title the reminder named first.
    func openRateWatched(leadingKey: String?) {
        if presentedViewController != nil { dismiss(animated: false) }
        show(RateWatchedViewController(api: api, leadingKey: leadingKey), onTopOf: .home)
    }

    private static func detail(api: APIClient, ratingKey: String, mediaType: String) -> UIViewController {
        mediaType == "show"
            ? ShowDetailViewController(api: api, showRatingKey: ratingKey)
            : MediaDetailViewController(api: api, ratingKey: ratingKey, mediaType: mediaType)
    }

    // MARK: - Windows

    func updateWindowTitle() {
        guard let scene = view.window?.windowScene else { return }
        let top = currentNavigation?.topViewController
        scene.title = top?.navigationItem.title ?? top?.title ?? currentNavigation?.title
    }

    /// What this window shows, so iPadOS reopens it on the same tab and title.
    func restorationActivity() -> NSUserActivity {
        let media: (ratingKey: String, mediaType: String)? =
            (currentNavigation?.topViewController as? MediaScreen)?.mediaRoute ?? nil
        return WindowActivity.make(tab: selectedIdentifier, media: media)
    }

    /// Opens what `activity` points at: a title (Spotlight, Handoff, Open in New Window) or a window's saved tab and title.
    func restore(from activity: NSUserActivity) {
        if let media = MediaActivity.route(activity) {
            openMedia(ratingKey: media.ratingKey, mediaType: media.mediaType)
            return
        }
        guard let state = WindowActivity.state(from: activity) else { return }
        select(identifier: state.tab)
        guard let media = state.media, !media.ratingKey.isEmpty, let navigation = currentNavigation else { return }
        navigation.pushViewController(Self.detail(api: api, ratingKey: media.ratingKey, mediaType: media.mediaType), animated: false)
        updateWindowTitle()
    }

    // MARK: - Commands

    /// The single entry point for every menu bar item and keyboard shortcut; see `AppCommand`.
    @objc func performCommand(_ sender: UICommand) {
        guard let command = AppCommand(sender: sender), canPerform(command) else { return }
        perform(command)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        guard action == #selector(performCommand(_:)) else { return super.canPerformAction(action, withSender: sender) }
        guard let command = AppCommand(sender: sender) else { return false }
        return canPerform(command)
    }

    override func validate(_ command: UICommand) {
        super.validate(command)
        guard let appCommand = AppCommand(sender: command) else { return }
        if appCommand == .eyeComfort { command.state = Preferences.eyeComfort == .off ? .off : .on }
        if appCommand == .skip {
            command.title = presentedPlayer?.skipTitle ?? appCommand.title
            return
        }
        if appCommand == .watchTogether, let player = presentedPlayer {
            command.title = player.togetherTitle ?? appCommand.title
            return
        }
        command.title = contentHandler?.title(for: appCommand) ?? appCommand.title
    }

    /// The player on screen in this window, which takes the skip and next-episode keys. On a phone held like a laptop the
    /// player is inside the screen that lays the deck under the fold, not presented on its own.
    private var presentedPlayer: PlayerCoordinator? {
        if let player = presentedViewController as? AVPlayerViewController {
            return player.delegate as? PlayerCoordinator
        }
        guard let screen = presentedViewController as? PlayerScreenViewController else { return nil }
        return screen.playerController.delegate as? PlayerCoordinator
    }

    /// The live channel on screen in this window, which takes the channel keys.
    private var presentedLivePlayer: LiveTVPlayerPresenter? {
        LiveTVPlayerPresenter.live(in: presentedViewController)
    }

    /// The screen on top of the selected tab, when it acts on commands about what it shows.
    private var contentHandler: CommandHandling? {
        currentNavigation?.topViewController as? CommandHandling
    }

    private var isShowingModal: Bool {
        guard let presented = presentedViewController else { return false }
        return !presented.isBeingDismissed
    }

    /// Whether Escape can close something in front: a player's own sheet, the player, a presented screen, or the mini player.
    private var canDismiss: Bool {
        guard !isEditingText else { return false }
        guard let presented = presentedViewController, !presented.isBeingDismissed else {
            return miniPlayer.docked != nil
        }
        if let sheet = presented.presentedViewController, !sheet.isBeingDismissed {
            return !sheet.isModalInPresentation
        }
        return !presented.isModalInPresentation
    }

    /// Whether a text field or text view is taking keys, so Escape belongs to the text system and must not close what is
    /// behind it.
    var isEditingText: Bool {
        guard let window = view.window else { return false }
        return Self.containsTextResponder(in: window)
    }

    private static func containsTextResponder(in view: UIView) -> Bool {
        if view.isFirstResponder, view is UITextInput { return true }
        return view.subviews.contains { containsTextResponder(in: $0) }
    }

    private func canPerform(_ command: AppCommand) -> Bool {
        switch command {
        case .newWindow: return UIApplication.shared.supportsMultipleScenes
        case .skip: return !isEditingText && presentedPlayer?.skipTitle != nil
        case .playNext: return !isEditingText && presentedPlayer?.offersNextEpisode == true
        case .rate where presentedPlayer != nil: return !isEditingText && presentedPlayer?.canOpenAfterword == true
        case .watchTogether where presentedPlayer != nil: return presentedPlayer?.togetherTitle != nil
        case .clip: return !isEditingText && presentedPlayer?.canOpenClipStudio == true
        case .play where presentedPlayer?.clipStudio != nil: return !isEditingText
        case .channelUp, .channelDown: return presentedLivePlayer != nil
        case .closePlayer: return presentedPlayer != nil || presentedLivePlayer != nil || miniPlayer.docked != nil
        case .dismiss: return canDismiss
        case .biggerText: return TextSizeControl.canGrow
        case .smallerText: return TextSizeControl.canShrink
        case .eyeComfort: return true
        case .standardText: return TextSizeControl.isAvailable && !TextSizeControl.isStandard
        default: break
        }
        guard !isShowingModal else { return false }
        switch command {
        case .home, .discover, .library, .downloads, .you, .search, .browseFolders, .statistics, .history, .surpriseMe, .settings, .resume:
            return true
        case .whatToWatch:
            return HostedBrain.isAvailable
        case .invite:
            return !HouseInvite.offered().isEmpty
        case .liveTV:
            return LiveTVPreferences.showsDestination
        case .back:
            return (currentNavigation?.viewControllers.count ?? 0) > 1
        case .switchServer:
            return !DemoMode.shared.isActive
        case .refresh, .largerPosters, .smallerPosters, .toggleWatched, .download, .watchTogether:
            return contentHandler?.canPerform(command) ?? false
        case .play, .rate:
            guard !isEditingText else { return false }
            return contentHandler?.canPerform(command) ?? false
        case .newWindow, .channelUp, .channelDown, .skip, .playNext, .clip, .closePlayer, .dismiss, .biggerText, .smallerText, .standardText, .eyeComfort:
            return false
        }
    }

    private func perform(_ command: AppCommand) {
        switch command {
        case .home: select(.home)
        case .discover: select(.discover)
        case .library: select(.library)
        case .liveTV: _ = openLiveTV()
        case .downloads: openDownloads()
        case .you: select(.you)
        case .search: activateSearch()
        case .back: currentNavigation?.popViewController(animated: true)
        case .dismiss: dismissTopmost()
        case .browseFolders: browseFolders()
        case .statistics: show(StatisticsViewController(api: api), onTopOf: .you)
        case .history: show(ActivityHistoryViewController(api: api), onTopOf: .you)
        case .settings: show(SettingsViewController(api: api), onTopOf: .you)
        case .surpriseMe:
            open(.home)
            homeScreen?.surprise(.any)
        case .whatToWatch:
            open(.home)
            homeScreen?.openWhatToWatch()
        case .switchServer: presentServerSwitcher()
        case .invite: InviteFlow.send(from: self)
        case .resume: OutsideRouter.carryOut(.resume, in: self)
        case .newWindow: WindowActivity.openWindow(for: nil, from: view.window?.windowScene)
        case .skip: presentedPlayer?.performShownSkip()
        case .playNext: presentedPlayer?.playOfferedNextEpisode()
        case .rate where presentedPlayer != nil: presentedPlayer?.toggleAfterword()
        case .watchTogether where presentedPlayer != nil: presentedPlayer?.toggleTogether()
        case .clip: presentedPlayer?.openClipStudio()
        case .play where presentedPlayer?.clipStudio != nil: presentedPlayer?.clipStudio?.screen.togglePlayback()
        case .channelUp: presentedLivePlayer?.zap(by: 1)
        case .channelDown: presentedLivePlayer?.zap(by: -1)
        case .closePlayer where presentedLivePlayer != nil: presentedLivePlayer?.close()
        case .closePlayer: (presentedPlayer ?? miniPlayer.docked)?.close()
        case .biggerText: TextSizeControl.grow()
        case .smallerText: TextSizeControl.shrink()
        case .standardText: TextSizeControl.reset()
        case .eyeComfort: EyeComfort.press()
        case .refresh, .largerPosters, .smallerPosters, .play, .toggleWatched, .download, .rate, .watchTogether:
            contentHandler?.perform(command)
        }
    }

    /// Escape closes what is in front, one layer at a time: a sheet the player has open, then the player, a presented screen,
    /// otherwise the mini player. A sheet that says it must stay (a server connecting, unsaved work) is left alone.
    private func dismissTopmost() {
        guard let presented = presentedViewController, !presented.isBeingDismissed else {
            miniPlayer.docked?.close()
            return
        }
        if presentedPlayer?.closeAfterword() == true { return }
        if let sheet = presented.presentedViewController, !sheet.isBeingDismissed {
            guard !sheet.isModalInPresentation else { return }
            sheet.dismiss(animated: true)
            return
        }
        if let live = presentedLivePlayer {
            live.close()
        } else if presentedPlayer != nil {
            presentedPlayer?.close()
        } else if !presented.isModalInPresentation {
            presented.dismiss(animated: true)
        }
    }

    /// Opens `screen` from the root of `tab`, unless that stack already shows one like it.
    private func show(_ screen: UIViewController, onTopOf tab: Tab) {
        let navigation = open(tab)
        guard type(of: navigation?.topViewController) != type(of: screen) else { return }
        navigation?.pushViewController(screen, animated: true)
    }

    /// Opens the folders of the library the Library tab is on, from wherever the command is given.
    private func browseFolders() {
        select(.library)
        guard let navigation = currentNavigation,
              let library = navigation.viewControllers.compactMap({ $0 as? LibraryViewController }).last else { return }
        navigation.popToViewController(library, animated: false)
        library.loadViewIfNeeded()
        library.openFolderBrowser()
    }

    private func activateSearch() {
        let navigation = open(.search)
        (navigation?.topViewController as? SearchViewController)?.activateSearchField()
    }

    private func presentServerSwitcher() {
        let setup = ServerSetupViewController(allowsCancel: true)
        setup.onConnected = { [weak self] _ in
            (self?.view.window?.windowScene?.delegate as? SceneDelegate)?.reconfigureRoot()
        }
        let navigation = UINavigationController(rootViewController: setup)
        navigation.modalPresentationStyle = .fullScreen
        present(navigation, animated: true)
    }
}

extension TabBarController: UITabBarControllerDelegate {
    /// Tapping the Library tab lands on the group itself, which has nothing of its own to show, so the tap picks its library instead.
    /// A tap on the one already in front goes back to its first screen, as UIKit does for a tab without a group.
    @available(iOS 18.0, *)
    func tabBarController(_ tabBarController: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
        guard let group = tab as? UITabGroup else { return true }
        let inFront = selectedTab
        if group.identifier == Self.youGroupIdentifier, let you = group.children.first {
            select(group, child: you)
        } else {
            select(group)
        }
        if selectedTab === inFront { currentNavigation?.popToRootViewController(animated: true) }
        return false
    }

    @available(iOS 18.0, *)
    func tabBarController(_ tabBarController: UITabBarController, didSelectTab selectedTab: UITab, previousTab: UITab?) {
        updateTabTint()
        updateWindowTitle()
    }

    /// The bar wears Discover's Trakt purple while that tab is in front, and the app's amber everywhere else.
    private func updateTabTint() {
        tabBar.tintColor = selectedIdentifier == Tab.discover.identifier ? DiscoveryPalette.accentText : Theme.Color.accent
    }

    @available(iOS 18.0, *)
    func tabBarController(
        _ tabBarController: UITabBarController,
        displayedViewControllersFor tab: UITab,
        proposedViewControllers: [UIViewController]
    ) -> [UIViewController] {
        guard let group = tab as? UITabGroup, !group.children.isEmpty,
              [Tab.library.identifier, Self.youGroupIdentifier, Self.serverGroupIdentifier].contains(group.identifier) else {
            return proposedViewControllers
        }
        return []
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        updateTabTint()
        updateWindowTitle()
    }
}

/// A detail screen whose title iPadOS can reopen in a restored or new window.
@MainActor
protocol MediaScreen: AnyObject {
    var mediaRoute: (ratingKey: String, mediaType: String)? { get }
}

/// The navigation stack of a tab: it names the window after the screen on top.
final class ContentNavigationController: UINavigationController, UINavigationControllerDelegate {
    override var childForStatusBarStyle: UIViewController? { topViewController }

    override func viewDidLoad() {
        super.viewDidLoad()
        delegate = self
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        viewControllers.first.map { sidebar?.offerButton(on: $0) }
    }

    func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        sidebar?.offerButton(on: viewController)
    }

    private var sidebar: MidgarSidebar? {
        (tabBarController as? TabBarController)?.homeSidebar
    }

    func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        guard let tabBar = tabBarController as? TabBarController, tabBar.selectedViewController === self else { return }
        tabBar.updateWindowTitle()
    }
}
