import Foundation
import Kiln

/// A sports event's fight card as the design system draws it: parts of the card under their own headings, each bout a
/// row with the two fighters facing each other from the red and blue corners. Values are plain text; the app maps the
/// server's card into it.
public struct FightCardModel: Equatable, Sendable {
    public struct Corner: Equatable, Sendable {
        public var firstName: String
        public var lastName: String
        public var nickname: String?
        public var record: String?
        /// "#9", or "C" for the champion.
        public var rank: String?
        public var country: String?
        public var flag: URL?
        public var photo: URL?

        public init(firstName: String, lastName: String, nickname: String? = nil, record: String? = nil, rank: String? = nil, country: String? = nil,
                    flag: URL? = nil, photo: URL? = nil) {
            self.firstName = firstName
            self.lastName = lastName
            self.nickname = nickname
            self.record = record
            self.rank = rank
            self.country = country
            self.flag = flag
            self.photo = photo
        }

        var fullName: String { [firstName, lastName].filter { !$0.isEmpty }.joined(separator: " ") }
        var isChampion: Bool { rank?.uppercased() == "C" }
    }

    public struct Bout: Equatable, Sendable {
        public var id: String
        /// "Main Event", "Co-Main Event".
        public var billing: String?
        /// "UFC Middleweight Title · 5 Rounds".
        public var line: String
        public var isTitle: Bool
        public var red: Corner
        public var blue: Corner
        /// The tale of the tape: label, red corner's value, blue corner's value.
        public var tape: [Row]

        public init(id: String, billing: String? = nil, line: String, isTitle: Bool = false, red: Corner, blue: Corner, tape: [Row] = []) {
            self.id = id
            self.billing = billing
            self.line = line
            self.isTitle = isTitle
            self.red = red
            self.blue = blue
            self.tape = tape
        }
    }

    public struct Row: Equatable, Sendable {
        public var label: String
        public var red: String
        public var blue: String

        public init(label: String, red: String, blue: String) {
            self.label = label
            self.red = red
            self.blue = blue
        }
    }

    public struct Segment: Equatable, Sendable {
        public var title: String
        /// When and where it airs.
        public var detail: String?
        /// Whether this is the part of the card the open video shows.
        public var isThisVideo: Bool
        public var bouts: [Bout]

        public init(title: String, detail: String? = nil, isThisVideo: Bool = false, bouts: [Bout]) {
            self.title = title
            self.detail = detail
            self.isThisVideo = isThisVideo
            self.bouts = bouts
        }
    }

    public var heading: String
    public var place: String?
    public var note: String?
    public var thisVideoBadge: String
    public var versus: String
    public var segments: [Segment]

    public init(heading: String, place: String? = nil, note: String? = nil, thisVideoBadge: String, versus: String = "VS", segments: [Segment]) {
        self.heading = heading
        self.place = place
        self.note = note
        self.thisVideoBadge = thisVideoBadge
        self.versus = versus
        self.segments = segments
    }
}

/// The corners' colours, as every promotion paints them.
@MainActor
enum CornerColors {
    static let red = Color(hex: 0xD3202A)
    static let blue = Color(hex: 0x2A6FDB)
    static let gold = Color(hex: 0xE8B64C)
}

/// A fight card on a title page: the heading and where the event is held, then each part of the card with when it airs
/// and the badge on the part the video shows, then its bouts. Each bout takes focus and opens its tale of the tape.
@MainActor
public final class FightCardView: View {
    public var onOpen: ((FightCardModel.Bout) -> Void)?
    public private(set) var model: FightCardModel?
    private var rows: [FightBoutView] = []

    public override init(frame: Rect = .zero) {
        super.init(frame: frame)
    }

    public func setModel(_ model: FightCardModel) {
        guard model != self.model else { return }
        self.model = model
        let bouts = model.segments.flatMap(\.bouts)
        let headlineID = model.segments.first(where: { $0.isThisVideo })?.bouts.first?.id ?? model.segments.first?.bouts.first?.id
        while rows.count > bouts.count { rows.removeLast().removeFromSuperview() }
        while rows.count < bouts.count {
            let row = FightBoutView()
            row.onOpen = { [weak self] bout in self?.onOpen?(bout) }
            rows.append(row)
            addSubview(row)
        }
        for (row, bout) in zip(rows, bouts) {
            row.configure(bout, headline: bout.id == headlineID, versus: model.versus)
        }
        superview?.setNeedsLayout()
        setNeedsLayout()
        setNeedsDisplay()
    }

