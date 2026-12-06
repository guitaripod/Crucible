import Foundation

/// The paired Crucible Server at a glance, as the sidebar's card shows it: its name, whether it answers and with which
/// model, and the tallies worth a look.
package struct ServerCard: Hashable, Sendable {
    package enum Health: String, Sendable {
        /// Not asked yet since the app came up.
        case asking
        case ready
        /// The server, or the model it writes with, does not answer.
        case trouble
    }

    package var name: String
    package var health: Health
    /// "Ready · gemma4-26b", "Not answering", or "Checking…".
    package var status: String
    /// At most two tallies of more than one, which their plural names read right for: "14 Recaps Written".
    package var tallies: [String]

    package init(name: String, health: Health = .asking, status: String = CompanionCopy.checking, tallies: [String] = []) {
        self.name = name
        self.health = health
        self.status = status
        self.tallies = tallies
    }

    /// The card before the server has answered.
    package init(server: CompanionServer) {
        self.init(name: server.name)
    }

    /// The card from what the server last said about itself.
    package init(_ overview: CrucibleServerOverview) {
        let name = overview.hello?.name ?? overview.server.name
        let tallies = overview.stats.filter { $0.value > 1 }.prefix(2).map { "\($0.formattedValue) \($0.label)" }
        guard overview.answers else {
            self.init(name: name, health: .trouble, status: ServerCardCopy.notAnswering, tallies: Array(tallies))
            return
        }
        guard let brain = overview.brain else {
            self.init(name: name, tallies: Array(tallies))
            return
        }
        let modelAnswers = brain.model == nil || brain.reachable
        self.init(name: name, health: modelAnswers ? .ready : .trouble,
                  status: modelAnswers ? CompanionCopy.status(brain) : ServerCardCopy.modelSilent, tallies: Array(tallies))
    }

    /// What VoiceOver reads for the whole card.
    package var spokenLabel: String {
        ([name, status] + tallies).joined(separator: ", ")
    }
}

/// The words of Crucible Server's card in the sidebar.
package enum ServerCardCopy {
    package static let setUp = String(localized: "Set Up Crucible Server", comment: "Sidebar card and button that starts setting up Crucible Server")
    package static let invitationTitle = String(localized: "Skips that land exactly", comment: "Headline of the sidebar card that invites setting up Crucible Server: skipping an intro lands on the exact frame")
    package static let invitationBody = String(
        localized: "And a Previously On before you press play. Free, on the computer with Plex, in about two minutes.",
        comment: "Body of the sidebar card that invites setting up Crucible Server; follows the headline Skips that land exactly"
    )
    package static let invitationAction = String(localized: "Set Up", comment: "Button on the sidebar card that starts setting up Crucible Server")
    package static let notAnswering = String(localized: "Not answering", comment: "Crucible Server card status when the server cannot be reached")
    package static let modelSilent = String(localized: "Its model isn't answering", comment: "Crucible Server card status when the server answers but its model does not")
}
