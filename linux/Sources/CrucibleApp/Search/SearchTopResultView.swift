import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// The best match for the query (`TVSearchTopResultView`): its poster, a Top Result eyebrow, the title with the query
/// tinted, what it is, and Play or Resume beside Open. The buttons take the focus; the hero itself does not.
@MainActor
final class TopResultView: View {
    var onPlay: ((PlexMetadata) -> Void)?
    var onOpen: ((PlexMetadata) -> Void)?
    var onPlayScene: ((PlexMetadata, Double) -> Void)?

    private let poster = ArtworkView()
    private let play = ButtonView(style: .primary, title: "", symbol: "play.fill")
    private let scene = ButtonView(style: .glass, title: "", symbol: "text.bubble")
    private var found: FoundTitle?
    private let openButton = ButtonView(style: .glass, title: "")
    private var item: PlexMetadata?
    private var model: SearchTopResultModel?
    private var query: String?

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        poster.cornerRadius = Theme.current.metrics.cardCornerRadius
        play.onPress = { [weak self] in
            guard let self, let item = self.item else { return }
            self.onPlay?(item)
        }
        openButton.onPress = { [weak self] in
            guard let self, let item = self.item else { return }
            self.onOpen?(item)
        }
        scene.onPress = { [weak self] in
            guard let self, let item = self.item, let start = self.found?.sceneStart else { return }
            self.onPlayScene?(item, start)
        }
        [poster, play, scene, openButton].forEach(addSubview)
    }

    override var remembersFocus: Bool { true }
    override var preferredFocusView: View? { play.isHidden ? openButton : play }

    /// `newFound` is why this is the title the viewer described and where its scene begins, when Crucible Server found it.
    func show(_ newItem: PlexMetadata, query newQuery: String?, found newFound: FoundTitle?) {
        item = newItem
        found = newFound
        scene.isHidden = newFound?.sceneStart == nil
        if let start = newFound?.sceneStart { scene.title = SearchCopy.playScene(at: start) }
        query = newQuery
        let made = SearchTopResultModel(item: newItem)
        model = made
        poster.source = made.posterPath.map { .path($0, .poster) }
        laidOut = nil
        superview?.setNeedsLayout()
        play.isHidden = !made.canPlay
        play.title = SearchItemActions.playTitle(for: newItem)
        switch newItem.mediaType {
        case "show": openButton.title = String(localized: "Open Show")
        case "episode": openButton.title = String(localized: "Open Episode")
        default: openButton.title = String(localized: "Open Movie")
        }
        setNeedsLayout()
        setNeedsDisplay()
    }

    private var posterSize: Size {
        let metrics = Theme.current.metrics
        return Size(width: metrics.tv(200), height: metrics.tv(300))
    }

    /// The eyebrow, the title and the meta line beside the poster, laid out once per title, width and scale.
    @MainActor
    private struct TextBlock {
        let eyebrow: TextLayout
        let title: TextLayout
        let match: TextLayout?
        let meta: TextLayout
        let reason: TextLayout?

        /// From the poster's top to the end of the meta line.
        var height: Float {
            let metrics = Theme.current.metrics
            return metrics.tv(20) + eyebrow.size.height + metrics.tv(8) + title.size.height + metrics.tv(8) + meta.size.height
                + (reason.map { metrics.tv(12) + $0.size.height } ?? 0)
        }
    }

    private var laidOut: (width: Float, scale: Float, block: TextBlock)?

    private func textBlock(width: Float) -> TextBlock? {
        guard let model else { return nil }
        let scale = window?.scale ?? 1
        if let laidOut, laidOut.width == width, laidOut.scale == scale { return laidOut.block }
        let type = Theme.current.type
        let title = TextLayout(model.title, font: type.screenTitle, maxWidth: width, maxLines: 2, scale: scale)
        let block = TextBlock(
            eyebrow: TextLayout(SearchCopy.topResultEyebrow.uppercased(), font: type.eyebrow, maxWidth: width, scale: scale),
            title: title,
            match: title.showingOnly(utf16: SearchScreen.highlights(of: query, in: model.title).map { (location: $0.lowerBound, length: $0.count) }),
            meta: TextLayout(model.meta, font: type.screenSummary, maxWidth: width, scale: scale),
            reason: found?.reason.map { TextLayout($0, font: type.screenSummary, maxWidth: min(width, Theme.current.metrics.tv(1100)), maxLines: 3, scale: scale) })
        laidOut = (width, scale, block)
        return block
    }

    private func textWidth(in width: Float) -> Float { width - textX - Theme.current.metrics.sideMargin }

    /// Where the buttons go: level with the poster's foot, or under the text when larger type pushes the text down that far.
    private func buttonsY(posterTop: Float, block: TextBlock?) -> Float {
        let metrics = Theme.current.metrics
        let resting = posterTop + posterSize.height - metrics.primaryControlHeight - metrics.tv(20)
        return max(resting, posterTop + (block?.height ?? 0) + metrics.tv(24))
    }

    override func sizeThatFits(_ size: Size) -> Size {
        let metrics = Theme.current.metrics
        let bottom = buttonsY(posterTop: 0, block: textBlock(width: textWidth(in: size.width))) + metrics.primaryControlHeight + metrics.tv(20)
        return Size(width: size.width, height: max(posterSize.height, bottom) + metrics.shelfTopInset + metrics.shelfBottomInset)
    }

    private var textX: Float { Theme.current.metrics.sideMargin + posterSize.width + Theme.current.metrics.gutter }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        poster.frame = Rect(origin: Point(x: metrics.sideMargin, y: metrics.shelfTopInset), size: posterSize)
        let height = metrics.primaryControlHeight
        let playSize = play.sizeThatFits(Size(width: 600, height: height))
        let openSize = openButton.sizeThatFits(Size(width: 600, height: height))
        let y = buttonsY(posterTop: poster.frame.minY, block: textBlock(width: textWidth(in: bounds.width)))
        var x = textX
        if !play.isHidden {
            play.frame = Rect(x: x, y: y, width: playSize.width, height: playSize.height)
            x += playSize.width + metrics.tv(24)
        }
        if !scene.isHidden {
            let sceneSize = scene.sizeThatFits(Size(width: 600, height: height))
            scene.frame = Rect(x: x, y: y, width: sceneSize.width, height: sceneSize.height)
            x += sceneSize.width + metrics.tv(24)
        }
        openButton.frame = Rect(x: x, y: y, width: openSize.width, height: openSize.height)
    }

    override func draw(_ context: inout DrawContext) {
        guard let block = textBlock(width: textWidth(in: bounds.width)) else { return }
        let theme = Theme.current
        let metrics = theme.metrics
        var y = poster.frame.minY + metrics.tv(20)
        context.text(block.eyebrow, at: Point(x: textX, y: y), color: theme.palette.accentText)
        y += block.eyebrow.size.height + metrics.tv(8)
        context.text(block.title, at: Point(x: textX, y: y), color: theme.palette.label)
        if let match = block.match { context.text(match, at: Point(x: textX, y: y), color: theme.palette.accentText) }
        y += block.title.size.height + metrics.tv(8)
        context.text(block.meta, at: Point(x: textX, y: y), color: theme.palette.labelSecondary)
        if let reason = block.reason {
            y += block.meta.size.height + metrics.tv(12)
            context.text(reason, at: Point(x: textX, y: y), color: theme.palette.label)
        }
    }
}
