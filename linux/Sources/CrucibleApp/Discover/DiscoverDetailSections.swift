import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// The facts a Discover title's page lists, in the words the Apple apps use for them: how long it runs, its age rating, its
/// country and language by name, its network, when it came out, when it airs, where it stands and who made it.
enum DiscoverFacts {
    static func facts(for detail: DiscoveryDetail?, item: DiscoveryItem) -> [(key: String, value: String)] {
        let target = detail?.item ?? item
        var facts: [(key: String, value: String)] = []
        if let runtime = target.runtimeText {
            facts.append((DiscoveryCopy.runtime, runtime))
        }
        if let certification = target.certification, !certification.isEmpty {
            facts.append((DiscoveryCopy.certification, certification))
        }
        if let country = target.country, !country.isEmpty {
            facts.append((DiscoveryCopy.country, regionName(country)))
        }
        if let language = target.language, !language.isEmpty {
            facts.append((DiscoveryCopy.language, languageName(language)))
        }
        if let network = target.network, !network.isEmpty {
            facts.append((DiscoveryCopy.network, network))
        }
        if let date = target.kind == .movie ? target.released ?? target.firstAired : target.firstAired ?? target.released {
            facts.append((target.kind == .movie ? DiscoveryCopy.released : DiscoveryCopy.firstAired, day(date)))
        }
        if target.kind == .show, let airs = airsLine(target) {
            facts.append((DiscoveryCopy.airs, airs))
        }
        if let status = target.status, !status.isEmpty {
            facts.append((DiscoveryCopy.status, sentenceCase(status)))
        }
        let studios = (detail?.studios ?? []).map(\.name).filter { !$0.isEmpty }
        if !studios.isEmpty {
            facts.append((DiscoveryCopy.studios, studios.joined(separator: ", ")))
        }
        return facts
    }

