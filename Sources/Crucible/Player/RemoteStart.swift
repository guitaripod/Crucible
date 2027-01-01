import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// Plays a title another of the viewer's devices sent here, over whatever the window shows and in place of what played.
@MainActor
enum RemoteStart {
    private static var start: Task<Void, Never>?
    private static var coordinator: PlayerCoordinator?

    static func play(_ link: DeepLink, in tabBar: TabBarController) {
        start?.cancel()
        if PlayerCoordinator.current?.goesOn(to: link.ratingKey) == true { return }
        start = Task { [weak tabBar] in
            guard let api = tabBar?.api, let item = try? await api.requestContainer(.metadata(ratingKey: link.ratingKey)).Metadata?.first,
                  DeepLink.isPlayableType(item.mediaType), !Task.isCancelled else {
                MidgarLog.error("A title sent from another device cannot be played", category: .playback)
                return
            }
            await PlayerCoordinator.current?.dismissPlayer()
            guard let tabBar, !Task.isCancelled else { return }
            await clear(tabBar)
            guard let host = tabBar.currentNavigation?.topViewController ?? tabBar.open(.home)?.topViewController else { return }
            coordinator = Theme.quickPlay(api: api, item: item, from: host)
        }
    }

    private static func clear(_ tabBar: TabBarController) async {
        guard tabBar.presentedViewController != nil else { return }
        await withCheckedContinuation { done in tabBar.dismiss(animated: false) { done.resume() } }
    }
}
