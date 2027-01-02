import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// Plays a title somebody asked for away from the window, on another of the viewer's devices, through Siri or on a widget, over
/// whatever the window shows and in place of what played.
@MainActor
enum RemoteStart {
    private static var start: Task<Void, Never>?
    private static var coordinator: PlayerCoordinator?

    static func play(_ link: DeepLink, in tabBar: TabBarController) {
        if PlayerCoordinator.current?.goesOn(to: link.ratingKey) == true {
            start?.cancel()
            return
        }
        play(in: tabBar, finding: { try await $0.requestContainer(.metadata(ratingKey: link.ratingKey)).Metadata?.first })
    }

    /// Plays what `finding` finds: a film or an episode itself, a show from the episode its own Play button offers. When there is
    /// nothing to play, `otherwise` says what the window shows instead.
    static func play(
        in tabBar: TabBarController,
        finding: @escaping @Sendable (APIClient) async throws -> PlexMetadata?,
        otherwise: (@MainActor (TabBarController) -> Void)? = nil
    ) {
        start?.cancel()
        start = Task { [weak tabBar] in
            guard let api = tabBar?.api else { return }
            let found = await playable(finding, api: api)
            guard let tabBar, !Task.isCancelled else { return }
            guard let found else {
                MidgarLog.error("A title asked for from outside cannot be played", category: .playback)
                guard let otherwise else { return }
                await setAside(over: tabBar)
                return otherwise(tabBar)
            }
            await uncover(tabBar)
            guard !Task.isCancelled, let host = tabBar.currentNavigation?.topViewController ?? tabBar.open(.home)?.topViewController else { return }
            coordinator = Theme.quickPlay(api: api, item: found.item, from: host, resumePosition: found.position)
        }
    }

    /// Ends the title that plays and takes away whatever else covers the window.
    private static func uncover(_ tabBar: TabBarController) async {
        await PlayerCoordinator.current?.dismissPlayer()
        await dismissPresented(over: tabBar)
    }

    /// Clears the window for a page of the app. A title that plays shrinks into its bar and plays on, and ends only where there
    /// is no bar for it.
    static func setAside(over tabBar: TabBarController) async {
        if let player = PlayerCoordinator.current, !player.isDocked, !player.isInPiP, !player.minimize(animated: false) { await player.dismissPlayer() }
        await dismissPresented(over: tabBar)
    }

    private static func dismissPresented(over tabBar: TabBarController) async {
        guard tabBar.presentedViewController != nil else { return }
        await withCheckedContinuation { done in tabBar.dismiss(animated: false) { done.resume() } }
    }

    private static func playable(_ finding: @Sendable (APIClient) async throws -> PlexMetadata?, api: APIClient) async -> (item: PlexMetadata, position: Double?)? {
        guard let item = try? await finding(api) else { return nil }
        return await StartEpisode.start(of: item, api: api)
    }
}
