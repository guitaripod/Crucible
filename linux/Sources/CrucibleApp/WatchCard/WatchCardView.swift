import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// The colours of one card look (WatchCardPalette on Apple): fixed values, so the shared image is the same whatever
/// appearance the app is in.
struct WatchCardPalette {
    let ground: Color
    let groundDeep: Color
    let ink: Color
    let inkSecondary: Color
    let inkTertiary: Color
    let accent: Color
    let hairline: Color
    let well: Color
    let washAlpha: Float
    let glowAlpha: Float
    let posterShadow: Float
    let isDark: Bool

    static func make(_ style: WatchCardStyle, tone: WatchCardTone?) -> WatchCardPalette {
        switch style {
        case .artwork:
            let tone = tone ?? .neutral
            let ink = Color(hex: 0xFBF8F4)
            return WatchCardPalette(
                ground: tone.ground, groundDeep: tone.groundDeep,
                ink: ink, inkSecondary: ink.withSRGBAlpha(0.76), inkTertiary: ink.withSRGBAlpha(0.52),
                accent: tone.accent, hairline: Color(hex: 0xFFFFFF, srgbAlpha: 0.16), well: Color(hex: 0xFFFFFF, srgbAlpha: 0.10),
                washAlpha: 0.62, glowAlpha: 0.30, posterShadow: 0.6, isDark: true
            )
        case .ember:
            let ink = Color(hex: 0xF6F3EF)
            return WatchCardPalette(
                ground: Color(hex: 0x0E0D0C), groundDeep: Color(hex: 0x0E0D0C),
                ink: ink, inkSecondary: ink.withSRGBAlpha(0.72), inkTertiary: ink.withSRGBAlpha(0.48),
                accent: Color(hex: 0xFF9F0A), hairline: Color(hex: 0xFFFFFF, srgbAlpha: 0.14), well: Color(hex: 0xFFFFFF, srgbAlpha: 0.08),
                washAlpha: 0.42, glowAlpha: 0.34, posterShadow: 0.6, isDark: true
            )
        case .paper:
            let ink = Color(hex: 0x1C1813)
            return WatchCardPalette(
                ground: Color(hex: 0xF5F0E7), groundDeep: Color(hex: 0xEAE2D5),
                ink: ink, inkSecondary: ink.withSRGBAlpha(0.70), inkTertiary: ink.withSRGBAlpha(0.48),
                accent: Color(hex: 0xC4470F), hairline: ink.withSRGBAlpha(0.14), well: ink.withSRGBAlpha(0.07),
                washAlpha: 0, glowAlpha: 0.10, posterShadow: 0.28, isDark: false
            )
        case .noir:
            return WatchCardPalette(
                ground: Color(hex: 0x050505), groundDeep: Color(hex: 0x000000),
                ink: Color(hex: 0xFFFFFF), inkSecondary: Color(hex: 0xFFFFFF, srgbAlpha: 0.74), inkTertiary: Color(hex: 0xFFFFFF, srgbAlpha: 0.50),
                accent: Color(hex: 0xFFFFFF), hairline: Color(hex: 0xFFFFFF, srgbAlpha: 0.18), well: Color(hex: 0xFFFFFF, srgbAlpha: 0.11),
                washAlpha: 0.5, glowAlpha: 0, posterShadow: 0.7, isDark: true
            )
        }
    }
}

/// The type of one card look. Inter is all Linux has, so the looks are told apart by weight, tracking and case rather
/// than by face: heavy and tight for Artwork and Ember, upright for Paper, black capitals for Noir. The viewer's own
/// words are always set in italic, as a quote.
struct WatchCardType {
    let style: WatchCardStyle

    var uppercasesTitle: Bool { style == .noir }

    func title(_ size: Float) -> Font {
        switch style {
        case .paper: return Font(size: size, weight: .bold)
        case .noir: return Font(size: size * 1.12, weight: .heavy)
        default: return Font(size: size, weight: .heavy)
        }
    }

    func body(_ size: Float, _ weight: Font.Weight) -> Font.Weight {
        switch style {
        case .paper: return weight == .regular ? .regular : .semibold
        default: return weight
        }
    }

    func label(_ size: Float) -> Font.Weight {
        switch style {
        case .paper: return .bold
        case .noir: return .heavy
        default: return .heavy
        }
    }

    func number(_ size: Float) -> Font.Weight {
        switch style {
        case .paper: return .bold
        case .noir: return .heavy
        default: return .heavy
        }
    }

    func titleKern(_ size: Float) -> Float {
        switch style {
        case .noir: return size * 0.01
        case .paper: return -size * 0.01
        default: return -size * 0.02
        }
    }
}

/// One part of a card's text, in the order a card reads (WatchCardBlock on Apple).
enum WatchCardBlock {
    enum Kind: CaseIterable {
        case eyebrow, title, context, credit, facts, genres, progress, rating, scores, take
    }

    case eyebrow(String)
    case title(String)
    case context(String)
    case credit(String)
    case facts(String)
    case genres([String])
    case progress(WatchCardFacts.Progress)
    case rating(UserRating, scores: [DetailRating])
    case scores([DetailRating])
    case take(String)

    var kind: Kind {
        switch self {
        case .eyebrow: return .eyebrow
        case .title: return .title
        case .context: return .context
        case .credit: return .credit
        case .facts: return .facts
        case .genres: return .genres
        case .progress: return .progress
        case .rating: return .rating
        case .scores: return .scores
        case .take: return .take
        }
    }
}

