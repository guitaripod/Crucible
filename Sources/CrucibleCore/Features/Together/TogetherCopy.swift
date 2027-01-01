import Foundation

/// The words of watching together, the same on every platform.
package enum TogetherCopy {
    package static let symbol = "person.2"

    package static var title: String { String(localized: "Watch Together", comment: "Watching one title with others, each on their own device, at the same moment") }
    package static var eyebrow: String { String(localized: "WATCH TOGETHER", comment: "Small heading in capitals over an invitation to a group that watches a title together") }
    package static var startHint: String { String(localized: "Everyone on this server can join from their Home.", comment: "Watch Together: what starting a group does") }
    package static var leave: String { String(localized: "Leave the Group", comment: "Watch Together: goes on watching alone") }
    package static var join: String { String(localized: "Join", comment: "Watch Together: button that joins a group of viewers") }
    package static var alone: String { String(localized: "Waiting for someone to join", comment: "Watch Together: shown in the player while nobody else is in the group") }
    package static var waiting: String { String(localized: "Waiting for the others", comment: "Watch Together: shown while another viewer's player is still loading") }

    package static var oneSpeed: String { String(localized: "Groups watch at normal speed", comment: "Watch Together: shown where the playback speed is chosen, which a group does not offer") }

    package static func with(_ names: [String]) -> String {
        String(localized: "With \(names.formatted(.list(type: .and)))", comment: "Watch Together: who is in the group; the names of the other viewers are inserted")
    }

    package static func with(_ count: Int) -> String {
        String(localized: "With \(count) others", comment: "Watch Together: how many other people are in a group in a FaceTime call, where only the system knows their names")
    }

    package static var needsCall: String { String(localized: "Start a FaceTime call first, here or on your iPhone. Everyone in it who has Crucible can then watch with you from their own server.", comment: "Watch Together on Apple TV: shown when nobody is in a call yet") }

    package static func joined(_ name: String) -> String { String(localized: "\(name) joined the group", comment: "Watch Together") }

    package static func left(_ name: String) -> String { String(localized: "\(name) left the group", comment: "Watch Together") }

    package static func over(_ end: TogetherEnd) -> String {
        switch end {
        case .left, .gone: String(localized: "The group is over.", comment: "Watch Together: the group this device was in, or wanted to join, no longer exists")
        case .denied: String(localized: "The group watches something from a library you do not have.", comment: "Watch Together: why a viewer cannot join a group")
        case .missing(let name): String(localized: "None of your servers has “\(name)”.", comment: "Watch Together: the group in a FaceTime call watches a title this viewer does not have; the title is inserted")
        case .refused: String(localized: "The server did not let you in. Its owner decides who may watch together.", comment: "Watch Together: the server refused to start or join a group")
        }
    }

    package static func failure(_ error: any Error) -> String {
        if case Together.Trouble.over(let end) = error { return over(end) }
        if case Together.Trouble.needsCall = error { return needsCall }
        if case APIError.httpError(let status, _) = error, status == 403 { return over(.refused) }
        return ConnectionError.message(for: error)
    }

    /// What a group is called that watches this title, which is how others find it.
    package static func name(show: String?, title: String) -> String { [show, title].compactMap(\.self).joined(separator: " · ") }
}