    public override var accessibilityRole: AccessibilityRole { .group }
    public override var accessibilityLabel: String? { model?.heading }

    private var metrics: Metrics { Theme.current.metrics }
    private var rowGap: Float { metrics.tv(18) }
    private var segmentGap: Float { metrics.tv(56) }
    private var headerGap: Float { metrics.tv(22) }
    private var topMargin: Float { metrics.tv(36) }

    private func headingLayout(scale: Float) -> TextLayout? {
        model.map { TextLayout($0.heading, font: Theme.current.type.headline, scale: scale) }
    }

    private func placeLayout(width: Float, scale: Float) -> TextLayout? {
        model?.place.map { TextLayout($0, font: Theme.current.type.callout, maxWidth: width, scale: scale) }
    }

    private func noteLayout(width: Float, scale: Float) -> TextLayout? {
        model?.note.map { TextLayout($0, font: Theme.current.type.footnote, maxWidth: width, maxLines: 2, scale: scale) }
    }

    private func segmentTitle(_ segment: FightCardModel.Segment, scale: Float) -> TextLayout {
        TextLayout(segment.title, font: Theme.current.type.title3, scale: scale)
    }

    private func segmentDetail(_ segment: FightCardModel.Segment, width: Float, scale: Float) -> TextLayout? {
        segment.detail.map { TextLayout($0, font: Theme.current.type.callout, maxWidth: width, scale: scale) }
    }

    private func badgeLayout(scale: Float) -> TextLayout? {
        model.map { TextLayout($0.thisVideoBadge.uppercased(), font: Theme.current.type.caption2, scale: scale) }
    }

    /// Where each piece sits for a width: the heading block's height, each segment header's top and each row's frame.
    private func plan(width: Float, scale: Float) -> (headerTops: [Float], rows: [Rect], height: Float) {
        guard let model else { return ([], [], 0) }
        let column = width - metrics.sideMargin * 2
        var y = topMargin
        if let heading = headingLayout(scale: scale) { y += heading.size.height }
        if let place = placeLayout(width: column, scale: scale) { y += metrics.tv(8) + place.size.height }
        y += metrics.tv(36)
        var headerTops: [Float] = []
        var frames: [Rect] = []
        var index = 0
        for (number, segment) in model.segments.enumerated() {
            if number > 0 { y += segmentGap }
            headerTops.append(y)
            y += segmentTitle(segment, scale: scale).size.height + headerGap
            for _ in segment.bouts {
                let row = rows[index]
                let height = row.preferredHeight(in: column, scale: scale)
                frames.append(Rect(x: metrics.sideMargin, y: y, width: column, height: height))
                y += height + rowGap
                index += 1
            }
            y -= rowGap
        }
        if let note = noteLayout(width: column, scale: scale) { y += metrics.tv(30) + note.size.height }
        return (headerTops, frames, y + metrics.sectionSpacing + metrics.tv(40))
    }

    public override func sizeThatFits(_ size: Size) -> Size {
        Size(width: size.width, height: plan(width: size.width, scale: window?.scale ?? 1).height)
    }

    public override func layoutSubviews() {
        let laid = plan(width: bounds.width, scale: window?.scale ?? 1)
        for (row, frame) in zip(rows, laid.rows) { row.frame = frame }
    }

    public override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale, let model else { return }
        let palette = Theme.current.palette
        let column = bounds.width - metrics.sideMargin * 2
        let x = metrics.sideMargin
        var y = topMargin
        if let heading = headingLayout(scale: scale) {
            context.text(heading, at: Point(x: x, y: y), color: palette.label)
            y += heading.size.height
        }
        if let place = placeLayout(width: column, scale: scale) {
            context.text(place, at: Point(x: x, y: y + metrics.tv(8)), color: palette.labelSecondary)
        }
        let laid = plan(width: bounds.width, scale: scale)
        for (segment, top) in zip(model.segments, laid.headerTops) {
            let title = segmentTitle(segment, scale: scale)
            context.text(title, at: Point(x: x, y: top), color: palette.label)
            var cursor = x + title.size.width + metrics.tv(24)
            if segment.isThisVideo, let badge = badgeLayout(scale: scale) {
                let padding = metrics.tv(14)
                let pill = Rect(x: cursor, y: top + (title.size.height - badge.size.height - metrics.tv(12)) / 2,
                                width: badge.size.width + padding * 2, height: badge.size.height + metrics.tv(12))
                context.fill(pill, radius: pill.height / 2, color: palette.accent)
                context.text(badge, at: Point(x: pill.x + padding, y: pill.y + metrics.tv(6)), color: palette.onAccent)
                cursor = pill.maxX + metrics.tv(24)
            }
            if let detail = segmentDetail(segment, width: max(x + column - cursor, 0), scale: scale) {
                context.text(detail, at: Point(x: cursor, y: top + title.size.height - detail.size.height - metrics.tv(4)), color: palette.labelSecondary)
            }
        }
        if let note = noteLayout(width: column, scale: scale), let last = laid.rows.last {
            context.text(note, at: Point(x: x, y: last.maxY + metrics.tv(30)), color: palette.labelTertiary)
        }
    }
}

