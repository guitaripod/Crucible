import CrucibleCore
import CrucibleDesign
import CrucibleStats
import MidgarCore
import os
@preconcurrency import UIKit

extension HomeViewController {
    /// What Home says when tonight's budget sets every title aside, with the way back to all of them.
    static func nothingFitsConfiguration(for arrangement: HomeArrangement) -> UIContentUnavailableConfiguration {
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: "moon.zzz")
        config.text = TonightCopy.nothingFitsTitle(arrangement.budget)
        config.secondaryText = TonightCopy.nothingFitsMessage(hidden: arrangement.setAside)
        var button = UIButton.Configuration.filled()
        button.title = TonightCopy.showEverything
        button.cornerStyle = .capsule
        button.baseBackgroundColor = Theme.Color.accent
        config.button = button
        config.buttonProperties.primaryAction = UIAction { _ in
            Haptics.selection()
            TonightBudgetStore.set(.any)
        }
        return config
    }

    static func emptyHomeConfiguration() -> UIContentUnavailableConfiguration {
        let copy = HomeStateCopy.empty(librariesAreFiltered: LibraryVisibility.isCustomized, rowsAreHidden: HomeLayout.contentRowsAreOff)
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: "play.rectangle")
        config.text = copy.title
        config.secondaryText = copy.message
        return config
    }

    /// Keeps cached content on screen when a refresh fails; only an empty Home shows the error.
    func showLoadError(_ error: Error) {
        guard feed.isEmpty else { return }
        if isShowingSkeleton {
            isShowingSkeleton = false
            dataSource.apply(NSDiffableDataSourceSnapshot<Section, Item>(), animatingDifferences: false)
        }
        let copy = HomeStateCopy.loadFailed(error)
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: "wifi.exclamationmark")
        config.text = copy.title
        config.secondaryText = copy.message
        config.button = ThemeButton.primaryConfiguration(title: String(localized: "Retry"))
        config.buttonProperties.primaryAction = UIAction { [weak self] _ in
            guard let self else { return }
            contentUnavailableConfiguration = nil
            showSkeleton()
            loadData()
        }
        contentUnavailableConfiguration = config
    }
}
