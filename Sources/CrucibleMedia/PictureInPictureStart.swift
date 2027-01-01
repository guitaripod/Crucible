import AVKit

extension AVPictureInPictureController {
    /// Whether the picture can shrink now or within a moment. A controller made this moment says it cannot start until the
    /// system has looked at its layer, and a start asked for before that is dropped without a word.
    @MainActor
    package func becomesPossible() async -> Bool {
        for _ in 0..<20 where !isPictureInPicturePossible {
            guard !Task.isCancelled else { return false }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return isPictureInPicturePossible
    }
}