/// One bout: the red corner's fighter on the left facing the blue corner's on the right, their photos cut from the
/// promotion's standing shots, rank, name, nickname, flag and record beside each, and the billing, weight class and
/// rounds between them. The card's headline bout is drawn larger.
@MainActor
final class FightBoutView: View {
    var onOpen: ((FightCardModel.Bout) -> Void)?
    private(set) var bout: FightCardModel.Bout?
    private var isHeadline = false
    private var versus = "VS"
    private lazy var redPhoto = ArtworkSlot(owner: self)
    private lazy var bluePhoto = ArtworkSlot(owner: self)
    private lazy var redFlag = ArtworkSlot(owner: self)
    private lazy var blueFlag = ArtworkSlot(owner: self)
    private var focus = Animated(0)
    private var hover = Animated(0)
    private var press = Animated(0)
    private var pressedByPointer = false

    func configure(_ bout: FightCardModel.Bout, headline: Bool, versus: String) {
        let changed = bout != self.bout || headline != isHeadline
        self.bout = bout
        isHeadline = headline
        self.versus = versus
        if changed {
            loadArtwork()
            setNeedsDisplay()
        }
    }

    private var metrics: Metrics { Theme.current.metrics }
    private var inset: Float { metrics.tv(isHeadline ? 40 : 28) }

    /// How tall the bout is in a panel `width` wide. The bout that tops the night is as much lower as a narrow window made
    /// its photos narrower, so they still fill it.
    func preferredHeight(in width: Float, scale: Float) -> Float {
        guard isHeadline else { return metrics.tv(214) }
        guard let bout, hasPhotos else { return metrics.tv(400) }
        let photo = columns(in: width, bout: bout, scale: scale).photo
        return max(metrics.tv(400) * photo / photoWidth, metrics.tv(280))
    }
    private var hasPhotos: Bool { bout?.red.photo != nil || bout?.blue.photo != nil }
    private var photoWidth: Float { hasPhotos ? (isHeadline ? metrics.tv(330) : metrics.tv(210)) : 0 }
    private var flagHeight: Float { metrics.tv(isHeadline ? 26 : 22) }

    override var canBecomeFocused: Bool { bout != nil }
    override var accessibilityRole: AccessibilityRole { .button }
    override var accessibilityLabel: String? {
        guard let bout else { return nil }
        func spoken(_ corner: FightCardModel.Corner) -> String {
            [corner.fullName, corner.rank, corner.record, corner.country].compactMap { $0 }.joined(separator: ", ")
        }
        return [bout.billing, "\(spoken(bout.red)) \(versus.lowercased()) \(spoken(bout.blue))", bout.line].compactMap { $0 }.joined(separator: ". ")
    }

    override func didMoveToWindow() { loadArtwork() }
    override func layoutSubviews() { loadArtwork() }

    private func loadArtwork() {
        guard let window, let bout, frame.width > 0 else { return }
        let photoPixels = Int((photoWidth * window.scale).rounded(.up))
        let flagPixels = Int((flagHeight * 1.5 * window.scale).rounded(.up))
        redPhoto.show(bout.red.photo.map { .url($0) }, pixelWidth: photoPixels, pixelHeight: 1)
        bluePhoto.show(bout.blue.photo.map { .url($0) }, pixelWidth: photoPixels, pixelHeight: 1)
        redFlag.show(bout.red.flag.map { .url($0) }, pixelWidth: flagPixels, pixelHeight: 1)
        blueFlag.show(bout.blue.flag.map { .url($0) }, pixelWidth: flagPixels, pixelHeight: 1)
    }

    override func focusDidChange(focused: Bool, animated: Bool) {
        focus.set(focused ? 1 : 0, animation: animated ? .focus : nil)
        startAnimating()
    }

    override func pointerEntered() {
        hover.set(1, animation: .focus)
        startAnimating()
    }

