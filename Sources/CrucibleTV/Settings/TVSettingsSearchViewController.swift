import CrucibleCore
import CrucibleDesign
import UIKit

/// Settings search on Apple TV: asks for a word with the system keyboard, lists every setting on this Apple TV that
/// matches, and opens the category or destination of the one selected.
final class TVSettingsSearchViewController: TVSettingsScaffold {
    private static let queryRowID = "settings.search.query"
    private static let resultPrefix = "settings.search.result."

    private let env: TVAppEnvironment
    private let heading = TVSettingsHeading(title: String(localized: "Search Settings", comment: "Placeholder of the Settings search field"))
    private var query = ""
    private var results: [SettingsEntry] = []
    private var hasPrompted = false

    init(env: TVAppEnvironment) {
        self.env = env
        super.init()
        title = String(localized: "Search Settings", comment: "Placeholder of the Settings search field")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredFocusRowID: String? { Self.queryRowID }

    override func viewDidLoad() {
        super.viewDidLoad()
        installHeading(heading)
        refreshRows()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !hasPrompted else { return }
        hasPrompted = true
        promptForQuery()
    }

    override func rowDidSelect(_ id: String) {
        if id == Self.queryRowID {
            promptForQuery()
            return
        }
        guard let entry = results.first(where: { Self.resultPrefix + $0.id == id }) else { return }
        switch entry.item {
        case .destination(let destination):
            open(destination)
        case .preference, .action, .privacyStatement:
            TVNavigation.push(TVSettingsCategoryViewController(env: env, category: entry.category), from: self)
        }
    }

    private func promptForQuery() {
        presentTextEntry(
            title: String(localized: "Search Settings", comment: "Placeholder of the Settings search field"),
            text: query,
            confirmTitle: String(localized: "Search", comment: "Button that runs a search")
        ) { [weak self] typed in
            self?.search(typed)
        }
    }

    private func search(_ typed: String) {
        query = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        results = query.isEmpty ? [] : SettingsCatalog.search(query, on: .tv)
        refreshRows()
    }

    private func refreshRows() {
        var rows = [
            TVRowItem(
                id: Self.queryRowID,
                title: String(localized: "Search Settings", comment: "Placeholder of the Settings search field"),
                value: query.isEmpty ? nil : query,
                symbol: "magnifyingglass",
                accessory: .chevron
            ),
        ]
        guard !query.isEmpty else {
            setRows(rows)
            return
        }
        if results.isEmpty {
            rows.append(TVRowItem(
                id: "settings.search.empty",
                title: String(localized: "No Settings Found", comment: "Settings search empty state title"),
                subtitle: String(localized: "Try another word, like quality, subtitles or notifications.", comment: "Settings search empty state message"),
                symbol: "magnifyingglass",
                isStatic: true
            ))
        } else {
            rows += results.map { entry in
                TVRowItem(
                    id: Self.resultPrefix + entry.id,
                    title: entry.title,
                    subtitle: Self.breadcrumb(for: entry),
                    symbol: entry.symbol,
                    brand: Self.brand(of: entry),
                    accessory: .chevron
                )
            }
        }
        setRows(rows)
    }

    private static func breadcrumb(for entry: SettingsEntry) -> String {
        [entry.category.title(on: .tv), entry.section].compactMap { $0 }.joined(separator: " › ")
    }

    private static func brand(of entry: SettingsEntry) -> BrandMark? {
        switch entry.item {
        case .destination(.trakt): return .trakt
        case .destination(.seerr): return .seerr
        default: return nil
        }
    }

    private func open(_ destination: SettingsDestination) {
        let screen: UIViewController
        switch destination {
        case .homeRows: screen = TVHomeRowsViewController()
        case .tileSize: screen = TVTileSizeViewController(api: env.api)
        case .covers: screen = TVCoverSettingsViewController()
        case .eyeComfort: screen = TVEyeComfortViewController()
        case .libraries: screen = TVScreens.settings(env, page: .libraries)
        case .incompatibleTitles: screen = TVIncompatibleTitlesViewController(api: env.api)
        case .moveHouse: screen = TVMoveHouseViewController(env: env)
        case .serverConnection: screen = TVScreens.settings(env, page: .server)
        case .crucibleServer, .exactSkips: screen = TVCompanionViewController()
        case .titleRules: screen = TVTitleRulesListViewController(api: env.api)
        case .trakt: screen = TVTraktSettingsViewController()
        case .seerr: screen = TVSeerrSettingsViewController(env: env)
        case .liveTV: screen = TVLivePlaylistsViewController(showsDestinationSwitch: true)
        case .diagnostics: screen = TVScreens.settings(env, page: .diagnostics)
        case .about: screen = TVScreens.settings(env, page: .about)
        case .bugBoard:
            BugBoardDoor.current?.open(self)
            return
        case .rateApp: screen = TVShareViewController.rating()
        case .manageStorage, .notificationPermission, .sourceCode: return
        }
        TVNavigation.push(screen, from: self)
    }
}
