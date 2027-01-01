import AVFoundation
import Combine
import CrucibleCore
import GroupActivities
import MidgarCore

/// A group in a FaceTime call, with the system's playback coordinator for its playhead. The player itself stays Crucible's own: every viewer's
/// copy comes from another server, as a file or converted, and only the time in the title is the same for all of them.
@MainActor
final class SharePlayCall: NSObject, SharedCall {
    var onNews: (@MainActor (SharedCallNews) -> Void)?

    private let session: GroupSession<WatchActivity>
    private lazy var coordinator = AVDelegatingPlaybackCoordinator(playbackControlDelegate: self)
    private var suspension: AVCoordinatedPlaybackSuspension?
    private var watches: Set<AnyCancellable> = []

    init(_ session: GroupSession<WatchActivity>) {
        self.session = session
    }

    var id: String { session.id.uuidString }

    var title: CalledTitle {
        get { session.activity.title }
        set { session.activity = WatchActivity(title: newValue) }
    }

    var others: Int { session.activeParticipants.filter { $0 != session.localParticipant }.count }

    func join() {
        coordinator.pauseSnapsToMediaTimeOfOriginator = true
        coordinator.suspensionReasonsThatTriggerWaiting = [.stallRecovery]
        coordinator.coordinateWithSession(session)
        session.$activity.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] activity in
            MainActor.assumeIsolated { self?.onNews?(.title(activity.title)) }
        }.store(in: &watches)
        session.$activeParticipants.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self.map { $0.onNews?(.others($0.others)) } }
        }.store(in: &watches)
        session.$state.receive(on: DispatchQueue.main).sink { [weak self] state in
            guard case .invalidated(let reason) = state else { return }
            MidgarLog.notice("The call's group is over: \(reason)", category: .playback)
            MainActor.assumeIsolated { self?.onNews?(.over) }
        }.store(in: &watches)
        session.join()
    }

    func leave() {
        watches = []
        unfollow()
        session.leave()
    }

    func follow(_ identifier: String, from order: TogetherOrder) {
        coordinator.transitionToItem(withIdentifier: identifier, proposingInitialTimingBasedOn: try? Self.timebase(order))
    }

    func unfollow() {
        suspension?.end()
        suspension = nil
        coordinator.transitionToItem(withIdentifier: nil, proposingInitialTimingBasedOn: nil)
    }

    func run() { coordinator.coordinateRateChange(to: 1) }

    func hold() { coordinator.coordinateRateChange(to: 0) }

    func move(to place: Double) { coordinator.coordinateSeek(to: Self.time(place)) }

    func stall() {
        guard suspension == nil else { return }
        suspension = coordinator.beginSuspension(for: .stallRecovery)
    }

    func recover() {
        suspension?.end()
        suspension = nil
        recall()
    }

    func recall() { coordinator.reapplyCurrentItemStateToPlaybackControlDelegate() }

    private static func timebase(_ order: TogetherOrder) throws -> CMTimebase {
        let timebase = try CMTimebase(sourceClock: .hostTimeClock)
        switch order {
        case .run(let from, let at):
            try timebase.setRateAndAnchorTime(rate: 1, anchorTime: time(from), referenceTime: time(at))
        case .hold(let place), .gather(let place): try timebase.setTime(time(place))
        }
        return timebase
    }

    private static func time(_ place: Double) -> CMTime { CMTime(seconds: place, preferredTimescale: 1000) }

    /// Passes a command on in the order it came, unless the title it is for has been left. The system wants an answer to every one.
    private nonisolated func hear(_ command: AVDelegatingPlaybackCoordinatorPlaybackControlCommand, _ done: @escaping @Sendable () -> Void, waits: Bool = false, _ news: @escaping @MainActor @Sendable (SharePlayCall) -> SharedCallNews) {
        let title = command.expectedCurrentItemIdentifier
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.coordinator.currentItemIdentifier == title, let onNews = self.onNews else { return done() }
                onNews(news(self))
                if !waits { done() }
            }
        }
    }

    /// Where the system has the group now, if it says.
    private var place: Double? {
        let time = coordinator.expectedItemTime(atHostTime: CMClock.hostTimeClock.time)
        return time.isNumeric ? time.seconds : nil
    }
}

extension SharePlayCall: AVPlaybackCoordinatorPlaybackControlDelegate {
    nonisolated func playbackCoordinator(_ coordinator: AVDelegatingPlaybackCoordinator, didIssue command: AVDelegatingPlaybackCoordinatorPlayCommand, completionHandler: @escaping @Sendable () -> Void) {
        let (place, when) = (command.itemTime.seconds, command.hostClockTime.seconds)
        hear(command, completionHandler) { _ in .run(from: place, at: when) }
    }

    nonisolated func playbackCoordinator(_ coordinator: AVDelegatingPlaybackCoordinator, didIssue command: AVDelegatingPlaybackCoordinatorPauseCommand, completionHandler: @escaping @Sendable () -> Void) {
        let runsSoon = command.shouldBufferInAnticipationOfPlayback
        hear(command, completionHandler, waits: runsSoon) { runsSoon ? .gather(place: $0.place, isReady: completionHandler) : .hold(place: $0.place) }
    }

    nonisolated func playbackCoordinator(_ coordinator: AVDelegatingPlaybackCoordinator, didIssue command: AVDelegatingPlaybackCoordinatorSeekCommand, completionHandler: @escaping @Sendable () -> Void) {
        let (place, runsSoon) = (command.itemTime.seconds, command.shouldBufferInAnticipationOfPlayback)
        hear(command, completionHandler, waits: runsSoon) { _ in runsSoon ? .gather(place: place, isReady: completionHandler) : .hold(place: place) }
    }

    nonisolated func playbackCoordinator(_ coordinator: AVDelegatingPlaybackCoordinator, didIssue command: AVDelegatingPlaybackCoordinatorBufferingCommand, completionHandler: @escaping @Sendable () -> Void) {
        hear(command, completionHandler, waits: true) { .gather(place: $0.place, isReady: completionHandler) }
    }
}