    override func pointerExited() {
        hover.set(0, animation: .focus)
        startAnimating()
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        guard button == .primary, bout != nil else { return false }
        pressedByPointer = true
        press.set(1, animation: .press)
        startAnimating()
        return true
    }

    override func pointerReleased(_ button: MouseButton, at point: Point, inside: Bool) {
        guard button == .primary else { return }
        press.set(0, animation: .press)
        startAnimating()
        if pressedByPointer, inside, let bout {
            window?.focus.focus(self, animated: true, reveal: false)
            onOpen?(bout)
        }
        pressedByPointer = false
    }

    override func activate() {
        guard let bout else { return }
        press.reset(1)
        press.set(0, animation: .press)
        startAnimating()
        onOpen?(bout)
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = [focus.advance(dt), hover.advance(dt), press.advance(dt), redPhoto.advance(dt), bluePhoto.advance(dt), redFlag.advance(dt),
                      blueFlag.advance(dt)].contains(true)
        setNeedsDisplay()
        return moving
    }

    override var overdraw: Float { metrics.tv(20) }

    override func draw(_ context: inout DrawContext) {
        guard let bout, let scale = window?.scale else { return }
        let palette = Theme.current.palette
        let lift = max(focus.value, hover.value * 0.6)
        let grow = 1 + 0.012 * focus.value - 0.01 * press.value
        context.transformed(scale: grow, about: Point(x: bounds.midX, y: bounds.midY)) { inner in
            drawPanel(bout, lift: lift, palette: palette, scale: scale, in: &inner)
        }
    }

    private func drawPanel(_ bout: FightCardModel.Bout, lift: Float, palette: Palette, scale: Float, in context: inout DrawContext) {
        let panel = bounds
        let radius = metrics.radiusM
        let base = palette.surface.mixed(with: palette.surfaceRaised, amount: lift)
        if focus.value > 0 {
            context.shadow(panel, radius: radius, blur: metrics.focusShadowRadius, offsetY: metrics.focusShadowOffset * 0.5,
                           opacity: metrics.focusShadowOpacity * focus.value)
        }
        context.fill(panel, radius: radius, color: base)
        let wash: Float = isHeadline ? 0.34 : 0.22
        let washWidth = panel.width * (isHeadline ? 0.42 : 0.34)
        context.gradient(Rect(x: panel.x, y: panel.y, width: washWidth, height: panel.height), axis: .horizontal,
                         stops: [(0, CornerColors.red.withSRGBAlpha(wash)), (1, CornerColors.red.withSRGBAlpha(0))], radius: radius)
        context.gradient(Rect(x: panel.maxX - washWidth, y: panel.y, width: washWidth, height: panel.height), axis: .horizontal,
                         stops: [(0, CornerColors.blue.withSRGBAlpha(0)), (1, CornerColors.blue.withSRGBAlpha(wash))], radius: radius)
        context.fill(Rect(x: panel.x, y: panel.y + radius, width: metrics.tv(6), height: panel.height - radius * 2), color: CornerColors.red)
        context.fill(Rect(x: panel.maxX - metrics.tv(6), y: panel.y + radius, width: metrics.tv(6), height: panel.height - radius * 2), color: CornerColors.blue)
        let columns = columns(in: panel.width, bout: bout, scale: scale)
        let photoWidth = columns.photo
        if hasPhotos {
            drawPhoto(redPhoto, in: Rect(x: panel.x + inset * 0.6, y: panel.y, width: photoWidth, height: panel.height), base: base, in: &context)
            drawPhoto(bluePhoto, in: Rect(x: panel.maxX - inset * 0.6 - photoWidth, y: panel.y, width: photoWidth, height: panel.height), base: base,
                      in: &context)
        }
        let centerWidth = columns.center
        let textInset = textInset(photo: photoWidth)
        let sideWidth = max(sideWidth(in: panel.width, photo: photoWidth, center: centerWidth), metrics.tv(120))
        drawCorner(bout.red, flag: redFlag, leading: true, x: panel.x + textInset, width: sideWidth, palette: palette, scale: scale, in: &context)
        drawCorner(bout.blue, flag: blueFlag, leading: false, x: panel.maxX - textInset - sideWidth, width: sideWidth, palette: palette, scale: scale,
                   in: &context)
        drawCenter(bout, x: panel.midX - centerWidth / 2, width: centerWidth, palette: palette, scale: scale, in: &context)
        if isFocused {
            context.stroke(panel, radius: radius, width: max(metrics.tv(4), 1.5), color: palette.accent.withSRGBAlpha(focus.value))
        }
    }

