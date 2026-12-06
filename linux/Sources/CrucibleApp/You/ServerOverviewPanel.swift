import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// Crucible Server's page panel: the server by name with whether it answers, its tallies as tiles, what it does for
/// this device, and its details (version, uptime, model, where it writes, addresses, certificate).
@MainActor
final class ServerOverviewPanel: ReadOnlyPanelView {
    enum Health { case checking, online, offline }

    struct Content: Equatable {
        struct Tile: Equatable { var value: String; var label: String; var symbol: Symbol }
        struct Feature: Equatable { var title: String; var isOn: Bool; var symbol: Symbol }
        struct Detail: Equatable { var label: String; var value: String; var symbol: Symbol }

        var name: String
        var status: String
        var health: Health
        var tiles: [Tile] = []
        var features: [Feature] = []
        var details: [Detail] = []
    }

    var content: Content {
        didSet {
            guard content != oldValue else { return }
            superview?.setNeedsLayout()
            setNeedsDisplay()
        }
    }

    init(content: Content) {
        self.content = content
        super.init()
    }

    override var accessibilityLabel: String? {
        var parts = [content.name, content.status]
        parts += content.tiles.map { "\($0.label) \($0.value)" }
        parts += content.features.map { "\($0.title) \($0.isOn ? ServerOverviewCopy.on : ServerOverviewCopy.off)" }
        parts += content.details.map { "\($0.label) \($0.value)" }
        return parts.joined(separator: ", ")
    }

    private var inset: Float { Theme.current.metrics.tv(36) }
    private var well: Float { Theme.current.metrics.tv(96) }
    private var sectionGap: Float { Theme.current.metrics.tv(40) }
    private var tileGap: Float { Theme.current.metrics.tv(16) }

    /// Everything the panel draws, placed for one width.
    private struct Plan {
        enum Mark {
            case text(TextLayout, Point, Color)
            case symbol(Symbol, Rect, Color)
            case plate(Rect, Float, Color)
            case dot(Rect, Color)
        }

        var marks: [Mark] = []
        var height: Float = 0
    }

    private func healthColor(_ health: Health) -> Color {
        let palette = Theme.current.palette
        return switch health {
        case .checking: palette.labelTertiary
        case .online: palette.statusOK
        case .offline: palette.destructive
        }
    }

