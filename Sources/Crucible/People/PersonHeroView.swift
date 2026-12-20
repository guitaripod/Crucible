import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// The top of a person's page: their face at full size over a blurred wash of their second portrait, the name in big type,
/// the amber department line, the life line and their own pages. On a phone the portrait fills the width at 4:5 and the
/// words sit on its fade into the canvas; on a wider screen the portrait is a tall column beside them.
struct PersonHeroConfiguration: UIContentConfiguration {
    var name = ""
    var eyebrow: String?
    var lifeLine: String?
    var portraitPath: String?
    var coverPath: String?
    var links: [PlexPersonLink] = []
    var accessibilityLabel = ""
    var isWide = false
    var onPortrait: (() -> Void)?
    var onLink: ((PlexPersonLink) -> Void)?

    func makeContentView() -> UIView & UIContentView {
        PersonHeroContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> PersonHeroConfiguration {
        self
    }

    /// The hero's height for a page `width` wide: the portrait's 4:5 on a phone, capped so the name lands above the fold.
    @MainActor
    static func height(width: CGFloat, screenHeight: CGFloat, isWide: Bool) -> CGFloat {
        guard isWide else { return min(width * 1.25, screenHeight * 0.78) }
        return min(max(screenHeight * 0.62, 460), 640)
    }
}

final class PersonHeroContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply(old: oldValue as? PersonHeroConfiguration) }
    }

    private let coverView = UIImageView()
    private let coverBlur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterialDark))
    private let portraitFrame = UIView()
    private let portraitView = UIImageView()
    private let monogram = UILabel()
    private let topScrim = CAGradientLayer()
    private let bottomFade = CAGradientLayer()
    private let eyebrowLabel = UILabel()
    private let nameLabel = UILabel()
    private let lifeLabel = UILabel()
    private let linksRow = UIStackView()
    private let textStack = UIStackView()
    private let portraitButton = UIButton(configuration: .plain())
    private var layoutConstraints: [NSLayoutConstraint] = []
    private var portraitTask: Task<Void, Never>?
    private var coverTask: Task<Void, Never>?
    private var shownPortrait: String? = "__unset__"
    private var shownCover: String? = "__unset__"
    private var scrollOffset: CGFloat = 0

    init(configuration: PersonHeroConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        clipsToBounds = true
        setupViews()
        apply(old: nil)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: PersonHeroContentView, _: UITraitCollection) in
            view.updateFadeColors()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        portraitTask?.cancel()
        coverTask?.cancel()
    }

    private var config: PersonHeroConfiguration { configuration as? PersonHeroConfiguration ?? PersonHeroConfiguration() }

    private func setupViews() {
        backgroundColor = Theme.Color.surfaceRaised
        coverView.contentMode = .scaleAspectFill
        coverView.clipsToBounds = true
        portraitView.contentMode = .scaleAspectFill
        portraitView.clipsToBounds = true
        portraitView.alpha = 0
        portraitFrame.clipsToBounds = true
        portraitFrame.layer.cornerCurve = .continuous
        portraitFrame.backgroundColor = .clear

        monogram.font = Theme.Font.scaled(.largeTitle, 64, .heavy, maximum: 80)
        monogram.textColor = Theme.Color.onArt.withAlphaComponent(0.5)
        monogram.textAlignment = .center

        topScrim.colors = [UIColor.black.withAlphaComponent(0.45).cgColor, UIColor.black.withAlphaComponent(0).cgColor]
        updateFadeColors()

        eyebrowLabel.font = Theme.Font.footnoteSemibold
        eyebrowLabel.textColor = Theme.Color.accentText
        eyebrowLabel.adjustsFontForContentSizeCategory = true
        eyebrowLabel.numberOfLines = 2

        nameLabel.textColor = Theme.Color.label
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.numberOfLines = 3
        nameLabel.lineBreakMode = .byWordWrapping

        lifeLabel.font = Theme.Font.subheadline
        lifeLabel.textColor = Theme.Color.labelSecondary
        lifeLabel.adjustsFontForContentSizeCategory = true
        lifeLabel.numberOfLines = 2

        linksRow.axis = .horizontal
        linksRow.spacing = Theme.Space.xs
        linksRow.alignment = .center

        textStack.axis = .vertical
        textStack.alignment = .leading
        textStack.spacing = Theme.Space.xxs
        [eyebrowLabel, nameLabel, lifeLabel, linksRow].forEach(textStack.addArrangedSubview)
        textStack.setCustomSpacing(Theme.Space.s, after: lifeLabel)
        textStack.isAccessibilityElement = false

        portraitButton.accessibilityHint = PersonCopy.openPortrait
        portraitButton.addAction(UIAction { [weak self] _ in self?.config.onPortrait?() }, for: .touchUpInside)

        addSubview(coverView)
        coverView.addSubview(coverBlur)
        addSubview(portraitFrame)
        portraitFrame.addSubview(monogram)
        portraitFrame.addSubview(portraitView)
        layer.addSublayer(bottomFade)
        layer.addSublayer(topScrim)
        addSubview(portraitButton)
        addSubview(textStack)
        [coverView, coverBlur, portraitFrame, portraitView, monogram, textStack, portraitButton].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            coverView.topAnchor.constraint(equalTo: topAnchor),
            coverView.leadingAnchor.constraint(equalTo: leadingAnchor),
            coverView.trailingAnchor.constraint(equalTo: trailingAnchor),
            coverView.bottomAnchor.constraint(equalTo: bottomAnchor),
            coverBlur.topAnchor.constraint(equalTo: coverView.topAnchor),
            coverBlur.leadingAnchor.constraint(equalTo: coverView.leadingAnchor),
            coverBlur.trailingAnchor.constraint(equalTo: coverView.trailingAnchor),
            coverBlur.bottomAnchor.constraint(equalTo: coverView.bottomAnchor),
            portraitView.topAnchor.constraint(equalTo: portraitFrame.topAnchor),
            portraitView.leadingAnchor.constraint(equalTo: portraitFrame.leadingAnchor),
            portraitView.trailingAnchor.constraint(equalTo: portraitFrame.trailingAnchor),
            portraitView.bottomAnchor.constraint(equalTo: portraitFrame.bottomAnchor),
            monogram.centerXAnchor.constraint(equalTo: portraitFrame.centerXAnchor),
            monogram.centerYAnchor.constraint(equalTo: portraitFrame.centerYAnchor),
            portraitButton.topAnchor.constraint(equalTo: portraitFrame.topAnchor),
            portraitButton.leadingAnchor.constraint(equalTo: portraitFrame.leadingAnchor),
            portraitButton.trailingAnchor.constraint(equalTo: portraitFrame.trailingAnchor),
            portraitButton.bottomAnchor.constraint(equalTo: portraitFrame.bottomAnchor),
        ])
    }

    /// Lays the hero out for its room: the portrait as the whole frame on a phone, a rounded column on a wide screen.
    private func layoutForRoom(isWide: Bool) {
        NSLayoutConstraint.deactivate(layoutConstraints)
        let gutter: CGFloat = isWide ? 32 : Theme.Space.m
        if isWide {
            portraitFrame.layer.cornerRadius = Theme.Radius.l
            portraitFrame.layer.borderWidth = 1
            portraitFrame.layer.borderColor = Theme.Color.artHairline.cgColor
            nameLabel.font = Theme.Font.scaled(.largeTitle, 58, .heavy, maximum: 76)
            layoutConstraints = [
                portraitFrame.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: gutter),
                portraitFrame.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Space.l),
                portraitFrame.topAnchor.constraint(greaterThanOrEqualTo: safeAreaLayoutGuide.topAnchor, constant: 56),
                portraitFrame.heightAnchor.constraint(equalTo: heightAnchor, multiplier: 0.78),
                portraitFrame.widthAnchor.constraint(equalTo: portraitFrame.heightAnchor, multiplier: 0.75),
                textStack.leadingAnchor.constraint(equalTo: portraitFrame.trailingAnchor, constant: 36),
                textStack.trailingAnchor.constraint(lessThanOrEqualTo: safeAreaLayoutGuide.trailingAnchor, constant: -gutter),
                textStack.bottomAnchor.constraint(equalTo: portraitFrame.bottomAnchor, constant: -Theme.Space.s),
                textStack.widthAnchor.constraint(lessThanOrEqualToConstant: 620),
            ]
        } else {
            portraitFrame.layer.cornerRadius = 0
            portraitFrame.layer.borderWidth = 0
            nameLabel.font = Theme.Font.scaled(.largeTitle, 38, .heavy, maximum: 54)
            layoutConstraints = [
                portraitFrame.topAnchor.constraint(equalTo: topAnchor),
                portraitFrame.leadingAnchor.constraint(equalTo: leadingAnchor),
                portraitFrame.trailingAnchor.constraint(equalTo: trailingAnchor),
                portraitFrame.bottomAnchor.constraint(equalTo: bottomAnchor),
                textStack.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: gutter),
                textStack.trailingAnchor.constraint(lessThanOrEqualTo: safeAreaLayoutGuide.trailingAnchor, constant: -gutter),
                textStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Space.s),
            ]
        }
        NSLayoutConstraint.activate(layoutConstraints)
        bottomFade.removeFromSuperlayer()
        if isWide {
            layer.insertSublayer(bottomFade, below: portraitFrame.layer)
        } else {
            layer.insertSublayer(bottomFade, above: portraitFrame.layer)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        topScrim.frame = CGRect(x: 0, y: 0, width: bounds.width, height: min(140, bounds.height * 0.3))
        let fadeHeight = config.isWide ? bounds.height * 0.35 : bounds.height * 0.55
        bottomFade.frame = CGRect(x: 0, y: bounds.height - fadeHeight, width: bounds.width, height: fadeHeight)
        CATransaction.commit()
        applyScroll()
    }

    /// How far the page has scrolled past rest: the portrait drifts at half the speed, and stretches on a pull past the top.
    func setScrollOffset(_ offset: CGFloat) {
        scrollOffset = offset
        applyScroll()
    }

    private func applyScroll() {
        guard !UIAccessibility.isReduceMotionEnabled, bounds.height > 0 else {
            portraitView.transform = .identity
            coverView.transform = .identity
            return
        }
        if scrollOffset < 0 {
            let scale = 1 + (-scrollOffset / bounds.height)
            let lift = CGAffineTransform(translationX: 0, y: scrollOffset / 2).scaledBy(x: scale, y: scale)
            coverView.transform = lift
            portraitView.transform = config.isWide ? .identity : lift
        } else {
            let drift = CGAffineTransform(translationX: 0, y: scrollOffset * 0.5)
            coverView.transform = drift
            portraitView.transform = config.isWide ? .identity : drift
        }
    }

    private func updateFadeColors() {
        let canvas = Theme.Color.canvas.resolvedColor(with: traitCollection)
        bottomFade.colors = [canvas.withAlphaComponent(0).cgColor, canvas.withAlphaComponent(0.55).cgColor, canvas.cgColor]
        bottomFade.locations = [0, 0.5, 1]
        coverBlur.effect = UIBlurEffect(style: traitCollection.userInterfaceStyle == .dark ? .systemThinMaterialDark : .systemThinMaterialLight)
    }

    private func apply(old: PersonHeroConfiguration?) {
        let config = config
        if old?.isWide != config.isWide || old == nil { layoutForRoom(isWide: config.isWide) }
        eyebrowLabel.text = config.eyebrow?.localizedUppercase
        eyebrowLabel.isHidden = config.eyebrow == nil
        nameLabel.text = config.name
        lifeLabel.text = config.lifeLine
        lifeLabel.isHidden = config.lifeLine == nil
        monogram.text = DetailFormat.initials(config.name)
        isAccessibilityElement = false
        portraitButton.isAccessibilityElement = true
        portraitButton.accessibilityLabel = config.accessibilityLabel
        portraitButton.accessibilityTraits = config.portraitPath == nil ? .header : [.header, .button]
        portraitButton.isEnabled = config.portraitPath != nil
        accessibilityElements = [portraitButton, linksRow]
        if old?.links != config.links { rebuildLinks(config.links) }
        loadPortrait(config.portraitPath)
        loadCover(config.coverPath)
        setNeedsLayout()
    }

    private func rebuildLinks(_ links: [PlexPersonLink]) {
        linksRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        linksRow.isHidden = links.isEmpty
        for link in links {
            var button = Glass.glassButton {
                var plain = UIButton.Configuration.gray()
                plain.cornerStyle = .capsule
                return plain
            }
            button.image = BrandMark(link: link.kind)?.glyph(height: 13)
                ?? UIImage(systemName: PersonCopy.linkSymbol(link.kind), withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
            button.title = link.kind == .x || link.kind == .website ? nil : PersonCopy.linkTitle(link.kind)
            button.imagePadding = 6
            button.baseForegroundColor = Theme.Color.label
            button.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14)
            button.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var attributes = attributes
                attributes.font = Theme.Font.footnoteSemibold
                return attributes
            }
            let control = UIButton(configuration: button, primaryAction: UIAction { [weak self] _ in self?.config.onLink?(link) })
            control.accessibilityLabel = PersonCopy.linkTitle(link.kind)
            control.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            control.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            control.isPointerInteractionEnabled = true
            control.pointerStyleProvider = { button, _, _ in UIPointerStyle(effect: .highlight(UITargetedPreview(view: button))) }
            linksRow.addArrangedSubview(control)
        }
    }

    private func loadPortrait(_ path: String?) {
        guard path != shownPortrait else { return }
        shownPortrait = path
        portraitTask?.cancel()
        portraitView.image = nil
        portraitView.alpha = 0
        monogram.isHidden = false
        guard let path else { return }
        portraitTask = Task { [weak self] in
            let image = await ImageLoader.shared.loadImage(path: path, width: 1200)
            guard !Task.isCancelled, let self, let image else { return }
            self.portraitView.image = image
            self.monogram.isHidden = true
            guard !UIAccessibility.isReduceMotionEnabled, self.window != nil else {
                self.portraitView.alpha = 1
                return
            }
            UIView.animate(withDuration: 0.35, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) { self.portraitView.alpha = 1 }
        }
    }

    private func loadCover(_ path: String?) {
        guard path != shownCover else { return }
        shownCover = path
        coverTask?.cancel()
        coverView.image = nil
        guard let path else { return }
        coverTask = Task { [weak self] in
            let image = await ImageLoader.shared.loadImage(path: path, width: 480)
            guard !Task.isCancelled, let self, let image else { return }
            self.coverView.image = image
        }
    }
}