/// How one run of text on a card is set, in card pixels.
struct WatchCardTextSpec {
    var size: Float
    var weight: Font.Weight
    var italic = false
    var kern: Float = 0
    var alignment: TextStyle.Alignment = .leading
}

/// Everything one card image is drawn from: the title's facts, the viewer's rating and words, their choices and the
/// prepared artwork. The same draft always draws the same image, so a preview is exactly what is shared.
struct WatchCardDraft {
    let facts: WatchCardFacts
    let rating: UserRating?
    let take: String?
    let options: WatchCardOptions
    let content: WatchCardContent

    var cleanTake: String? { WatchCardTake.clean(take) }

    /// The blocks beside or under the artwork: what the title is and the facts the viewer chose to show.
    var infoBlocks: [WatchCardBlock] {
        var blocks: [WatchCardBlock] = [.eyebrow(facts.eyebrow), .title(facts.title)]
        if let context = facts.context { blocks.append(.context(context)) }
        guard options.showsDetails else { return blocks }
        if let credit = facts.credit { blocks.append(.credit(credit)) }
        if !facts.facts.isEmpty { blocks.append(.facts(Self.unbroken(facts.facts))) }
        if !facts.genres.isEmpty { blocks.append(.genres(facts.genres)) }
        return blocks
    }

    /// The facts on one line where they fit, wrapping only after a separator so "4 Seasons" and "TV-MA" never split.
    private static func unbroken(_ facts: [String]) -> String {
        facts.map { fact in
            fact.replacingOccurrences(of: " ", with: "\u{00A0}").replacingOccurrences(of: "-", with: "\u{2060}-\u{2060}")
        }.joined(separator: "\u{00A0}\u{00A0}·\u{00A0} ")
    }

    var shownScores: [DetailRating] { options.showsScores ? facts.scores : [] }

    var shownRating: UserRating? { options.showsRating ? rating : nil }

    var progress: WatchCardFacts.Progress? { options.showsWatched ? facts.progress : nil }

    var watchedLine: String? {
        guard options.showsWatched, !facts.watched.isEmpty else { return nil }
        return facts.watched.joined(separator: "  ·  ").uppercased()
    }

    /// The verdict: the stars (with the scores on their row when `merging`), the scores alone otherwise, and the
    /// viewer's words.
    func verdictBlocks(mergingScores merging: Bool) -> [WatchCardBlock] {
        var blocks: [WatchCardBlock] = []
        if let progress { blocks.append(.progress(progress)) }
        let scores = shownScores
        if let rating = shownRating {
            blocks.append(.rating(rating, scores: merging ? scores : []))
            if !merging, !scores.isEmpty { blocks.append(.scores(scores)) }
        } else if !scores.isEmpty {
            blocks.append(.scores(scores))
        }
        if let take = cleanTake { blocks.append(.take(take)) }
        return blocks
    }
}

/// The drawing primitives every card layout shares (WatchCardCanvas on Apple), in card pixels mapped onto the view by
/// `unit`, so the preview on screen and the full-size export are the same drawing.
@MainActor
struct WatchCardCanvas {
    let context: DrawContext
    let unit: Float
    let rasterScale: Float
    let size: Size
    let palette: WatchCardPalette
    let type: WatchCardType
    let gpu: GPU

    private func scaled(_ x: Float, _ y: Float, _ width: Float, _ height: Float) -> Rect {
        Rect(x: x * unit, y: y * unit, width: width * unit, height: height * unit)
    }

    private func layout(_ string: String, _ spec: WatchCardTextSpec, width: Float, lines: Int) -> TextLayout {
        var font = Font(size: spec.size * unit, weight: spec.weight)
        font.italic = spec.italic
        font.letterSpacing = spec.kern * unit
        return TextLayout(string, font: font, maxWidth: width * unit, maxLines: lines, alignment: spec.alignment, scale: rasterScale)
    }

    /// The height of one unbounded line of `string` set in `spec`.
    func lineHeight(_ string: String, _ spec: WatchCardTextSpec) -> Float {
        layout(string, spec, width: 0, lines: 1).size.height / unit
    }

    /// The height of `string` wrapped to `width` and cut to `limit` lines.
    func height(_ string: String, _ spec: WatchCardTextSpec, width: Float, lines limit: Int) -> Float {
        layout(string, spec, width: width, lines: limit).size.height / unit
    }

    /// The width of `string` on one line.
    func width(_ string: String, _ spec: WatchCardTextSpec) -> Float {
        layout(string, spec, width: 0, lines: 1).size.width / unit
    }

    /// How many lines `string` takes at `width`, cut to `limit`.
    func lineCount(_ string: String, _ spec: WatchCardTextSpec, width: Float, limit: Int) -> Int {
        layout(string, spec, width: width, lines: limit).lineCount
    }

    @discardableResult
    func draw(_ string: String, _ spec: WatchCardTextSpec, x: Float, y: Float, width: Float, lines limit: Int = 1) -> Float {
        let laid = layout(string, spec, width: width, lines: limit)
        let height = laid.size.height / unit
        context.text(laid, at: Point(x: x * unit, y: y * unit), color: palette.ink)
        return height
    }

    // MARK: Ground

    func fillGround() {
        context.gradient(scaled(0, 0, size.width, size.height), vertical: true, stops: [(0, palette.ground), (1, palette.groundDeep)])
    }

