import Foundation
import Kiln

/// View data for every card (`TVCardItem`): screens map their models onto it, so one card serves movies, episodes,
/// people, genres and libraries.
public struct CardItem: Hashable, Sendable {
    public var id: String
    public var artwork: ArtworkSource?
    public var title: String
    public var subtitle: String?
    public var detail: String?
    public var eyebrow: String?
    /// The colour the eyebrow carries for its meaning, as a broadcast's live red; the palette's accent when nil.
    public var eyebrowColor: Color? = nil
    public var progress: Double?
    public var isUnwatched = false
    public var isWatched = false
    public var isDimmed = false
    public var badgeText: String?
    /// The place a chart gives a title (`#12`), drawn in the artwork's top-left corner where a badge would sit.
    public var rank: Int?
    /// How many places a title moved on its chart, up when positive, down when negative.
    public var rankMovement: Int?
    /// A title's score as a card shows it (`84%`), in a pill on the artwork's foot.
    public var score: String?
    /// The score is drawn out of focus: it is then nobody's.
    public var coversScore = false
    /// Where a title stands for the viewer's server (`In Crucible`, `Requested`), in a pill on the artwork's top-right.
    public var availability: String?
    /// The colour the availability pill carries for its meaning.
    public var availabilityTone: DiscoverCardTone?
    /// Said after the card's value, for what the artwork adds (its rank and where it stands).
    public var spokenExtra: String?
    /// What acting on the card does beyond opening it, read after its state ("Press the Menu key for more options").
    public var accessibilityHint: String?
    /// The title's `crucible://` link, which a middle click opens in a new window.
    public var link: URL?
    /// The title whose scenes play over the artwork while the card is lifted; nil for a card without any.
    public var montage: CardMontage?
    public var placeholderSymbol: Symbol = "film"
    /// UTF-16 ranges of the title tinted in the accent (a search query's match).
    public var titleHighlights: [Range<Int>] = []
    /// Initials on a gradient drawn while the card has no picture (a person without a photo), in place of the symbol.
    public var monogram: Monogram?
    /// A longer description where a list has room for it (an episode's synopsis in the desktop episode list).
    public var summary: String?
    /// The description is drawn out of focus: its words are then nobody's.
    public var coversSummary = false
    /// Whether the card offers the hover watched toggle: off where it keeps no watched state of its own to show (a show).
    public var canToggleWatched = true
    /// The hover button in the middle of the artwork, and its name: Play by default, Request for a title the server lacks.
    public var primarySymbol: Symbol = "play.fill"
    public var primaryName: String?
    /// Whether the hover button is Play, which only ever plays: when nothing plays it does nothing rather than open a page.
    public var isPlayButton: Bool { primarySymbol == "play.fill" }
    /// While titles are being picked, whether this one is (a check in its corner and an accent rim); nil otherwise.
    public var selection: Bool?
    /// A download of this title running now, drawn over the artwork; nil when none is.
    public var download: Download?

    /// A download in flight, as a thumbnail shows it: the phase, how much is done and a line about it (the speed, the
    /// time left).
    public struct Download: Hashable, Sendable {
        public enum Phase: Hashable, Sendable {
            /// yt-dlp is fetching the file.
            case downloading
            /// yt-dlp has it and is muxing it.
            case finishing
            /// ffmpeg is re-encoding it into the format everything reads.
            case converting

            /// The phase's name, in the app's language, as the pill over the artwork and a screen reader both say it.
            @MainActor
            public var spokenName: String {
                switch self {
                case .downloading: Strings.text("Downloading")
                case .finishing: Strings.text("Finishing")
                case .converting: Strings.text("Converting")
                }
            }
        }

        public var phase: Phase
        /// The share done, 0 to 1, or nil while the work reports nothing.
        public var fraction: Double?
        public var detail: String?

        public init(phase: Phase, fraction: Double? = nil, detail: String? = nil) {
            self.phase = phase
            self.fraction = fraction
            self.detail = detail
        }
    }

    public struct Monogram: Hashable, Sendable {
        public var initials: String
        public var top: Color
        public var bottom: Color

        public init(initials: String, top: Color, bottom: Color) {
            self.initials = initials
            self.top = top
            self.bottom = bottom
        }
    }

    public init(id: String, artwork: ArtworkSource? = nil, title: String, subtitle: String? = nil, detail: String? = nil, eyebrow: String? = nil,
                progress: Double? = nil, isUnwatched: Bool = false, isWatched: Bool = false, isDimmed: Bool = false, badgeText: String? = nil,
                placeholderSymbol: Symbol = "film", rank: Int? = nil, rankMovement: Int? = nil, score: String? = nil, availability: String? = nil,
                availabilityTone: DiscoverCardTone? = nil, spokenExtra: String? = nil) {
        self.id = id
        self.artwork = artwork
        self.title = title
        self.subtitle = subtitle
        self.detail = detail
        self.eyebrow = eyebrow
        self.progress = progress
        self.isUnwatched = isUnwatched
        self.isWatched = isWatched
        self.isDimmed = isDimmed
        self.badgeText = badgeText
        self.placeholderSymbol = placeholderSymbol
        self.rank = rank
        self.rankMovement = rankMovement
        self.score = score
        self.availability = availability
        self.availabilityTone = availabilityTone
        self.spokenExtra = spokenExtra
    }

    public var hasProgress: Bool { (progress ?? 0) > 0 && (progress ?? 0) < 1 }

