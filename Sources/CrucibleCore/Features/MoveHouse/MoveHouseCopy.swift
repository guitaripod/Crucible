import Foundation

/// The words of Move House, the same on every platform.
package enum MoveHouseCopy {
    /// One line of a list: a title and what there is to say about it.
    package struct Line: Identifiable, Hashable, Sendable {
        package let id: String
        package let title: String
        package let detail: String
    }

    /// Where the move is, as the screen's own words say it.
    package struct Status: Equatable, Sendable {
        package let title: String
        package let detail: String?
        /// How far it is, from 0 to 1, while something is under way.
        package let progress: Double?
        package let tone: ConnectionTone
        /// Whether the new server has all there is.
        var isThere = false

        /// How much of the path between the two servers is filled.
        package var path: Double { progress ?? (isThere ? 1 : 0) }
    }

    package static let title = String(localized: "Move House", comment: "Feature: takes what a viewer did on one media server to another")
    package static let symbol = "shippingbox"
    static let keywords = String(localized: "Plex, Jellyfin, Emby, switch, migrate, transfer, import, export, history, new server", comment: "Search keywords for Move House, comma separated")
    package static let rowDetail = String(localized: "Take what you watched to another server", comment: "Under Move House in the settings")
    package static let intro = String(localized: "What you watched, where you stopped, your stars and your lists go to another server. The old server is only read.", comment: "What Move House does")
    package static let from = String(localized: "From", comment: "Move House: the server everything is taken from")
    package static let to = String(localized: "To", comment: "Move House: the server everything is taken to")
    package static let chooseServer = String(localized: "Choose a Server", comment: "Move House: the server to move to is not chosen yet")
    package static let anotherServer = String(localized: "Another Server…", comment: "Move House: signs in to a server that is not in the app yet")
    package static let turnAround = String(localized: "Swap the Servers", comment: "Move House: the move goes the other way")
    package static let comingAlong = String(localized: "Coming Along", comment: "Heading over what Move House takes to the new server")
    package static let staysBehind = String(localized: "Stays Behind", comment: "Heading over what Move House cannot take to the new server")
    package static let foundByName = String(localized: "Found by Name", comment: "Heading over the titles Move House recognised by nothing but their name")
    package static let foundByNameBody = String(localized: "These were recognised by their name and year alone.", comment: "Under Found by Name")
    package static let signInBody = String(localized: "Sign in to the server you are moving to.", comment: "Under Move House, on the sign-in screen")

    package static func name(of belonging: Belonging) -> String {
        switch belonging {
        case .watched: String(localized: "Watched", comment: "Move House: what the viewer has watched")
        case .places: String(localized: "Where You Stopped", comment: "Move House: the titles the viewer is in the middle of")
        case .stars: String(localized: "Stars", comment: "Move House: the viewer's star ratings")
        case .playlists: String(localized: "Playlists")
        case .collections: String(localized: "Collections")
        }
    }

    package static func symbol(of belonging: Belonging) -> String {
        switch belonging {
        case .watched: "checkmark.circle"
        case .places: "pause.circle"
        case .stars: "star"
        case .playlists: "list.bullet"
        case .collections: "square.stack"
        }
    }

    @MainActor
    package static func title(of action: MoveHouseModel.Action, in model: MoveHouseModel) -> String {
        switch action {
        case .signIn: chooseServer
        case .move: String(localized: "Move", comment: "Button: starts taking everything to the new server")
        case .stop: String(localized: "Stop", comment: "Button: stops a move that is under way")
        case .again: [.halted, .failed(.stopped)].contains(model.stage) ? String(localized: "Go On", comment: "Button: a move that stopped goes on") : String(localized: "Try Again")
        case .open: String(localized: "Open Crucible with \(name(of: model.new))", comment: "Button after a move; the placeholder is the new server's name")
        }
    }

    @MainActor
    package static func status(of model: MoveHouseModel) -> Status {
        let name = name(of: model.new)
        switch model.stage {
        case .choosing: return Status(title: title, detail: intro, progress: nil, tone: .neutral)
        case .reading(let share): return Status(title: String(localized: "Reading Both Servers", comment: "Move House: under way"), detail: intro, progress: share, tone: .neutral)
        case .ready:
            guard model.plan?.isEmpty == false else {
                return Status(title: String(localized: "\(name) Knows It All", comment: "Move House has nothing to take along; the placeholder is a server"), detail: String(localized: "There is nothing left to take along.", comment: "Move House"), progress: nil, tone: .ok, isThere: true)
            }
            return Status(title: String(localized: "Ready to Move", comment: "Move House: both servers were read"), detail: note(on: model.new), progress: nil, tone: .ok)
        case .moving(let share):
            return Status(title: String(localized: "Moving to \(name)", comment: "Move House: under way; the placeholder is a server"), detail: String(localized: "Leave Crucible open until everything is there.", comment: "Move House: under way"), progress: share, tone: .neutral)
        case .done(let refused):
            return Status(title: String(localized: "Moved to \(name)", comment: "Move House is done; the placeholder is a server"), detail: refused == 0 ? nil : notTaken(refused, name), progress: nil, tone: refused == 0 ? .ok : .failure, isThere: true)
        case .halted:
            return Status(title: String(localized: "The Move Stopped", comment: "Move House was stopped half way by the viewer"), detail: goesOn, progress: nil, tone: .neutral)
        case .failed(.silent):
            return Status(title: String(localized: "A Server Didn’t Answer", comment: "Move House could not read a server"), detail: String(localized: "Nothing was changed.", comment: "Move House could not read a server"), progress: nil, tone: .failure)
        case .failed(.stopped):
            return Status(title: String(localized: "\(name) Stopped Answering", comment: "Move House stopped half way; the placeholder is a server"), detail: goesOn, progress: nil, tone: .failure)
        }
    }

    private static let goesOn = String(localized: "What is there stays there. The rest goes on from where it stopped.", comment: "Move House stopped half way")

    private static func notTaken(_ count: Int, _ name: String) -> String {
        String(localized: "\(name) did not take \(count) of them.", comment: "Move House is done; the first placeholder is a server and the second how many titles it refused")
    }

    /// What a server of that kind makes of what it is told.
    private static func note(on home: Home?) -> String? {
        switch home?.kind {
        case .plex: String(localized: "Plex takes no dates: everything counts as watched today, in the order you watched it.", comment: "Move House, to a Plex server")
        case .emby: String(localized: "Emby keeps no stars. They stay on this device.", comment: "Move House, to an Emby server")
        case .jellyfin, nil: nil
        }
    }

    /// What stays behind, a line for each title and list, and one for all collections when they were not even looked at.
    package static func behind(_ plan: MovePlan, to home: Home) -> [Line] {
        let collections = Line(
            id: "collections", title: name(of: .collections), detail: String(localized: "Only the owner of \(home.name) can make collections there.", comment: "Move House; the placeholder is a server")
        )
        return (plan.leavesCollections ? [collections] : []) + plan.missing.map { Line(id: $0.id, title: titled($0.name, $0.year), detail: detail($0.reason, home.name)) }
    }

    package static func guesses(_ plan: MovePlan) -> [Line] {
        plan.guesses.map { Line(id: $0.id, title: titled($0.name, $0.year), detail: titled($0.foundName, $0.foundYear)) }
    }

    private static func detail(_ reason: MovePlan.Note.Reason, _ name: String) -> String {
        switch reason {
        case .absent(nil): String(localized: "Not on \(name)", comment: "Move House: the placeholder is the server that does not have the film")
        case .absent(let episodes?): String(localized: "\(episodes) watched episodes are not on \(name)", comment: "Move House: the second placeholder is a server")
        case .short(let count): String(localized: "\(count) titles in it are not on \(name)", comment: "Move House: a playlist or a collection that arrives with fewer titles; the second placeholder is a server")
        case .smart: String(localized: "It fills itself by a rule", comment: "Move House: a playlist or a collection that cannot be taken along")
        }
    }

    private static func titled(_ name: String, _ year: Int?) -> String {
        guard let year, CommonTitle.year(in: name) == nil else { return name }
        return "\(name) (\(String(year)))"
    }

    private static func name(of home: Home?) -> String { home?.name ?? "" }
}
