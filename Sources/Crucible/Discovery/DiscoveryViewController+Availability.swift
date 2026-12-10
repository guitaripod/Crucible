import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

extension DiscoveryViewController {
    func requestDidChange(_ item: DiscoveryItem?) {
        availability.forget()
        if let item {
            DiscoveryAvailabilityBook.shared.invalidate(item)
            availability.resolve([item])
        } else if Date().timeIntervalSince(lastBookRefresh) > 30 {
            lastBookRefresh = Date()
            Task { @MainActor [weak self] in
                await DiscoveryAvailabilityBook.shared.refresh()
                guard let self, !Task.isCancelled else { return }
                self.availability.forget()
                self.resolveVisibleAvailability()
            }
        }
        reloadRequestCount()
    }

    func availabilityDidResolve(_ item: DiscoveryItem) {
        var identifiers: [DiscoveryFeedItem] = []
        if feed?.hero?.item.id == item.id { identifiers.append(.hero) }
        for key in cardKeys[item.id] ?? [] { identifiers.append(.card(key)) }
        let visible = Set(collectionView.indexPathsForVisibleItems)
        let present = identifiers.filter { identifier in
            guard let path = dataSource.indexPath(for: identifier) else { return false }
            return visible.contains(path)
        }
        guard !present.isEmpty else { return }
        pendingAvailability.formUnion(present)
        guard availabilityFlush == nil else { return }
        availabilityFlush = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            guard let self, !Task.isCancelled else { return }
            let items = self.pendingAvailability
            self.pendingAvailability.removeAll()
            self.availabilityFlush = nil
            self.reconfigure(Array(items))
        }
    }

    /// Re-reads the cards on screen after a background media map refresh, so a badge that changed elsewhere catches up.
    func resolveVisibleAvailability() {
        var items: [DiscoveryItem] = []
        if let hero = feed?.hero { items.append(hero.item) }
        for path in collectionView.indexPathsForVisibleItems {
            guard let identifier = dataSource.itemIdentifier(for: path), case .card(let key) = identifier,
                  let entry = cards[key] else { continue }
            items.append(entry.item)
        }
        availability.resolve(items)
    }

}
