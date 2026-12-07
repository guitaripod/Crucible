import CrucibleCore
@preconcurrency import UIKit

extension MediaDetailViewController: CommandHandling, MediaScreen {
    var mediaRoute: (ratingKey: String, mediaType: String) { (ratingKey, mediaType) }

    func canPerform(_ command: AppCommand) -> Bool {
        switch command {
        case .play, .toggleWatched: return model != nil
        case .rate: return model != nil && loadedFromServer
        case .download: return model.map { HomeMediaRules.isDownloadable($0.item) } ?? false
        case .refresh: return true
        default: return false
        }
    }

    func perform(_ command: AppCommand) {
        switch command {
        case .play: play()
        case .toggleWatched: toggleWatched()
        case .rate: rate()
        case .download:
            guard let model else { return }
            DetailDownload.performTap(for: model.item, from: self, sourceView: nil)
        case .refresh: loadData()
        default: break
        }
    }

    func title(for command: AppCommand) -> String? {
        switch command {
        case .play: return model?.playTitle
        case .toggleWatched: return model?.item.isWatched == true ? String(localized: "Mark as Unwatched") : String(localized: "Mark as Watched")
        case .download: return DetailDownload.commandTitle(for: ratingKey)
        default: return nil
        }
    }
}
