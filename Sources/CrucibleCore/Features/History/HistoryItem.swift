import Foundation

package struct HistoryItem: Hashable, Sendable {
    package let ratingKey: String
    package let title: String
    package let type: String?
    package let viewedAt: Int?
    package let thumb: String?
    package let grandparentThumb: String?
    package let grandparentTitle: String?
    package let grandparentRatingKey: String?
    package let parentRatingKey: String?
    package let parentIndex: Int?
    package let index: Int?
    package let duration: Int?
    package let uniqueId: String
    /// The path the server deletes this play by; only the server's owner may.
    package let historyKey: String?
    /// The viewer's own rating of the item as the server has it now, for the row's star.
    package let userRating: UserRating?
    /// The Plex guid the watchlist knows the title by, when the title is one it can hold.
    package let guid: String?

    package init(
        ratingKey: String,
        title: String,
        type: String?,
        viewedAt: Int?,
        thumb: String?,
        grandparentThumb: String?,
        grandparentTitle: String?,
        grandparentRatingKey: String?,
        parentRatingKey: String?,
        parentIndex: Int?,
        index: Int?,
        duration: Int?,
        uniqueId: String,
        historyKey: String? = nil,
        userRating: UserRating? = nil,
        guid: String? = nil
    ) {
        self.historyKey = historyKey
        self.ratingKey = ratingKey
        self.title = title
        self.type = type
        self.viewedAt = viewedAt
        self.thumb = thumb
        self.grandparentThumb = grandparentThumb
        self.grandparentTitle = grandparentTitle
        self.grandparentRatingKey = grandparentRatingKey
        self.parentRatingKey = parentRatingKey
        self.parentIndex = parentIndex
        self.index = index
        self.duration = duration
        self.uniqueId = uniqueId
        self.userRating = userRating
        self.guid = guid
    }
}

extension HistoryItem {
    /// Lifts one history row into an item. `position` is the row's absolute index in the server's list,
    /// which makes `uniqueId` offset-based: a refresh or a new play shifts it.
    package init(metadata m: PlexMetadata, position: Int) {
        self.init(
            ratingKey: m.id,
            title: m.title,
            type: m.type,
            viewedAt: m.viewedAt ?? m.lastViewedAt ?? m.addedAt,
            thumb: m.thumb,
            grandparentThumb: m.grandparentThumb,
            grandparentTitle: m.grandparentTitle,
            grandparentRatingKey: m.grandparentRatingKey,
            parentRatingKey: m.parentRatingKey,
            parentIndex: m.parentIndex,
            index: m.index,
            duration: m.duration,
            uniqueId: "\(m.id)-\(position)",
            historyKey: m.historyKey,
            userRating: UserRating(plexValue: m.userRating),
            guid: m.guid
        )
    }

    /// This play with an identity of its own that no offset-based one shares: a play put on top of a list that was loaded
    /// earlier, whose rows already use the positions it has now.
    package var placedOnTop: HistoryItem {
        HistoryItem(ratingKey: ratingKey, title: title, type: type, viewedAt: viewedAt, thumb: thumb, grandparentThumb: grandparentThumb,
                    grandparentTitle: grandparentTitle, grandparentRatingKey: grandparentRatingKey, parentRatingKey: parentRatingKey,
                    parentIndex: parentIndex, index: index, duration: duration, uniqueId: "\(ratingKey)@\(viewedAt ?? 0)", historyKey: historyKey,
                    userRating: userRating, guid: guid)
    }

    /// Maps one page of the history endpoint, which started at `offset`, into items in server order.
    package static func items(in container: PlexMediaContainer, offset: Int) -> [HistoryItem] {
        (container.Metadata ?? []).enumerated().map { index, metadata in
            HistoryItem(metadata: metadata, position: offset + index)
        }
    }
}
