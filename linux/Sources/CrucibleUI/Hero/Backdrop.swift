import Foundation
import Kiln

/// Full-screen artwork behind a screen (`TVBackdropView`) with the three canvas-tinted scrims that keep text, shelves and
/// the tab bar legible over any picture. `show` waits out rapid focus changes and cross-fades; `dimming` pushes the
/// picture back as content scrolls over it.
@MainActor
public final class BackdropView: View {
    private struct Layer {
        let source: ArtworkSource
        let texture: Texture
        var opacity: Animated
    }

    public var dimming: Float = 0 { didSet { if dimming != oldValue { setNeedsDisplay() } } }

    /// A moving picture over the artwork and under the scrims, such as a muted preview of the focused video: called with
    /// the backdrop's bounds to draw it there, returning whether it drew. Its owner calls `setNeedsDisplay` for each frame.
    public var livePicture: ((inout DrawContext, Rect) -> Bool)? { didSet { setNeedsDisplay() } }
    /// How much of the moving picture shows over the artwork, from 0 to 1.
    public var livePictureOpacity: Float = 0 { didSet { if livePictureOpacity != oldValue { setNeedsDisplay() } } }

    private var layers: [Layer] = []
    private var fadingOut: [Layer] = []
    private var requested: ArtworkSource?
    private var pending: Task<Void, Never>?
    private var waitsForWindow = false

    /// Cross-fades to `source` after the debounce (or at once when `immediate`); nil fades to the canvas.
    public func show(_ source: ArtworkSource?, immediate: Bool = false) {
        guard source != requested else { return }
        requested = source
        waitsForWindow = false
        pending?.cancel()
        pending = Task { [weak self] in
            if !immediate {
                try? await Task.sleep(nanoseconds: UInt64(Durations.backdropDebounce * 1_000_000_000))
            }
            guard !Task.isCancelled, let self else { return }
            await self.load(source)
        }
    }

    private func load(_ source: ArtworkSource?) async {
        guard let source else {
            fadingOut += layers
            layers.removeAll()
            for index in fadingOut.indices { fadingOut[index].opacity.set(0, animation: .backdrop) }
            startAnimating()
            return
        }
        if layers.last?.source == source { return }
        guard let window, let store = window.images, !frame.isEmpty else {
            waitsForWindow = true
            return
        }
        let pixelWidth = Int((max(frame.width, 1) * window.scale).rounded(.up))
        let pixelHeight = Int((max(frame.height, 1) * window.scale).rounded(.up))
        guard let request = source.request(pixelWidth: pixelWidth, pixelHeight: pixelHeight), let texture = await store.load(request) else {
            if requested == source { requested = nil }
            return
        }
        guard !Task.isCancelled, requested == source else { return }
        var opacity = Animated(0)
        opacity.set(1, animation: .backdrop)
        layers.append(Layer(source: source, texture: texture, opacity: opacity))
        startAnimating()
    }

    public override func didMoveToWindow() { resumeWaitingLoad() }

    public override func layoutSubviews() { resumeWaitingLoad() }

    /// Loads what was asked for while the backdrop was out of a window or had no size yet, as Home's is when it is built
    /// behind the tab a launch restores.
    private func resumeWaitingLoad() {
        guard waitsForWindow, window != nil, !frame.isEmpty else { return }
        waitsForWindow = false
        let source = requested
        pending?.cancel()
        pending = Task { [weak self] in await self?.load(source) }
    }

    public override func advanceAnimations(_ dt: Float) -> Bool {
        var moving = false
        for index in layers.indices where layers[index].opacity.advance(dt) { moving = true }
        for index in fadingOut.indices where fadingOut[index].opacity.advance(dt) { moving = true }
        fadingOut.removeAll { $0.opacity.value <= 0.001 }
        if let top = layers.last, top.opacity.value >= 0.999, layers.count > 1 {
            layers.removeFirst(layers.count - 1)
        }
        setNeedsDisplay()
        return moving
    }

