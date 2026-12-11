import Foundation

/// The watch bar's panels as the viewer arranged them: which of them the bar carries and in what order, which of them are
/// open together in the sheet and how much of its height each takes, which side of the picture the sheet stands on, how
/// wide it is, and whether the picture moves aside for it or the sheet stands over the picture.
package struct WebWatchLayout: Codable, Equatable, Sendable {
    package enum Panel: String, Codable, CaseIterable, Sendable, Identifiable {
        case comments, upNext, description, transcript, channel

        package var id: String { rawValue }

        /// The order panels take in a bar made afresh.
        package static let order: [Panel] = [.comments, .upNext, .description, .transcript, .channel]
    }

    package enum Side: String, Codable, CaseIterable, Sendable {
        case right, left
    }

    /// One panel's place on the bar.
    package struct Placement: Codable, Equatable, Sendable, Identifiable {
        package var panel: Panel
        package var isShown: Bool

        package var id: Panel { panel }

        package init(panel: Panel, isShown: Bool = true) {
            self.panel = panel
            self.isShown = isShown
        }

        private enum CodingKeys: String, CodingKey {
            case panel, isShown
        }

        package init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            panel = (try? container.decode(Panel.self, forKey: .panel)) ?? .comments
            isShown = (try? container.decodeIfPresent(Bool.self, forKey: .isShown)) ?? true
        }
    }

    /// A panel open in the sheet and its share of the sheet's height, weighed against the other open panels' shares.
    package struct Pane: Codable, Equatable, Sendable {
        package var panel: Panel
        package var share: Float

        package init(panel: Panel, share: Float = 1) {
            self.panel = panel
            self.share = share
        }
    }

    /// A saved pane, or nothing for one a later version wrote that this one cannot read, so the rest still read.
    private struct SavedPane: Decodable {
        let pane: Pane?

        init(from decoder: Decoder) throws {
            pane = try? Pane(from: decoder)
        }
    }

    /// The least share of the sheet's height a pane keeps when a divider is dragged against it.
    package static let leastShare: Float = 0.22

    /// The least and most room a panel's sheet takes, in points, and the strip of picture it always leaves visible.
    package static let widthRange: ClosedRange<Float> = 380...760
    package static let defaultWidth: Float = 520
    /// The picture the sheet never covers at the side it opens on: a window narrower than the sheet and this leaves the
    /// sheet narrower.
    package static let leastPictureWidth: Float = 320

    package var isShown: Bool
    package var side: Side
    package var width: Float
    package var panels: [Placement]
    /// Whether the picture makes room for an open sheet, standing beside it, instead of the sheet covering its side.
    package var docksPicture: Bool
    /// The panels open in the sheet, kept while the bar is hidden, the window is full screen or another video plays.
    package var panes: [Pane]

    package init(isShown: Bool = true, side: Side = .right, width: Float = WebWatchLayout.defaultWidth,
                 panels: [Placement] = WebWatchLayout.standardPanels, panes: [Pane] = [], docksPicture: Bool = true) {
        self.isShown = isShown
        self.docksPicture = docksPicture
        self.side = side
        self.width = width
        self.panels = panels
        self.panes = panes
    }

    private enum CodingKeys: String, CodingKey {
        case isShown, side, width, panels, panes, docksPicture
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isShown = (try? container.decodeIfPresent(Bool.self, forKey: .isShown)) ?? true
        side = (try? container.decode(Side.self, forKey: .side)) ?? .right
        width = (try? container.decodeIfPresent(Float.self, forKey: .width)) ?? Self.defaultWidth
        panels = ((try? container.decodeIfPresent([Placement].self, forKey: .panels)) ?? nil) ?? Self.standardPanels
        panes = (((try? container.decodeIfPresent([SavedPane].self, forKey: .panes)) ?? nil) ?? []).compactMap(\.pane)
        docksPicture = (try? container.decodeIfPresent(Bool.self, forKey: .docksPicture)) ?? true
        self = sanitized()
    }

    /// The layout a viewer starts with: every panel on the bar. A couch starts without the bar, as the tvOS player has no
    /// room for one.
    package static func standard(desk: Bool) -> WebWatchLayout {
        WebWatchLayout(isShown: desk, panels: standardPanels)
    }

    package static var standardPanels: [Placement] {
        Panel.order.map { Placement(panel: $0) }
    }

    /// The layout with every panel once, in the viewer's order and with any panel added since the layout was saved at its
    /// end, only panels on the bar open, each once with a share that means something, and the width within its range.
    package func sanitized() -> WebWatchLayout {
        var seen: Set<Panel> = []
        var kept: [Placement] = []
        for placement in panels where seen.insert(placement.panel).inserted {
            kept.append(placement)
        }
        for panel in Panel.order where !seen.contains(panel) {
            kept.append(Placement(panel: panel))
        }
        var layout = self
        layout.panels = kept
        var open: Set<Panel> = []
        layout.panes = panes.filter { pane in
            kept.contains { $0.panel == pane.panel && $0.isShown } && open.insert(pane.panel).inserted
        }.map { pane in
            Pane(panel: pane.panel, share: pane.share.isFinite && pane.share > 0 ? pane.share : 1)
        }
        layout.width = min(max(width.rounded(), Self.widthRange.lowerBound), Self.widthRange.upperBound)
        return layout
    }

    package var shown: [Placement] { panels.filter(\.isShown) }

    package func placement(of panel: Panel) -> Placement? {
        panels.first { $0.panel == panel }
    }

    package func isShown(_ panel: Panel) -> Bool {
        placement(of: panel)?.isShown ?? false
    }

    package mutating func setShown(_ shown: Bool, for panel: Panel) {
        guard let index = panels.firstIndex(where: { $0.panel == panel }) else { return }
        panels[index].isShown = shown
        if !shown { panes.removeAll { $0.panel == panel } }
    }

    // MARK: The open panels

    /// The panes open in the sheet, top to bottom in the bar's order, with their shares of its height adding up to one.
    package var openPanes: [Pane] {
        let open = panels.compactMap { placement in
            placement.isShown ? panes.first { $0.panel == placement.panel } : nil
        }
        let total = open.reduce(Float(0)) { $0 + $1.share }
        guard total > 0 else { return open }
        return open.map { Pane(panel: $0.panel, share: $0.share / total) }
    }

    package var openPanels: [Panel] { openPanes.map(\.panel) }

    package func isOpen(_ panel: Panel) -> Bool {
        isShown(panel) && panes.contains { $0.panel == panel }
    }

    /// Opens a panel beside those already open, with as much of the sheet as the average of theirs, or closes it and gives
    /// its height to the rest.
    package mutating func setOpen(_ open: Bool, for panel: Panel) {
        guard isShown(panel) else { return }
        let index = panes.firstIndex { $0.panel == panel }
        if open, index == nil {
            let current = openPanes
            let share = current.isEmpty ? 1 : current.reduce(Float(0)) { $0 + $1.share } / Float(current.count)
            panes = current + [Pane(panel: panel, share: share)]
        } else if !open, let index {
            panes.remove(at: index)
        }
    }

    package mutating func toggleOpen(_ panel: Panel) {
        setOpen(!isOpen(panel), for: panel)
    }

    /// Moves the divider under the open pane at `index` by `delta` of the sheet's height, taking it from the pane below or
    /// giving it to it, and never leaving either with less than `leastShare`. The shares are normalised as it does.
    package mutating func moveDivider(below index: Int, by delta: Float) {
        var open = openPanes
        guard open.indices.contains(index), open.indices.contains(index + 1), delta.isFinite else { return }
        let pair = open[index].share + open[index + 1].share
        let least = min(Self.leastShare, pair / 2)
        let upper = min(max(open[index].share + delta, least), pair - least)
        open[index].share = upper
        open[index + 1].share = pair - upper
        panes = open
    }

    /// Moves a panel `offset` places along the bar, its neighbours keeping their order. A move past either end stops at
    /// it, so a panel hidden at the top can still be brought down past the ones shown.
    package mutating func move(_ panel: Panel, by offset: Int) {
        guard let index = panels.firstIndex(where: { $0.panel == panel }) else { return }
        let target = min(max(index + offset, 0), panels.count - 1)
        guard target != index else { return }
        let moved = panels.remove(at: index)
        panels.insert(moved, at: target)
    }

    /// The width the sheet takes, within its range and rounded to whole points.
    package mutating func setWidth(_ points: Float) {
        width = min(max(points.rounded(), Self.widthRange.lowerBound), Self.widthRange.upperBound)
    }
}
