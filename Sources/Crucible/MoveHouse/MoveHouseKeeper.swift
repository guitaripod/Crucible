import BackgroundTasks
import CrucibleCore
import MidgarCore
import UIKit

/// Keeps a move going when the viewer leaves the app. iOS 26 shows how far it is and lets it finish; before that it has the half minute
/// every app gets, in which most moves end. A move that is cut short goes on from where it was, so nothing is lost either way.
@MainActor
final class MoveHouseKeeper {
    private static let identifier = "com.guitaripod.crucible.move.continued"
    private static let steps: Int64 = 100
    private static weak var current: MoveHouseKeeper?
    private static var isRegistered = false

    private var task: AnyObject?
    private var grace = UIBackgroundTaskIdentifier.invalid
    private var title = ""
    private var step: Int64 = 0
    private var onExpired: (() -> Void)?

    func begin(title: String, onExpired: @escaping () -> Void) {
        self.title = title
        self.onExpired = onExpired
        step = 0
        UIApplication.shared.isIdleTimerDisabled = true
        grace = UIApplication.shared.beginBackgroundTask(withName: "Move House") { [weak self] in self?.endGrace() }
        if #available(iOS 26.0, *), !ProcessInfo.processInfo.isiOSAppOnMac { submit() }
    }

    func reached(_ share: Double) {
        step = Int64(share * Double(Self.steps))
        guard #available(iOS 26.0, *), let task = task as? BGContinuedProcessingTask else { return }
        task.progress.completedUnitCount = step
    }

    func end(isDone: Bool) {
        UIApplication.shared.isIdleTimerDisabled = false
        onExpired = nil
        endGrace()
        guard #available(iOS 26.0, *), let task = task as? BGContinuedProcessingTask else { return }
        self.task = nil
        task.setTaskCompleted(success: isDone)
    }

    private func endGrace() {
        guard grace != .invalid else { return }
        UIApplication.shared.endBackgroundTask(grace)
        grace = .invalid
    }

    @available(iOS 26.0, *)
    private func submit() {
        Self.current = self
        if !Self.isRegistered {
            Self.isRegistered = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.identifier, using: .main) { task in
                guard let task = task as? BGContinuedProcessingTask else { return task.setTaskCompleted(success: false) }
                Task { @MainActor in Self.adopt(task) }
            }
        }
        let request = BGContinuedProcessingTaskRequest(identifier: Self.identifier, title: MoveHouseCopy.title, subtitle: title)
        request.strategy = .fail
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            MidgarLog.error("The move will not go on in the background: \(error as NSError)", category: .lifecycle)
        }
    }

    @available(iOS 26.0, *)
    private static func adopt(_ task: BGContinuedProcessingTask) {
        guard let keeper = current, keeper.onExpired != nil else { return task.setTaskCompleted(success: true) }
        keeper.task = task
        task.progress.totalUnitCount = steps
        task.progress.completedUnitCount = keeper.step
        task.expirationHandler = {
            Task { @MainActor in
                keeper.onExpired?()
                keeper.end(isDone: false)
            }
        }
    }
}
