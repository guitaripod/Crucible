import CrucibleCore
import CrucibleDesign
import CrucibleStats
import MidgarCore
import UIKit

extension TVHomeViewController {
    func presentSurpriseMenu() {
        guard presentedViewController == nil else { return }
        let menu = UIAlertController(title: String(localized: "Surprise Me"), message: nil, preferredStyle: .alert)
        for kind in [SurpriseMe.Kind.any, .movie, .show] {
            menu.addAction(UIAlertAction(title: kind.menuTitle, style: .default) { [weak self] _ in self?.surprise(kind) })
        }
        menu.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(menu, animated: TVMotion.animationsEnabled)
    }

    func surprise(_ kind: SurpriseMe.Kind) {
        surpriseSlot.run { [weak self] in
            guard let self else { return }
            let pick: SurpriseMe.Target?
            do {
                pick = try await feed.surprise(kind)
            } catch let failure as SurpriseMe.LookupFailure {
                presentAlert(title: SurpriseMe.lookupFailedTitle, message: failure.message)
                return
            } catch {
                return
            }
            guard let pick else {
                presentAlert(title: SurpriseMe.nothingToPickTitle, message: SurpriseMe.nothingToPickMessage(for: kind))
                return
            }
            actions.open(pick, from: self)
        }
    }

    func showAll(_ bucket: HomeBucket) {
        let grid = TVHomeSeeAllViewController(
            env: env,
            bucket: bucket,
            title: feed.arrangement.title(for: bucket),
            items: feed.arrangement.shelf(for: bucket)
        ) { [weak self] in self?.reload() }
        grid.onAppear = { [weak self] in
            guard let self, serverState?.takeStale() == true else { return }
            reload()
        }
        if TVNavigation.push(grid, from: self) { seeAll = grid }
    }
}