    /// The day and time a show airs, as one line, when Trakt names either.
    static func airsLine(_ item: DiscoveryItem) -> String? {
        let parts = [item.airsDay, item.airsTime].compactMap { $0?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// A country code by the name the interface language gives it, or the code as it came.
    static func regionName(_ code: String) -> String {
        guard code.count == 2, let name = Formatters.displayLocale.localizedString(forRegionCode: code.uppercased()) else { return code }
        return name
    }

    /// A language code by its name in the interface language, capitalised, or the code as it came.
    static func languageName(_ code: String) -> String {
        guard let name = Formatters.displayLocale.localizedString(forLanguageCode: code.lowercased()) else { return sentenceCase(code) }
        return sentenceCase(name)
    }

    /// A release, a first airing or a birthday as the interface language writes a long day.
    static func day(_ date: Date?) -> String {
        guard let date else { return "" }
        let formatter = DateFormatter()
        formatter.locale = Formatters.displayLocale
        formatter.dateStyle = .long
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    static func sentenceCase(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + String(text.dropFirst())
    }
}

/// A heading over a block that has none of its own (the overview, a translation, where to watch, other names), stacked the
/// way a shelf header sits over its row.
@MainActor
final class DiscoverHeadingStack: View {
    private let heading: SectionTitleView
    let content: View

    init(title: String, content: View) {
        heading = SectionTitleView(title: title)
        self.content = content
        super.init()
        addSubview(heading)
        addSubview(content)
    }

    var title: String {
        get { heading.title }
        set { heading.title = newValue }
    }

    private var headingHeight: Float { Theme.current.metrics.shelfHeaderHeight * 0.75 }

    override var accessibilityRole: AccessibilityRole { .none }

    override func sizeThatFits(_ size: Size) -> Size {
        let inner = content.sizeThatFits(Size(width: size.width, height: 0))
        return Size(width: size.width, height: headingHeight + inner.height)
    }

    override func layoutSubviews() {
        heading.frame = Rect(x: 0, y: 0, width: frame.width, height: headingHeight)
        let height = content.sizeThatFits(Size(width: frame.width, height: 0)).height
        content.frame = Rect(x: 0, y: headingHeight, width: frame.width, height: height)
    }
}

/// A whole paragraph of a Discover page at the column a desk reads comfortably: a translation, a title's other names. Drawn
/// in the body recipe under its heading, as wide as `heroTextColumn` at most.
@MainActor
final class DiscoverParagraphView: View {
    var text: String {
        didSet {
            guard text != oldValue else { return }
            superview?.setNeedsLayout()
            setNeedsDisplay()
        }
    }

    init(text: String) {
        self.text = text
        super.init()
    }

    override var accessibilityLabel: String? { text.isEmpty ? nil : text }
    override var accessibilityRole: AccessibilityRole { text.isEmpty ? .none : .paragraph }

    private func column(width: Float) -> Float {
        min(max(width - Theme.current.metrics.sideMargin * 2, 1), Theme.current.metrics.heroTextColumn)
    }

    private func layout(width: Float, scale: Float) -> TextLayout? {
        guard !text.isEmpty else { return nil }
        return TextLayout(text, font: Theme.current.type.body, maxWidth: column(width: width), scale: scale)
    }

    override func sizeThatFits(_ size: Size) -> Size {
        guard let layout = layout(width: size.width, scale: window?.scale ?? 1) else { return Size(width: size.width, height: 0) }
        return Size(width: size.width, height: layout.size.height + Theme.current.metrics.tv(28))
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale, let layout = layout(width: frame.width, scale: scale) else { return }
        context.text(layout, at: Point(x: Theme.current.metrics.sideMargin, y: 0), color: Theme.current.palette.labelSecondary)
    }
}

/// The scores of every site Trakt knows for a title (`DiscoveryScoreRailConfiguration`), one compact panel each: its source's
/// mark, its number and the votes under it, with Trakt's own spread drawn as ten bars at the bottom of its panel.
@MainActor
final class DiscoverRatingsRow: View {
    private var contents: [TraktScore.Source: DiscoverScoreContent] = [:]
    private var panels: [TraktScore.Source: StatsPanelView] = [:]
    private var order: [TraktScore.Source] = []
    /// A panel was chosen while the viewer has its score or its votes blurred.
    var onReveal: (() -> Void)?

    func setScores(_ scores: [TraktScore], distribution: TraktRatingDistribution?, coversScores: Bool, coversVotes: Bool) {
        var order: [TraktScore.Source] = []
        for score in scores {
            let content = contents[score.source] ?? DiscoverScoreContent()
            contents[score.source] = content
            let isTrakt = score.source == .trakt
            content.apply(score, distribution: isTrakt ? distribution : nil, coversScore: coversScores, coversVotes: coversVotes)
            let panel = panels[score.source] ?? makePanel(content)
            panels[score.source] = panel
            panel.summary = coversScores ? "\(TraktCopy.sourceName(score.source)), \(CoverCopy.spokenScores)" : TraktCopy.accessibilityLabel(score)
            panel.onSelect = coversScores || (isTrakt && coversVotes) ? { [weak self] in self?.onReveal?() } : score.link.map { link in
                { Browser.open(link) }
            }
            order.append(score.source)
        }
        for (source, panel) in panels where !order.contains(source) { panel.removeFromSuperview() }
        for source in panels.keys where !order.contains(source) {
            panels[source] = nil
            contents[source] = nil
        }
        self.order = order
        setNeedsLayout()
        superview?.setNeedsLayout()
    }

    private func makePanel(_ content: DiscoverScoreContent) -> StatsPanelView {
        let panel = StatsPanelView(content: content)
        addSubview(panel)
        return panel
    }

    var isEmpty: Bool { order.isEmpty }

    private var panelWidth: Float { Theme.current.metrics.tv(340) }

    private func flow(width: Float) -> FlowLayout {
        let metrics = Theme.current.metrics
        return FlowLayout(leading: metrics.sideMargin, width: width - metrics.sideMargin * 2, spacing: metrics.tv(24),
                          lineSpacing: metrics.tv(24))
    }

    private func panelSize(_ source: TraktScore.Source) -> Size {
        guard let panel = panels[source] else { return .zero }
        return panel.sizeThatFits(Size(width: panelWidth, height: 0))
    }

    override func sizeThatFits(_ size: Size) -> Size {
        guard !order.isEmpty else { return Size(width: size.width, height: 0) }
        let placed = flow(width: size.width).place(order.map(panelSize))
        return Size(width: size.width, height: placed.height + Theme.current.metrics.tv(40))
    }

    override func layoutSubviews() {
        let sizes = order.map(panelSize)
        let placed = flow(width: frame.width).place(sizes)
        for (index, source) in order.enumerated() {
            guard let panel = panels[source] else { continue }
            panel.frame = Rect(origin: placed.origins[index], size: sizes[index])
        }
    }
}

/// One site's score inside its panel: its mark, the number as it writes it, the votes under it, and for Trakt the ten bars
/// of its voters' spread.
@MainActor
final class DiscoverScoreContent: View {
    private var score: TraktScore?
    private var distribution: TraktRatingDistribution?
    private var coversScore = false
    private var coversVotes = false

    /// Shows `score`, out of focus where the viewer has it or its votes blurred.
    func apply(_ score: TraktScore, distribution: TraktRatingDistribution?, coversScore: Bool, coversVotes: Bool) {
        self.score = score
        self.distribution = distribution
        self.coversScore = coversScore
        self.coversVotes = coversVotes
        superview?.setNeedsLayout()
        setNeedsDisplay()
    }

    override var accessibilityRole: AccessibilityRole { .none }
    override var accessibilityExposesChildren: Bool { false }

    /// The bundled mark of a score's source, in the appearance the panel is drawn in.
    private var markName: String {
        guard let score else { return "trakt" }
        switch score.source {
        case .trakt: return "trakt"
        case .imdb: return "imdb"
        case .tmdb: return "tmdb"
        case .rottenTomatoes: return score.value >= 60 ? "rottentomatoes-fresh" : "rottentomatoes-rotten"
        case .metascore: return "metacritic"
        case .letterboxd: return Theme.current.palette.appearance == .dark ? "letterboxd-dark" : "letterboxd-light"
        case .myAnimeList: return "myanimelist"
        }
    }

    private var hasDistribution: Bool { distribution != nil }

    override func sizeThatFits(_ size: Size) -> Size {
        guard let score else { return Size(width: size.width, height: 0) }
        let metrics = Theme.current.metrics
        let scale = window?.scale ?? 1
        let type = Theme.current.type
        let mark = metrics.tv(40)
        let value = TextLayout(TraktCopy.value(score), font: type.headline, scale: scale)
        let top = max(mark, value.size.height)
        let votes = TextLayout(TraktCopy.detail(score), font: type.footnote, maxWidth: size.width, scale: scale)
        var height = top + metrics.tv(10) + votes.size.height
        if hasDistribution { height += metrics.tv(16) + metrics.tv(48) }
        return Size(width: size.width, height: height)
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale, let score else { return }
        let metrics = Theme.current.metrics
        let palette = Theme.current.palette
        let type = Theme.current.type
        let mark = metrics.tv(40)
        let value = TextLayout(TraktCopy.value(score), font: type.headline, scale: scale).blurred(coversScore)
        let top = max(mark, value.size.height)
        if coversScore, score.source == .rottenTomatoes {
            drawSoftTomato(in: Rect(x: 0, y: (top - mark) / 2, width: mark, height: mark), context: &context)
        } else if let gpu = window?.gpu, let texture = BrandMarks.texture(markName, gpu: gpu) {
            let fitted = fitted(Size(width: Float(texture.width), height: Float(texture.height)), in: Size(width: mark, height: mark))
            context.image(texture, in: Rect(x: 0, y: ((top - fitted.height) / 2).rounded(), width: fitted.width, height: fitted.height), fit: true)
        } else {
            context.symbol("star.fill", in: Rect(x: 0, y: (top - mark) / 2, width: mark, height: mark), color: palette.labelTertiary)
        }
        context.text(value, at: Point(x: mark + metrics.tv(16), y: ((top - value.size.height) / 2).rounded()), color: palette.label)
        let votes = TextLayout(TraktCopy.detail(score), font: type.footnote, maxWidth: bounds.width, scale: scale).blurred(coversScore && score.votes != nil)
        var y = top + metrics.tv(10)
        context.text(votes, at: Point(x: 0, y: y), color: palette.labelSecondary)
        y += votes.size.height + metrics.tv(16)
        if let distribution, hasDistribution {
            drawDistribution(distribution, in: Rect(x: 0, y: y, width: bounds.width, height: metrics.tv(48)), scale: scale, context: &context)
        }
    }

    /// Rotten Tomatoes' mark out of focus and the same for every score, since its fresh and rotten ones tell the score by themselves.
    private func drawSoftTomato(in box: Rect, context: inout DrawContext) {
        var tomato = Path()
        tomato.ellipse(in: Rect(x: box.width * 0.12, y: box.height * 0.12, width: box.width * 0.76, height: box.height * 0.76))
        tomato.fill()
        context.shape(tomato, in: box, color: Color(hex: 0xFA320A), blur: box.height * 0.11)
    }

    /// The mark fitted into a square, keeping its own shape.
    private func fitted(_ size: Size, in box: Size) -> Size {
        guard size.width > 0, size.height > 0 else { return box }
        let factor = min(box.width / size.width, box.height / size.height)
        return Size(width: (size.width * factor).rounded(), height: (size.height * factor).rounded())
    }

    /// Ten bars, one per point of Trakt's scale, the most given score's tallest and the mode lit.
    private func drawDistribution(_ distribution: TraktRatingDistribution, in rect: Rect, scale: Float, context: inout DrawContext) {
        let palette = Theme.current.palette
        let gap = Theme.current.metrics.tv(5)
        let barWidth = max((rect.width - gap * 9) / 10, 1)
        let peak = max(distribution.peakShare, 0.0001)
        var softRest = Path(), softMode = Path()
        for index in 0..<10 {
            let share = distribution.share(of: index + 1)
            let height = max((rect.height * Float(share / peak)).rounded(), 2)
            let bar = Rect(x: rect.x + Float(index) * (barWidth + gap), y: rect.maxY - height, width: barWidth, height: height)
            let lit = index + 1 == distribution.mode
            guard !coversVotes else {
                var soft = lit ? softMode : softRest
                soft.roundedRect(Rect(x: bar.x - rect.x, y: bar.y - rect.y, width: bar.width, height: bar.height), radius: min(barWidth / 2, 2))
                soft.fill()
                if lit { softMode = soft } else { softRest = soft }
                continue
            }
            context.fill(bar, radius: min(barWidth / 2, 2), color: lit ? palette.accent : palette.labelTertiary.withAlpha(0.45))
        }
        context.shape(softRest, in: rect, color: palette.labelTertiary.withAlpha(0.45), blur: rect.height / 9)
        context.shape(softMode, in: rect, color: palette.accent, blur: rect.height / 9)
    }
}
