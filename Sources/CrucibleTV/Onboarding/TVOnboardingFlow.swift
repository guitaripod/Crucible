import CrucibleCore
import UIKit

/// The route through onboarding: Welcome, the link code, server choice and add by address. Every
/// screen holds the flow and reports what the person did; the flow decides where to go next and
/// hands the saved connection to whoever presented onboarding.
@MainActor
final class TVOnboardingFlow {
    let mode: TVOnboardingMode
    /// Whether the server becomes the first one, stands beside the others or only takes part in a move.
    var purpose: ServerPurpose {
        switch mode {
        case .addServer: .beside
        case .moveHouse: .moving
        case .signIn, .switchServer, .reauthenticate: .first
        }
    }

    /// Whether the app is signed in already and hears of one more server, whose kind is asked first.
    private var isAnother: Bool { mode == .addServer || mode == .moveHouse }

    private let onConnected: @MainActor (PlexConnection) -> Void

    init(mode: TVOnboardingMode, onConnected: @escaping @MainActor (PlexConnection) -> Void) {
        self.mode = mode
        self.onConnected = onConnected
    }

    /// Sign-in starts at Welcome. Switching servers starts at the server list for the saved
    /// account, or at Welcome when there is no account to list servers for. Signing in again
    /// starts at the link code, or at the server itself when it has accounts of its own. Adding a server starts at the choice of its kind.
    func makeRoot() -> UIViewController {
        switch mode {
        case .signIn, .addServer, .moveHouse:
            return TVWelcomeViewController(flow: self)
        case .reauthenticate:
            return ServerKind.ofFirst == .plex ? TVLinkViewController(flow: self) : findServer(known: ServerPurpose.knownAddresses)
        case .switchServer:
            guard let token = ServerBootstrap.accountToken else {
                return TVWelcomeViewController(flow: self)
            }
            return TVChooseServerViewController(flow: self, token: token)
        }
    }

    /// Jellyfin and Emby: the server is found and signed in to without plex.tv.
    func beginOwnServer(from screen: UIViewController) {
        screen.navigationController?.pushViewController(findServer(), animated: true)
    }

    private func findServer(known: [URL] = []) -> UIViewController {
        TVFindServerViewController(model: ServerSignInModel(known: known) { [purpose, onConnected] pass in
            purpose.admit(pass).map(onConnected)
        })
    }

    /// Plex: the code, or straight to the servers of an account that is signed in already.
    func beginSignIn(from screen: UIViewController) {
        if isAnother, screen is TVWelcomeViewController, let token = ServerBootstrap.accountToken {
            screen.navigationController?.pushViewController(TVChooseServerViewController(flow: self, token: token), animated: true)
            return
        }
        screen.navigationController?.pushViewController(TVLinkViewController(flow: self), animated: true)
    }

    /// The account token is saved: the link screen is replaced by the server list, so Back from
    /// the list returns to where sign-in started and never to a dead code.
    func didSignIn(token: String, from screen: UIViewController) {
        guard let navigation = screen.navigationController else { return }
        let servers = TVChooseServerViewController(flow: self, token: token)
        let remaining = navigation.viewControllers.filter { $0 !== screen }
        let keepsRoot = (mode == .signIn || isAnother) && remaining.first is TVWelcomeViewController
        navigation.setViewControllers((keepsRoot ? remaining : []) + [servers], animated: true)
    }

    func addByAddress(token: String, known: ServerChoice?, message: String?, from screen: UIViewController) {
        let address = TVAddressViewController(flow: self, token: token, known: known, message: message)
        screen.navigationController?.pushViewController(address, animated: true)
    }

    /// The person backed out of the server list before any server was connected: the account
    /// token saved when the code was approved must not outlive the sign-in they walked away from.
    func abandonSignIn() {
        guard mode == .signIn else { return }
        AccountSessionReset.signOut(.tv)
    }

    func didConnect(_ connection: PlexConnection) {
        onConnected(connection)
    }
}
