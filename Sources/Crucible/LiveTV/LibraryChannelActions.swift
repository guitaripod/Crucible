import CrucibleCore
import CrucibleDesign
import UIKit

/// The menus of the channels made from the library: what an airing's title can be done with, and Make a Channel on a show's and
/// a collection's own pages.
@MainActor
enum LibraryChannelActions {
    /// The player of the title started from a channel, kept while it plays.
    private static var player: PlayerCoordinator?

    /// What the guide offers on a library channel besides watching it; nothing on any other channel.
    static func elements(for channel: LiveChannel, program: LiveProgram?, guide: LiveTVGuide, host: UIViewController) -> [UIMenuElement] {
        guard let api = guide.context.api else { return [] }
        return LibraryChannelAction.offered(on: channel, program: program).map { action in
            UIAction(title: action.title, image: UIImage(systemName: action.symbol)) { [weak host] _ in
                guard let host else { return }
                switch action {
                case .fromStart: program?.libraryTitle.map { play($0, from: 0, api: api, over: host) }
                case .playNow: program?.libraryTitle.map { play($0, from: nil, api: api, over: host) }
                case .goToTitle:
                    guard let title = program?.libraryTitle else { return }
                    host.navigationController?.pushViewController(DetailRouter.viewController(for: title.route, api: api), animated: true)
                case .removeChannel: guide.remove(channel)
                }
            }
        }
    }

    /// Plays the title of an airing outside its channel, from `position`, or where the viewer left it without one.
    static func play(_ title: LiveLibraryTitle, from position: Double?, api: APIClient, over host: UIViewController) {
        Haptics.light()
        Task { [weak host] in
            do {
                let item = try await title.item(api: api)
                guard let host else { return }
                play(item, from: position, api: api, over: host)
            } catch {
                host?.presentSimpleAlert(title: LiveTVCopy.failedTitle, message: ConnectionError.message(for: error))
            }
        }
    }

    static func play(_ item: PlexMetadata, from position: Double?, api: APIClient, over host: UIViewController) {
        player = Theme.quickPlay(api: api, item: item, from: host, resumePosition: position)
    }

    /// The same as a button for a page's own bar, which turns into the other one when pressed.
    static func barButton(for item: PlexMetadata, host: UIViewController) -> UIBarButtonItem? {
        guard LibraryChannelMaker(item) != nil else { return nil }
        let button = UIBarButtonItem()
        func dress() {
            guard let maker = LibraryChannelMaker(item) else { return }
            button.image = UIImage(systemName: maker.symbol)
            button.title = maker.title
            button.accessibilityLabel = maker.title
        }
        button.primaryAction = UIAction { [weak host] _ in
            guard let maker = LibraryChannelMaker(item) else { return }
            maker.press { message in
                Haptics.success()
                dress()
                if let message { host?.presentSimpleAlert(title: message, message: "") }
            }
        }
        button.accessibilityIdentifier = "collection.channel"
        dress()
        return button
    }

    /// Make a Channel, or Remove Channel once there is one, for a show or a collection.
    static func makeAction(for item: PlexMetadata, host: UIViewController?) -> UIAction? {
        guard let maker = LibraryChannelMaker(item) else { return nil }
        return UIAction(title: maker.title, image: UIImage(systemName: maker.symbol)) { [weak host] _ in
            maker.press { message in
                Haptics.success()
                if let message { host?.presentSimpleAlert(title: message, message: "") }
            }
        }
    }
}
