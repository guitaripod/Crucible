import CrucibleCore
import CrucibleDesign
import UIKit

/// What lies behind Home: the light of the title on the stage over the whole page, and that title's picture at its top, under
/// the bars. Under a finger one picture fades into that light before the next comes out of it, each drifting at its own speed,
/// so no two are ever seen through each other, and the picture falls behind as the rows scroll over it.
final class HomeStageBackdrop: UIView {
    struct Page: Equatable {
        let id: String
        let picturePath: String?
        let light: TitleLight?
    }

    private let wash = TitleLightView()
    /// On a light page the stage stays a dark one, with an edge of its own at its foot, since logos are drawn for the dark.
    private let ground = TitleLightView(alwaysDark: true)
    private let stage = UIView()
    private var pages: [Page] = []
    private var pictures: [String: UIImageView] = [:]
    private var loads: [String: Task<Void, Never>] = [:]
    private var lights: [String: TitleLight] = [:]
    private var geometry: HomeStageGeometry?
    private var position: CGFloat = 0
    private var scrolled: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        clipsToBounds = true
        stage.clipsToBounds = true
        stage.layer.cornerCurve = .continuous
        stage.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        stage.layer.anchorPoint = CGPoint(x: 0.5, y: 0)
        [wash, stage].forEach(addSubview)
        stage.addSubview(ground)
        fitAppearance()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: HomeStageBackdrop, _: UITraitCollection) in view.fitAppearance() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { loads.values.forEach { $0.cancel() } }

    private var isLight: Bool { traitCollection.userInterfaceStyle == .light }

    private func fitAppearance() {
        ground.isHidden = !isLight
        stage.layer.cornerRadius = isLight ? Theme.Radius.hero : 0
        place()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        wash.frame = bounds
        place()
    }

    func show(_ pages: [Page], geometry: HomeStageGeometry) {
        let resized = geometry != self.geometry
        guard resized || pages != self.pages else { return }
        self.geometry = geometry
        let kept = Set(pages.filter { page in !resized && self.pages.contains(page) }.map(\.id))
        for (id, view) in pictures where !kept.contains(id) {
            view.removeFromSuperview()
            pictures[id] = nil
        }
        for (id, load) in loads where !kept.contains(id) {
            load.cancel()
            loads[id] = nil
        }
        self.pages = pages
        place()
    }

    /// Where the stage is between its pages: 1.5 is halfway from the second to the third.
    func turn(to position: CGFloat) {
        self.position = position
        place()
    }

    func scroll(to offset: CGFloat) {
        scrolled = offset
        moveStage()
    }

    private func place() {
        guard let geometry else { return }
        let size = CGSize(width: bounds.width, height: geometry.height)
        stage.bounds = CGRect(origin: .zero, size: size)
        ground.frame = stage.bounds
        moveStage()
        let last = max(pages.count - 1, 0)
        let held = min(max(position, 0), CGFloat(last))
        let first = Int(held.rounded(.down))
        let next = min(first + 1, last)
        let amount = held - CGFloat(first)
        for (index, page) in pages.enumerated() {
            if abs(CGFloat(index) - held) < 1.5 { load(page) }
            guard let picture = pictures[page.id] else { continue }
            let distance = CGFloat(index) - held
            stand(picture, at: distance, in: geometry.pictureLook.size)
            picture.isHidden = abs(distance) >= 0.5
            picture.alpha = max(0, 1 - 4 * distance * distance)
        }
        let near = pages.isEmpty ? nil : light(of: pages[first])
        let far = pages.isEmpty ? nil : light(of: pages[next])
        wash.mix(near, far, amount)
        ground.mix(near, far, amount)
    }

    /// Moves a picture that is `distance` pages from the middle a little to its side, grown from its foot by just enough
    /// that its own edge never comes into the window and its foot still dissolves inside the stage.
    private func stand(_ picture: UIImageView, at distance: CGFloat, in room: CGSize) {
        let drift = UIAccessibility.isReduceMotionEnabled ? 0 : distance * 0.16
        let growth = 1 + abs(drift) * 2
        picture.bounds = CGRect(origin: .zero, size: room)
        picture.transform = CGAffineTransform(scaleX: growth, y: growth)
        picture.center = CGPoint(x: room.width * (0.5 + drift), y: room.height * (1 - growth / 2))
    }

    private func light(of page: Page) -> TitleLight? { page.light ?? lights[page.id] }

    /// Pulled down, the picture grows from the top edge; scrolled up, it falls behind the rows and fades. A light page's
    /// stage has an edge, so it moves with the rows.
    private func moveStage() {
        guard let geometry else { return }
        var transform = CGAffineTransform.identity
        var alpha: CGFloat = 1
        if scrolled < 0 {
            let growth = 1 - scrolled / max(geometry.height, 1)
            transform = CGAffineTransform(scaleX: growth, y: growth)
        } else if isLight || UIAccessibility.isReduceMotionEnabled {
            transform = CGAffineTransform(translationX: 0, y: -scrolled)
        } else {
            transform = CGAffineTransform(translationX: 0, y: -scrolled * 0.72)
            alpha = max(0, 1 - scrolled / (geometry.height * 0.9))
        }
        stage.transform = transform
        stage.alpha = alpha
        stage.isHidden = alpha == 0 || scrolled > geometry.height
        stage.center = CGPoint(x: bounds.midX, y: 0)
    }

    /// A load that was cancelled leaves `loads` alone: the entry under its page is by then the load that replaced it, and
    /// clearing that one would let a second picture of the same page onto the stage, where nothing would ever take it away.
    private func load(_ page: Page) {
        guard let geometry, let path = page.picturePath, pictures[page.id] == nil, loads[page.id] == nil else { return }
        loads[page.id] = Task { [weak self] in
            let source = await ImageLoader.shared.loadBackdrop(path: path, width: geometry.pixelWidth)
            guard !Task.isCancelled else { return }
            guard let source else {
                self?.loads[page.id] = nil
                return
            }
            let drawn = await StagePicture.draw(source, look: geometry.pictureLook)
            guard !Task.isCancelled, let self else { return }
            loads[page.id] = nil
            show(drawn, for: page)
        }
    }

    private func show(_ drawn: StagePicture, for page: Page) {
        guard pages.contains(page) else { return }
        let picture = UIImageView(image: drawn.image)
        stage.addSubview(picture)
        pictures[page.id] = picture
        if page.light == nil { lights[page.id] = drawn.light }
        place()
        guard !picture.isHidden, !UIAccessibility.isReduceMotionEnabled else { return }
        let alpha = picture.alpha
        picture.alpha = 0
        UIView.animate(withDuration: 0.4, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) { picture.alpha = alpha }
    }
}
