import CrucibleCore
import CrucibleDesign
import UIKit

/// What lies behind Home: the focused title's own light over the whole screen, and its picture whole at the top, reaching
/// from the trailing edge until it dissolves under the words. `show` waits out quick moves between cards; scrolling takes
/// the picture away as the shelves come over it and leaves the light. On a light page the stage stays a dark one with an
/// edge at its foot, since logos and pictures are made for the dark, and leaves with the rows.
final class TVStageBackdrop: UIView {
    struct Subject: Equatable {
        let path: String?
        let light: TitleLight?
    }

    /// How far down the page has scrolled.
    var scrolled: CGFloat = 0 {
        didSet { moveStage() }
    }

    /// Whether a hero stands on the stage. A page that is empty, loading or failed has none, and only the light behind it.
    var hasHero = false {
        didSet { stage.isHidden = !hasHero }
    }

    /// Where the hero ends, which is all a light page gives the stage.
    var heroFoot: CGFloat = TVMetrics.Hero.height {
        didSet {
            guard heroFoot != oldValue else { return }
            setNeedsLayout()
            redraw()
        }
    }

    private let wash = TitleLightView()
    private let ground = TitleLightView(alwaysDark: true)
    private let stage = UIView()
    private var pictures: [UIImageView] = []
    private var pendingTask: Task<Void, Never>?
    private var requested: Subject?
    private var shown: (subject: Subject, room: CGSize)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        clipsToBounds = true
        stage.isHidden = true
        stage.clipsToBounds = true
        stage.layer.cornerCurve = .continuous
        stage.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        [wash, stage].forEach(addSubview)
        stage.addSubview(ground)
        fitAppearance()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: TVStageBackdrop, _: UITraitCollection) in
            view.fitAppearance()
            view.redraw()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { pendingTask?.cancel() }

    private var isLight: Bool { traitCollection.userInterfaceStyle == .light }

    private func fitAppearance() {
        ground.isHidden = !isLight
        stage.layer.cornerRadius = isLight ? TVMetrics.Stage.cornerRadius : 0
        setNeedsLayout()
        moveStage()
    }

    private func moveStage() {
        stage.alpha = isLight ? 1 : 1 - max(0, min(1, scrolled / TVHomeMetrics.backdropDimmingDistance))
        stage.transform = isLight ? CGAffineTransform(translationX: 0, y: -scrolled) : .identity
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        wash.frame = bounds
        let size = CGSize(width: bounds.width, height: isLight ? heroFoot : bounds.height)
        stage.bounds = CGRect(origin: .zero, size: size)
        stage.center = CGPoint(x: size.width / 2, y: size.height / 2)
        ground.frame = stage.bounds
        pictures.forEach { $0.frame = pictureFrame }
    }

    private var room: CGSize {
        let size = TVMetrics.Stage.pictureSize
        return isLight ? CGSize(width: size.width, height: min(size.height, heroFoot)) : size
    }

    private var pictureFrame: CGRect {
        CGRect(origin: CGPoint(x: bounds.width - room.width, y: 0), size: room)
    }

    /// Turns to `subject` after `TVMetrics.Duration.backdropDebounce` of stillness; the first picture of a screen does not
    /// wait. A picture that failed to load is tried again the next time it is asked for.
    func show(_ subject: Subject?) {
        guard subject != requested else { return }
        let isFirst = shown == nil
        requested = subject
        pendingTask?.cancel()
        pendingTask = Task { [weak self] in
            if !isFirst { try? await Task.sleep(for: .seconds(TVMetrics.Duration.backdropDebounce)) }
            guard !Task.isCancelled, let self else { return }
            await load(subject)
        }
    }

    private func redraw() {
        guard let shown, shown.room != room else { return }
        pendingTask?.cancel()
        pendingTask = Task { [weak self] in await self?.load(shown.subject) }
    }

    private func load(_ subject: Subject?) async {
        guard let subject, let path = subject.path else {
            shown = nil
            light(with: subject?.light)
            turn(to: nil)
            return
        }
        let room = room
        guard shown?.subject != subject || shown?.room != room else { return }
        guard let source = await TVImagePipeline.load(path: path, pointWidth: room.width, scale: max(traitCollection.displayScale, 1), kind: .backdrop) else {
            if !Task.isCancelled, requested == subject { requested = nil }
            return
        }
        let drawn = await StagePicture.draw(source, look: Self.look(in: room))
        guard !Task.isCancelled, requested == subject else { return }
        shown = (subject, room)
        light(with: subject.light ?? drawn.light)
        turn(to: drawn.image)
    }

    private var fade: TimeInterval { UIAccessibility.isReduceMotionEnabled ? 0 : TVMetrics.Duration.stageFade }

    private func light(with light: TitleLight?) {
        wash.show(light, duration: fade)
        ground.show(light, duration: fade)
    }

    private static func look(in room: CGSize) -> StagePicture.Look {
        var look = StagePicture.Look(size: room, scale: 1, bottomFade: room.height < TVMetrics.Stage.pictureSize.height ? 0.6 : 0.44)
        look.leadingFade = 0.5
        look.leadingShade = 0.55
        look.topShade = 0.45
        look.topShadeHeight = 170
        return look
    }

    /// The new picture fades in as the old one fades out: both have clear edges, so the old one would show through.
    private func turn(to image: UIImage?) {
        let outgoing = pictures
        pictures = image.map { image in
            let picture = UIImageView(image: image)
            picture.frame = pictureFrame
            stage.addSubview(picture)
            return [picture]
        } ?? []
        let incoming = pictures.first
        guard fade > 0 else { return outgoing.forEach { $0.removeFromSuperview() } }
        incoming?.alpha = 0
        UIView.animate(withDuration: fade, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
            incoming?.alpha = 1
            outgoing.forEach { $0.alpha = 0 }
        } completion: { _ in
            outgoing.forEach { $0.removeFromSuperview() }
        }
    }
}
