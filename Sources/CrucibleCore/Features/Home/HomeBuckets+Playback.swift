import Foundation

/// Home after a sitting: Continue Watching and Up Next hold what the viewer just watched before the server has said so.
extension HomeBuckets {
    /// The lists as the server will send them once it has heard where each of `left` was left.
    package func applying(_ left: [LeftTitle]) -> HomeBuckets {
        left.reduce(self) { $0.applying($1) }
    }

    /// A title left partway comes first in Continue Watching, in place of whatever episode of its show was there. One that was
    /// finished gives way to the next episode, or leaves with nothing after it. Where the player did not get to know what
    /// comes next, the card waits for the server.
    private func applying(_ left: LeftTitle) -> HomeBuckets {
        guard left.finished || left.isStarted else { return self }
        var lists = self
        lists.recent = recent.map { $0.applying(left) }
        guard let successor = successor(of: left) else { return lists }
        let wasOnDeck = onDeck.contains { Self.stands($0, for: left) }
        lists.continueWatching.removeAll { Self.stands($0, for: left) }
        lists.onDeck.removeAll { Self.stands($0, for: left) }
        guard case .card(let card) = successor else { return lists }
        if wasOnDeck, card.continueSecs == 0 {
            lists.onDeck.insert(card, at: 0)
        } else {
            lists.continueWatching.insert(card, at: 0)
        }
        return lists
    }

    private enum Successor {
        case card(PlexMetadata)
        case none
    }

    /// What stands for `left` in Continue Watching from now on, or nil when only the server can say.
    private func successor(of left: LeftTitle) -> Successor? {
        if left.finished {
            if left.isLast || left.showRatingKey == nil { return Successor.none }
            guard let next = left.next, next.grandparentRatingKey == left.showRatingKey, !next.isWatched else { return nil }
            return .card(next)
        }
        guard let card = (continueWatching + onDeck + recent).first(where: { $0.id == left.ratingKey }) ?? left.item else { return nil }
        let updated = card.applying(left)
        return updated.isWatched ? nil : .card(updated)
    }

    /// Whether `item` is the card of the title or show that `left` belongs to.
    package static func stands(_ item: PlexMetadata, for left: LeftTitle) -> Bool {
        item.id == left.ratingKey || (left.showRatingKey != nil && item.grandparentRatingKey == left.showRatingKey)
    }
}
