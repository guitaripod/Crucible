import Foundation

/// A Sort menu ready to draw: what to sort by, then the two directions of the chosen one. Every platform's menu renders it and
/// hands the chosen `key` back, whether the list is sorted on the device or by the server.
package struct ListSortMenu: Equatable, Sendable {
    package struct Choice: Equatable, Sendable {
        package let key: String
        package let title: String
        package let isSelected: Bool
        /// The rating source a rating sort follows, so the menu can show its mark.
        package let source: RatingSource?

        package init(key: String, title: String, isSelected: Bool, source: RatingSource? = nil) {
            self.key = key
            self.title = title
            self.isSelected = isSelected
            self.source = source
        }
    }

    package static var title: String { String(localized: "Sort By") }

    package let fields: [Choice]
    package let directions: [Choice]

    /// Whether there is anything to sort: a list of one title needs no button.
    package let isWorthShowing: Bool

    package init(fields: [Choice], directions: [Choice], isWorthShowing: Bool = true) {
        self.fields = fields
        self.directions = directions
        self.isWorthShowing = isWorthShowing
    }

    package var selectedTitle: String { fields.first(where: \.isSelected)?.title ?? "" }
    package var selectedDirection: String { directions.first(where: \.isSelected)?.title ?? "" }

    /// What a Sort button without room for its menu says to VoiceOver: the field and its direction.
    package var spokenValue: String {
        [selectedTitle, selectedDirection].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
