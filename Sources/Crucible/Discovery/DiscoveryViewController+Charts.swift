import CrucibleCore
@preconcurrency import UIKit

extension DiscoveryViewController {
    func seeAllTitle(for shelf: DiscoveryShelf) -> String? {
        if case .chart = shelf.kind { return DiscoveryCopy.seeAll }
        return nil
    }

    func seeAll(_ shelf: DiscoveryShelf) {
        guard case .chart(let chart) = shelf.kind else { return }
        navigationController?.pushViewController(DiscoveryBrowseViewController(api: api, chart: chart, kind: kind), animated: true)
    }
}
