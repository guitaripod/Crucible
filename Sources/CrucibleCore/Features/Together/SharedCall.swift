import Foundation

/// What a call between Apple devices gives a group, as far as the group needs it: one title for everyone in it and one playhead, both kept by
/// the system, which also tells everyone who came, went or paused.
@MainActor
package protocol SharedCall: AnyObject {
    var onNews: (@MainActor (SharedCallNews) -> Void)? { get set }
    var id: String { get }
    /// What the group watches. Setting it turns everyone to it.
    var title: CalledTitle { get set }
    /// How many more devices are in the group.
    var others: Int { get }
    /// Comes into the group. Nothing is heard of it before.
    func join()
    func leave()
    /// Follows the group's playhead in the title called `identifier`. Where nobody is in that title yet, the playhead is as `order` says.
    func follow(_ identifier: String, from order: TogetherOrder)
    /// Follows no playhead: this device is in no title, or has nobody to keep in step with.
    func unfollow()
    func run()
    func hold()
    func move(to place: Double)
    /// This device has to load more of the title first. The playhead is not followed until `recover`.
    func stall()
    func recover()
    /// Has the call say again where the group is. While something it said is unanswered it says nothing new, and what this device wished in the
    /// meantime it takes for known.
    func recall()
}

/// What a call tells this device, with the times of its own clock.
package enum SharedCallNews {
    case title(CalledTitle)
    /// How many more devices are in the group now.
    case others(Int)
    case run(from: Double, at: Double)
    /// The playhead stands, at `place` where the call says so and where it just was otherwise.
    case hold(place: Double?)
    /// As `hold`, and it is to run soon: `isReady` has to be called once this device's picture could.
    case gather(place: Double?, isReady: @MainActor () -> Void)
    case over
}

/// The way into a call's group: the system's own sharing on Apple devices, and nothing where there is none.
@MainActor
package protocol CallDoor: AnyObject {
    /// Whether the viewer is in a call now, so that whoever they watch with is in it.
    var isInCall: Bool { get }
    /// Offers `title` to the people in the call, or has the viewer choose whom to call. A group that comes of it arrives like any other
    /// (`Together.receive`).
    func offer(_ title: CalledTitle) async throws -> CallAnswer
}

package enum CallAnswer: Sendable {
    case shared
    /// The viewer would rather watch it by themselves.
    case alone
    case declined
}