    public var spokenLabel: String {
        [eyebrow, title, subtitle, detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// The watch state a screen reader reads after the label (`TVCardItem.spokenValue`).
    @MainActor
    public var spokenValue: String? {
        let base: String?
        if let download {
            guard let fraction = download.fraction else { return joined([download.phase.spokenName]) }
            base = String(format: Strings.lookup("%@, %lld percent"), download.phase.spokenName,
                          Int((min(max(fraction, 0), 1) * 100).rounded()))
        } else if hasProgress, let progress {
            base = String(format: Strings.lookup("%lld percent watched"), Int((progress * 100).rounded()))
        } else if isWatched {
            base = Strings.lookup("Watched")
        } else if isUnwatched {
            base = Strings.lookup("Unwatched")
        } else {
            base = nil
        }
        return joined([base, spokenExtra])
    }

    /// The parts of what a screen reader says after the label, if any.
    private func joined(_ parts: [String?]) -> String? {
        let said = parts.compactMap { $0 }.filter { !$0.isEmpty }
        return said.isEmpty ? nil : said.joined(separator: ", ")
    }
}

/// The geometry and caption rules of one card shape (`TVCardStyle`).
public struct CardStyle: Hashable, Sendable {
    public enum Shape: Hashable, Sendable { case rounded, circle }

    public var artworkSize: Size
    public var itemWidth: Float
    public var kind: ArtworkKind
    public var shape: Shape
    public var titleLines: Int
    public var showsEyebrow: Bool
    public var centersCaption: Bool
    public var scrimsArtwork: Bool
    /// How much larger than a card's usual caption this one's eyebrow, title and subtitle are, for cards big enough to
    /// carry a headline.
    public var captionScale: Float = 1

    @MainActor public static var poster: CardStyle {
        let metrics = Theme.current.metrics
        return CardStyle(artworkSize: metrics.posterSize, itemWidth: metrics.posterSize.width, kind: .poster, shape: .rounded, titleLines: 1,
                         showsEyebrow: false, centersCaption: false, scrimsArtwork: false)
    }

    /// A Discover poster: two lines for the titles Trakt's charts carry, where a one-line caption cuts most of them.
    @MainActor public static var discoverPoster: CardStyle {
        let metrics = Theme.current.metrics
        return CardStyle(artworkSize: metrics.posterSize, itemWidth: metrics.posterSize.width, kind: .poster, shape: .rounded, titleLines: 2,
                         showsEyebrow: false, centersCaption: false, scrimsArtwork: false)
    }

    @MainActor public static var landscape: CardStyle {
        let metrics = Theme.current.metrics
        return CardStyle(artworkSize: metrics.landscapeSize, itemWidth: metrics.landscapeSize.width, kind: .backdrop, shape: .rounded, titleLines: 1,
                         showsEyebrow: false, centersCaption: false, scrimsArtwork: true)
    }

    @MainActor public static var episode: CardStyle {
        let metrics = Theme.current.metrics
        return CardStyle(artworkSize: metrics.landscapeSize, itemWidth: metrics.landscapeSize.width, kind: .backdrop, shape: .rounded, titleLines: 2,
                         showsEyebrow: true, centersCaption: false, scrimsArtwork: true)
    }

    @MainActor public static var person: CardStyle {
        let metrics = Theme.current.metrics
        let diameter = metrics.personDiameter
        return CardStyle(artworkSize: Size(width: diameter, height: diameter), itemWidth: diameter + metrics.tv(40), kind: .poster, shape: .circle,
                         titleLines: 1, showsEyebrow: false, centersCaption: true, scrimsArtwork: false)
    }

    /// A grid card whose artwork is `aspect` tall for its width, as wide as covers about a poster's area, rounded to whole
    /// columns of `width`.
    @MainActor public static func grid(aspect: Float, width: Float) -> CardStyle {
        let metrics = Theme.current.metrics
        let posterAspect: Float = 1.5
        let target = metrics.posterSize.width * max(1, (posterAspect / aspect).squareRoot())
        let columns = metrics.gridColumns(itemWidth: target, width: width)
        let itemWidth = ((width - metrics.gutter * Float(columns - 1)) / Float(columns)).rounded(.down)
        return CardStyle(artworkSize: Size(width: itemWidth, height: (itemWidth * aspect).rounded()), itemWidth: itemWidth,
                         kind: aspect < 1 ? .backdrop : .poster, shape: .rounded, titleLines: metrics.cardZoom < 1 ? 2 : 1, showsEyebrow: false,
                         centersCaption: false, scrimsArtwork: false)
    }

    private struct LineKey: Hashable {
        let font: Font
        let opticalScale: Float
    }

    @MainActor private static var lineHeights: [LineKey: Float] = [:]

    @MainActor public var captionHeight: Float {
        let type = Theme.current.type
        let metrics = Theme.current.metrics
        let spacing = metrics.captionLabelSpacing
        var height = lineHeight(caption(type.cardTitle)) * Float(titleLines) + spacing + lineHeight(caption(type.cardSubtitle))
        if showsEyebrow { height += lineHeight(caption(type.eyebrow)) + spacing }
        return height.rounded(.up)
    }

    @MainActor public var itemSize: Size {
        Size(width: itemWidth, height: artworkSize.height + Theme.current.metrics.captionSpacing + captionHeight)
    }

    /// `font` at this card's caption size.
    public func caption(_ font: Font) -> Font {
        guard captionScale != 1 else { return font }
        var scaled = font
        scaled.size = (font.size * captionScale * 2).rounded() / 2
        return scaled
    }

    /// A line of `font`'s height, measured once per font: grids ask for every card's size on every layout.
    @MainActor private func lineHeight(_ font: Font) -> Float {
        let key = LineKey(font: font, opticalScale: Font.opticalScale)
        if let known = Self.lineHeights[key] { return known }
        let height = TextLayout("Ag", font: font, scale: 2).size.height
        Self.lineHeights[key] = height
        return height
    }
}

/// What a card offers under the pointer on a desk: a play button in the middle of its artwork, a watched toggle in one
/// corner and a button for its menu in the other.
public struct CardHoverActions: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let play = CardHoverActions(rawValue: 1)
    public static let watched = CardHoverActions(rawValue: 2)
    public static let menu = CardHoverActions(rawValue: 4)
}

/// The one card (`TVCardContentView`): artwork that lifts under focus or the pointer, tilting its sheen toward the
/// pointer, with a caption that slides down with it; progress, watched and unwatched marks and a corner badge on the art.
/// On a desk the pointer also brings out the card's hover actions (`CardHoverActions`), the full title in a tooltip when
/// the caption cuts it short, and resting on a card tells `onHover` (Home's hero follows it); Space plays the focused card.
@MainActor
public final class CardView: View {
    public var item: CardItem { didSet { if item != oldValue { apply(oldValue) } } }
    public var style: CardStyle { didSet { if style != oldValue { setNeedsLayout(); setNeedsDisplay() } } }

