import Foundation

/// The watch bar's panels as the viewer arranged them: which of them the bar carries and in what order, which side of
/// the picture their sheet opens on, and how wide it is. The video itself never changes shape for it.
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

    package init(isShown: Bool = true, side: Side = .right, width: Float = WebWatchLayout.defaultWidth,
                 panels: [Placement] = WebWatchLayout.standardPanels) {
        self.isShown = isShown
        self.side = side
        self.width = width
        self.panels = panels
    }

    private enum CodingKeys: String, CodingKey {
        case isShown, side, width, panels
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isShown = (try? container.decodeIfPresent(Bool.self, forKey: .isShown)) ?? true
        side = (try? container.decode(Side.self, forKey: .side)) ?? .right
        width = (try? container.decodeIfPresent(Float.self, forKey: .width)) ?? Self.defaultWidth
        panels = ((try? container.decodeIfPresent([Placement].self, forKey: .panels)) ?? nil) ?? Self.standardPanels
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
    /// end, and the width within its range.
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
