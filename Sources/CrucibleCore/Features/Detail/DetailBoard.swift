import Foundation

/// How a title page uses a wide screen: a desktop window or an iPad held wide shows the page as columns that scroll on their
/// own under a header that stays, instead of one long column with room to spare on both sides. A show's seasons, its
/// episodes and the episode under the pointer stand side by side, so Play, the whole season and the cast are all on the
/// first screen. A movie or an episode on a window wide enough lists its cast and crew in a column of their own between
/// what it plays and what people say about it. Nil from `layout` keeps the single column; every client draws the same
/// answer.
package struct DetailBoard: Equatable, Sendable {
    package enum Page: Sendable {
        case show, title, person
    }

    package enum Column: Hashable, Sendable {
        case seasons, main, people, aside
    }

    /// Everything a title page can show below its header.
    package enum Slot: Hashable, Sendable {
        case seasons, episodes, inspector, fightCard, extras, cast, community, related, information, portrait, knownFor, filmography, library, castmates
    }

    /// One column: where it starts across the page and how wide it is, in the client's points.
    package struct Lane: Equatable, Sendable {
        package let column: Column
        package let x: Double
        package let width: Double
    }

    package let page: Page
    package let lanes: [Lane]

    /// The narrowest page that takes columns: below it the main column would be narrower than an episode row reads at.
    package static let minimumWidth: Double = 1100
    /// The shortest page that takes columns: below it the header leaves the columns too little to show.
    package static let minimumHeight: Double = 620
    /// The width from which a show with more than one season gives its seasons a column of their own.
    package static let seasonsColumnWidth: Double = 1500
    /// The width from which a movie or an episode lists its cast and crew in a column of their own.
    package static let peopleColumnWidth: Double = 1700

    /// The columns for `page` across a page `width` by `height` points, with `margin` at either edge and `gutter` between
    /// columns; nil when the page is too small for them. `seasons` is how many seasons a show lists.
    package static func layout(_ page: Page, width: Double, height: Double, margin: Double, gutter: Double, seasons: Int = 0) -> DetailBoard? {
        guard width >= minimumWidth, height >= minimumHeight else { return nil }
        let usable = width - margin * 2
        let aside = min(max(usable * 0.3, 380), 620)
        let seasonsWidth = page == .show && seasons > 1 && width >= seasonsColumnWidth ? min(max(usable * 0.13, 220), 300) : 0
        let peopleWidth = page == .title && width >= peopleColumnWidth ? min(max(usable * 0.16, 280), 400) : 0
        let gutters = gutter * Double(1 + (seasonsWidth > 0 ? 1 : 0) + (peopleWidth > 0 ? 1 : 0))
        let main = usable - aside - seasonsWidth - peopleWidth - gutters
        var lanes: [Lane] = []
        var x = margin
        if seasonsWidth > 0 {
            lanes.append(Lane(column: .seasons, x: x, width: seasonsWidth))
            x += seasonsWidth + gutter
        }
        lanes.append(Lane(column: .main, x: x, width: main))
        x += main + gutter
        if peopleWidth > 0 {
            lanes.append(Lane(column: .people, x: x, width: peopleWidth))
            x += peopleWidth + gutter
        }
        lanes.append(Lane(column: .aside, x: x, width: aside))
        return DetailBoard(page: page, lanes: lanes)
    }

    package var hasSeasonsColumn: Bool {
        lanes.contains { $0.column == .seasons }
    }

    package var hasPeopleColumn: Bool {
        lanes.contains { $0.column == .people }
    }

    package func lane(_ column: Column) -> Lane? {
        lanes.first { $0.column == column }
    }

    /// The column `slot` stands in: what is chosen from and played on the left, what a viewer reads about it on the right.
    /// A show's seasons go above its episodes when there is no column for them, and its cast goes beside the episode read in
    /// the aside, which leaves More Like This the width of the main column under the episodes. A movie's or an episode's
    /// cast takes the people column when there is one.
    package func column(for slot: Slot) -> Column {
        switch slot {
        case .seasons: hasSeasonsColumn ? .seasons : .main
        case .episodes, .fightCard, .extras, .related, .knownFor, .filmography, .library: .main
        case .inspector, .information, .community, .portrait, .castmates: .aside
        case .cast: page == .show ? .aside : hasPeopleColumn ? .people : .main
        }
    }

    /// `slots` split into their columns, each in the order given.
    package func place(_ slots: [Slot]) -> [Column: [Slot]] {
        var placed: [Column: [Slot]] = [:]
        for slot in slots { placed[column(for: slot), default: []].append(slot) }
        return placed
    }
}
