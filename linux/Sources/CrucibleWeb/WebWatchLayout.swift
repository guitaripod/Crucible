import Foundation

/// The panels that can stand beside a web video while it plays, and how the viewer arranged them: the rail's side and
/// width, and each panel's place, whether it shows and whether it is open. Kept with the app's settings, so a panel
/// moved once stays moved for every video.
package struct WebWatchLayout: Codable, Equatable, Sendable {
    package enum Panel: String, Codable, CaseIterable, Sendable, Identifiable {
        case comments, upNext, description, transcript, channel

        package var id: String { rawValue }

        /// The order panels take in a layout made afresh: what a viewer reads while watching first.
        package static let order: [Panel] = [.comments, .upNext, .description, .transcript, .channel]
    }

    package enum Side: String, Codable, CaseIterable, Sendable {
        case right, left
    }

    /// One panel's place in the rail.
    package struct Placement: Codable, Equatable, Sendable, Identifiable {
        package var panel: Panel
        package var isShown: Bool
        package var isExpanded: Bool

        package var id: Panel { panel }

        package init(panel: Panel, isShown: Bool = true, isExpanded: Bool = true) {
            self.panel = panel
            self.isShown = isShown
            self.isExpanded = isExpanded
        }

        private enum CodingKeys: String, CodingKey {
            case panel, isShown, isExpanded
        }

        package init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            panel = (try? container.decode(Panel.self, forKey: .panel)) ?? .comments
            isShown = (try? container.decodeIfPresent(Bool.self, forKey: .isShown)) ?? true
            isExpanded = (try? container.decodeIfPresent(Bool.self, forKey: .isExpanded)) ?? true
        }
    }

    /// The least and most room the rail may take, in points; a window narrower than the stage needs leaves it out.
    package static let widthRange: ClosedRange<Float> = 300...560
    package static let defaultWidth: Float = 400
    /// The stage keeps at least this much width before the rail is drawn, so the picture never shrinks into a stamp.
    package static let leastStageWidth: Float = 560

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

    /// The layout a viewer starts with: comments, what plays next and the description open, the transcript and the
    /// channel one click away. A couch starts without the rail, as the tvOS player has no room for one.
    package static func standard(desk: Bool) -> WebWatchLayout {
        WebWatchLayout(isShown: desk, panels: standardPanels)
    }

    package static var standardPanels: [Placement] {
        Panel.order.map { Placement(panel: $0, isShown: true, isExpanded: $0 == .comments || $0 == .upNext || $0 == .description) }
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
            kept.append(Placement(panel: panel, isShown: true, isExpanded: false))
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

    package func isExpanded(_ panel: Panel) -> Bool {
        placement(of: panel)?.isExpanded ?? false
    }

    package mutating func setShown(_ shown: Bool, for panel: Panel) {
        guard let index = panels.firstIndex(where: { $0.panel == panel }) else { return }
        panels[index].isShown = shown
    }

    package mutating func setExpanded(_ expanded: Bool, for panel: Panel) {
        guard let index = panels.firstIndex(where: { $0.panel == panel }) else { return }
        panels[index].isExpanded = expanded
    }

    package mutating func toggleExpanded(_ panel: Panel) {
        guard let index = panels.firstIndex(where: { $0.panel == panel }) else { return }
        panels[index].isExpanded.toggle()
    }

    /// Moves a panel `offset` places through the rail, its neighbours keeping their order. A move past either end stops
    /// at it, so a panel hidden at the top can still be brought down past the ones shown.
    package mutating func move(_ panel: Panel, by offset: Int) {
        guard let index = panels.firstIndex(where: { $0.panel == panel }) else { return }
        let target = min(max(index + offset, 0), panels.count - 1)
        guard target != index else { return }
        let moved = panels.remove(at: index)
        panels.insert(moved, at: target)
    }

    /// The width the rail takes, within its range and rounded to whole points.
    package mutating func setWidth(_ points: Float) {
        width = min(max(points.rounded(), Self.widthRange.lowerBound), Self.widthRange.upperBound)
    }

    /// Whether the rail fits beside a stage in a window `windowWidth` points wide, the gaps around it included.
    package func fits(inWidth windowWidth: Float, gap: Float) -> Bool {
        windowWidth - width - gap * 2 >= Self.leastStageWidth
    }
}