    private func plan(width: Float, scale: Float) -> Plan {
        let theme = Theme.current
        let metrics = theme.metrics
        let palette = theme.palette
        let type = theme.type
        let column = width - inset * 2
        var plan = Plan()

        let wellRect = Rect(x: inset, y: inset, width: well, height: well)
        plan.marks.append(.plate(wellRect, metrics.radiusL, palette.accentTint))
        let glyph = well * 0.5
        plan.marks.append(.symbol("server.rack", Rect(x: wellRect.midX - glyph / 2, y: wellRect.midY - glyph / 2, width: glyph, height: glyph), palette.accentText))
        let headerX = wellRect.maxX + metrics.tv(28)
        let headerWidth = width - headerX - inset
        let name = TextLayout(content.name, font: type.title2, maxWidth: headerWidth, maxLines: 2, scale: scale)
        let dot = metrics.tv(14)
        let status = TextLayout(content.status, font: type.callout, maxWidth: headerWidth - dot - metrics.tv(12), maxLines: 3, scale: scale)
        let headerHeight = name.size.height + metrics.tv(8) + status.size.height
        var y = max(inset, wellRect.midY - headerHeight / 2).rounded()
        plan.marks.append(.text(name, Point(x: headerX, y: y), palette.label))
        y += name.size.height + metrics.tv(8)
        let dotY = y + min(status.size.height, TextLayout("A", font: type.callout, scale: scale).size.height) / 2 - dot / 2
        plan.marks.append(.dot(Rect(x: headerX, y: dotY.rounded(), width: dot, height: dot), healthColor(content.health)))
        plan.marks.append(.text(status, Point(x: headerX + dot + metrics.tv(12), y: y), palette.labelSecondary))
        y = max(wellRect.maxY, y + status.size.height)

        if !content.tiles.isEmpty {
            y += sectionGap
            let tileWidth = ((column - tileGap) / 2).rounded(.down)
            let tilePad = metrics.tv(24)
            let symbolSide = metrics.tv(30)
            var rowTop = y
            for pair in stride(from: 0, to: content.tiles.count, by: 2).map({ Array(content.tiles[$0..<min($0 + 2, content.tiles.count)]) }) {
                let laid = pair.map { tile in
                    (tile: tile,
                     value: TextLayout(tile.value, font: type.title1, maxWidth: tileWidth - tilePad * 2, maxLines: 1, scale: scale),
                     label: TextLayout(tile.label, font: type.footnote, maxWidth: tileWidth - tilePad * 2 - symbolSide - metrics.tv(10), maxLines: 2, scale: scale))
                }
                let rowHeight = laid.map { tilePad * 2 + $0.value.size.height + metrics.tv(4) + max($0.label.size.height, symbolSide) }.max() ?? 0
                for (column, tile) in laid.enumerated() {
                    let x = inset + Float(column) * (tileWidth + tileGap)
                    plan.marks.append(.plate(Rect(x: x, y: rowTop, width: tileWidth, height: rowHeight), metrics.radiusM, palette.surfaceRaised))
                    let labelTop = rowTop + tilePad + tile.value.size.height + metrics.tv(4)
                    plan.marks.append(.symbol(tile.tile.symbol, Rect(x: x + tileWidth - tilePad - symbolSide, y: labelTop + (tile.label.size.height - symbolSide) / 2,
                                                                     width: symbolSide, height: symbolSide), palette.accentText))
                    plan.marks.append(.text(tile.value, Point(x: x + tilePad, y: rowTop + tilePad), palette.label))
                    plan.marks.append(.text(tile.label, Point(x: x + tilePad, y: labelTop), palette.labelSecondary))
                }
                rowTop += rowHeight + tileGap
            }
            y = rowTop - tileGap
        }

        if !content.features.isEmpty {
            y += sectionGap
            let heading = TextLayout(ServerOverviewCopy.features.uppercased(), font: type.eyebrow, maxWidth: column, maxLines: 1, scale: scale)
            plan.marks.append(.text(heading, Point(x: inset, y: y), palette.labelSecondary))
            y += heading.size.height + metrics.tv(16)
            let side = metrics.tv(32)
            for feature in content.features {
                let badge = TextLayout(feature.isOn ? ServerOverviewCopy.on : ServerOverviewCopy.off, font: type.caption1, maxWidth: column / 3, maxLines: 1, scale: scale)
                let badgePad = metrics.tv(14)
                let badgeWidth = badge.size.width + badgePad * 2
                let title = TextLayout(feature.title, font: type.callout, maxWidth: column - side - metrics.tv(20) - badgeWidth - metrics.tv(16), maxLines: 2, scale: scale)
                let lineHeight = max(side, title.size.height, badge.size.height + metrics.tv(8))
                let color = feature.isOn ? palette.accentText : palette.labelTertiary
                plan.marks.append(.symbol(feature.symbol, Rect(x: inset, y: y + (lineHeight - side) / 2, width: side, height: side), color))
                plan.marks.append(.text(title, Point(x: inset + side + metrics.tv(20), y: (y + (lineHeight - title.size.height) / 2).rounded()),
                                        feature.isOn ? palette.label : palette.labelSecondary))
                let badgeHeight = badge.size.height + metrics.tv(8)
                let badgeRect = Rect(x: inset + column - badgeWidth, y: (y + (lineHeight - badgeHeight) / 2).rounded(), width: badgeWidth, height: badgeHeight)
                plan.marks.append(.plate(badgeRect, badgeHeight / 2, feature.isOn ? palette.statusOK.withAlpha(0.18) : palette.surfaceHigh))
                plan.marks.append(.text(badge, Point(x: badgeRect.x + badgePad, y: badgeRect.y + metrics.tv(4)), feature.isOn ? palette.statusOK : palette.labelSecondary))
                y += lineHeight + metrics.tv(14)
            }
            y -= metrics.tv(14)
        }

        if !content.details.isEmpty {
            y += sectionGap
            let heading = TextLayout(ServerOverviewCopy.details.uppercased(), font: type.eyebrow, maxWidth: column, maxLines: 1, scale: scale)
            plan.marks.append(.text(heading, Point(x: inset, y: y), palette.labelSecondary))
            y += heading.size.height + metrics.tv(16)
            let side = metrics.tv(28)
            let textX = inset + side + metrics.tv(20)
            for detail in content.details {
                let label = TextLayout(detail.label, font: type.footnote, maxWidth: width - textX - inset, maxLines: 1, scale: scale)
                let value = TextLayout(detail.value, font: type.callout, maxWidth: width - textX - inset, maxLines: 6, scale: scale)
                plan.marks.append(.symbol(detail.symbol, Rect(x: inset, y: y + metrics.tv(2), width: side, height: side), palette.labelSecondary))
                plan.marks.append(.text(label, Point(x: textX, y: y), palette.labelSecondary))
                plan.marks.append(.text(value, Point(x: textX, y: y + label.size.height + metrics.tv(2)), palette.label))
                y += label.size.height + metrics.tv(2) + value.size.height + metrics.tv(18)
            }
            y -= metrics.tv(18)
        }

        plan.height = (y + inset).rounded(.up)
        return plan
    }

    override func sizeThatFits(_ size: Size) -> Size {
        Size(width: size.width, height: plan(width: size.width, scale: window?.scale ?? 1).height)
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let theme = Theme.current
        context.fill(bounds, radius: theme.metrics.radiusL, color: theme.palette.surface)
        for mark in plan(width: bounds.width, scale: scale).marks {
            switch mark {
            case .text(let layout, let point, let color): context.text(layout, at: point, color: color)
            case .symbol(let symbol, let rect, let color): context.symbol(symbol, in: rect, color: color)
            case .plate(let rect, let radius, let color): context.fill(rect, radius: radius, color: color)
            case .dot(let rect, let color): context.fill(rect, radius: rect.width / 2, color: color)
            }
        }
    }
}

extension ServerOverviewPanel.Content {
    /// The panel for what the server said, or for the pairing alone while it is being asked.
    init(_ overview: CrucibleServerOverview?, server: CompanionServer, now: Date = Date()) {
        guard let overview else {
            self.init(name: server.name, status: CompanionCopy.checking, health: .checking)
            return
        }
        let health: ServerOverviewPanel.Health = overview.answers ? (overview.brain?.model == nil || overview.brain?.reachable == true ? .online : .offline) : .offline
        self.init(
            name: overview.hello?.name ?? server.name,
            status: overview.status,
            health: health,
            tiles: overview.stats.map { Tile(value: $0.formattedValue, label: $0.label, symbol: Symbol($0.symbol)) },
            features: overview.features.map { Feature(title: $0.title, isOn: $0.isOn, symbol: Symbol($0.symbol)) },
            details: overview.details(now: now).map { Detail(label: $0.label, value: $0.value, symbol: Symbol($0.symbol)) }
        )
    }
}