    public var onActivate: ((CardItem) -> Void)?
    /// Right click or the Menu key, with where to anchor the menu in window points.
    public var onContextMenu: ((CardItem, Point?) -> Void)?
    /// Called when the card gains focus (Home's backdrop follows it).
    public var onFocus: ((CardItem) -> Void)?
    /// The Play/Pause key on the focused card; returns whether it played, so a show passes the press on.
    public var onPlay: ((CardItem) -> Bool)?
    /// The hover watched toggle.
    public var onToggleWatched: ((CardItem) -> Void)?
    /// The pointer rested on the card for a moment.
    public var onHover: ((CardItem) -> Void)?
    /// Which hover actions the card offers now; its shelf or grid says, from the callbacks its screen set.
    public var hoverActions: () -> CardHoverActions = { [] }
    /// A press that turned into a drag, in the card's points: where the drag began, where it has moved and where it
    /// let go. A grid with a marquee takes the drag over from here; a card without the hook never hands it over.
    public enum DragPhase {
        case began(Point)
        case moved(Point)
        case ended(Point)
    }
    public var onDrag: ((DragPhase) -> Void)?

    /// One of the hover buttons.
    enum Zone: Equatable {
        case play, watched, menu
    }

    private var hoverChrome = Animated(0)
    private var hoveredZone: Zone?
    private var pressedZone: Zone?
    private var restTask: DispatchWorkItem?
    /// One turn of the ring while a download gives no measure, and one breath of the glow while it counts itself out.
    private var spin = Animated(0)
    private var breath: Float = 0

    private lazy var artwork = ArtworkSlot(owner: self)
    private lazy var montage = MontageSlot(owner: self)
    private var lift = Animated(0)
    private var press = Animated(0)
    private var tiltX = Animated(0)
    private var tiltY = Animated(0)
    private var pressedByPointer = false
    /// Where a primary press began and whether a drag past `dragThreshold` handed it to the grid.
    private var dragStart: Point?
    private var dragHandedOff = false
    /// How far a press must travel to become a drag rather than a click.
    static let dragThreshold: Float = 8

    public init(item: CardItem, style: CardStyle) {
        self.item = item
        self.style = style
        super.init()
    }

    public override var canBecomeFocused: Bool { true }
    public override var accessibilityLabel: String? { item.spokenLabel }
    public override var accessibilityValue: String? { item.spokenValue }
    public override var accessibilityIsSelected: Bool? { item.selection }
    public override var accessibilityHint: String? {
        item.accessibilityHint ?? (onContextMenu == nil ? nil : Strings.lookup("Press the Menu key for more options"))
    }
    public override var overdraw: Float { Theme.current.metrics.focusShadowRadius * 2 + style.artworkSize.height * 0.1 }

    private func apply(_ old: CardItem) {
        setNeedsDisplay()
        if item.download != nil, old.download == nil { startAnimating() }
        if item.montage != old.montage || !allowsMontage { updateMontage() }
    }

    /// A card built already showing a download starts its ring as soon as it is in a window.
    public override func didMoveToWindow() {
        if item.download != nil { startAnimating() }
        if window == nil { montage.end() }
    }

    /// Scenes play on a card that is there to be watched: not one being picked, nor one with a download drawn over it.
    private var allowsMontage: Bool { item.selection == nil && item.download == nil }

    private func updateMontage() {
        guard isLifted, allowsMontage, let subject = item.montage else { return montage.end() }
        montage.begin(subject)
    }

    /// Artwork loads the first time the card is drawn, so a grid of thousands fetches only what comes on screen.
    private func loadArtwork() {
        guard let window else { return }
        let metrics = Theme.current.metrics
        let width = metrics.imagePixelWidth(points: style.artworkSize.width, scale: window.scale)
        let height = Int((Float(width) * style.artworkSize.height / max(style.artworkSize.width, 1)).rounded(.up))
        artwork.show(item.artwork, pixelWidth: width, pixelHeight: height, redraw: false)
    }

    // MARK: Focus and pointer

    private var isLifted: Bool { (isFocused && (window?.isFocusVisible ?? false)) || isHovered }

    private func updateLift() {
        lift.set(isLifted ? 1 : 0, animation: .focus)
        if !isHovered {
            tiltX.set(0, animation: .focus)
            tiltY.set(0, animation: .focus)
        }
        updateMontage()
        startAnimating()
    }

    public override func focusDidChange(focused: Bool, animated: Bool) {
        updateLift()
        if focused { onFocus?(item) }
    }

    public override func focusVisibilityDidChange(_ visible: Bool) {
        if isFocused { updateLift() }
    }