    /// Where a corner's words start from the panel's edge, past its photo when the bout has photos.
    private func textInset(photo: Float) -> Float {
        hasPhotos ? inset * 0.6 + photo + metrics.tv(20) : inset
    }

    /// The room a corner's words have in a panel `width` wide, beside photos and a middle column of these widths.
    private func sideWidth(in width: Float, photo: Float, center: Float) -> Float {
        (width - center - textInset(photo: photo) * 2) / 2 - metrics.tv(16)
    }

    /// How wide the photos and the middle column are in a panel `width` wide. The bout that tops the night gives up its
    /// photos first, down to an ordinary bout's, and then its middle, before a narrow window cuts a surname short.
    private func columns(in width: Float, bout: FightCardModel.Bout, scale: Float) -> (photo: Float, center: Float) {
        let full = (photo: photoWidth, center: metrics.tv(isHeadline ? 460 : 380))
        guard isHeadline else { return full }
        let font = Theme.current.type.title1
        let surname = max(TextLayout(bout.red.lastName.uppercased(), font: font, scale: scale).size.width,
                          TextLayout(bout.blue.lastName.uppercased(), font: font, scale: scale).size.width)
        let short = surname - sideWidth(in: width, photo: full.photo, center: full.center)
        guard short > 0 else { return full }
        let photo = hasPhotos ? max(full.photo - short, metrics.tv(210)) : 0
        let stillShort = surname - sideWidth(in: width, photo: photo, center: full.center)
        let center = max(full.center - max(stillShort, 0) * 2, metrics.tv(300))
        return (photo, center)
    }

    /// The top of a standing photo, as wide as `rect`, faded into the panel at its foot so the body never ends on a line.
    private func drawPhoto(_ slot: ArtworkSlot, in rect: Rect, base: Color, in context: inout DrawContext) {
        guard let texture = slot.texture, texture.width > 0 else { return }
        let aspect = Float(texture.width) / Float(texture.height)
        let drawnHeight = rect.width / aspect
        let lowered = rect.offsetBy(0, rect.height * (isHeadline ? 0.03 : 0.06))
        context.clipped(to: rect) { inner in
            inner.image(texture, in: Rect(x: lowered.x, y: lowered.y, width: rect.width, height: drawnHeight), opacity: slot.opacity)
        }
        let fade = rect.height * 0.38
        context.gradient(Rect(x: rect.x - 1, y: rect.maxY - fade, width: rect.width + 2, height: fade), axis: .vertical,
                         stops: [(0, base.withAlpha(0)), (1, base)])
    }

