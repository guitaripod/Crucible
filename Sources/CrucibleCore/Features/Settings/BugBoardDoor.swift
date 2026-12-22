import Foundation
import MidgarCore
#if canImport(os)
import os
#endif

/// The way to the bug board, where a person tells me in their own words what goes wrong and hears back. The board is MidgarKit's and
/// stands only in the App Store builds, which open the door as they put it in place (`MidgarServices.install`). Source builds, tests and
/// the Linux client have no board, and no row leads to one there.
package struct BugBoardDoor: Sendable {
    /// Posted on the main thread when `status` may have changed.
    package static let didChange = Notification.Name("crucible.bugBoardChanged")

    package let title: String
    package let symbol: String
    /// What stands beside the title: a word while there is an answer the person has not seen.
    package let status: @MainActor @Sendable () -> String?
    /// Opens the board over a screen, a view controller on Apple's systems.
    package let open: @MainActor @Sendable (AnyObject?) -> Void

    package init(
        title: String,
        symbol: String,
        status: @escaping @MainActor @Sendable () -> String?,
        open: @escaping @MainActor @Sendable (AnyObject?) -> Void
    ) {
        self.title = title
        self.symbol = symbol
        self.status = status
        self.open = open
    }

    private static let door = OSAllocatedUnfairLock<BugBoardDoor?>(initialState: nil)

    /// The door of this build, nil where there is no board.
    package static var current: BugBoardDoor? { door.withLock { $0 } }

    package static func install(_ new: BugBoardDoor?) {
        door.withLock { $0 = new }
    }
}
