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
    /// Opens the board over a screen with words already in its field, which the person reads, changes and sends themselves.
    package let write: @MainActor @Sendable (AnyObject?, String) -> Void

    package init(
        title: String,
        symbol: String,
        status: @escaping @MainActor @Sendable () -> String?,
        open: @escaping @MainActor @Sendable (AnyObject?) -> Void,
        write: @escaping @MainActor @Sendable (AnyObject?, String) -> Void
    ) {
        self.title = title
        self.symbol = symbol
        self.status = status
        self.open = open
        self.write = write
    }

    private static let door = OSAllocatedUnfairLock<BugBoardDoor?>(initialState: nil)

    /// The door of this build, nil where there is no board.
    package static var current: BugBoardDoor? { door.withLock { $0 } }

    package static func install(_ new: BugBoardDoor?) {
        door.withLock { $0 = new }
    }

    /// A new issue beside the source, where a build without a board sends a person who has something to say.
    package static func issueURL(writing words: String) -> URL? {
        guard var components = AppInfo.issuesURL.flatMap({ URLComponents(url: $0.appendingPathComponent("new"), resolvingAgainstBaseURL: false) }) else { return nil }
        components.queryItems = [URLQueryItem(name: "body", value: words)]
        return components.url
    }
}
