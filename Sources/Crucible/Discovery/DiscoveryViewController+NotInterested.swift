import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// Not Interested on a For You card: the card leaves the shelf where it stands while Trakt is told, and comes back if Trakt
/// refuses.
extension DiscoveryViewController {
    func notInterestedAction(for item: DiscoveryItem) -> UIAction {
        UIAction(title: DiscoveryCopy.notInterested, image: UIImage(systemName: "eye.slash"), attributes: .destructive) { [weak self] _ in
            self?.hide(item)
        }
    }

    /// Takes a recommendation off For You at once, in place, and tells Trakt; the shelves around it stay where they are. When
    /// Trakt refuses, the title comes back and Trakt's words say why.
    private func hide(_ item: DiscoveryItem) {
        guard let shown = feed else { return }
        Haptics.selection()
        let cached = caches[kind]
        let trimmed = shown.dismissing(item)
        if let cached {
            caches[kind] = DiscoveryCachedFeed(feed: cached.feed.dismissing(item), filters: cached.filters, at: cached.at)
        }
        applyFeed(trimmed, animated: true)
        Task { [weak self] in
            do {
                try await DiscoveryStore.shared.notInterested(item)
            } catch {
                if error is CancellationError { return }
                Haptics.error()
                guard let self else { return }
                if self.feed?.generatedAt == trimmed.generatedAt, self.kind == shown.kind {
                    self.caches[shown.kind] = cached
                    self.applyFeed(shown, animated: true)
                }
                self.presentTraktMessage(error.localizedDescription)
            }
        }
    }
}