    private func drawCorner(_ corner: FightCardModel.Corner, flag: ArtworkSlot, leading: Bool, x: Float, width: Float, palette: Palette, scale: Float,
                            in context: inout DrawContext) {
        let type = Theme.current.type
        let alignment: TextStyle.Alignment = .leading
        let first = TextLayout(corner.firstName, font: isHeadline ? type.subheadline : type.callout, maxWidth: width, alignment: alignment, scale: scale)
        let last = TextLayout(corner.lastName.uppercased(), font: isHeadline ? type.title1 : type.title3, maxWidth: width,
                              alignment: alignment, scale: scale)
        let nickname = corner.nickname.map {
            TextLayout("“\($0)”", font: isHeadline ? type.callout : type.footnote, maxWidth: width, alignment: alignment, scale: scale)
        }
        let facts = [corner.country, corner.record].compactMap { $0 }.joined(separator: " · ")
        let hasFlag = corner.flag != nil && flag.texture != nil
        let flagWidth = hasFlag ? flagHeight * 1.5 + metrics.tv(12) : 0
        let factLine = facts.isEmpty ? nil : TextLayout(facts, font: isHeadline ? type.callout : type.body, maxWidth: width - flagWidth,
                                                         alignment: alignment, scale: scale)
        let rank = corner.rank.map { TextLayout(corner.isChampion ? "C" : $0, font: type.caption2, scale: scale) }
        let gap = metrics.tv(isHeadline ? 10 : 6)
        let rankPad = metrics.tv(10)
        let topRow = max(first.size.height, (rank?.size.height ?? 0) + metrics.tv(8))
        var total = topRow + gap + last.size.height
        if let nickname { total += gap * 0.5 + nickname.size.height }
        if let factLine { total += gap * 1.6 + max(factLine.size.height, hasFlag ? flagHeight : 0) }
        var y = bounds.midY - total / 2
        var nameX = x
        if let rank {
            let chip = Rect(x: 0, y: y + (topRow - rank.size.height - metrics.tv(8)) / 2, width: rank.size.width + rankPad * 2, height: rank.size.height + metrics.tv(8))
            let placed = leading ? chip.offsetBy(x, 0) : chip.offsetBy(x + width - chip.width, 0)
            context.fill(placed, radius: metrics.radiusXS, color: corner.isChampion ? CornerColors.gold : palette.surfaceHigh)
            context.text(rank, at: Point(x: placed.x + rankPad, y: placed.y + metrics.tv(4)), color: corner.isChampion ? palette.onAccent : palette.label)
            if leading { nameX = placed.maxX + metrics.tv(12) }
        }
        let firstWidth = leading ? width - (nameX - x) : width - (rank.map { $0.size.width + rankPad * 2 + metrics.tv(12) } ?? 0)
        let firstFitted = TextLayout(corner.firstName, font: isHeadline ? type.subheadline : type.callout, maxWidth: max(firstWidth, 1), alignment: alignment,
                                     scale: scale)
        let firstX = leading ? nameX : x + firstWidth - firstFitted.size.width
        context.text(firstFitted, at: Point(x: firstX, y: y + (topRow - firstFitted.size.height) / 2), color: palette.labelSecondary)
        y += topRow + gap
        context.text(last, at: Point(x: leading ? x : x + width - last.size.width, y: y), color: palette.label)
        y += last.size.height
        if let nickname {
            y += gap * 0.5
            context.text(nickname, at: Point(x: leading ? x : x + width - nickname.size.width, y: y), color: palette.labelTertiary)
            y += nickname.size.height
        }
        if let factLine {
            y += gap * 1.6
            let lineHeight = max(factLine.size.height, hasFlag ? flagHeight : 0)
            var textX = leading ? x : x + width - factLine.size.width
            if hasFlag, let texture = flag.texture {
                let flagRect = Rect(x: leading ? x : x + width - flagHeight * 1.5, y: y + (lineHeight - flagHeight) / 2, width: flagHeight * 1.5,
                                    height: flagHeight)
                context.image(texture, in: flagRect, radius: metrics.tv(3), opacity: flag.opacity)
                textX = leading ? flagRect.maxX + metrics.tv(12) : flagRect.x - metrics.tv(12) - factLine.size.width
            }
            context.text(factLine, at: Point(x: textX, y: y + (lineHeight - factLine.size.height) / 2), color: palette.labelSecondary)
        }
    }

    private func drawCenter(_ bout: FightCardModel.Bout, x: Float, width: Float, palette: Palette, scale: Float, in context: inout DrawContext) {
        let type = Theme.current.type
        let billing = bout.billing.map { TextLayout($0.uppercased(), font: type.eyebrow, maxWidth: width, alignment: .center, scale: scale) }
        let versusText = TextLayout(versus, font: isHeadline ? type.title2 : type.headline, maxWidth: width, alignment: .center, scale: scale)
        let symbol = bout.isTitle ? metrics.tv(isHeadline ? 30 : 26) : 0
        let lineWidth = width - (symbol > 0 ? symbol + metrics.tv(10) : 0)
        let line = TextLayout(bout.line, font: isHeadline ? type.callout : type.caption1, maxWidth: lineWidth, maxLines: 2, alignment: .center, scale: scale)
        let gap = metrics.tv(isHeadline ? 14 : 8)
        var total = versusText.size.height + gap + line.size.height
        if let billing { total += billing.size.height + gap }
        var y = bounds.midY - total / 2
        if let billing {
            context.text(billing, at: Point(x: x + (width - billing.size.width) / 2, y: y), color: palette.accentText)
            y += billing.size.height + gap
        }
        context.text(versusText, at: Point(x: x + (width - versusText.size.width) / 2, y: y), color: palette.labelTertiary)
        y += versusText.size.height + gap
        let lineX = x + (width - line.size.width - (symbol > 0 ? symbol + metrics.tv(10) : 0)) / 2
        if symbol > 0 {
            context.symbol("sportscourt", in: Rect(x: lineX, y: y + (min(line.size.height, symbol * 1.4) - symbol) / 2, width: symbol, height: symbol),
                           color: CornerColors.gold)
        }
        context.text(line, at: Point(x: symbol > 0 ? lineX + symbol + metrics.tv(10) : lineX, y: y),
                     color: bout.isTitle ? CornerColors.gold : palette.labelSecondary)
    }
}

