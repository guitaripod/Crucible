import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

extension MediaDetailViewController: CommandHandling, MediaScreen {
    /// A server title's page reopens itself; a discovery title reopens its Plex page once availability names one, and
    /// otherwise comes back on its tab rather than a synthetic key.
    var mediaRoute: (ratingKey: String, mediaType: String)? {
        if let discovery {
            return availability.ratingKey.map { ($0, discovery.kind.plexType) }
        }
        return (ratingKey, mediaType)
    }

    func canPerform(_ command: AppCommand) -> Bool {
        switch command {
        case .play: return model != nil
        case .toggleWatched: return model != nil && discovery == nil
        case .rate: return model != nil && loadedFromServer && discovery == nil
        case .download: return discovery == nil && (model.map { HomeMediaRules.isDownloadable($0.item) } ?? false)
        case .watchTogether: return discovery == nil && (model.map { Together.canStart($0.item) } ?? false)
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
            guard discovery == nil, let model else { return }
            DetailDownload.performTap(for: model.item, from: self, sourceView: nil)
        case .watchTogether: model.map { TogetherMenu.begin($0.item, api: api) { [weak self] in self } }
        case .refresh: refreshPage()
        default: break
        }
    }

    func title(for command: AppCommand) -> String? {
        switch command {
        case .play:
            if discovery != nil { return discoveryRequestState.title }
            return model?.playTitle
        case .toggleWatched: return model?.item.isWatched == true ? String(localized: "Mark as Unwatched") : String(localized: "Mark as Watched")
        case .download: return DetailDownload.commandTitle(for: ratingKey)
        default: return nil
        }
    }

    /// Ctrl+R on a page forgets that page's Trakt related titles before reading it again; a discovery title also forgets
    /// its own cached answer and where it stands.
    func refreshPage() {
        discoveryStateTask?.cancel()
        if let discovery {
            DiscoveryStore.shared.invalidate(discovery)
            DiscoveryAvailabilityBook.shared.invalidate(discovery)
        } else if let model {
            RelatedTitlesStore.shared.invalidate(model.item)
        }
        loadData()
    }
}