    public override func pointerEntered() {
        updateLift()
        guard Theme.current.density == .desk else { return }
        hoverChrome.set(1, animation: .timed(duration: 0.14, curve: .easeOut))
        startAnimating()
        restTask?.cancel()
        let rest = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isHovered else { return }
                self.onHover?(self.item)
            }
        }
        restTask = rest
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: rest)
    }

    public override func pointerExited() {
        pressedByPointer = false
        pressedZone = nil
        hoveredZone = nil
        restTask?.cancel()
        press.set(0, animation: .press)
        hoverChrome.set(0, animation: .timed(duration: 0.18, curve: .easeOut))
        updateLift()
    }

    /// The actions shown on hover: on a desk, for a rounded card, what its shelf or grid offers.
    private var offered: CardHoverActions {
        guard Theme.current.density == .desk, style.shape == .rounded, item.selection == nil else { return [] }
        var actions = hoverActions()
        if !item.canToggleWatched { actions.remove(.watched) }
        return actions
    }

    /// Where each hover button sits in the card's points, following the artwork's lift.
    func zoneRect(_ zone: Zone) -> Rect {
        let metrics = Theme.current.metrics
        let art = artworkRect
        let inset = metrics.badgeInset
        let corner = metrics.tv(46)
        let raw: Rect
        switch zone {
        case .play:
            let side = min(max(min(art.width, art.height) * 0.3, metrics.tv(64)), metrics.tv(112))
            raw = Rect(x: art.midX - side / 2, y: art.midY - side / 2, width: side, height: side)
        case .watched:
            raw = Rect(x: art.minX + inset, y: art.minY + inset, width: corner, height: corner)
        case .menu:
            raw = Rect(x: art.maxX - inset - corner, y: art.minY + inset, width: corner, height: corner)
        }
        let scale = artworkScale
        let parallax = Point(x: tiltX.value * art.width * 0.012 * lift.value, y: tiltY.value * art.height * 0.012 * lift.value)
        let center = art.center
        return Rect(x: center.x + (raw.x - center.x) * scale + parallax.x, y: center.y + (raw.y - center.y) * scale + parallax.y,
                    width: raw.width * scale, height: raw.height * scale)
    }

    private func zone(at point: Point) -> Zone? {
        let offered = offered
        guard !offered.isEmpty, hoverChrome.target > 0, montage.chrome.target > 0 else { return nil }
        if offered.contains(.menu), zoneRect(.menu).insetBy(-4, -4).contains(point) { return .menu }
        if offered.contains(.watched), zoneRect(.watched).insetBy(-4, -4).contains(point) { return .watched }
        if offered.contains(.play), zoneRect(.play).contains(point) { return .play }
        return nil
    }

    /// A hover button's name, or the full title and subtitle when the caption cuts the title short.
    public override func tooltip(at point: Point) -> String? {
        switch zone(at: point) {
        case .play: return item.primaryName ?? (item.hasProgress ? Strings.lookup("Resume") : Strings.lookup("Play"))
        case .watched: return item.isWatched ? Strings.lookup("Mark as Unwatched") : Strings.lookup("Mark as Watched")
        case .menu: return Strings.lookup("More")
        case nil:
            guard Theme.current.density == .desk, let scale = window?.scale else { return nil }
            let full = TextLayout(item.title, font: style.caption(Theme.current.type.cardTitle), scale: scale).size.width
            guard full > frame.width * Float(style.titleLines) else { return nil }
            return [item.title, item.subtitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }

    public override func cursor(at point: Point) -> Cursor { zone(at: point) == nil ? cursor : .pointer }

    /// The hover buttons ride on the lifted artwork, which reaches past the card's own frame (its top corners above it),
    /// so they take the pointer there too.
    public override func hitTest(_ point: Point) -> View? {
        if !isHidden, alpha > 0.01, zone(at: point) != nil { return self }
        return super.hitTest(point)
    }

    /// A gamepad's right stick tilts the focused card as the pointer does over it.
    public override func gamepadTilted(x: Float, y: Float) -> Bool {
        tiltX.set(min(max(x, -1), 1), animation: .spring(response: 0.25, dampingFraction: 0.9))
        tiltY.set(min(max(y, -1), 1), animation: .spring(response: 0.25, dampingFraction: 0.9))
        startAnimating()
        return true
    }

    public override func pointerMoved(to point: Point) {
        montage.pointerMoved()
        let zone = zone(at: point)
        if zone != hoveredZone {
            hoveredZone = zone
            setNeedsDisplay()
        }
        let art = artworkRect
        let x = min(max((point.x - art.midX) / max(art.width / 2, 1), -1), 1)
        let y = min(max((point.y - art.midY) / max(art.height / 2, 1), -1), 1)
        tiltX.set(x, animation: .spring(response: 0.25, dampingFraction: 0.9))
        tiltY.set(y, animation: .spring(response: 0.25, dampingFraction: 0.9))
        startAnimating()
    }

    public override func pointerDragged(to point: Point) {
        guard let start = dragStart, let onDrag else { return }
        if !dragHandedOff {
            guard abs(point.x - start.x) + abs(point.y - start.y) > Self.dragThreshold else { return }
            dragHandedOff = true
            pressedZone = nil
            onDrag(.began(start))
        }
        onDrag(.moved(point))
    }

    public override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        switch button {
        case .primary:
            dragStart = point
            dragHandedOff = false
            if let zone = zone(at: point) {
                pressedZone = zone
                setNeedsDisplay()
                return true
            }
            pressedByPointer = true
            press.set(1, animation: .press)
            startAnimating()
            return true
        case .secondary:
            onContextMenu?(item, transformToWindow.apply(point))
            return onContextMenu != nil
        case .middle:
            guard let link = item.link, let window else { return false }
            window.openInNewWindow(link)
            return true
        default:
            return false
        }
    }

    public override func pointerReleased(_ button: MouseButton, at point: Point, inside: Bool) {
        guard button == .primary else { return }
        if dragHandedOff {
            dragHandedOff = false
            dragStart = nil
            press.set(0, animation: .press)
            startAnimating()
            onDrag?(.ended(point))
            return
        }
        dragStart = nil
        if let pressed = pressedZone {
            pressedZone = nil
            setNeedsDisplay()
            guard zone(at: point) == pressed else { return }
            switch pressed {
            case .play:
                if onPlay?(item) != true, !item.isPlayButton { onActivate?(item) }
            case .watched:
                onToggleWatched?(item)
            case .menu:
                let button = transformToWindow.apply(zoneRect(.menu))
                onContextMenu?(item, Point(x: button.minX, y: button.maxY))
            }
            return
        }
        press.set(0, animation: .press)
        startAnimating()
        if pressedByPointer && inside {
            window?.focus.focus(self, animated: true, reveal: false)
            onActivate?(item)
        }
        pressedByPointer = false
    }

    public override func keyPressed(_ event: KeyEvent) -> Bool {
        guard let onPlay else { return false }
        if event.key == .mediaPlay || event.key == .mediaPause { return onPlay(item) }
        if event.key == .space, event.modifiers.isEmpty, Theme.current.density == .desk, offered.contains(.play) { return onPlay(item) }
        return false
    }

    public override func activate() {
        press.reset(1)
        press.set(0, animation: .press)
        startAnimating()
        onActivate?(item)
    }

    /// The context menu, anchored at the pointer (window points) or, from the keyboard, under the artwork.
    public override func showContextMenu(at point: Point?) -> Bool {
        guard let onContextMenu else { return false }
        let art = transformToWindow.apply(artworkRect)
        onContextMenu(item, point ?? Point(x: art.minX, y: art.maxY))
        return true
    }

    public override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = [lift.advance(dt), press.advance(dt), tiltX.advance(dt), tiltY.advance(dt), artwork.advance(dt), hoverChrome.advance(dt), montage.advance(dt)]
        let downloading = item.download != nil && !Animation.reduceMotion
        if downloading {
            spin.reset((spin.value + dt / Self.spinDuration).truncatingRemainder(dividingBy: 1))
            breath = (breath + dt / Self.breathDuration).truncatingRemainder(dividingBy: 1)
        }
        setNeedsDisplay()
        return moving.contains(true) || downloading
    }

    /// The download's own motion is slow and ambient; anything following the pointer or arriving mid-flight needs every
    /// frame, which `nil` asks the window for.
    public override var animationInterval: Double? {
        guard !isFollowingMotion else { return nil }
        return item.download != nil ? 1.0 / 24 : montage.isPlaying ? 1.0 / 60 : nil
    }

    /// Whether one of the values that ride the pointer or settle into place is still moving.
    private var isFollowingMotion: Bool {
        lift.isAnimating || press.isAnimating || tiltX.isAnimating || tiltY.isAnimating || hoverChrome.isAnimating || artwork.fade.isAnimating
            || montage.isSettling
    }

    /// A turn of the ring while a download gives no measure, and a breath of its glow: long enough to read as weather
    /// rather than activity, short enough that the card never looks stopped.
    private static let spinDuration: Float = 2.4
    private static let breathDuration: Float = 4.2

    /// The hover buttons and their shade, which make way for the scenes once the pointer lies still.
    private var chromeOpacity: Float { hoverChrome.value * montage.chrome.value }

    // MARK: Layout and drawing

    private var artworkRect: Rect {
        let x = style.shape == .rounded ? 0 : (frame.width - style.artworkSize.width) / 2
        return Rect(x: x, y: 0, width: style.artworkSize.width, height: style.artworkSize.height)
    }

    /// The artwork's scale now: lifted by focus or hover, pressed down by a click.
    private var artworkScale: Float {
        let metrics = Theme.current.metrics
        let lifted = 1 + (metrics.artworkFocusScale - 1) * lift.value
        return lifted * (1 - (1 - metrics.pressedScale) * press.value)
    }

    public override func draw(_ context: inout DrawContext) {
        if artwork.source != item.artwork || (artwork.texture == nil && item.artwork != nil) { loadArtwork() }
        let palette = Theme.current.palette
        let metrics = Theme.current.metrics
        let type = Theme.current.type
        let art = artworkRect
        let scale = artworkScale
        let parallax = Point(x: tiltX.value * art.width * 0.012 * lift.value, y: tiltY.value * art.height * 0.012 * lift.value)
        let radius = style.shape == .circle ? art.width / 2 : metrics.cardCornerRadius
        let dimming: Float = item.isDimmed ? metrics.watchedDimming + (1 - metrics.watchedDimming) * lift.value : 1

        context.transformed(scale: scale, about: art.center, translation: parallax) { inner in
            if lift.value > 0.001 {
                inner.shadow(art, radius: radius, blur: metrics.focusShadowRadius * 0.9, offsetY: metrics.focusShadowOffset,
                             opacity: 0.55 * lift.value)
            }
            inner.faded(dimming) { faded in
                drawArtwork(in: art, radius: radius, context: &faded)
                montage.draw(in: art, radius: radius, context: &faded)
                if let download = item.download {
                    drawDownload(download, in: art, radius: radius, context: &faded)
                }
                drawDecorations(in: art, radius: radius, context: &faded)
            }
            if chromeOpacity > 0.01, !offered.isEmpty {
                inner.fill(art, radius: radius, color: Color.shade(0.28 * chromeOpacity))
            }
            if let selected = item.selection {
                drawSelection(selected, in: art, radius: radius, context: &inner)
            }
            if lift.value > 0.001 {
                let light = Point(x: art.midX - tiltX.value * art.width * 0.45, y: art.minY + art.height * (0.15 - tiltY.value * 0.3))
                inner.glow(in: art, radius: radius, center: light, glowRadius: art.width * 0.9, color: Color.white.withAlpha(0.16 * lift.value * (1 - 0.75 * montage.coverage)))
            }
        }

        let captionTop = art.maxY + (scale - 1) * art.height / 2 + metrics.captionSpacing + max(0, parallax.y)
        drawCaption(top: captionTop, type: type, palette: palette, metrics: metrics, context: &context)
        drawHoverActions(context: &context)
    }

    /// A picked title's accent rim and filled check; one not picked gets an empty ring over a faint veil, so the whole grid
    /// reads as choosable.
    private func drawSelection(_ selected: Bool, in art: Rect, radius: Float, context: inout DrawContext) {
        let palette = Theme.current.palette
        let metrics = Theme.current.metrics
        let side = metrics.tv(46)
        let inset = metrics.badgeInset
        let circle = Rect(x: art.maxX - inset - side, y: art.minY + inset, width: side, height: side)
        if selected {
            let rim = metrics.tv(5)
            context.stroke(art.insetBy(rim / 2, rim / 2), radius: max(radius - rim / 2, 0), width: rim, color: palette.accent)
            context.fill(circle.insetBy(-2, -2), radius: side, color: Color.shade(0.35))
            context.fill(circle, radius: side / 2, color: palette.accent)
            context.symbol("checkmark", in: circle.insetBy(side * 0.26, side * 0.26), color: palette.onAccent)
        } else {
            context.fill(art, radius: radius, color: Color.shade(0.18))
            context.fill(circle, radius: side / 2, color: Color.shade(0.4))
            context.stroke(circle, radius: side / 2, width: metrics.tv(3), color: Color.white.withAlpha(0.9))
        }
    }

    /// The hover buttons, faded in with the pointer: dark circles that light under it.
    private func drawHoverActions(context: inout DrawContext) {
        let offered = offered
        guard chromeOpacity > 0.01, !offered.isEmpty else { return }
        let palette = Theme.current.palette
        context.faded(chromeOpacity) { faded in
            for zone in [Zone.play, .watched, .menu] {
                let action: CardHoverActions = zone == .play ? .play : zone == .watched ? .watched : .menu
                guard offered.contains(action) else { continue }
                let rect = zoneRect(zone)
                let lit = hoveredZone == zone || pressedZone == zone
                let filled = zone == .watched && item.isWatched
                let fill = lit ? (zone == .play ? palette.accent : Color.white.withAlpha(0.9)) : (filled ? palette.accent : Color.shade(0.62))
                faded.fill(rect, radius: rect.width / 2, color: fill)
                if !filled && !lit { faded.stroke(rect, radius: rect.width / 2, width: 1, color: Color.white.withAlpha(0.35)) }
                let glyph: Symbol = zone == .play ? item.primarySymbol : zone == .watched ? "checkmark" : "ellipsis"
                let inset = rect.width * (zone == .play ? 0.32 : 0.27)
                let nudged = zone == .play && item.primarySymbol == "play.fill"
                let glyphRect = nudged ? rect.insetBy(inset, inset).offsetBy(rect.width * 0.03, 0) : rect.insetBy(inset, inset)
                let glyphColor = lit && zone != .play ? Color(hex: 0x1A1816) : palette.onArt
                faded.symbol(glyph, in: glyphRect, color: glyphColor)
            }
        }
    }

    private func drawArtwork(in art: Rect, radius: Float, context: inout DrawContext) {
        let palette = Theme.current.palette
        let opacity = artwork.texture == nil ? 0 : artwork.opacity
        if opacity < 1, let monogram = item.monogram {
            drawMonogram(monogram, in: art, radius: radius, opacity: 1 - opacity, context: &context)
        } else if opacity < 1 {
            context.fill(art, radius: radius, color: palette.surfaceRaised)
            let glyph = min(art.width, art.height) * 0.22
            let glyphRect = Rect(x: art.midX - glyph / 2, y: art.midY - glyph / 2, width: glyph, height: glyph)
            context.symbol(item.placeholderSymbol, in: glyphRect, color: palette.labelTertiary.multipliedAlpha(1 - opacity))
        }
        if let texture = artwork.texture, opacity > 0 {
            context.image(texture, in: art, radius: radius, opacity: opacity, circle: style.shape == .circle)
        }
    }

    /// A person without a photo (`MonogramView`): their initials on their own gradient, from the top left corner down.
    private func drawMonogram(_ monogram: CardItem.Monogram, in art: Rect, radius: Float, opacity: Float, context: inout DrawContext) {
        context.faded(opacity) { faded in
            faded.gradient(art, axis: .diagonal, stops: [(0, monogram.top), (1, monogram.bottom)], radius: radius)
            let text = monogram.initials.isEmpty ? "?" : monogram.initials
            let layout = TextLayout(text, font: Font(size: (art.height * 0.34).rounded(), weight: .semibold), scale: window?.scale ?? 1)
            faded.text(layout, at: Point(x: (art.midX - layout.size.width / 2).rounded(), y: (art.midY - layout.size.height / 2).rounded()),
                       color: Theme.current.palette.onArt)
        }
    }

    /// A download in flight over the artwork: a scrim so the picture recedes behind it, a ring of how far it has come
    /// about the middle, its phase where the duration badge sits and the speed and time left along the foot. The card's
    /// own badge and artwork line stand aside while it is here.
    private func drawDownload(_ download: CardItem.Download, in art: Rect, radius: Float, context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let palette = Theme.current.palette
        let metrics = Theme.current.metrics
        context.fill(art, radius: radius, color: Color.shade(0.45))
        if download.detail?.isEmpty == false {
            let foot = Rect(x: art.x, y: art.maxY - art.height * 0.36, width: art.width, height: art.height * 0.36)
            context.gradient(foot, vertical: true, stops: [(0, Color.shade(0)), (1, Color.shade(0.55))], radius: radius)
        }
        drawDownloadRing(download, in: art, radius: radius, palette: palette, metrics: metrics, scale: scale, context: &context)
        drawDownloadPhase(download, in: art, palette: palette, metrics: metrics, scale: scale, context: &context)
        drawDownloadDetail(download, in: art, palette: palette, metrics: metrics, scale: scale, context: &context)
    }

    /// The ember ring: a quiet track, the share done in the accent, the percent at its middle or an arrow while the
    /// download reports nothing, and a soft glow behind it that breathes with the work.
    private func drawDownloadRing(_ download: CardItem.Download, in art: Rect, radius: Float, palette: Palette, metrics: Metrics, scale: Float,
                                  context: inout DrawContext) {
        let side = min(max(min(art.width, art.height) * 0.30, metrics.tv(52)), metrics.tv(92))
        guard side > 1 else { return }
        let thickness = max(metrics.tv(4), 1)
        let box = Rect(x: (art.midX - side / 2).rounded(), y: (art.midY - side / 2).rounded(), width: side, height: side)
        let middle = Point(x: side / 2, y: side / 2)
        let ringRadius = (side - thickness) / 2
        let glow = download.fraction == nil || Animation.reduceMotion ? 0.18 : 0.12 + 0.18 * (0.5 - 0.5 * cos(breath * 2 * .pi))
        context.glow(in: art, radius: radius, center: box.center, glowRadius: side * 0.9, color: palette.accent.withAlpha(glow))
        var track = Path()
        track.arc(center: middle, radius: ringRadius, from: -.pi / 2, to: 3 * .pi / 2, clockwise: true)
        track.stroke(width: thickness, coverage: 0.22, round: false)
        context.shape(track, in: box, color: palette.onArt)
        if let fraction = download.fraction {
            let done = Float(min(max(fraction, 0), 1))
            if done > 0 {
                var arc = Path()
                arc.arc(center: middle, radius: ringRadius, from: -.pi / 2, to: -.pi / 2 + 2 * .pi * done, clockwise: true)
                arc.stroke(width: thickness)
                context.shape(arc, in: box, color: palette.accent)
            }
            drawDownloadMeasure(done, in: box, palette: palette, scale: scale, context: &context)
        } else {
            var arc = Path()
            let start = -.pi / 2 + spin.value * 2 * .pi
            arc.arc(center: middle, radius: ringRadius, from: start, to: start + 2 * .pi * 0.72, clockwise: true)
            arc.stroke(width: thickness)
            context.shape(arc, in: box, color: palette.accent)
            drawDownloadArrow(in: box, palette: palette, context: &context)
        }
    }

    /// The share done at the ring's middle, as "42%".
    private func drawDownloadMeasure(_ fraction: Float, in box: Rect, palette: Palette, scale: Float, context: inout DrawContext) {
        let percent = "\(Int((fraction * 100).rounded()))%"
        let font = Font(size: max((box.width * 0.30).rounded(), 1), weight: .semibold)
        let layout = TextLayout(percent, font: font, scale: scale)
        context.text(layout, at: Point(x: (box.midX - layout.size.width / 2).rounded(), y: (box.midY - layout.size.height / 2).rounded()),
                     color: palette.onArt)
    }

    /// The arrow at the ring's middle while a download is between measures.
    private func drawDownloadArrow(in box: Rect, palette: Palette, context: inout DrawContext) {
        let glyph = (box.width * 0.26).rounded()
        context.symbol("arrow.down", in: Rect(x: (box.midX - glyph / 2).rounded(), y: (box.midY - glyph / 2).rounded(), width: glyph, height: glyph),
                       color: palette.onArt)
    }

    /// The phase where a card's duration sits: a dark capsule, the word, and a live accent dot while the file is still
    /// arriving, kept clear of an unwatched dot in the other corner.
    private func drawDownloadPhase(_ download: CardItem.Download, in art: Rect, palette: Palette, metrics: Metrics, scale: Float,
                                   context: inout DrawContext) {
        let font = Theme.current.type.badge
        let inset = metrics.badgeInset
        let dot = download.phase == .downloading
        let mark = dot ? max((font.size * 0.34).rounded(), 4) : 0
        let gap = dot ? metrics.tv(12) : 0
        let chrome = metrics.badgeInsetHorizontal * 2 + mark + gap
        let corner = item.isUnwatched && !item.isWatched && !item.hasProgress ? metrics.dotDiameter + metrics.artCaptionSpacing : 0
        let layout = TextLayout(download.phase.spokenName, font: font, maxWidth: max(art.width - inset * 2 - chrome - corner, 1),
                                scale: scale)
        let size = Size(width: (layout.size.width + chrome).rounded(.up),
                        height: (layout.size.height + metrics.badgeInsetVertical * 2).rounded(.up))
        let capsule = Rect(x: art.x + inset, y: art.y + inset, width: size.width, height: size.height)
        context.fill(capsule, radius: capsule.height / 2, color: Color.shade(0.55))
        var x = capsule.x + metrics.badgeInsetHorizontal
        if dot {
            context.fill(Rect(x: x, y: (capsule.midY - mark / 2).rounded(), width: mark, height: mark), radius: mark / 2, color: palette.accent)
            x += mark + gap
        }
        context.text(layout, at: Point(x: x, y: capsule.y + metrics.badgeInsetVertical), color: palette.onArt)
    }

    /// The speed and time left, on the artwork's foot where the card's own line sits, above the watch-progress bar and
    /// clear of the watched check in the corner.
    private func drawDownloadDetail(_ download: CardItem.Download, in art: Rect, palette: Palette, metrics: Metrics, scale: Float,
                                    context: inout DrawContext) {
        guard let detail = download.detail, !detail.isEmpty else { return }
        let inset = metrics.badgeInset
        let check = item.isWatched && !item.hasProgress ? metrics.checkDiameter + metrics.artCaptionSpacing : 0
        let layout = downloadDetailLayout(detail, maxWidth: art.width - inset * 2 - check, scale: scale)
        context.text(layout, at: Point(x: art.x + inset, y: artworkFooterBottom(in: art) - layout.size.height),
                     color: palette.onArt.multipliedAlpha(0.85))
    }

    /// A download's line at the caption's own recipe, a little smaller where a narrow card could not hold it whole, so the
    /// speed and the time left stay readable rather than cut to an ellipsis.
    private func downloadDetailLayout(_ detail: String, maxWidth: Float, scale: Float) -> TextLayout {
        let font = Theme.current.type.artCaption
        let natural = TextLayout(detail, font: font, maxLines: 1, scale: scale)
        guard natural.size.width > maxWidth else { return natural }
        var fitted = font
        fitted.size = (font.size * max(maxWidth / natural.size.width, 0.85) * 2).rounded() / 2
        return TextLayout(detail, font: fitted, maxWidth: maxWidth, maxLines: 1, scale: scale)
    }

    private func drawDecorations(in art: Rect, radius: Float, context: inout DrawContext) {
        let palette = Theme.current.palette
        let metrics = Theme.current.metrics
        let type = Theme.current.type
        let inset = metrics.badgeInset
        let showsProgress = item.hasProgress
        if style.scrimsArtwork, item.download == nil {
            let scrim = Rect(x: art.x, y: art.maxY - art.height * 0.4, width: art.width, height: art.height * 0.4)
            context.gradient(scrim, vertical: true, stops: [(0, Color.shade(0)), (1, Color.shade(0.6))], radius: radius)
        }
        if showsProgress, let progress = item.progress {
            let thickness = metrics.progressBarThickness
            let bar = Rect(x: art.x + inset, y: art.maxY - inset - thickness, width: art.width - inset * 2, height: thickness)
            ProgressBarStyle.draw(progress: Float(progress), in: bar, onArt: true, context: &context)
        }
        let footerBottom = artworkFooterBottom(in: art)
        if style.scrimsArtwork, item.download == nil, let detail = item.detail, !detail.isEmpty, let scale = window?.scale {
            let layout = TextLayout(detail, font: type.artCaption, maxWidth: art.width - inset * 2, scale: scale)
            context.text(layout, at: Point(x: art.x + inset, y: footerBottom - layout.size.height), color: palette.onArt)
        }
        let hoverCoversCorners = chromeOpacity > 0.5 && !offered.isEmpty
        if item.isUnwatched && !showsProgress && !item.isWatched && !hoverCoversCorners && item.selection == nil {
            let d = metrics.dotDiameter
            let dot = Rect(x: art.maxX - inset - d, y: art.y + inset, width: d, height: d)
            context.fill(dot.insetBy(-1.5, -1.5), radius: d, color: Color.shade(0.5))
            context.fill(dot, radius: d / 2, color: palette.accent)
        }
        if item.isWatched && !showsProgress && !hoverCoversCorners {
            let d = metrics.checkDiameter
            let badge = Rect(x: art.maxX - inset - d, y: art.maxY - inset - d, width: d, height: d)
            context.fill(badge, radius: d / 2, color: Color.shade(0.55))
            let glyph = metrics.symbolBadge
            context.symbol("checkmark", in: Rect(x: badge.midX - glyph / 2, y: badge.midY - glyph / 2, width: glyph, height: glyph), color: palette.onArt)
        }
        if let badge = item.badgeText, !badge.isEmpty, item.download == nil, !hoverCoversCorners, let scale = window?.scale {
            BadgeStyle.draw(badge, at: Point(x: art.x + inset, y: art.y + inset), maxWidth: art.width - inset * 2, scale: scale, context: &context)
        }
        DiscoverCardDecorations.draw(item, in: art, scale: window?.scale ?? 1, context: &context)
    }

    /// Where a card's artwork keeps its last line of text: above the watch-progress bar when it has one, as the
    /// decorations and a download's speed line both place theirs.
    private func artworkFooterBottom(in art: Rect) -> Float {
        let metrics = Theme.current.metrics
        guard item.hasProgress else { return art.maxY - metrics.badgeInset }
        return art.maxY - metrics.badgeInset - metrics.progressBarThickness - metrics.artCaptionSpacing
    }

    private func drawCaption(top: Float, type: TypeScale, palette: Palette, metrics: Metrics, context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let alignment: TextStyle.Alignment = style.centersCaption ? .center : .leading
        let width = frame.width
        var y = top
        func place(_ layout: TextLayout) -> Float {
            style.centersCaption ? ((width - layout.size.width) / 2 * scale).rounded() / scale : 0
        }
        if style.showsEyebrow, let eyebrow = item.eyebrow, !eyebrow.isEmpty {
            let layout = TextLayout(eyebrow.uppercased(), font: style.caption(type.eyebrow), maxWidth: width, alignment: alignment, scale: scale)
            context.text(layout, at: Point(x: place(layout), y: y), color: item.eyebrowColor ?? palette.accentText)
            y += layout.size.height + metrics.captionLabelSpacing
        }
        let title = TextLayout(item.title, font: style.caption(type.cardTitle), maxWidth: width, maxLines: style.titleLines, alignment: alignment, scale: scale)
        context.text(title, at: Point(x: place(title), y: y), color: palette.label)
        if let match = title.showingOnly(utf16: item.titleHighlights.map { (location: $0.lowerBound, length: $0.count) }) {
            context.text(match, at: Point(x: place(title), y: y), color: palette.accentText)
        }
        y += title.size.height + metrics.captionLabelSpacing
        if let subtitle = item.subtitle, !subtitle.isEmpty {
            let layout = TextLayout(subtitle, font: style.caption(type.cardSubtitle), maxWidth: width, alignment: alignment, scale: scale)
            context.text(layout, at: Point(x: place(layout), y: y), color: palette.labelSecondary)
        }
    }

    public override func sizeThatFits(_ size: Size) -> Size { style.itemSize }
}

