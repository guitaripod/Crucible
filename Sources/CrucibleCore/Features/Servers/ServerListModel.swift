import Foundation
import MidgarCore

/// The servers whose films and shows stand in the app as one library, as every platform's Server & Connection screen lists them.
///
/// ```swift
/// let servers = ServerListModel()
/// servers.onChange = { [weak self] in self?.render() }
/// servers.onRoster = { [weak self] in self?.reconnect() }
/// servers.start()
/// ```
@MainActor
package final class ServerListModel {
    package struct Row: Identifiable, Equatable, Sendable {
        package let id: String
        package let name: String
        package let detail: String
        package let tone: ConnectionTone
        /// The server the app opens with is changed with Switch Server, never taken away from under the others.
        package let canLeave: Bool
        /// It is here only for a move (`ServerMember.isGuest`), and can be kept.
        package let isGuest: Bool
    }

    package struct Environment: Sendable {
        package var first: @Sendable () -> PlexConnection? = { ServerBootstrap.connection() }
        package var roster = ServerRoster()
        /// Where the server of that kind and id answers, of the addresses given.
        package var find: @Sendable (_ member: ServerMember) async -> URL? = { await $0.answering() }

        package var inStep: @MainActor @Sendable () -> InStep = { .shared }

        package init() {}
    }

    /// The switch that keeps what was watched the same on all of them.
    package struct Step: Equatable, Sendable {
        package let isOn: Bool
        package let detail: String?
    }

    private enum Health { case asking, answering, silent }

    package var onChange: (() -> Void)?
    /// A server left: what is on screen was read from more servers than there are now.
    package var onRoster: (() -> Void)?

    private let environment: Environment
    private var health: [String: Health] = [:]
    private var asking: Task<Void, Never>?
    private var stepping: UUID?
    nonisolated(unsafe) private var owning: (any NSObjectProtocol)?

    package init(environment: Environment = Environment()) {
        self.environment = environment
    }

    deinit {
        asking?.cancel()
        owning.map { NotificationCenter.default.removeObserver($0) }
        Task { @MainActor [environment, stepping] in stepping.map(environment.inStep().stopObserving) }
    }

    package var rows: [Row] {
        let first = environment.first().map { row($0.asMember, canLeave: false) }
        return [first].compactMap(\.self) + environment.roster.members.map { row($0, canLeave: true) }
    }

    /// Nil with a single server in Home.
    package var step: Step? {
        let inStep = environment.inStep()
        return inStep.isOffered ? Step(isOn: inStep.isOn, detail: InStepCopy.detail(inStep.state)) : nil
    }

    package func setInStep(_ isOn: Bool) {
        environment.inStep().setOn(isOn)
        onChange?()
    }

    private func row(_ member: ServerMember, canLeave: Bool) -> Row {
        let state = health[member.id] ?? .asking
        let status = switch state {
        case .asking: ServerListCopy.asking
        case .answering: ServerListCopy.answering
        case .silent: ServerListCopy.silent
        }
        let tone: ConnectionTone = switch state {
        case .asking: .neutral
        case .answering: .ok
        case .silent: .failure
        }
        return Row(id: member.id, name: member.name, detail: [member.kind.name, member.isGuest ? ServerListCopy.guest : status].joined(separator: " · "), tone: tone, canLeave: canLeave, isGuest: member.isGuest)
    }

    /// Asks every server whether it is there, and follows who runs them: only its owner can invite somebody to a Plex server.
    package func start() {
        asking?.cancel()
        if owning == nil {
            owning = NotificationCenter.default.addObserver(forName: ServerOwnership.changed, object: nil, queue: nil) { [weak self] _ in
                Task { @MainActor in self?.onChange?() }
            }
        }
        if stepping == nil { stepping = environment.inStep().observe { [weak self] in self?.onChange?() } }
        let find = environment.find
        let members = [environment.first()?.asMember].compactMap(\.self) + environment.roster.members
        asking = Task { [weak self] in
            await withTaskGroup(of: (String, Bool).self) { group in
                for member in members { group.addTask { (member.id, await find(member) != nil) } }
                for await (id, answers) in group where !Task.isCancelled { self?.heard(id, answers) }
            }
        }
    }

    private func heard(_ id: String, _ answers: Bool) {
        health[id] = answers ? .answering : .silent
        onChange?()
    }

    package func stop() {
        asking?.cancel()
        stepping.map(environment.inStep().stopObserving)
        stepping = nil
        owning.map { NotificationCenter.default.removeObserver($0) }
        owning = nil
    }

    /// A server that is here only for a move stands in Home with the others from now on.
    package func keep(_ id: String) {
        guard let member = environment.roster.members.first(where: { $0.id == id }) else { return }
        environment.roster.keep(member.seat)
        ServerFleet.disband()
        onChange?()
        onRoster?()
    }

    /// Takes a server and everything of it out of the app. Nothing on the server changes.
    package func leave(_ id: String) {
        guard let member = environment.roster.members.first(where: { $0.id == id }) else { return }
        environment.roster.leave(member.seat)
        ServerFleet.disband()
        onChange?()
        onRoster?()
    }
}

package enum ServerListCopy {
    package static let title = String(localized: "Your Servers", comment: "Heading over the list of servers whose libraries the app shows as one")
    package static let footer = String(localized: "Films and shows from every server here stand in one Home, one search and one set of libraries.", comment: "Under the list of servers")
    /// `footer`, and what the switch under the servers does where there is one.
    package static func footer(hasStep: Bool) -> String { hasStep ? footer + "\n\n" + InStepCopy.footer : footer }

    package static let add = String(localized: "Add a Server", comment: "Button: one more server beside the ones here")
    package static let addBody = String(localized: "Sign in to one more server. It stands beside the ones you have.", comment: "Under Add a Server")
    package static let remove = String(localized: "Remove Server", comment: "Takes a server out of the app")
    package static let removeBody = String(localized: "Its films and shows leave Crucible on this device. Nothing on the server changes, and you can add it again.", comment: "Question before a server is taken out of the app")
    package static let keep = String(localized: "Show in Home", comment: "Button: a server that is here only to move house to or from joins the others")
    static let guest = String(localized: "Only for Move House", comment: "State of a server that takes part in a move and is not shown in Home")
    static let asking = String(localized: "Checking connection…")
    static let answering = String(localized: "Connected")
    static let silent = String(localized: "Not answering", comment: "State of a server that does not answer now")

    package static func removeTitle(_ name: String) -> String {
        String(localized: "Remove \(name)?", comment: "Question; the placeholder is the server's name")
    }
}