    public override func draw(_ context: inout DrawContext) {
        let palette = Theme.current.palette
        let metrics = Theme.current.metrics
        let canvas = palette.canvas
        context.fill(bounds, color: canvas)
        for layer in fadingOut + layers {
            context.image(layer.texture, in: bounds, opacity: layer.opacity.value)
        }
        if livePictureOpacity > 0.001, let livePicture {
            let opacity = min(livePictureOpacity, 1)
            context.faded(opacity) { inner in _ = livePicture(&inner, bounds) }
        }
        let textScrim = Rect(x: 0, y: 0, width: bounds.width * 0.78, height: bounds.height)
        context.gradient(textScrim, vertical: false, stops: [
            (0, canvas.overlay(0.96)), (0.42 / 0.78, canvas.overlay(0.78)), (0.8, canvas.overlay(0.3)), (1, canvas.overlay(0)),
        ])
        let bottom = Rect(x: 0, y: bounds.height * 0.35, width: bounds.width, height: bounds.height * 0.65)
        context.gradient(bottom, vertical: true, stops: [
            (0, canvas.overlay(0)), (0.25, canvas.overlay(0.3)), ((0.72 - 0.35) / 0.65, canvas.overlay(0.7)), (1, canvas.overlay(1)),
        ])
        let top = Rect(x: 0, y: 0, width: bounds.width, height: metrics.backdropTopScrim)
        context.gradient(top, vertical: true, stops: [
            (0, canvas.overlay(0.85)), (0.45, canvas.overlay(0.4)), (0.8, canvas.overlay(0.1)), (1, canvas.overlay(0)),
        ])
        if dimming > 0 {
            context.fill(bounds, color: canvas.overlay(min(max(dimming, 0), 1) * metrics.backdropMaximumDimming))
        }
    }
}

/// A score drawn after the facts under its source's mark (`RatingLine`): Plex's star, or a service's mark from
/// `BrandMarks` (`imdb`, `rottentomatoes-fresh`).
public struct HeroRating: Hashable, Sendable {
    public enum Mark: Hashable, Sendable {
        case star
        case brand(String, isWordmark: Bool)
    }

    public var mark: Mark?
    public var text: String
    /// The score as a screen reader says it, the source named ("IMDb 8.1").
    public var spoken: String?
    /// Drawn out of focus: `text` is then nobody's score.
    public var isCovered: Bool

    public init(mark: Mark?, text: String, spoken: String? = nil, isCovered: Bool = false) {
        self.mark = mark
        self.text = text
        self.spoken = spoken
        self.isCovered = isCovered
    }

    /// Whether the mark tells the score by itself, as Rotten Tomatoes' fresh and rotten ones do.
    var coversMark: Bool {
        guard isCovered, case .brand(let name, _) = mark else { return false }
        return name.hasPrefix("rottentomatoes")
    }
}

/// A title's own lettering, drawn where its name would be: a texture and the size it takes.
public struct HeroLogo: Hashable, Sendable {
    public let texture: Texture
    public let size: Size

    public init(texture: Texture, size: Size) {
        self.texture = texture
        self.size = size
    }

    public static func == (left: HeroLogo, right: HeroLogo) -> Bool { left.texture === right.texture && left.size == right.size }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(texture)) }
}

/// What the hero block shows (`TVHeroInfo`).
public struct HeroInfo: Hashable, Sendable {
    public enum TitleStyle: Sendable { case title2, title1 }

    public var eyebrow: String?
    public var title: String
    public var metaParts: [String]
    public var ratings: [HeroRating]
    public var badges: [String]
    public var synopsis: String?
    /// The synopsis is drawn out of focus: its words are then nobody's.
    public var coversSynopsis = false
    public var progress: Double?
    public var titleStyle: TitleStyle
    /// Stands in for the title's name.
    public var logo: HeroLogo?
    /// Puts the badges at the end of the facts instead of on a line of their own.
    public var inlinesBadges = false
    /// What a screen reader reads for the whole block (`TVHeroInfo.accessibilityText`); built from the fields when nil.
    public var spokenText: String?