    /// The blurred artwork across the whole card, tinted with the ground so the type stays legible, and deepening
    /// toward the foot where the small print sits.
    func drawWash(_ image: Texture?) {
        guard let image, palette.washAlpha > 0 else { return }
        let band = scaled(0, 0, size.width, size.height)
        context.image(image, in: band, opacity: palette.washAlpha, srgb: true)
        context.fill(band, color: palette.ground.withSRGBAlpha(0.30))
        context.gradient(band, vertical: true, stops: [
            (0, palette.groundDeep.withSRGBAlpha(0.10)),
            (0.55, palette.groundDeep.withSRGBAlpha(0.55)),
            (1, palette.groundDeep.withSRGBAlpha(0.92)),
        ])
    }

    func drawGlow(centerX x: Float, _ y: Float, radius: Float) {
        guard palette.glowAlpha > 0 else { return }
        context.glow(in: scaled(0, 0, size.width, size.height), radius: 0, center: Point(x: x * unit, y: y * unit),
                     glowRadius: radius * unit, color: palette.accent.withSRGBAlpha(palette.glowAlpha))
    }

    /// A printed page's thin rule inset from the edge, for the Paper look.
    func drawPageRule(inset: Float) {
        context.stroke(scaled(inset, inset, size.width - inset * 2, size.height - inset * 2), radius: inset * 0.5 * unit,
                       width: 2 * unit, color: palette.hairline)
    }

    // MARK: Artwork

    @discardableResult
    func drawPoster(_ image: Texture?, symbol: String, in rect: Rect, radius: Float) -> Rect {
        let drawn = Rect(x: rect.minX * unit, y: rect.minY * unit, width: rect.width * unit, height: rect.height * unit)
        context.shadow(drawn, radius: radius * unit, blur: rect.height * 0.08 * unit, offsetY: rect.height * 0.035 * unit,
                       opacity: palette.posterShadow, color: .black)
        context.fill(drawn, radius: radius * unit, color: palette.groundDeep)
        if let image {
            context.image(image, in: drawn, radius: radius * unit, srgb: true)
        } else {
            context.fill(drawn, radius: radius * unit, color: palette.well)
            let side = rect.width * 0.3
            context.symbol(Symbol(symbol), in: Rect(x: (rect.midX - side / 2) * unit, y: (rect.midY - side / 2) * unit,
                                                    width: side * unit, height: side * unit), color: palette.inkTertiary)
        }
        let border = Rect(x: (rect.minX + 1) * unit, y: (rect.minY + 1) * unit, width: (rect.width - 2) * unit, height: (rect.height - 2) * unit)
        context.stroke(border, radius: radius * unit, width: 2 * unit,
                       color: palette.isDark ? Color(hex: 0xFFFFFF, srgbAlpha: 0.12) : Color(hex: 0x000000, srgbAlpha: 0.10))
        return rect
    }

    /// The code as a white sticker on the poster's bottom-right corner, so it stays scannable over any artwork.
    func drawQR(_ qr: WatchCardQR?, onPoster poster: Rect) {
        guard let qr, poster.width > 0 else { return }
        let chip = poster.width * 0.26
        let inset = poster.width * 0.055
        let box = Rect(x: poster.maxX - chip - inset, y: poster.maxY - chip - inset, width: chip, height: chip)
        let drawn = scaled(box.minX, box.minY, chip, chip)
        context.shadow(drawn, radius: chip * 0.16 * unit, blur: chip * 0.06 * unit, offsetY: chip * 0.02 * unit, opacity: 0.4, color: .black)
        context.fill(drawn, radius: chip * 0.16 * unit, color: Color(hex: 0xFFFFFF))
        let quiet = chip * 0.09
        let cell = (chip - quiet * 2) / Float(qr.width)
        let ink = Color(hex: 0x141210)
        for row in 0..<qr.width {
            for column in 0..<qr.width where qr.bits[row * qr.width + column] {
                context.fill(scaled(box.minX + quiet + Float(column) * cell, box.minY + quiet + Float(row) * cell, cell, cell), color: ink)
            }
        }
    }

    // MARK: Rating

    func starsWidth(size: Float) -> Float {
        let gap = size * 0.16
        return Float(UserRating.maxStars) * size + gap * Float(UserRating.maxStars - 1)
    }

    /// Five stars at `size`, the viewer's share of each in the accent over a faint whole star, so a half star reads
    /// as half.
    @discardableResult
    func drawStars(_ rating: UserRating, x: Float, y: Float, size: Float) -> Float {
        let gap = size * 0.16
        let empty = palette.well.withSRGBAlpha(palette.isDark ? 0.22 : 0.12)
        for index in 0..<UserRating.maxStars {
            let starRect = scaled(x + Float(index) * (size + gap), y, size, size)
            context.symbol(Symbol("star.fill"), in: starRect, color: empty)
            let share = min(1, max(0, rating.stars - Double(index)))
            guard share > 0 else { continue }
            if share >= 1 {
                context.symbol(Symbol("star.fill"), in: starRect, color: palette.accent)
            } else {
                context.symbol(Symbol("star.leadinghalf.filled"), in: starRect, color: palette.accent)
            }
        }
        return starsWidth(size: size)
    }

    // MARK: Chips, scores, progress

