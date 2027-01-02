import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// Inviting somebody to a server with a link, and being invited with one.
@MainActor
enum InviteFlow {
    /// Hands the link to one of the viewer's servers to the share sheet, asking which where there are several.
    static func send(from host: UIViewController) {
        let invites = HouseInvite.offered()
        guard invites.count > 1 else { return invites.first.map { send($0, from: host) } ?? () }
        let choice = UIAlertController(title: InviteCopy.which, message: nil, preferredStyle: .alert)
        for invite in invites {
            choice.addAction(UIAlertAction(title: invite.name, style: .default) { [weak host] _ in host.map { send(invite, from: $0) } })
        }
        choice.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        host.present(choice, animated: true)
    }

    /// Shares the link, after saying what whoever gets it will need when it does not work for everyone.
    private static func send(_ invite: HouseInvite, from host: UIViewController) {
        guard let note = InviteCopy.note(invite) else { return ShareActions.present([invite.url], from: host) }
        offer(invite, title: InviteCopy.title, message: note, from: host)
    }

    private static func offer(_ invite: HouseInvite, title: String, message: String, from host: UIViewController) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        let share = UIAlertAction(title: InviteCopy.share, style: .default) { [weak host] _ in host.map { ShareActions.present([invite.url], from: $0) } }
        alert.addAction(share)
        alert.preferredAction = share
        host.present(alert, animated: true)
    }

    /// Asks before going to a server a link leads to, since anyone can write one: its address is named, and nothing is asked of it yet.
    /// A phone that has the server, as one that scanned the code on the viewer's own Apple TV does, can send the link on.
    static func ask(about invite: HouseInvite, over host: UIViewController, take: @escaping (HouseInvite) -> Void) {
        let welcome = invite.welcome()
        MidgarLog.notice("Invite to a \(invite.kind.name) server: \(welcome)", category: .lifecycle)
        guard welcome != .here else { return offer(invite, title: invite.name, message: InviteCopy.here(invite), from: host) }
        let alert = UIAlertController(title: InviteCopy.question(invite), message: InviteCopy.questionBody(invite), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        let goOn = UIAlertAction(title: ServerSignInCopy.continueButton, style: .default) { _ in take(invite) }
        alert.addAction(goOn)
        alert.preferredAction = goOn
        host.present(alert, animated: true)
    }
}
