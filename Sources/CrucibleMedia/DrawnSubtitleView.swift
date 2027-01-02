#if canImport(UIKit)
import AVKit
import CrucibleCore
import MediaAccessibility
import UIKit

/// Draws the subtitles this device reads out of a file itself over the film: pictures where the disc put them, and text in the look the
/// viewer gave captions in the system's settings, at the size chosen in Crucible's. It covers the whole player and takes no touches.
@MainActor
package final class DrawnSubtitleView: UIView {
    /// Where the film's picture is in this view right now.
    private let picture: (UIView) -> CGRect
    private var shown: [DrawnSubtitle] = []
    private var drawnIn = CGRect.null
    /// The part of the film's picture that is on the screen, all of it unless it was made to fill the screen.
    private var visible: CGRect { drawnIn.intersection(bounds) }
    /// Where a disc's subtitles are laid out: on the film as it fits the screen, so they keep their size and their place when it is made
    /// to fill it, and none is cut off at the sides.
    private var stage: CGRect { bounds.insetBy(dx: -1, dy: -1).contains(drawnIn) ? drawnIn : AVMakeRect(aspectRatio: drawnIn.size, insideRect: bounds) }
    private var look = CaptionLook.current
    nonisolated(unsafe) private var observers: [any NSObjectProtocol] = []

    /// Lays a view over the film in the system player, under its controls and under everything the app shows over the film.
    package static func install(in player: AVPlayerViewController) -> DrawnSubtitleView? {
        player.loadViewIfNeeded()
        guard let host = player.contentOverlayView else { return nil }
        let view = DrawnSubtitleView { [weak player] view in player.map { picture(of: $0, in: view) } ?? .zero }
        view.frame = host.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.insertSubview(view, at: 0)
        return view
    }

    /// Where `player` shows the film in `view`, with what of it lies past the edges. An Apple TV does not say, and fits every picture into
    /// the screen.
    private static func picture(of player: AVPlayerViewController, in view: UIView) -> CGRect {
        #if os(tvOS)
        guard let size = player.player?.currentItem?.presentationSize, size.width > 0, size.height > 0 else { return .zero }
        return AVMakeRect(aspectRatio: size, insideRect: view.bounds)
        #else
        return DiscCanvas.whole(player.player?.currentItem?.presentationSize ?? .zero, showing: view.convert(player.videoBounds, from: player.view))
        #endif
    }

    private init(picture: @escaping (UIView) -> CGRect) {
        self.picture = picture
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        accessibilityIdentifier = "player.subtitles"
        observers = [Notification.Name(kMACaptionAppearanceSettingsChangedNotification as String), UserDefaults.didChangeNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.lookChanged() }
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    /// Draws `subtitles` and nothing else. Asked again with the same ones it only follows the picture, which may have moved.
    package func draw(_ subtitles: [DrawnSubtitle]) {
        guard subtitles != shown else { return follow() }
        shown = subtitles
        redraw()
    }

    /// The system player may give the picture its new place only after this layout, so it is looked at once more.
    package override func layoutSubviews() {
        super.layoutSubviews()
        follow()
        DispatchQueue.main.async { [weak self] in self?.follow() }
    }

    private func follow() {
        guard !shown.isEmpty, picture(self) != drawnIn else { return }
        redraw()
    }

    private func lookChanged() {
        let new = CaptionLook.current
        guard new != look else { return }
        look = new
        redraw()
    }

    private func redraw() {
        subviews.forEach { $0.removeFromSuperview() }
        drawnIn = picture(self)
        accessibilityLabel = shown.compactMap(\.words).joined(separator: "\n")
        guard drawnIn.width > 0, drawnIn.height > 0 else { return }
        var stacks: [Int: CGFloat] = [:]
        for subtitle in shown {
            switch subtitle.body {
            case .picture(let image, let place): put(image, at: place)
            case .text(let runs, let corner, let anchor?): put(runs, standing: corner, at: anchor)
            case .text(let runs, let corner, nil): stacks[corner, default: 0] += put(runs, in: corner, after: stacks[corner] ?? 0)
            }
        }
    }

    /// Puts a picture where the disc had it, which may be in the black bar under the film. A phone has the deck there, or no bar at all, so
    /// on one it stays within the film.
    private func put(_ image: CGImage, at place: CGRect) {
        let view = UIImageView(image: UIImage(cgImage: image))
        view.contentMode = .scaleToFill
        let stage = stage
        let frame = CGRect(x: stage.minX + place.minX * stage.width, y: stage.minY + place.minY * stage.height,
                           width: place.width * stage.width, height: place.height * stage.height)
        view.frame = DiscCanvas.kept(frame, in: traitCollection.userInterfaceIdiom == .phone ? visible : bounds)
        addSubview(view)
    }

    /// Puts one line or block of text in its corner, past the ones already there, and returns how much height it took.
    private func put(_ runs: [DrawnSubtitle.Run], in corner: Int, after taken: CGFloat) -> CGFloat {
        let room = visible
        let block = CaptionBlock(text: look.text(runs, picture: room.size, alignment: Self.alignment(corner)), look: look)
        let margin = CGSize(width: room.width * 0.05, height: room.height * 0.05)
        let size = block.fitting(width: room.width - 2 * margin.width)
        let x: CGFloat = switch Self.alignment(corner) {
        case .left: room.minX + margin.width
        case .right: room.maxX - margin.width - size.width
        default: room.midX - size.width / 2
        }
        let y: CGFloat = switch corner {
        case 7...9: room.minY + margin.height + taken
        case 4...6: room.midY - size.height / 2 + taken
        default: room.maxY - margin.height - size.height - taken
        }
        block.frame = CGRect(origin: CGPoint(x: x, y: y), size: size).integral
        addSubview(block)
        return size.height + 2
    }

    /// Puts text where the subtitle itself says, such as beside a sign in the picture.
    private func put(_ runs: [DrawnSubtitle.Run], standing corner: Int, at anchor: CGPoint) {
        let block = CaptionBlock(text: look.text(runs, picture: visible.size, alignment: Self.alignment(corner)), look: look)
        let size = block.fitting(width: visible.width)
        let point = CGPoint(x: drawnIn.minX + anchor.x * drawnIn.width, y: drawnIn.minY + anchor.y * drawnIn.height)
        let x: CGFloat = switch Self.alignment(corner) {
        case .left: point.x
        case .right: point.x - size.width
        default: point.x - size.width / 2
        }
        let y: CGFloat = switch corner {
        case 7...9: point.y
        case 4...6: point.y - size.height / 2
        default: point.y - size.height
        }
        block.frame = DiscCanvas.kept(CGRect(origin: CGPoint(x: x, y: y), size: size), in: visible).integral
        addSubview(block)
    }

    private static func alignment(_ corner: Int) -> NSTextAlignment {
        switch corner % 3 {
        case 1: .left
        case 0: .right
        default: .center
        }
    }
}

private extension DrawnSubtitle {
    var words: String? {
        guard case .text(let runs, _, _) = body else { return nil }
        return runs.map(\.text).joined()
    }
}

/// A block of caption text on the ground the viewer's look gives it.
private final class CaptionBlock: UIView {
    private let label = UILabel()
    private let inset: CGSize

    init(text: NSAttributedString, look: CaptionLook) {
        let size = (text.length > 0 ? text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont : nil)?.pointSize ?? 16
        inset = CGSize(width: size * 0.37, height: size * 0.07)
        super.init(frame: .zero)
        backgroundColor = look.ground
        layer.cornerRadius = look.cornerRadius > 0 ? look.cornerRadius : size * 0.28
        layer.cornerCurve = .continuous
        label.numberOfLines = 0
        label.attributedText = text
        addSubview(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func fitting(width: CGFloat) -> CGSize {
        let text = label.sizeThatFits(CGSize(width: width - 2 * inset.width, height: .greatestFiniteMagnitude))
        return CGSize(width: ceil(text.width) + 2 * inset.width, height: ceil(text.height) + 2 * inset.height)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = bounds.insetBy(dx: inset.width, dy: inset.height)
    }
}

/// How the viewer wants captions to look: the system's own caption style, and the size chosen in Crucible on top of the system's. What the
/// viewer never changed looks as it does in the system player, which draws more than the system's settings then say.
private struct CaptionLook: Equatable {
    /// The system player's captions are this much of the height of a 16:9 picture, and a wider film's are no smaller here.
    private static let share = 0.046
    private static let untouchedGround = UIColor.black.withAlphaComponent(0.6)
    private static let smallest: CGFloat = 13

    let font: UIFontDescriptor
    let scale: Double
    let colour: UIColor
    /// Whether a subtitle that brings a colour of its own keeps it.
    let letsOwnColourBe: Bool
    let ground: UIColor
    let cornerRadius: CGFloat
    let edge: MACaptionAppearanceTextEdgeStyle

    @MainActor
    static var current: CaptionLook {
        let domain = MACaptionAppearanceDomain.user
        var behaviour = MACaptionAppearanceBehavior.useValue
        let colour = UIColor(cgColor: MACaptionAppearanceCopyForegroundColor(domain, &behaviour).takeRetainedValue())
        return CaptionLook(
            font: MACaptionAppearanceCopyFontDescriptorForStyle(domain, nil, .default).takeRetainedValue() as UIFontDescriptor,
            scale: MACaptionAppearanceGetRelativeCharacterSize(domain, nil) * Double(Preferences.subtitleSize.rawValue) / 100,
            colour: colour.withAlphaComponent(MACaptionAppearanceGetForegroundOpacity(domain, nil)),
            letsOwnColourBe: behaviour == .useContentIfAvailable,
            ground: hasItsOwnGround ? ground(.user) : untouchedGround,
            cornerRadius: MACaptionAppearanceGetWindowRoundedCornerRadius(domain, nil),
            edge: MACaptionAppearanceGetTextEdgeStyle(domain, nil)
        )
    }

    private static func ground(_ domain: MACaptionAppearanceDomain) -> UIColor {
        UIColor(cgColor: MACaptionAppearanceCopyBackgroundColor(domain, nil).takeRetainedValue())
            .withAlphaComponent(MACaptionAppearanceGetBackgroundOpacity(domain, nil))
    }

    /// Whether the viewer chose what is behind the text, or an edge around it instead.
    private static var hasItsOwnGround: Bool {
        ground(.user) != ground(.default) || MACaptionAppearanceGetTextEdgeStyle(.user, nil) != MACaptionAppearanceGetTextEdgeStyle(.default, nil)
    }

    func text(_ runs: [DrawnSubtitle.Run], picture: CGSize, alignment: NSTextAlignment) -> NSAttributedString {
        let size = max(Self.smallest, max(picture.height, picture.width * 9 / 16) * Self.share * scale)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        let text = NSMutableAttributedString()
        for run in runs {
            text.append(NSAttributedString(string: run.text, attributes: attributes(of: run, size: size, paragraph: paragraph)))
        }
        return text
    }

    private func attributes(of run: DrawnSubtitle.Run, size: CGFloat, paragraph: NSParagraphStyle) -> [NSAttributedString.Key: Any] {
        var traits = font.symbolicTraits
        if run.isBold { traits.insert(.traitBold) }
        if run.isItalic { traits.insert(.traitItalic) }
        let face = UIFont(descriptor: font.withSymbolicTraits(traits) ?? font, size: size)
        var attributes: [NSAttributedString.Key: Any] = [.font: face, .foregroundColor: ink(of: run), .paragraphStyle: paragraph]
        if run.isUnderlined { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        switch edge {
        case .uniform:
            attributes[.strokeColor] = UIColor.black
            attributes[.strokeWidth] = -4
        case .dropShadow, .raised, .depressed:
            attributes[.shadow] = shadow(size: size)
        default:
            break
        }
        return attributes
    }

    private func ink(of run: DrawnSubtitle.Run) -> UIColor {
        guard letsOwnColourBe, let own = run.colour else { return colour }
        return UIColor(red: own.x, green: own.y, blue: own.z, alpha: colour.cgColor.alpha)
    }

    private func shadow(size: CGFloat) -> NSShadow {
        let shadow = NSShadow()
        shadow.shadowColor = UIColor.black.withAlphaComponent(0.9)
        let reach = max(1, size * 0.06)
        shadow.shadowOffset = switch edge {
        case .depressed: CGSize(width: -reach / 2, height: -reach / 2)
        case .raised: CGSize(width: reach / 2, height: reach / 2)
        default: CGSize(width: reach, height: reach)
        }
        shadow.shadowBlurRadius = edge == .dropShadow ? reach * 1.5 : 0
        return shadow
    }
}
#endif
