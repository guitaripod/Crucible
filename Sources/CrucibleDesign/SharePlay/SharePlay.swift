import CrucibleCore
import GroupActivities
import MidgarCore
import UIKit
#if os(iOS)
import _GroupActivities_UIKit
#endif

/// FaceTime's part in Watch Together: offers a title to the people in a call, or lets the viewer choose whom to call, and comes into every group
/// that is made for Crucible, whoever made it.
@MainActor
package final class SharePlay: CallDoor {
    package static let shared = SharePlay()

    private let calls = GroupStateObserver()
    private var listening: Task<Void, Never>?

    private init() {}

    package var isInCall: Bool { calls.isEligibleForGroupSession }

    /// Listens for groups from now on, once there is a library to watch them from.
    package func open(api: APIClient) {
        Together.shared.door = self
        listening?.cancel()
        listening = Task { [weak self] in
            for await session in WatchActivity.sessions() { await self?.enter(session, api: api) }
        }
    }

    private func enter(_ session: GroupSession<WatchActivity>, api: APIClient) async {
        MidgarLog.notice("A group in a call: \(session.activity.title.identifier)", category: .playback)
        if UIApplication.shared.applicationState != .active { session.requestForegroundPresentation() }
        do { try await Together.shared.receive(SharePlayCall(session), api: api) } catch { TogetherMenu.alert(TogetherCopy.failure(error), over: screen) }
    }

    package func offer(_ title: CalledTitle) async throws -> CallAnswer {
        let activity = WatchActivity(title: title)
        guard isInCall else { return try await call(for: activity) }
        switch await activity.prepareForActivation() {
        case .activationPreferred:
            guard try await activity.activate() else { throw Together.Trouble.unanswered }
            return .shared
        case .activationDisabled: return .alone
        default: return .declined
        }
    }

    #if os(iOS)
    /// The system's own sheet to call or write to someone, which starts the call with the title in it.
    private func call(for activity: WatchActivity) async throws -> CallAnswer {
        let sheet = try GroupActivitySharingController(activity)
        guard let screen else { throw Together.Trouble.unanswered }
        screen.present(sheet, animated: true)
        return await sheet.result == .success ? .shared : .declined
    }
    #else
    private func call(for activity: WatchActivity) async throws -> CallAnswer { throw Together.Trouble.needsCall }
    #endif

    /// Whatever the viewer sees now, the player included.
    private var screen: UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        var top = (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.keyWindow?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}
