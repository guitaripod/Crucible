import CrucibleCore
import CrucibleDesign
import CrucibleStats
@preconcurrency import UIKit

extension StatisticsViewController {
    /// The guided walk through the data. Its last stop opens One View, so the path ends in the card the
    /// viewer can keep and share rather than in a dead end.
    func openPath() {
        guard !page.isEmpty else { return }
        let journey = StatsJourneyViewController(page: page, api: api) { [weak self] in
            self?.openOneView()
        }
        present(journey, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    /// One View: the pickable, shareable card. Presented as a sheet on iPhone and a form sheet on iPad.
    func openOneView() {
        guard !page.isEmpty else { return }
        guard presentedViewController == nil else {
            dismiss(animated: true) { [weak self] in self?.openOneView() }
            return
        }
        let oneView = StatsOneViewViewController(page: page, api: api)
        let navigation = UINavigationController(rootViewController: oneView)
        navigation.modalPresentationStyle = .pageSheet
        navigation.sheetPresentationController?.prefersGrabberVisible = true
        navigation.sheetPresentationController?.preferredCornerRadius = 24
        present(navigation, animated: true)
    }
}