    public init(eyebrow: String? = nil, title: String, metaParts: [String] = [], ratings: [HeroRating] = [], badges: [String] = [],
                synopsis: String? = nil, progress: Double? = nil, titleStyle: TitleStyle = .title2, spokenText: String? = nil) {
        self.spokenText = spokenText
        self.eyebrow = eyebrow
        self.title = title
        self.metaParts = metaParts
        self.ratings = ratings
        self.badges = badges
        self.synopsis = synopsis
        self.progress = progress
        self.titleStyle = titleStyle
    }
}

/// The text over a backdrop (`TVHeroInfoView`): eyebrow, title, a middle-dot fact line, outlined badges, the synopsis and
/// a thin progress bar, bottom-aligned in a fixed height. A long title and synopsis give way rather than overflow: the
/// synopsis loses lines first (3, 2, 1), then the title drops to one line, then the synopsis goes. Changes cross-dissolve.
/// Its text can be selected and copied; the view takes the pointer only over text, so what lies behind keeps the rest.
@MainActor
public final class HeroInfoView: View, TextSelecting {
    private var info: HeroInfo?
    private var previous: HeroInfo?
    private var crossfade = Animated(1)
    private let selector = TextSelector()
    /// What is out of focus in the block and where, as it was drawn last.
    private var covers: [(area: Rect, cover: Cover)] = []

    /// Something in the block the viewer has covered.
    public enum Cover: Sendable { case ratings, synopsis }

    /// The viewer clicked something covered, to see it.
    public var onReveal: ((Cover) -> Void)?

    /// The text lies on a stage that is dark whatever the theme is.
    public var isOnDarkStage = false { didSet { if isOnDarkStage != oldValue { setNeedsDisplay() } } }

    private var palette: Palette { isOnDarkStage ? .dark : Theme.current.palette }

    /// The eyebrow's colour, which a feature with its own identity sets (Discover uses Trakt's on-art purple); nil keeps
    /// the app's accent.
    /// How wide the text may run; nil keeps the theme's hero column.
    public var textColumn: Float? { didSet { if textColumn != oldValue { setNeedsDisplay() } } }

    public var eyebrowColor: Color? {
        didSet { if eyebrowColor != oldValue { setNeedsDisplay() } }
    }

    public override init(frame: Rect = .zero) {
        super.init(frame: frame)
        selector.onChange = { [weak self] in self?.setNeedsDisplay() }
    }

    public var selectedText: String? { selector.selectedText }
    public func clearSelection() { selector.clear() }
    public override var isPointerInteractive: Bool { true }
    public override func cursor(at point: Point) -> Cursor { cover(at: point) == nil ? .text : .pointer }

    private func cover(at point: Point) -> Cover? {
        onReveal == nil ? nil : covers.first { $0.area.contains(point) }?.cover
    }

    /// The block as one spoken summary (`TVHeroInfoView.spokenText`): title, eyebrow, facts and scores, badges, synopsis.
    public override var accessibilityLabel: String? {
        guard let info else { return nil }
        if let spoken = info.spokenText, !spoken.isEmpty { return spoken }
        var scores: [String] = []
        for score in info.ratings.map({ $0.spoken ?? $0.text }) where scores.last != score { scores.append(score) }
        let facts = (info.metaParts.filter { !$0.isEmpty } + scores).joined(separator: ", ")
        let badges = info.badges.isEmpty ? nil : info.badges.joined(separator: ", ")
        return [info.title, info.eyebrow, facts, badges, info.coversSynopsis ? nil : info.synopsis].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ")
    }

    public override var accessibilityValue: String? {
        guard let progress = info?.progress, progress > 0, progress < 1 else { return nil }
        return String(format: Strings.lookup("%lld percent watched"), Int((progress * 100).rounded()))
    }

    public override var accessibilityRole: AccessibilityRole { info == nil ? .none : .label }

    public override func hitTest(_ point: Point) -> View? {
        let hit = super.hitTest(point)
        return hit === self && selector.block(at: point) == nil && cover(at: point) == nil ? nil : hit
    }