    func chipWidth(_ text: String, height: Float) -> Float {
        width(text, chipText(height)) + height * 0.9
    }

    private func chipText(_ height: Float) -> WatchCardTextSpec {
        var spec = WatchCardTextSpec(size: height * 0.48, weight: type.body(height * 0.48, .semibold))
        spec.alignment = .center
        return spec
    }

    func drawChip(_ text: String, x: Float, y: Float, height: Float) {
        let box = Rect(x: x, y: y, width: chipWidth(text, height: height), height: height)
        context.fill(scaled(box.minX, box.minY, box.width, box.height), radius: box.height * 0.5 * unit, color: palette.well)
        let spec = chipText(height)
        draw(text, spec, x: box.minX, y: box.minY + (box.height - lineHeight(text, spec)) / 2, width: box.width)
    }

    private func scoreText(_ height: Float) -> WatchCardTextSpec {
        WatchCardTextSpec(size: height * 0.66, weight: .bold)
    }

    /// The bundled mark of a score's source (BrandMark on Apple), or nil for the card's own star.
    private func mark(for rating: DetailRating, height: Float) -> (texture: Texture, width: Float)? {
        guard case .score(let score) = rating.mark else { return nil }
        let name: String
        switch score.source {
        case .trakt: name = "trakt"
        case .imdb: name = "imdb"
        case .tmdb: name = "tmdb"
        case .rottenTomatoes: name = score.value >= 60 ? "rottentomatoes-fresh" : "rottentomatoes-rotten"
        case .metascore: name = "metacritic"
        case .letterboxd: name = palette.isDark ? "letterboxd-dark" : "letterboxd-light"
        case .myAnimeList: name = "myanimelist"
        }
        guard let texture = BrandMarks.texture(name, gpu: gpu) else { return nil }
        let markHeight = height * 0.78
        return (texture, markHeight * Float(texture.width) / max(Float(texture.height), 1))
    }

    func scoreWidth(_ rating: DetailRating, height: Float) -> Float {
        let markWidth = mark(for: rating, height: height).map { $0.width + height * 0.22 } ?? 0
        return markWidth + width(rating.text, scoreText(height))
    }

    func scoresWidth(_ ratings: [DetailRating], height: Float) -> Float {
        let widths = ratings.map { scoreWidth($0, height: height) }
        return widths.reduce(0, +) + Float(max(0, ratings.count - 1)) * height * 0.7
    }

    /// Each score behind its source's own mark, in a row from (`x`, `y`).
    func drawScores(_ ratings: [DetailRating], x: Float, y: Float, height: Float) {
        var cursor = x
        let text = scoreText(height)
        for rating in ratings {
            if let mark = mark(for: rating, height: height) {
                let markHeight = height * 0.78
                context.image(mark.texture, in: scaled(cursor, y + (height - markHeight) / 2, mark.width, markHeight), srgb: true)
                cursor += mark.width + height * 0.22
            }
            let valueWidth = width(rating.text, text)
            draw(rating.text, text, x: cursor, y: y + (height - lineHeight(rating.text, text)) / 2, width: valueWidth + 4)
            cursor += valueWidth + height * 0.7
        }
    }

    /// One segment per episode of a season (or season of a show), filled as far as it was watched; past a few dozen
    /// the segments would be slivers, so the whole run is one bar.
    func drawProgress(_ progress: WatchCardFacts.Progress, in rect: Rect) {
        let count = progress.segments.count
        let gap = count > 1 ? min(rect.height * 0.9, rect.width / Float(count) * 0.28) : 0
        let segmentWidth = count > 0 ? (rect.width - gap * Float(count - 1)) / Float(count) : 0
        guard count > 0, count <= 40, segmentWidth >= rect.height * 0.9 else {
            let share = progress.total > 0 ? Double(progress.watched) / Double(progress.total) : 0
            drawBar(share, in: rect)
            return
        }
        for (index, share) in progress.segments.enumerated() {
            drawBar(share, in: Rect(x: rect.minX + Float(index) * (segmentWidth + gap), y: rect.minY, width: segmentWidth, height: rect.height))
        }
    }

    private func drawBar(_ share: Double, in rect: Rect) {
        let box = scaled(rect.minX, rect.minY, rect.width, rect.height)
        let radius = rect.height * 0.5 * unit
        context.fill(box, radius: radius, color: palette.well)
        guard share > 0 else { return }
        let filled = Rect(x: box.minX, y: box.minY, width: max(box.height, box.width * Float(min(1, share))), height: box.height)
        context.fill(filled, radius: radius, color: palette.accent)
    }

    // MARK: Wordmark

    private func wordmarkText(_ height: Float) -> WatchCardTextSpec {
        WatchCardTextSpec(size: height * 0.62, weight: type.label(height * 0.62), kern: height * 0.14)
    }

    func wordmarkWidth(height: Float) -> Float {
        height * 0.78 + height * 0.28 + width("CRUCIBLE", wordmarkText(height))
    }

    /// The flame and CRUCIBLE, `height` tall, from (`x`, `y`).
    func drawWordmark(x: Float, y: Float, height: Float) {
        var cursor = x
        let markSize = height * 0.78
        context.symbol(Symbol("flame.fill"), in: scaled(cursor, y + (height - markSize) / 2, markSize, markSize), color: palette.accent)
        cursor += markSize + height * 0.28
        let text = wordmarkText(height)
        draw("CRUCIBLE", text, x: cursor, y: y + (height - lineHeight("CRUCIBLE", text)) / 2 + height * 0.03, width: 400)
    }