/// The ember progress bar (`ProgressBar`): a dark track over artwork or the raised surface on cards and rows.
@MainActor
public enum ProgressBarStyle {
    public static func draw(progress: Float, in rect: Rect, onArt: Bool, context: inout DrawContext) {
        let palette = Theme.current.palette
        let radius = rect.height / 2
        context.fill(rect, radius: radius, color: onArt ? Color.shade(0.5) : palette.surfaceHigh)
        let clamped = min(max(progress, 0), 1)
        guard clamped > 0 else { return }
        context.fill(Rect(x: rect.x, y: rect.y, width: max(rect.width * clamped, rect.height), height: rect.height), radius: radius, color: palette.accent)
    }
}

/// A short caption on a dark capsule for the corner of artwork (NEW, 4K, a runtime), coloured for what it says.
@MainActor
public enum BadgeStyle {
    @discardableResult
    public static func draw(_ text: String, at origin: Point, maxWidth: Float, scale: Float, tone: DiscoverCardTone? = nil,
                            context: inout DrawContext) -> Size {
        let metrics = Theme.current.metrics
        let layout = TextLayout(text, font: Theme.current.type.badge, maxWidth: maxWidth - metrics.badgeInsetHorizontal * 2, scale: scale)
        let size = Size(width: layout.size.width + metrics.badgeInsetHorizontal * 2, height: layout.size.height + metrics.badgeInsetVertical * 2)
        context.fill(Rect(origin: origin, size: size), radius: size.height / 2, color: fill(tone))
        context.text(layout, at: Point(x: origin.x + metrics.badgeInsetHorizontal, y: origin.y + metrics.badgeInsetVertical), color: Theme.current.palette.onArt)
        return size
    }

    /// The capsule's colour: gold for a title the server plays, green for one it has in part, purple for one on its way,
    /// and the neutral dark the badge has always been for a refusal.
    @MainActor
    private static func fill(_ tone: DiscoverCardTone?) -> Color {
        switch tone {
        case .some(.onServer), .some(.available): return Brand.plex
        case .some(.partial): return Theme.current.palette.statusOK
        case .some(.incoming): return Brand.trakt
        case .some(.neutral), .none: return Color.shade(0.6)
        }
    }
}
