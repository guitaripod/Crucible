import CrucibleCore
import UIKit

extension TVScreens {
    /// Plays `item` as a Play button does: a show or season starts the episode its page's Play button offers
    /// (`StartEpisode`), anything else plays itself, from `resumeSeconds` when given.
    static func playTitle(_ env: TVAppEnvironment, item: PlexMetadata, resumeSeconds: Double? = nil, from presenter: UIViewController) {
        guard StartEpisode.applies(to: item) else {
            play(env, request: TVPlaybackRequest(item: item, resumeSeconds: resumeSeconds), from: presenter)
            return
        }
        Task { @MainActor [weak presenter] in
            guard let found = await StartEpisode.find(item, api: env.api), let presenter else { return }
            play(env, request: TVPlaybackRequest(item: found.episode, resumeSeconds: StartEpisode.position(for: found)), from: presenter)
        }
    }

    /// Plays an item in the system player on top of `presenter` and returns to it, with fresh
    /// watched state, when the viewer leaves. A show picked at the end of playback opens on top of it.
    static func play(_ env: TVAppEnvironment, request: TVPlaybackRequest, from presenter: UIViewController) {
        TVPlayerCoordinator.start(api: env.api, request: request.playbackRequest, from: presenter) { route, screen in
            if !TVNavigation.push(TVScreens.screen(for: route, env: env), from: screen), case .show(let key, _) = route {
                env.router.open(ratingKey: key, mediaType: "show")
            }
        }
    }
}
