import Foundation
import MidgarCore

/// What another of the viewer's devices tells this one's player to do.
package enum PlayerOrder: Sendable, Equatable {
    case start(ratingKey: String)
    case play, pause, togglePause, stop, next, previous
    case seek(to: Double)
}

/// Where orders from elsewhere find the player. A Jellyfin server's page and its apps list every device that listens and let the
/// viewer start, pause, move and stop what plays there. One player plays at a time, and the newest takes the orders.
@MainActor
package final class PlayerOrders {
    package static let shared = PlayerOrders()

    private var takers: [(id: UUID, take: @MainActor (PlayerOrder) -> Void)] = []
    /// Starts a title nobody on this device pressed Play on.
    package var onStart: (@MainActor (DeepLink) -> Void)?

    package init() {}

    /// `take` hears every order but a start until `release` is called with what this returns.
    package func take(_ take: @escaping @MainActor (PlayerOrder) -> Void) -> UUID {
        let id = UUID()
        takers.append((id, take))
        return id
    }

    package func release(_ id: UUID) {
        takers.removeAll { $0.id == id }
    }

    func give(_ order: PlayerOrder) {
        MidgarLog.notice("Told from another device: \(order)", category: .playback)
        if case .start(let ratingKey) = order {
            onStart?(.play(ratingKey: ratingKey))
        } else {
            takers.last?.take(order)
        }
    }
}