    /// The small print along a card's foot: when it was watched on the left, the wordmark on the right.
    func drawFoot(line: String?, minX: Float, maxX: Float, centerY: Float, height: Float) {
        let markWidth = wordmarkWidth(height: height)
        drawWordmark(x: maxX - markWidth, y: centerY - height / 2, height: height)
        guard let line else { return }
        let text = WatchCardTextSpec(size: height * 0.56, weight: type.label(height * 0.56), kern: height * 0.56 * 0.12)
        draw(line, text, x: minX, y: centerY - lineHeight(line, text) / 2, width: maxX - minX - markWidth - height)
    }
}

/// Sets a column of blocks (WatchCardStack on Apple): measures each at a width, spaces them, drops what does not fit,
/// and draws them left-aligned or centred.
@MainActor
struct WatchCardStack {
    struct Metrics {
        var eyebrow: Float
        var title: Float
        var titleMinimum: Float
        var titleLines: Int
        var context: Float
        var body: Float
        var chip: Float
        var score: Float
        var star: Float
        var take: Float
        var takeLines: Int
        var progress: Float
        var unit: Float
    }

    let canvas: WatchCardCanvas
    let metrics: Metrics
    let alignment: TextStyle.Alignment

    private var palette: WatchCardPalette { canvas.palette }
    private var type: WatchCardType { canvas.type }

    // MARK: Text styles

    private var eyebrowText: WatchCardTextSpec {
        WatchCardTextSpec(size: metrics.eyebrow, weight: type.label(metrics.eyebrow), kern: metrics.eyebrow * 0.16, alignment: alignment)
    }

    private func titleText(_ size: Float) -> WatchCardTextSpec {
        WatchCardTextSpec(size: size, weight: type.title(size).weight, kern: type.titleKern(size), alignment: alignment)
    }

    private var contextText: WatchCardTextSpec {
        WatchCardTextSpec(size: metrics.context, weight: type.body(metrics.context, .semibold), alignment: alignment)
    }

    private var creditText: WatchCardTextSpec {
        WatchCardTextSpec(size: metrics.body, weight: type.body(metrics.body, .medium), alignment: alignment)
    }

    private var factsText: WatchCardTextSpec {
        WatchCardTextSpec(size: metrics.body, weight: type.body(metrics.body, .medium), alignment: alignment)
    }

    private var takeText: WatchCardTextSpec {
        WatchCardTextSpec(size: metrics.take, weight: .medium, italic: true, alignment: alignment)
    }

    private var progressLabel: WatchCardTextSpec {
        WatchCardTextSpec(size: metrics.body * 0.78, weight: type.label(metrics.body * 0.78), kern: metrics.body * 0.1, alignment: alignment)
    }

    private var numberText: WatchCardTextSpec {
        WatchCardTextSpec(size: metrics.star * 0.86, weight: type.number(metrics.star * 0.86))
    }

    private func title(_ string: String) -> String {
        type.uppercasesTitle ? string.uppercased() : string
    }

    /// The largest title size, down to the minimum, at which the title takes no more than its lines.
    private func titleSize(_ string: String, width: Float) -> Float {
        var size = metrics.title
        while size > metrics.titleMinimum, canvas.lineCount(title(string), titleText(size), width: width, limit: metrics.titleLines) > metrics.titleLines {
            size -= 2
        }
        return size
    }

    private func quoted(_ string: String) -> String {
        let locale = Formatters.interfaceLocale
        return "\(locale.quotationBeginDelimiter ?? "“")\(string)\(locale.quotationEndDelimiter ?? "”")"
    }

    // MARK: Measuring

    func gap(before block: WatchCardBlock) -> Float {
        let unit = metrics.unit
        switch block.kind {
        case .eyebrow: return 0
        case .title: return unit * 0.7
        case .context: return unit * 0.7
        case .credit: return unit * 1.4
        case .facts: return unit * 0.9
        case .genres: return unit * 2
        case .progress: return unit * 2.6
        case .rating: return unit * 2.6
        case .scores: return unit * 2
        case .take: return unit * 2.2
        }
    }

    func height(of block: WatchCardBlock, width: Float) -> Float {
        switch block {
        case .eyebrow(let text):
            return canvas.height(text.uppercased(), eyebrowText, width: width, lines: 1)
        case .title(let text):
            let size = titleSize(text, width: width)
            return canvas.height(title(text), titleText(size), width: width, lines: metrics.titleLines)
        case .context(let text):
            return canvas.height(text, contextText, width: width, lines: 2)
        case .credit(let text):
            return canvas.height(text, creditText, width: width, lines: 1)
        case .facts(let text):
            return canvas.height(text, factsText, width: width, lines: 2)
        case .genres:
            return metrics.chip
        case .progress:
            return canvas.lineHeight(progressLabelText, progressLabel) + metrics.unit * 0.8 + metrics.progress
        case .rating:
            return max(metrics.star, canvas.lineHeight("0.0", numberText))
        case .scores:
            return metrics.score
        case .take(let text):
            return canvas.height(quoted(text), takeText, width: width, lines: metrics.takeLines)
        }
    }

    private var progressLabelText: String { "Watched" }

