import Foundation

/// A screen's hold on what is watched on this device (`RecentPlayback`). On screen it hears of it at once, as when a player is
/// closed over it or in the bar beside it; away from the screen it is told when it next appears, by `settle`.
@MainActor
package final class PlaybackFollower {
    private var bookmark: PlaybackBookmark
    private var token: UUID?
    private let center: RecentPlayback
    private let show: @MainActor () -> String?
    private let isOnScreen: @MainActor () -> Bool
    private let catchUp: @MainActor (PlaybackBookmark.News) -> Void

    /// `show` is the show whose episodes the screen lists, which its cursor follows a viewer through; nil follows whatever was
    /// watched last. `confirmed` runs on screen once the server has everything the screen drew ahead of it, for an app whose
    /// screens do not follow `ServerStateSync`, which announces the same.
    package init(
        center: RecentPlayback = .shared,
        show: @escaping @MainActor () -> String? = { nil },
        isOnScreen: @escaping @MainActor () -> Bool,
        catchUp: @escaping @MainActor (PlaybackBookmark.News) -> Void,
        confirmed: (@MainActor () -> Void)? = nil
    ) {
        self.center = center
        self.show = show
        self.isOnScreen = isOnScreen
        self.catchUp = catchUp
        bookmark = PlaybackBookmark(center: center)
        token = center.addObserver { [weak self] change in
            guard let self, self.isOnScreen() else { return }
            switch change {
            case .left: settle()
            case .confirmed: confirmed?()
            }
        }
    }

    /// Hands the screen what happened since it last looked, and answers whether it should ask the server as well: not while the
    /// server still waits for the very report the screen was just told of, which it announces once it has it.
    @discardableResult
    package func settle() -> Bool {
        let news = bookmark.take(inShow: show())
        guard !news.isEmpty else { return true }
        catchUp(news)
        return !news.awaitsServer(center)
    }

    /// What `settle` would hand the screen, for one that has to move before it is seen.
    package func peek() -> PlaybackBookmark.News {
        bookmark.peek(inShow: show())
    }

    deinit {
        guard let token else { return }
        Task { @MainActor [center] in center.removeObserver(token) }
    }
}