/// A bout's tale of the tape over the page: both fighters' photos facing each other at the top, then each measure with
/// the red corner's value on the left and the blue corner's on the right. Escape, Close or a click outside dismisses it.
@MainActor
public final class TaleOfTheTapeView: View {
    public var onDismiss: (() -> Void)?
    private let bout: FightCardModel.Bout
    private let title: String
    private let versus: String
    private let close = ButtonView(style: .glass, title: Strings.lookup("Close"))
    private lazy var redPhoto = ArtworkSlot(owner: self)
    private lazy var bluePhoto = ArtworkSlot(owner: self)
    private var appear = Animated(0)
    private weak var returnFocus: View?

    public init(bout: FightCardModel.Bout, title: String, versus: String = "VS") {
        self.bout = bout
        self.title = title
        self.versus = versus
        super.init()
        close.onPress = { [weak self] in self?.dismiss() }
        addSubview(close)
    }

    public func present(in window: Window) {
        returnFocus = window.focusedView
        window.contentView.addSubview(self)
        frame = window.contentView.bounds
        appear.set(1, animation: .spring(response: 0.3, dampingFraction: 0.9))
        startAnimating()
        window.focus.setVisible(true)
        window.focus.focus(close, animated: false)
        loadPhotos()
    }

    public func dismiss() {
        guard superview != nil else { return }
        if let focus = returnFocus, focus.window != nil { window?.focus.focus(focus, animated: false) }
        removeFromSuperview()
        onDismiss?()
    }

    public override var preferredFocusView: View? { close }
    public override var isFocusScope: Bool { true }
    public override var isPointerInteractive: Bool { true }
    public override var cursor: Cursor { .default }
    public override var accessibilityRole: AccessibilityRole { .dialog }
    public override var accessibilityLabel: String? {
        ([title, "\(bout.red.fullName) \(versus.lowercased()) \(bout.blue.fullName)"] + bout.tape.map { "\($0.label): \($0.red), \($0.blue)" })
            .joined(separator: ". ")
    }

    public override func keyPressed(_ event: KeyEvent) -> Bool {
        guard event.key == .escape || event.key == .back else { return false }
        dismiss()
        return true
    }

