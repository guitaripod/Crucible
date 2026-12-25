import CrucibleCore
import Foundation

/// Loads the posters a grid is about to show into the image cache, so its cards have their picture the moment they come on
/// screen. Only the newest `capacity` are kept loading: a fast scroll leaves the ones it already passed behind instead of
/// queueing them ahead of the ones it is heading for.
@MainActor
package final class ArtworkPrefetcher {
    private static let capacity = 48

    private let width: Int
    private var loads: [String: Task<Void, Never>] = [:]
    private var order: [String] = []

    package init(width: Int) {
        self.width = width
    }

    deinit {
        loads.values.forEach { $0.cancel() }
    }

    package func load(_ paths: [String]) {
        for path in paths where loads[path] == nil && ImageLoader.shared.cachedImage(path: path, width: width) == nil {
            order.append(path)
            loads[path] = Task { [weak self, width] in
                _ = await ImageLoader.shared.loadImage(path: path, width: width)
                guard !Task.isCancelled else { return }
                self?.forget(path)
            }
        }
        while order.count > Self.capacity { cancel([order[0]]) }
    }

    package func cancel(_ paths: [String]) {
        for path in paths {
            loads[path]?.cancel()
            forget(path)
        }
    }

    private func forget(_ path: String) {
        loads[path] = nil
        order.removeAll { $0 == path }
    }
}
