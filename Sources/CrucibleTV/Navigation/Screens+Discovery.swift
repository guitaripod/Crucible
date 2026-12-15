import CrucibleCore
import UIKit

extension TVScreens {
    static func discover(_ env: TVAppEnvironment) -> UIViewController {
        TVDiscoverViewController(env: env)
    }

    static func discoverSearch(_ env: TVAppEnvironment) -> UIViewController {
        let results = TVDiscoverSearchViewController(env: env)
        let searchController = UISearchController(searchResultsController: results)
        searchController.searchResultsUpdater = results
        searchController.searchBar.placeholder = DiscoveryCopy.searchPlaceholder
        searchController.searchBar.autocapitalizationType = .none
        searchController.searchBar.autocorrectionType = .no
        searchController.searchBar.spellCheckingType = .no
        searchController.searchBar.accessibilityIdentifier = "discover.search.field"
        searchController.searchBar.delegate = results
        let container = UISearchContainerViewController(searchController: searchController)
        container.title = DiscoveryCopy.searchTitle
        results.searchController = searchController
        results.host = container
        return container
    }

    static func discoverBrowse(_ env: TVAppEnvironment, chart: DiscoveryChart, kind: DiscoveryKind) -> UIViewController {
        TVDiscoverBrowseViewController(env: env, chart: chart, kind: kind)
    }
}
