import Foundation
import MidgarCore

/// Signing in to a server that has accounts of its own, as every platform's screens show it: find the server, say who is watching,
/// done. The screens draw `step`, `nearby`, `code` and `message`, and redraw whenever `onChange` fires.
@MainActor
package final class ServerSignInModel {
    package enum Step: Sendable {
        /// Which server: those heard at home, or an address.
        case server
        /// Who is watching: the accounts the server shows, or a name.
        case viewer(ServerDoor, [JellyfinAccount])
    }

    package private(set) var step = Step.server
    package private(set) var nearby: [NearbyServer] = []
    /// What to approve on a device that is signed in, while the server takes codes.
    package private(set) var code: String?
    /// Why the last try came to nothing.
    package private(set) var message: String?
    package private(set) var isBusy = false
    package var onChange: (() -> Void)?

    private let known: [URL]
    private let knownID: String?
    private let onSignedIn: (ServerPass) -> Void
    private let search: @Sendable () -> AsyncStream<NearbyServer>
    private let find: @Sendable (String) async -> ServerDoor.Finding
    private var searching: Task<Void, Never>?
    private var trying: Task<Void, Never>?
    private var waiting: Task<Void, Never>?

    /// `known` is where a server the viewer used before, or is invited to, answers; it is opened without asking which. With `id` nobody
    /// else who answers there is taken for it.
    package init(
        known: [URL] = [],
        id: String? = nil,
        search: @escaping @Sendable () -> AsyncStream<NearbyServer> = { LocalServerSearch.servers() },
        find: @escaping @Sendable (String) async -> ServerDoor.Finding = { await ServerDoor.find($0) },
        onSignedIn: @escaping (ServerPass) -> Void
    ) {
        self.known = known
        knownID = id
        self.search = search
        self.find = find
        self.onSignedIn = onSignedIn
    }

    deinit {
        searching?.cancel()
        trying?.cancel()
        waiting?.cancel()
    }

    /// Listens for the servers at home.
    package func start() {
        guard searching == nil else { return }
        if !known.isEmpty { open(known.map(\.absoluteString), as: knownID, failing: ServerSignInCopy.nobody(at: known[0].host ?? "")) }
        searching = Task { [weak self, search] in
            for await server in search() {
                guard let self else { return }
                nearby.append(server)
                onChange?()
            }
        }
    }

    /// The screens are gone: nothing is asked of anyone any more.
    package func stop() {
        [searching, trying, waiting].forEach { $0?.cancel() }
        (searching, trying, waiting) = (nil, nil, nil)
    }

    package func open(_ server: NearbyServer) {
        open(server.addresses.map(\.absoluteString), failing: ServerSignInCopy.nobody(at: server.name))
    }

    package func open(_ address: String) {
        open([address], failing: ServerSignInCopy.nobody(at: address.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    private func open(_ addresses: [String], as id: String? = nil, failing nobody: String) {
        attempt { [find] in
            var message = nobody
            for address in addresses {
                switch await find(address) {
                case .open(let door) where id != nil && door.server.id != id: continue
                case .open(let door): return .step(.viewer(door, await door.accounts()))
                case .plex: message = ServerSignInCopy.isPlex
                case .notAnAddress: message = ServerSignInCopy.notAnAddress
                case .nobody: continue
                }
            }
            return .message(message)
        }
    }

    package func signIn(name: String, password: String) {
        guard case .viewer(let door, _) = step else { return }
        attempt {
            do {
                return .pass(try await door.enter(name: name.trimmingCharacters(in: .whitespaces), password: password))
            } catch {
                return .message(ServerSignInCopy.message(for: error as? ServerDoor.Refusal ?? .unreachable, door))
            }
        }
    }

    /// Back to choosing a server.
    package func back() {
        trying?.cancel()
        waiting?.cancel()
        (isBusy, code, message, step) = (false, nil, nil, .server)
        onChange?()
    }

    private enum Outcome: Sendable {
        case step(Step), pass(ServerPass), message(String)
    }

    private func attempt(_ work: @escaping @Sendable () async -> Outcome) {
        trying?.cancel()
        (isBusy, message) = (true, nil)
        onChange?()
        trying = Task { [weak self] in
            let outcome = await work()
            guard !Task.isCancelled, let self else { return }
            isBusy = false
            switch outcome {
            case .message(let text): message = text
            case .pass(let pass): return finish(pass)
            case .step(let next):
                step = next
                if case .viewer(let door, _) = next { wait(at: door) }
            }
            onChange?()
        }
    }

    /// Shows a code for as long as the viewer is asked who they are, a new one when it runs out.
    private func wait(at door: ServerDoor) {
        waiting?.cancel()
        waiting = Task { [weak self] in
            var isFresh = true
            while isFresh, !Task.isCancelled {
                isFresh = false
                for await state in door.code() {
                    guard !Task.isCancelled, let self else { return }
                    switch state {
                    case .waiting(let code):
                        self.code = code
                        onChange?()
                    case .expired: isFresh = true
                    case .approved(let pass): return finish(pass)
                    }
                }
            }
        }
    }

    private func finish(_ pass: ServerPass) {
        stop()
        onChange?()
        MidgarLog.notice("Signed in to \(pass.server.kind.name) \(pass.server.version ?? "")", category: .networking)
        onSignedIn(pass)
    }
}

/// The words of signing in to a server that has accounts of its own.
package enum ServerSignInCopy {
    package static let button = String(localized: "Use Jellyfin or Emby", comment: "Button on the sign-in screen, beside Sign in with Plex; Jellyfin and Emby are names")
    package static let plexButton = String(localized: "Sign in with Plex")
    /// For a viewer whose Plex account is signed in already.
    package static let plexAgainButton = String(localized: "Choose a Plex Server", comment: "Button that lists the servers of the signed-in Plex account")
    package static let tagline = String(localized: "Your own films and shows, beautifully.", comment: "One line under the app's name on the first screen")
    package static let serverTitle = String(localized: "Find Your Server", comment: "Title over the list of Jellyfin and Emby servers found at home")
    package static let serverBody = String(localized: "Choose a server on this network, or enter the address you open it with in a browser.", comment: "Under Find Your Server")
    package static let searching = String(localized: "Looking on this network…", comment: "While servers at home are looked for")
    package static let addressBody = String(localized: "Enter the address you open your server with in a browser.", comment: "Under the title of the screen that takes a Jellyfin or Emby address")
    package static let otherAccount = String(localized: "Another Account", comment: "Row under the accounts a server shows, for one it does not show")
    package static let passwordBody = String(localized: "The name and password you use on this server.", comment: "Beside the sign-in form")
    package static let addressPlaceholder = String(localized: "jellyfin.example.com or 192.168.1.20", comment: "Example server addresses in an empty field; keep the addresses")
    package static let continueButton = String(localized: "Continue")
    package static let name = String(localized: "Name", comment: "Field for the viewer's account name on their server")
    package static let password = String(localized: "Password")
    package static let signIn = String(localized: "Sign In")
    package static let codeTitle = String(localized: "Or sign in with a code", comment: "Over a six-digit code that is approved on another device")
    package static let notAnAddress = String(localized: "That isn't an address. Try something like jellyfin.example.com or 192.168.1.20.", comment: "Shown under the address field; keep the addresses")
    package static let isPlex = String(localized: "That's a Plex server. Go back and sign in with Plex.", comment: "The address typed for Jellyfin or Emby belongs to a Plex server")

    /// Under "Your sign-in expired" on a phone or tablet.
    package static func expired(_ server: String) -> String {
        String(localized: "Sign in to \(server) again to keep watching. Your downloads and settings stay here.", comment: "Under Your sign-in expired; the placeholder is the server's name")
    }

    package static func viewerTitle(_ door: ServerDoor) -> String {
        String(localized: "Sign In to \(door.name)", comment: "Title; the placeholder is the server's name")
    }

    package static func codeBody(_ door: ServerDoor) -> String {
        String(localized: "Open \(door.server.kind.name) where you're signed in, choose Quick Connect in your account's settings and enter this code.", comment: "How to approve the code; Quick Connect is Jellyfin's own name for it")
    }

    static func nobody(at place: String) -> String {
        String(localized: "No Jellyfin or Emby server answered at \(place). Check the address and that the server is on.", comment: "The placeholder is the address typed or the server's name")
    }

    static func message(for refusal: ServerDoor.Refusal, _ door: ServerDoor) -> String {
        switch refusal {
        case .wrongPassword: String(localized: "The name or the password is wrong.")
        case .notAllowed: String(localized: "\(door.name) doesn't let this account in. Ask whoever runs it.", comment: "The placeholder is the server's name")
        case .unreachable: String(localized: "\(door.name) didn't answer. Try again.", comment: "The placeholder is the server's name")
        }
    }
}