    public override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        if !panel.contains(point) { dismiss() }
        return true
    }

    public override func scrolled(_ event: ScrollEvent) -> Bool { true }

    private var metrics: Metrics { Theme.current.metrics }
    private var inset: Float { metrics.tv(48) }
    private var photoHeight: Float { metrics.tv(360) }
    private var photoWidth: Float { metrics.tv(300) }
    private var rowHeight: Float { metrics.tv(70) }
    private var panelWidth: Float { min(metrics.tv(1500), frame.width - metrics.sideMargin * 2) }

    private var panel: Rect {
        let height = inset + photoHeight + metrics.tv(24) + Float(bout.tape.count) * rowHeight + metrics.tv(36) + metrics.primaryControlHeight + inset
        let fitted = min(height, frame.height - metrics.tv(40) * 2)
        return Rect(x: ((frame.width - panelWidth) / 2).rounded(), y: max(((frame.height - fitted) / 2).rounded(), metrics.tv(40)), width: panelWidth,
                    height: fitted)
    }

    private func loadPhotos() {
        guard let window else { return }
        let pixels = Int((photoWidth * window.scale).rounded(.up))
        redPhoto.show(bout.red.photo.map { .url($0) }, pixelWidth: pixels, pixelHeight: 1)
        bluePhoto.show(bout.blue.photo.map { .url($0) }, pixelWidth: pixels, pixelHeight: 1)
    }

    public override func layoutSubviews() {
        if let superview { frame = superview.bounds }
        let area = panel
        let size = close.sizeThatFits(Size(width: area.width, height: metrics.primaryControlHeight))
        let width = max(size.width, metrics.tv(260))
        close.frame = Rect(x: area.midX - width / 2, y: area.maxY - inset - metrics.primaryControlHeight, width: width, height: metrics.primaryControlHeight)
        loadPhotos()
    }

    public override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = [appear.advance(dt), redPhoto.advance(dt), bluePhoto.advance(dt)].contains(true)
        setNeedsDisplay()
        return moving
    }

    public override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let palette = Theme.current.palette
        let type = Theme.current.type
        context.fill(bounds, color: Color.black.withSRGBAlpha(0.6 * appear.value))
        let area = panel
        context.shadow(area, radius: metrics.radiusL, blur: metrics.tv(60), offsetY: metrics.tv(20), opacity: 0.5)
        context.fill(area, radius: metrics.radiusL, color: palette.surface)
        context.gradient(Rect(x: area.x, y: area.y, width: area.width * 0.45, height: area.height), axis: .horizontal,
                         stops: [(0, CornerColors.red.withSRGBAlpha(0.28)), (1, CornerColors.red.withSRGBAlpha(0))], radius: metrics.radiusL)
        context.gradient(Rect(x: area.maxX - area.width * 0.45, y: area.y, width: area.width * 0.45, height: area.height), axis: .horizontal,
                         stops: [(0, CornerColors.blue.withSRGBAlpha(0)), (1, CornerColors.blue.withSRGBAlpha(0.28))], radius: metrics.radiusL)
        let top = area.y + inset
        drawPhoto(redPhoto, in: Rect(x: area.x + inset, y: top, width: photoWidth, height: photoHeight), base: palette.surface, in: &context)
        drawPhoto(bluePhoto, in: Rect(x: area.maxX - inset - photoWidth, y: top, width: photoWidth, height: photoHeight), base: palette.surface,
                  in: &context)
        let middle = area.width - inset * 2 - photoWidth * 2 - metrics.tv(40)
        let heading = TextLayout(title.uppercased(), font: type.eyebrow, maxWidth: middle, alignment: .center, scale: scale)
        let line = TextLayout(bout.line, font: type.callout, maxWidth: middle, maxLines: 2, alignment: .center, scale: scale)
        let names = TextLayout("\(bout.red.lastName.uppercased())  \(versus)  \(bout.blue.lastName.uppercased())", font: type.title3, maxWidth: middle,
                               maxLines: 2, alignment: .center, scale: scale)
        var y = top + (photoHeight - heading.size.height - names.size.height - line.size.height - metrics.tv(28)) / 2
        context.text(heading, at: Point(x: area.midX - heading.size.width / 2, y: y), color: palette.accentText)
        y += heading.size.height + metrics.tv(14)
        context.text(names, at: Point(x: area.midX - names.size.width / 2, y: y), color: palette.label)
        y += names.size.height + metrics.tv(14)
        context.text(line, at: Point(x: area.midX - line.size.width / 2, y: y), color: bout.isTitle ? CornerColors.gold : palette.labelSecondary)
        var rowTop = top + photoHeight + metrics.tv(24)
        let column = (area.width - inset * 2) / 3
        let bottom = close.frame.y - metrics.tv(20)
        for (index, row) in bout.tape.enumerated() where rowTop + rowHeight <= bottom {
            if index % 2 == 0 {
                context.fill(Rect(x: area.x + inset, y: rowTop, width: area.width - inset * 2, height: rowHeight), radius: metrics.radiusXS,
                             color: palette.surfaceRaised.withSRGBAlpha(0.6))
            }
            let label = TextLayout(row.label.uppercased(), font: type.caption1, maxWidth: column, alignment: .center, scale: scale)
            let red = TextLayout(row.red, font: type.body, maxWidth: column - metrics.tv(24), alignment: .trailing, scale: scale)
            let blue = TextLayout(row.blue, font: type.body, maxWidth: column - metrics.tv(24), alignment: .leading, scale: scale)
            let mid = rowTop + rowHeight / 2
            context.text(red, at: Point(x: area.x + inset + column - metrics.tv(24) - red.size.width, y: mid - red.size.height / 2), color: palette.label)
            context.text(label, at: Point(x: area.midX - label.size.width / 2, y: mid - label.size.height / 2), color: palette.labelTertiary)
            context.text(blue, at: Point(x: area.x + inset + column * 2 + metrics.tv(24), y: mid - blue.size.height / 2), color: palette.label)
            rowTop += rowHeight
        }
    }

    private func drawPhoto(_ slot: ArtworkSlot, in rect: Rect, base: Color, in context: inout DrawContext) {
        guard let texture = slot.texture, texture.width > 0 else { return }
        let drawnHeight = rect.width * Float(texture.height) / Float(texture.width)
        context.clipped(to: rect) { inner in
            inner.image(texture, in: Rect(x: rect.x, y: rect.y, width: rect.width, height: drawnHeight), opacity: slot.opacity)
        }
        let fade = rect.height * 0.3
        context.gradient(Rect(x: rect.x - 1, y: rect.maxY - fade, width: rect.width + 2, height: fade), axis: .vertical,
                         stops: [(0, base.withAlpha(0)), (1, base)])
    }
}
