import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// The invitations to groups that watch something on the viewer's servers now, under Home's hero (`TVHomeInvitationSurface`): what each
/// watches, who is there and Join. Select joins.
@MainActor
final class HomeInvitations: View, NaturalWidthProviding {
    var onJoin: ((TogetherGroup) -> Void)?
    private(set) var groups: [TogetherGroup] = []
    private var tiles: [StatsPanelView] = []

    /// Shows `groups`; true when that changed anything.
    func show(_ groups: [TogetherGroup]) -> Bool {
        guard self.groups != groups else { return false }
        self.groups = groups
        tiles.forEach { $0.removeFromSuperview() }
        tiles = groups.map { group in
            let tile = StatsPanelView(content: HomeInvitationContent(group))
            tile.isVeil = true
            tile.onSelect = { [weak self] in self?.onJoin?(group) }
            addSubview(tile)
            return tile
        }
        setNeedsLayout()
        return true
    }

    private var gap: Float { Theme.current.metrics.tv(24) }
    private var tileSize: Size {
        let metrics = Theme.current.metrics
        return Size(width: metrics.tv(960), height: metrics.tv(200))
    }

    override func sizeThatFits(_ size: Size) -> Size {
        Size(width: size.width, height: Float(tiles.count) * (gap + tileSize.height) + Theme.current.metrics.tv(12))
    }

    func naturalWidth(margin: Float) -> Float? { tileSize.width + margin * 2 }

    override func layoutSubviews() {
        let margin = pageSideMargin
        for (index, tile) in tiles.enumerated() {
            tile.frame = Rect(x: margin, y: gap + Float(index) * (gap + tileSize.height), width: min(tileSize.width, bounds.width - margin * 2), height: tileSize.height)
        }
    }
}

@MainActor
private final class HomeInvitationContent: View {
    private let group: TogetherGroup

    init(_ group: TogetherGroup) {
        self.group = group
        super.init()
    }

    override var accessibilityLabel: String? { [TogetherCopy.title, group.name, TogetherCopy.with(group.people), TogetherCopy.join].joined(separator: ", ") }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let theme = Theme.current
        let metrics = theme.metrics
        let side = metrics.tv(56)
        context.symbol(Symbol(TogetherCopy.symbol), in: Rect(x: 0, y: (bounds.height - side) / 2, width: side, height: side), color: theme.palette.accent)
        let join = TextLayout(TogetherCopy.join, font: theme.type.headline, scale: scale)
        let joinX = bounds.width - join.size.width
        context.text(join, at: Point(x: joinX, y: ((bounds.height - join.size.height) / 2).rounded()), color: theme.palette.accentText)

        let x = side + metrics.tv(32)
        let width = joinX - x - metrics.tv(32)
        let lines = [
            (TextLayout(TogetherCopy.eyebrow, font: theme.type.caption1, maxWidth: width, maxLines: 1, scale: scale), theme.palette.accentText),
            (TextLayout(group.name, font: theme.type.headline, maxWidth: width, maxLines: 1, scale: scale), theme.palette.label),
            (TextLayout(TogetherCopy.with(group.people), font: theme.type.callout, maxWidth: width, maxLines: 1, scale: scale), theme.palette.labelSecondary),
        ]
        let gap = metrics.tv(6)
        var y = ((bounds.height - lines.reduce(0) { $0 + $1.0.size.height } - gap * 2) / 2).rounded()
        for (line, color) in lines {
            context.text(line, at: Point(x: x, y: y), color: color)
            y += line.size.height + gap
        }
    }
}
