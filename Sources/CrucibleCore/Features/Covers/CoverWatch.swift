import Foundation

/// Runs its closure on the main thread whenever what the viewer has blurred changes, for as long as a screen keeps it.
@MainActor
package final class CoverWatch {
    /// Removed in deinit, which runs off the main actor; NotificationCenter takes removals from any thread.
    nonisolated(unsafe) private let observer: any NSObjectProtocol

    package init(_ changed: @escaping @MainActor @Sendable () -> Void) {
        observer = NotificationCenter.default.addObserver(forName: .coversChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { changed() }
        }
    }

    deinit { NotificationCenter.default.removeObserver(observer) }
}
