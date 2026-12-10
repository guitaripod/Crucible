import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// One shelf of the Discover feed: the shared `ShelfView`, the Trakt shelf it shows, its See All only when it is a chart,
/// and the callbacks the feed wires to the shared Discover actions. It keeps its cards by id, so a refresh of where the
/// titles stand updates them in place without moving the focus.
@MainActor
final class DiscoverShelfRow {
    let view: ShelfView
    private(set) var shelfID = ""
    private(set) var items: [DiscoveryItem] = []

    private let kind: DiscoveryKind
    private var shelf: DiscoveryShelf?
    private var entries: [String: DiscoveryEntry] = [:]

    var onOpen: ((DiscoveryItem) -> Void)?
    var onPrimary: ((DiscoveryItem) -> Bool)?
    var onMenu: ((DiscoveryItem, Point?, Bool) -> Void)?
    var onFocus: ((DiscoveryItem) -> Void)?
    var onHover: ((DiscoveryItem) -> Void)?
    var onSeeAll: ((DiscoveryChart) -> Void)?

    init(kind: DiscoveryKind) {
        self.kind = kind
        view = ShelfView(header: nil, style: .discoverPoster)
        view.seeAllTint = Brand.trakt
        view.wraps = false
        view.onActivate = { [weak self] card in
            guard let self, let item = self.entries[card.id]?.item else { return }
            self.onOpen?(item)
        }
        view.onPlay = { [weak self] card in
            guard let self, let item = self.entries[card.id]?.item else { return false }
            return self.onPrimary?(item) ?? false
        }
        view.onFocus = { [weak self] card in
            guard let self, let item = self.entries[card.id]?.item else { return }
            self.onFocus?(item)
        }
        view.onHover = { [weak self] card in
            guard let self, let item = self.entries[card.id]?.item else { return }
            self.onHover?(item)
        }
        view.onContextMenu = { [weak self] card, point in
            guard let self, let item = self.entries[card.id]?.item else { return }
            self.onMenu?(item, point, self.allowsNotInterested)
        }
    }

    /// Whether this shelf is the viewer's own For You, the one place a title can be dismissed from.
    private var allowsNotInterested: Bool {
        if case .recommendations = shelf?.kind { return true }
        return false
    }

    /// Shows `shelf`: its header, its See All when it is a chart, and one card per entry with where it stands.
    func apply(_ shelf: DiscoveryShelf, availability: (String) -> DiscoveryAvailability) {
        self.shelf = shelf
        shelfID = shelf.id
        entries = Dictionary(shelf.entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        items = shelf.entries.map(\.item)
        let chart = Self.chart(of: shelf.kind)
        view.header = SectionHeader(title: shelf.title, secondaryText: shelf.subtitle, hasSeeAll: chart != nil)
        if let chart {
            view.onSeeAll = { [weak self] in self?.onSeeAll?(chart) }
        } else {
            view.onSeeAll = nil
        }
        view.setItems(cards(for: shelf, chart: chart, availability: availability))
    }

    /// Redraws the same cards with new availability answers, keeping every card and the focus on it.
    func refresh(availability: (String) -> DiscoveryAvailability) {
        guard let shelf else { return }
        view.setItems(cards(for: shelf, chart: Self.chart(of: shelf.kind), availability: availability))
    }

    /// Rank belongs to the charts alone, and movement to the one chart Trakt sends it with.
    private func cards(for shelf: DiscoveryShelf, chart: DiscoveryChart?,
                       availability: (String) -> DiscoveryAvailability) -> [CardItem] {
        let showsMovement = chart?.showsRankMovement ?? false
        return shelf.entries.enumerated().map { position, entry in
            DiscoverCards.card(for: entry, kind: kind, position: position, showsMovement: showsMovement,
                               availability: availability(entry.id), showsRank: chart != nil)
        }
    }

    private static func chart(of kind: DiscoveryShelf.Kind) -> DiscoveryChart? {
        if case .chart(let chart) = kind { return chart }
        return nil
    }
}