    func height(of blocks: [WatchCardBlock], width: Float) -> Float {
        blocks.enumerated().reduce(0) { total, entry in
            total + (entry.offset == 0 ? 0 : gap(before: entry.element)) + height(of: entry.element, width: width)
        }
    }

    /// `blocks` cut to `width` (scores and genres keep only what fits their row, and go when nothing does), then
    /// without the kinds in `order`, one at a time from the first, until the rest fit in `limit`.
    func fitting(_ blocks: [WatchCardBlock], width: Float, limit: Float, dropping order: [WatchCardBlock.Kind]) -> [WatchCardBlock] {
        var kept = blocks.compactMap { narrowed($0, width: width) }
        for kind in order where height(of: kept, width: width) > limit {
            kept.removeAll { $0.kind == kind }
        }
        return kept
    }

    private func narrowed(_ block: WatchCardBlock, width: Float) -> WatchCardBlock? {
        switch block {
        case .scores(let scores):
            let fitted = fittingScores(scores, width: width)
            return fitted.isEmpty ? nil : .scores(fitted)
        case .genres(let genres):
            let fitted = fittingGenres(genres, width: width)
            return fitted.isEmpty ? nil : .genres(fitted)
        case .rating(let rating, let scores):
            return .rating(rating, scores: fittingScores(scores, width: width - ratingWidth(rating) - metrics.star * 0.6))
        default:
            return block
        }
    }

    /// The scores from the first that fit side by side in `width`.
    private func fittingScores(_ scores: [DetailRating], width: Float) -> [DetailRating] {
        var kept: [DetailRating] = []
        for score in scores where canvas.scoresWidth(kept + [score], height: metrics.score) <= width {
            kept.append(score)
        }
        return kept
    }

    /// The genres from the first that fit in one row of chips in `width`.
    private func fittingGenres(_ genres: [String], width: Float) -> [String] {
        var kept: [String] = []
        var used: Float = 0
        for genre in genres {
            let next = used + (kept.isEmpty ? 0 : metrics.chip * 0.24) + canvas.chipWidth(genre, height: metrics.chip)
            guard next <= width else { break }
            kept.append(genre)
            used = next
        }
        return kept
    }

    /// Whether the scores fit on the rating's own row at `width`, after the stars and the number.
    func scoresFitBesideRating(_ rating: UserRating, scores: [DetailRating], width: Float) -> Bool {
        guard !scores.isEmpty, alignment != .center else { return false }
        return ratingWidth(rating) + metrics.star * 0.6 + canvas.scoresWidth(scores, height: metrics.score) <= width
    }

    private func ratingWidth(_ rating: UserRating) -> Float {
        canvas.starsWidth(size: metrics.star) + metrics.star * 0.34 + canvas.width(rating.text, numberText)
    }

    // MARK: Drawing

    @discardableResult
    func draw(_ blocks: [WatchCardBlock], x: Float, y: Float, width: Float) -> Float {
        var cursor = y
        for (index, block) in blocks.enumerated() {
            if index > 0 { cursor += gap(before: block) }
            let height = height(of: block, width: width)
            draw(block, x: x, y: cursor, width: width, height: height)
            cursor += height
        }
        return cursor
    }

    private func draw(_ block: WatchCardBlock, x: Float, y: Float, width: Float, height: Float) {
        switch block {
        case .eyebrow(let text):
            canvas.draw(text.uppercased(), eyebrowText, x: x, y: y, width: width)
        case .title(let text):
            let size = titleSize(text, width: width)
            canvas.draw(title(text), titleText(size), x: x, y: y, width: width, lines: metrics.titleLines)
        case .context(let text):
            canvas.draw(text, contextText, x: x, y: y, width: width, lines: 2)
        case .credit(let text):
            canvas.draw(text, creditText, x: x, y: y, width: width)
        case .facts(let text):
            canvas.draw(text, factsText, x: x, y: y, width: width, lines: 2)
        case .genres(let genres):
            drawGenres(genres, x: x, y: y, width: width)
        case .progress(let progress):
            let label = progressLabel
            canvas.draw(progress.label.uppercased(), label, x: x, y: y, width: width)
            let barWidth = alignment == .center ? min(width, metrics.progress * 46) : width
            let barX = alignment == .center ? x + width / 2 - barWidth / 2 : x
            canvas.drawProgress(progress, in: Rect(x: barX, y: y + height - metrics.progress, width: barWidth, height: metrics.progress))
        case .rating(let rating, let scores):
            drawRating(rating, scores: scores, x: x, y: y, width: width, height: height)
        case .scores(let scores):
            let scoresWidth = canvas.scoresWidth(scores, height: metrics.score)
            let scoresX = alignment == .center ? x + width / 2 - scoresWidth / 2 : x
            canvas.drawScores(scores, x: scoresX, y: y, height: metrics.score)
        case .take(let text):
            canvas.draw(quoted(text), takeText, x: x, y: y, width: width, lines: metrics.takeLines)
        }
    }

    private func drawGenres(_ genres: [String], x: Float, y: Float, width: Float) {
        let gap = metrics.chip * 0.24
        var shown: [(String, Float)] = []
        var used: Float = 0
        for genre in genres {
            let genreWidth = canvas.chipWidth(genre, height: metrics.chip)
            let next = used + (shown.isEmpty ? 0 : gap) + genreWidth
            guard next <= width else { break }
            shown.append((genre, genreWidth))
            used = next
        }
        var cursor = alignment == .center ? x + width / 2 - used / 2 : x
        for (genre, genreWidth) in shown {
            canvas.drawChip(genre, x: cursor, y: y, height: metrics.chip)
            cursor += genreWidth + gap
        }
    }

