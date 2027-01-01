import CrucibleCore
import UIKit

/// What the Apple TV offers on a channel made from the library: its airing's title from the start, now or on its own page, and
/// Make a Channel on a show's and a collection's own pages.
@MainActor
enum TVLibraryChannelActions {
    /// What the guide offers on a library channel besides watching it; nothing on any other channel.
    static func actions(for channel: LiveChannel, program: LiveProgram?, guide: LiveTVGuide, env: TVAppEnvironment, host: UIViewController) -> [UIAction] {
        LibraryChannelAction.offered(on: channel, program: program).map { action in
            UIAction(title: action.title, image: UIImage(systemName: action.symbol)) { [weak host] _ in
                guard let host else { return }
                switch action {
                case .fromStart: program?.libraryTitle.map { play($0, from: 0, env: env, over: host) }
                case .playNow: program?.libraryTitle.map { play($0, from: nil, env: env, over: host) }
                case .goToTitle:
                    guard let title = program?.libraryTitle else { return }
                    TVNavigation.push(TVScreens.screen(for: title.route, env: env), from: host)
                case .removeChannel: guide.remove(channel)
                }
            }
        }
    }

    /// Plays the title of an airing outside its channel, from `position`, or where the viewer left it without one.
    static func play(_ title: LiveLibraryTitle, from position: Double?, env: TVAppEnvironment, over host: UIViewController) {
        Task { [weak host] in
            do {
                let item = try await title.item(api: env.api)
                guard let host else { return }
                TVScreens.play(env, request: TVPlaybackRequest(item: item, resumeSeconds: position), from: host)
            } catch {
                host?.presentAlert(title: LiveTVCopy.failedTitle, message: ConnectionError.message(for: error))
            }
        }
    }

    /// Makes the channel of a show or a collection, or takes it away when there is one, and says so.
    static func toggle(_ maker: LibraryChannelMaker, host: UIViewController?) {
        maker.press { [weak host] message in
            if let message { host?.presentAlert(title: message) }
        }
    }

    static func makeAction(for item: PlexMetadata, host: UIViewController?) -> UIAction? {
        guard let maker = LibraryChannelMaker(item) else { return nil }
        return UIAction(title: maker.title, image: UIImage(systemName: maker.symbol)) { [weak host] _ in toggle(maker, host: host) }
    }
}
