import Foundation

/// Viewers who watch one title at the same time.
package struct TogetherGroup: Codable, Sendable, Equatable, Identifiable {
    package let id: String
    package let name: String
    package internal(set) var people: [String]
    /// How many more watch whose names only the system knows, which is everyone else in a call.
    package internal(set) var unnamed = 0

    private enum CodingKeys: String, CodingKey { case id, name, people }

    func marked(for seat: ServerSeat) -> TogetherGroup { TogetherGroup(id: seat.marked(id: id), name: name, people: people) }
}

/// Why this device is in a group no longer.
package enum TogetherEnd: Sendable, Equatable {
    case left
    /// The group was over before this device came.
    case gone
    /// Something the group watches is in a library this viewer does not see.
    case denied
    /// None of this viewer's servers has the title, which the group calls by this name.
    case missing(String)
    /// The server cannot be reached, or lets this viewer start no groups.
    case refused
}

/// What a group tells its members, with the times of this device's own clock.
package enum TogetherNews: Sendable, Equatable {
    case joined(TogetherGroup)
    case person(String, isHere: Bool)
    /// How many others there are, where nobody says who.
    case others(Int)
    /// The group turned to another title, and begins it at `place`.
    case title(ratingKey: String, place: Double)
    case order(TogetherOrder)
    case stopped
    case over(TogetherEnd)
}

/// One way for the members of a group to hear of each other: a server that keeps groups, or a call between Apple devices.
@MainActor
package protocol TogetherLine: AnyObject {
    var onNews: (@MainActor (TogetherNews) -> Void)? { get set }
    /// `wish` is for the whole group, which answers with an order.
    func ask(_ wish: TogetherWish)
    func ready(at place: Double)
    func waiting(at place: Double)
    /// Whether everyone in the group could see the title, which another server than the group's has not.
    func canShow(_ ratingKey: String) -> Bool
    /// Turns the group to another title.
    func show(_ ratingKey: String, at place: Double)
    func leave()
}

/// The player a group is kept in step with.
@MainActor
package protocol TogetherPlayer: AnyObject {
    /// Nil while it says nothing of what its viewer wants: the title ended, or the app is in the middle of something itself.
    var togetherReading: TogetherReading? { get }
    /// Does one of the steps that are for a player.
    func take(_ step: TogetherStep)
    /// This device is in a group now, or no longer, or someone else came or went.
    func groupChanged()
}