    /// The stars and the number beside them, with the scores on the far side of the row when they fit there.
    private func drawRating(_ rating: UserRating, scores: [DetailRating], x: Float, y: Float, width: Float, height: Float) {
        let ratingWidth = ratingWidth(rating)
        let starsX = alignment == .center ? x + width / 2 - ratingWidth / 2 : x
        canvas.drawStars(rating, x: starsX, y: y + (height - metrics.star) / 2, size: metrics.star)
        let number = numberText
        canvas.draw(rating.text, number, x: starsX + canvas.starsWidth(size: metrics.star) + metrics.star * 0.34,
                    y: y + (height - canvas.lineHeight(rating.text, number)) / 2, width: 200)
        guard !scores.isEmpty else { return }
        let scoresWidth = canvas.scoresWidth(scores, height: metrics.score)
        canvas.drawScores(scores, x: x + width - scoresWidth, y: y + (height - metrics.score) / 2, height: metrics.score)
    }
}

/// The card drawn into the view's bounds at any size: every measure is in the card's pixels and scales with the view's
/// width, so the preview on screen and the full-size export are the same drawing with text set natively for each.
@MainActor
final class WatchCardView: View {
    var draft: WatchCardDraft? {
        didSet {
            setNeedsDisplay()
        }
    }
    var format: WatchCardFormat {
        didSet {
            guard format != oldValue else { return }
            setNeedsDisplay()
        }
    }

    init(draft: WatchCardDraft?, format: WatchCardFormat) {
        self.draft = draft
        self.format = format
        super.init()
    }

    override func draw(_ context: inout DrawContext) {
        guard let draft, let gpu = window?.gpu, bounds.width > 0 else { return }
        let pixels = format.pixelSize
        let size = Size(width: Float(pixels.width), height: Float(pixels.height))
        let canvas = WatchCardCanvas(
            context: context, unit: bounds.width / size.width, rasterScale: window?.scale ?? 1, size: size,
            palette: WatchCardPalette.make(draft.options.style, tone: draft.content.tone),
            type: WatchCardType(style: draft.options.style), gpu: gpu
        )
        canvas.fillGround()
        canvas.drawWash(draft.content.wash)
        canvas.drawGlow(centerX: Float(pixels.width) * 0.92, Float(pixels.height) * 0.04, radius: Float(pixels.width) * 0.75)
        if draft.options.style == .paper {
            canvas.drawPageRule(inset: 30)
        }
        var poster: Rect = .zero
        switch format {
        case .card: poster = CardComposition(canvas: canvas, draft: draft).draw()
        case .story: poster = StoryComposition(canvas: canvas, draft: draft).draw()
        case .square: poster = SquareComposition(canvas: canvas, draft: draft).draw()
        }
        canvas.drawQR(draft.content.qr, onPoster: poster)
    }

    override var accessibilityRole: AccessibilityRole { .image }
    override var accessibilityLabel: String? {
        draft.map { $0.facts.spokenSummary(rating: $0.shownRating, take: $0.cleanTake) }
    }
}

/// 4:5, for feeds (CardLayout on Apple): the poster with the title beside it, as tall as the verdict across the card
/// beneath leaves room for, and the foot at the bottom. Returns the poster's rect, for the code sticker on its corner.
@MainActor
private struct CardComposition {
    let canvas: WatchCardCanvas
    let draft: WatchCardDraft

    private let margin: Float = 64
    private let footHeight: Float = 44
    private let verdictGap: Float = 54
    private let posterHeights: ClosedRange<Float> = 540...740

    private var stack: WatchCardStack {
        WatchCardStack(canvas: canvas, metrics: .init(
            eyebrow: 27, title: 76, titleMinimum: 42, titleLines: 4, context: 36, body: 30, chip: 52,
            score: 48, star: 76, take: 42, takeLines: 3, progress: 17, unit: 13
        ), alignment: .leading)
    }

    func draw() -> Rect {
        let stack = stack
        let width = canvas.size.width - margin * 2
        let footY = canvas.size.height - margin - footHeight / 2
        let available = footY - footHeight / 2 - 44 - margin

        let merging = draft.shownRating.map { stack.scoresFitBesideRating($0, scores: draft.shownScores, width: width) } ?? false
        let verdict = stack.fitting(
            draft.verdictBlocks(mergingScores: merging),
            width: width,
            limit: available - posterHeights.lowerBound - verdictGap,
            dropping: [.scores, .progress, .take]
        )
        let verdictHeight = verdict.isEmpty ? 0 : verdictGap + stack.height(of: verdict, width: width)
        let posterHeight = min(posterHeights.upperBound, max(posterHeights.lowerBound, available - verdictHeight))
        let posterWidth = (posterHeight / 1.5).rounded()
        let columnX = margin + posterWidth + 48
        let columnWidth = canvas.size.width - margin - columnX

        let column = stack.fitting(draft.infoBlocks, width: columnWidth, limit: posterHeight + 24, dropping: [.genres, .credit, .facts, .context])
        let columnHeight = stack.height(of: column, width: columnWidth)
        let topHeight = max(posterHeight, columnHeight)

        let top = margin + max(0, (available - topHeight - verdictHeight) * 0.45)
        let poster = Rect(x: margin, y: top + (topHeight - posterHeight) / 2, width: posterWidth, height: posterHeight)
        canvas.drawPoster(draft.content.poster, symbol: draft.facts.placeholderSymbol, in: poster, radius: 28)
        stack.draw(column, x: columnX, y: top + (topHeight - columnHeight) / 2, width: columnWidth)
        if !verdict.isEmpty {
            stack.draw(verdict, x: margin, y: top + topHeight + verdictGap, width: width)
        }
        canvas.drawFoot(line: draft.watchedLine, minX: margin, maxX: canvas.size.width - margin, centerY: footY, height: footHeight)
        return poster
    }
}