    public override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        if button == .primary, let cover = cover(at: point) {
            onReveal?(cover)
            return true
        }
        return SelectableText.press(button, at: point, selector: selector, in: self)
    }

    public override func pointerDragged(to point: Point) { selector.drag(to: point) }
    public override func pointerReleased(_ button: MouseButton, at point: Point, inside: Bool) { selector.release() }

    public func configure(_ newInfo: HeroInfo?, animated: Bool) {
        guard newInfo != info else { return }
        if newInfo?.title != info?.title { selector.clear() }
        previous = animated ? info : nil
        info = newInfo
        if animated {
            crossfade.reset(0)
            crossfade.set(1, animation: .timed(duration: Durations.heroText, curve: .easeInOut))
            startAnimating()
        } else {
            crossfade.reset(1)
        }
        setNeedsDisplay()
    }

    public override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = crossfade.advance(dt)
        if !moving { previous = nil }
        setNeedsDisplay()
        return moving
    }

    public override func draw(_ context: inout DrawContext) {
        selector.beginDrawing()
        covers = []
        if let previous, crossfade.value < 1 {
            context.faded(1 - crossfade.value) { inner in draw(previous, selectable: false, context: &inner) }
        }
        if let info {
            context.faded(crossfade.value) { inner in draw(info, selectable: true, context: &inner) }
        }
    }

    private struct Block {
        enum Kind {
            case text(TextLayout, Color), coveredText(TextLayout, Color), badges([TextLayout])
            case meta(TextLayout?, [(HeroRating, TextLayout)], [TextLayout], Font)
            case logo(HeroLogo), progress(Float)
        }
        let kind: Kind
        let height: Float
        let spacingAfter: Float
    }

    private func blocks(for info: HeroInfo, titleLines: Int, synopsisLines: Int, columnWidth: Float? = nil) -> [Block] {
        guard let scale = window?.scale else { return [] }
        let theme = Theme.current
        let type = theme.type
        let metrics = theme.metrics
        let width = min(columnWidth ?? frame.width, textColumn ?? metrics.heroTextColumn)
        let spacing = metrics.heroBlockSpacing
        var result: [Block] = []
        if let eyebrow = info.eyebrow, !eyebrow.isEmpty {
            let layout = TextLayout(eyebrow.uppercased(), font: type.caption1, maxWidth: width, scale: scale)
            result.append(Block(kind: .text(layout, eyebrowColor ?? palette.accentText), height: layout.size.height, spacingAfter: spacing))
        }
        if let logo = info.logo {
            result.append(Block(kind: .logo(logo), height: logo.size.height, spacingAfter: spacing + metrics.tv(14)))
        } else {
            let titleFont = info.titleStyle == .title1 ? type.title1 : type.title2
            let title = TextLayout(info.title, font: titleFont, maxWidth: width, maxLines: titleLines, scale: scale)
            result.append(Block(kind: .text(title, palette.label), height: title.size.height, spacingAfter: spacing + metrics.tv(6)))
        }
        let badges = info.badges.map { TextLayout($0, font: type.badge, scale: scale) }
        let badgeHeight = (badges.map(\.size.height).max() ?? 0) + metrics.badgeInsetVertical * 2
        let meta = info.metaParts.filter { !$0.isEmpty }.joined(separator: "  ·  ")
        let inlined = info.inlinesBadges ? badges : []
        if !meta.isEmpty || !info.ratings.isEmpty || !inlined.isEmpty {
            let layout = meta.isEmpty ? nil : TextLayout(meta, font: type.callout, maxWidth: width, scale: scale)
            let ratings = info.ratings.map { ($0, TextLayout($0.text, font: type.callout, scale: scale).blurred($0.isCovered)) }
            let height = max(layout?.size.height ?? 0, ratings.map(\.1.size.height).max() ?? 0, inlined.isEmpty ? 0 : badgeHeight)
            result.append(Block(kind: .meta(layout, ratings, inlined, type.callout), height: height,
                                spacingAfter: spacing + (inlined.isEmpty ? 0 : metrics.tv(6))))
        }
        if !badges.isEmpty, !info.inlinesBadges {
            result.append(Block(kind: .badges(badges), height: badgeHeight, spacingAfter: spacing))
        }
        if synopsisLines > 0, let synopsis = info.synopsis, !synopsis.isEmpty {
            let layout = TextLayout(synopsis, font: type.body, maxWidth: width, maxLines: synopsisLines, scale: scale)
            result.append(Block(kind: info.coversSynopsis ? .coveredText(layout.blurred(), palette.labelSecondary) : .text(layout, palette.labelSecondary),
                                height: layout.size.height, spacingAfter: spacing + metrics.tv(6)))
        }
        if let progress = info.progress, progress > 0, progress < 1 {
            result.append(Block(kind: .progress(Float(progress)), height: metrics.progressBarThickness, spacingAfter: 0))
        }
        return result
    }

    /// The height the text takes across `width` with the title on up to two lines and the synopsis it carries on up to
    /// three, for a header that sizes itself to the hero rather than the hero to a fixed room.
    public func fittingHeight(width: Float) -> Float {
        guard let info else { return 0 }
        let laidOut = blocks(for: info, titleLines: 2, synopsisLines: 3, columnWidth: width)
        return laidOut.reduce(0) { $0 + $1.height } + laidOut.dropLast().reduce(0) { $0 + $1.spacingAfter }
    }

    private func fitted(_ info: HeroInfo) -> [Block] {
        var titleLines = 2
        var synopsisLines = 3
        while true {
            let laidOut = blocks(for: info, titleLines: titleLines, synopsisLines: synopsisLines)
            let height = laidOut.reduce(0) { $0 + $1.height } + laidOut.dropLast().reduce(0) { $0 + $1.spacingAfter }
            if height <= frame.height + 0.5 { return laidOut }
            if synopsisLines > 1 {
                synopsisLines -= 1
            } else if titleLines > 1 {
                titleLines -= 1
            } else if synopsisLines > 0 {
                synopsisLines = 0
            } else {
                return laidOut
            }
        }
    }

    /// One state of the text; `selectable` registers its text blocks with the selector (the current state, never the one
    /// fading out).
    private func draw(_ info: HeroInfo, selectable: Bool, context: inout DrawContext) {
        let laidOut = fitted(info)
        let metrics = Theme.current.metrics
        let total = laidOut.reduce(0) { $0 + $1.height } + laidOut.dropLast().reduce(0) { $0 + $1.spacingAfter }
        var y = frame.height - total
        for (index, block) in laidOut.enumerated() {
            switch block.kind {
            case .text(let layout, let color):
                if selectable { selector.draw(layout, key: "text.\(index)", at: Point(x: 0, y: y), color: SelectableText.highlight, in: &context) }
                context.text(layout, at: Point(x: 0, y: y), color: color)
            case .coveredText(let layout, let color):
                if selectable { covers.append((Rect(origin: Point(x: 0, y: y), size: layout.size), .synopsis)) }
                context.text(layout, at: Point(x: 0, y: y), color: color)
            case .logo(let logo):
                context.image(logo.texture, in: Rect(origin: Point(x: 0, y: y), size: logo.size))
            case .meta(let layout, let ratings, let badges, let font):
                let line = layout?.size.height ?? ratings.map(\.1.size.height).max() ?? block.height
                let top = y + ((block.height - line) / 2).rounded()
                if selectable, let layout {
                    selector.draw(layout, key: "meta", at: Point(x: 0, y: top), color: SelectableText.highlight, in: &context)
                }
                let end = drawMeta(layout, ratings: ratings, font: font, at: top, notesCovers: selectable, context: &context)
                drawBadges(badges, from: Point(x: end > 0 ? end + metrics.tv(20) : 0, y: y), context: &context)
            case .badges(let layouts):
                drawBadges(layouts, from: Point(x: 0, y: y), context: &context)
            case .progress(let progress):
                ProgressBarStyle.draw(progress: progress, in: Rect(x: 0, y: y, width: metrics.tv(420), height: block.height), onArt: true, context: &context)
            }
            y += block.height + block.spacingAfter
        }
    }

    /// The outlined chips in a row, those that would run past the text column left out.
    private func drawBadges(_ badges: [TextLayout], from origin: Point, context: inout DrawContext) {
        let metrics = Theme.current.metrics
        let column = min(frame.width, textColumn ?? metrics.heroTextColumn)
        var x = origin.x
        for badge in badges {
            let size = Size(width: badge.size.width + metrics.badgeInsetHorizontal * 2, height: badge.size.height + metrics.badgeInsetVertical * 2)
            guard x + size.width <= column else { break }
            context.stroke(Rect(origin: Point(x: x, y: origin.y), size: size), radius: metrics.radiusXS, width: max(metrics.tv(2), 1),
                           color: palette.labelTertiary)
            context.text(badge, at: Point(x: x + metrics.badgeInsetHorizontal, y: origin.y + metrics.badgeInsetVertical), color: palette.labelSecondary)
            x += size.width + metrics.tv(16)
        }
    }

    /// The fact line, then each score under its mark, joined by the line's middle dots; scores that would run past the
    /// text column are left out rather than clipped. Answers where the line ends.
    @discardableResult
    private func drawMeta(_ layout: TextLayout?, ratings: [(HeroRating, TextLayout)], font: Font, at y: Float, notesCovers: Bool,
                          context: inout DrawContext) -> Float {
        guard let scale = window?.scale else { return 0 }
        let column = min(frame.width, textColumn ?? Theme.current.metrics.heroTextColumn)
        let separator = TextLayout("  ·  ", font: font, scale: scale)
        let capHeight = font.size * 0.727
        var x: Float = 0
        if let layout {
            context.text(layout, at: Point(x: 0, y: y), color: palette.labelSecondary)
            x = layout.size.width
        }
        for (index, (rating, text)) in ratings.enumerated() {
            let mark = rating.coversMark ? nil : rating.mark
            let markSize = markSize(mark, capHeight: capHeight)
            let gap = mark == nil ? 0 : font.size * 0.28
            let leading = index == 0 && layout == nil ? 0 : separator.size.width
            guard x + leading + markSize.width + gap + text.size.width <= column else { break }
            if leading > 0 { context.text(separator, at: Point(x: x, y: y), color: palette.labelSecondary) }
            x += leading
            let markRect = Rect(x: x, y: y + text.baseline - capHeight / 2 - markSize.height / 2, width: markSize.width, height: markSize.height)
            switch mark {
            case .star:
                context.symbol("star.fill", in: markRect, color: palette.accent)
            case .brand(let name, _):
                if let gpu = window?.gpu, let texture = BrandMarks.texture(name, gpu: gpu) { context.image(texture, in: markRect) }
            case nil:
                break
            }
            x += markSize.width + gap
            context.text(text, at: Point(x: x, y: y), color: palette.labelSecondary)
            if notesCovers, rating.isCovered {
                covers.append((Rect(x: markRect.x, y: y, width: x + text.size.width - markRect.x, height: text.size.height), .ratings))
            }
            x += text.size.width
        }
        return x
    }

    /// A mark sized to the line's capitals: Plex's star a little taller, a wordmark (IMDb) a little shorter than a logo.
    private func markSize(_ mark: HeroRating.Mark?, capHeight: Float) -> Size {
        switch mark {
        case nil:
            return Size(width: 0, height: 0)
        case .star:
            return Size(width: (capHeight * 1.3).rounded(), height: (capHeight * 1.3).rounded())
        case .brand(let name, let isWordmark):
            let height = (capHeight * (isWordmark ? 1.35 : 1.5)).rounded()
            guard let gpu = window?.gpu, let texture = BrandMarks.texture(name, gpu: gpu), texture.height > 0 else { return Size(width: height, height: height) }
            return Size(width: (height * Float(texture.width) / Float(texture.height)).rounded(), height: height)
        }
    }
}
