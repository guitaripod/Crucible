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
    /// watched state, when the viewer leaves. A page asked for in the player opens on top of it.
    static func play(_ env: TVAppEnvironment, request: TVPlaybackRequest, from presenter: UIViewController) {
        TVPlayerCoordinator.start(api: env.api, request: request.playbackRequest, from: presenter) { page, screen in
            if case .title(.show(let key, _)) = page, (TVNavigation.visibleScreen(under: screen) as? TVShowDetailViewController)?.showKey == key { return }
            let controller: UIViewController = switch page {
            case .title(let route): TVScreens.screen(for: route, env: env)
            case .person(let person, let castmates, let title): TVScreens.person(env, person: person, castmates: castmates, fromTitle: title)
            }
            if TVNavigation.push(controller, from: screen) || TVNavigation.push(controller, from: TVNavigation.visibleScreen(under: screen)) { return }
            guard case .title(.show(let key, _)) = page else { return }
            env.router.open(ratingKey: key, mediaType: "show")
        }
    }
}