/// 9:16, for stories (StoryLayout on Apple): everything centred, the poster as large as the words under it allow, the
/// foot clear of the reply bar a story app lays over the bottom. Returns the poster's rect, for the code sticker on
/// its corner.
@MainActor
private struct StoryComposition {
    let canvas: WatchCardCanvas
    let draft: WatchCardDraft

    private let margin: Float = 96
    private let markHeight: Float = 46

    private var stack: WatchCardStack {
        WatchCardStack(canvas: canvas, metrics: .init(
            eyebrow: 31, title: 92, titleMinimum: 52, titleLines: 3, context: 42, body: 33, chip: 58,
            score: 52, star: 90, take: 48, takeLines: 4, progress: 18, unit: 14
        ), alignment: .center)
    }

    func draw() -> Rect {
        let stack = stack
        let width = canvas.size.width - margin * 2
        let markY = canvas.size.height - 150
        let footText = WatchCardTextSpec(size: 26, weight: canvas.type.label(26), kern: 26 * 0.12, alignment: .center)
        let footLine: Float = 26 * 1.3
        let footY = markY - 26 - footLine
        let top: Float = 170
        let bottom = (draft.watchedLine == nil ? markY : footY) - 60
        let available = bottom - top
        let posterGap: Float = 60

        let blocks = stack.fitting(
            draft.infoBlocks + draft.verdictBlocks(mergingScores: false),
            width: width,
            limit: available - posterGap - 460,
            dropping: [.genres, .credit, .scores, .facts, .progress, .context]
        )
        let blocksHeight = stack.height(of: blocks, width: width)
        let posterHeight = min(880, max(420, available - posterGap - blocksHeight))
        let posterWidth = min(width, posterHeight / 1.5)
        let total = posterHeight + posterGap + blocksHeight
        let y = top + max(0, (available - total) / 2)

        let poster = Rect(x: (canvas.size.width - posterWidth) / 2, y: y, width: posterWidth, height: posterHeight)
        canvas.drawPoster(draft.content.poster, symbol: draft.facts.placeholderSymbol, in: poster, radius: 34)
        stack.draw(blocks, x: margin, y: y + posterHeight + posterGap, width: width)

        if let line = draft.watchedLine {
            canvas.draw(line, footText, x: margin, y: footY, width: width)
        }
        let markWidth = canvas.wordmarkWidth(height: markHeight)
        canvas.drawWordmark(x: (canvas.size.width - markWidth) / 2, y: markY, height: markHeight)
        return poster
    }
}

/// 1:1 (SquareLayout on Apple): the poster beside a column that carries the title and the verdict together, the foot
/// under both. Returns the poster's rect, for the code sticker on its corner.
@MainActor
private struct SquareComposition {
    let canvas: WatchCardCanvas
    let draft: WatchCardDraft

    private let margin: Float = 60
    private let footHeight: Float = 40
    private let posterHeight: Float = 600

    private var stack: WatchCardStack {
        WatchCardStack(canvas: canvas, metrics: .init(
            eyebrow: 24, title: 64, titleMinimum: 38, titleLines: 3, context: 32, body: 27, chip: 46,
            score: 42, star: 58, take: 34, takeLines: 3, progress: 14, unit: 11
        ), alignment: .leading)
    }

    func draw() -> Rect {
        let stack = stack
        let footY = canvas.size.height - margin - footHeight / 2
        let available = footY - footHeight / 2 - 40 - margin
        let posterHeight = min(self.posterHeight, available)
        let posterWidth = (posterHeight / 1.5).rounded()
        let columnX = margin + posterWidth + 44
        let columnWidth = canvas.size.width - margin - columnX

        let merging = draft.shownRating.map { stack.scoresFitBesideRating($0, scores: draft.shownScores, width: columnWidth) } ?? false
        let column = stack.fitting(
            draft.infoBlocks + draft.verdictBlocks(mergingScores: merging),
            width: columnWidth,
            limit: available,
            dropping: [.genres, .credit, .scores, .progress, .facts, .context, .take]
        )
        let columnHeight = stack.height(of: column, width: columnWidth)
        let groupHeight = max(posterHeight, columnHeight)
        let top = margin + max(0, (available - groupHeight) / 2)

        let poster = Rect(x: margin, y: top + (groupHeight - posterHeight) / 2, width: posterWidth, height: posterHeight)
        canvas.drawPoster(draft.content.poster, symbol: draft.facts.placeholderSymbol, in: poster, radius: 24)
        stack.draw(column, x: columnX, y: top + (groupHeight - columnHeight) / 2, width: columnWidth)
        canvas.drawFoot(line: draft.watchedLine, minX: margin, maxX: canvas.size.width - margin, centerY: footY, height: footHeight)
        return poster
    }
}