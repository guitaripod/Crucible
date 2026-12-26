import CrucibleCore
import CrucibleDesign
import CrucibleStats
import CrucibleStatsUI
import MidgarCore
@preconcurrency import UIKit

/// The path through the data: one idea per screen, big type on an ember ground, a progress rail
/// along the top, swipe or tap to keep going. The last stop hands over to One View, where the
/// numbers the viewer liked best become one card.
final class StatsJourneyViewController: UIViewController {
    private let page: StatsPage
    private let api: APIClient
    private let journey: StatsJourney
    private let onFinish: () -> Void
    private var stepIndex = 0
    private var artTask: Task<Void, Never>?

    private let background = CAGradientLayer()
    private let glow = CAGradientLayer()
    private let scroll = UIScrollView()
    private let content = UIStackView()
    private let eyebrowLabel = UILabel()
    private let headlineLabel = UILabel()
    private let detailLabel = UILabel()
    private let footnoteLabel = UILabel()
    private let artContainer = UIView()
    private let progressRail = UIStackView()
    private let stepLabel = UILabel()
    private let closeButton = UIButton(configuration: .plain())
    private let backButton = UIButton(configuration: .plain())
    private let nextButton = UIButton(configuration: .plain())

    init(page: StatsPage, api: APIClient, onFinish: @escaping () -> Void) {
        self.page = page
        self.api = api
        self.journey = StatsJourney(page: page)
        self.onFinish = onFinish
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        modalTransitionStyle = .crossDissolve
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = WrappedInk.canvas
        view.accessibilityIdentifier = "journey.screen"
        configureBackground()
        configureChrome()
        configureContent()
        render(animated: false)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        UIAccessibility.post(notification: .screenChanged, argument: headlineLabel)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        artTask?.cancel()
    }

    // MARK: - Chrome

    private func configureBackground() {
        background.colors = palette(for: .hours)
        background.locations = [0, 0.55, 1]
        background.startPoint = CGPoint(x: 0.1, y: 0)
        background.endPoint = CGPoint(x: 0.9, y: 1)
        view.layer.insertSublayer(background, at: 0)

        glow.type = .radial
        glow.colors = [UIColor(hex: 0xFF9F0A).withAlphaComponent(0.32).cgColor, UIColor.clear.cgColor]
        glow.locations = [0, 1]
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        view.layer.insertSublayer(glow, at: 1)
    }

    private func configureChrome() {
        var closeConfig = UIButton.Configuration.plain()
        closeConfig.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold))
        closeConfig.baseForegroundColor = UIColor.white.withAlphaComponent(0.9)
        closeConfig.background.backgroundColor = UIColor.white.withAlphaComponent(0.12)
        closeConfig.background.cornerRadius = 18
        closeButton.configuration = closeConfig
        closeButton.accessibilityLabel = String(localized: "Close")
        closeButton.accessibilityIdentifier = "journey.close"
        closeButton.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .primaryActionTriggered)
        closeButton.translatesAutoresizingMaskIntoConstraints = false

        stepLabel.font = Theme.Font.caption2
        stepLabel.adjustsFontForContentSizeCategory = true
        stepLabel.textColor = UIColor.white.withAlphaComponent(0.6)
        stepLabel.textAlignment = .right

        progressRail.axis = .horizontal
        progressRail.spacing = 4
        progressRail.distribution = .fillEqually
        progressRail.translatesAutoresizingMaskIntoConstraints = false

        let topRow = UIStackView(arrangedSubviews: [closeButton, UIView(), stepLabel])
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(topRow)
        view.addSubview(progressRail)
        NSLayoutConstraint.activate([
            topRow.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            topRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            topRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            closeButton.widthAnchor.constraint(equalToConstant: 36),
            closeButton.heightAnchor.constraint(equalToConstant: 36),
            progressRail.topAnchor.constraint(equalTo: topRow.bottomAnchor, constant: 14),
            progressRail.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            progressRail.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            progressRail.heightAnchor.constraint(equalToConstant: 3),
        ])

        configureButtons()
    }

    private func configureButtons() {
        backButton.configuration = glassConfig(title: String(localized: "Back"), symbol: "chevron.left", imageLeading: true)
        backButton.addAction(UIAction { [weak self] _ in self?.go(-1) }, for: .primaryActionTriggered)
        backButton.accessibilityHint = String(localized: "Previous stop")

        nextButton.configuration = primaryConfig(title: String(localized: "Keep going"), symbol: "arrow.right")
        nextButton.accessibilityIdentifier = "journey.next"
        nextButton.addAction(UIAction { [weak self] _ in self?.advance() }, for: .primaryActionTriggered)

        let bottom = UIStackView(arrangedSubviews: [backButton, nextButton])
        bottom.axis = .horizontal
        bottom.spacing = 10
        bottom.distribution = .fillProportionally
        bottom.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bottom)
        NSLayoutConstraint.activate([
            bottom.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            bottom.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            bottom.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -10),
            backButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 96),
            nextButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 52),
        ])

        let swipeLeft = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
        swipeLeft.direction = .left
        view.addGestureRecognizer(swipeLeft)
        let swipeRight = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
        swipeRight.direction = .right
        view.addGestureRecognizer(swipeRight)
    }

    // MARK: - Content

    private func configureContent() {
        eyebrowLabel.font = Theme.Font.caption2
        eyebrowLabel.adjustsFontForContentSizeCategory = true
        eyebrowLabel.textColor = UIColor(hex: 0xFFD08A)
        eyebrowLabel.numberOfLines = 1

        headlineLabel.font = journeyHeadlineFont
        headlineLabel.adjustsFontForContentSizeCategory = true
        headlineLabel.textColor = UIColor(hex: 0xF6F3EF)
        headlineLabel.numberOfLines = 0
        headlineLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        detailLabel.font = Theme.Font.scaled(.title3, 19, .regular, maximum: 26)
        detailLabel.adjustsFontForContentSizeCategory = true
        detailLabel.textColor = UIColor(hex: 0xF6F3EF).withAlphaComponent(0.78)
        detailLabel.numberOfLines = 0

        footnoteLabel.font = Theme.Font.footnote
        footnoteLabel.adjustsFontForContentSizeCategory = true
        footnoteLabel.textColor = UIColor(hex: 0xF6F3EF).withAlphaComponent(0.5)
        footnoteLabel.numberOfLines = 0

        artContainer.translatesAutoresizingMaskIntoConstraints = false
        artContainer.heightAnchor.constraint(greaterThanOrEqualToConstant: 220).isActive = true
        artContainer.setContentHuggingPriority(.defaultLow, for: .vertical)
        artContainer.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        content.axis = .vertical
        content.spacing = 14
        content.setCustomSpacing(8, after: eyebrowLabel)
        content.setCustomSpacing(20, after: detailLabel)
        [eyebrowLabel, headlineLabel, detailLabel, artContainer, footnoteLabel].forEach(content.addArrangedSubview)
        content.setCustomSpacing(12, after: artContainer)
        content.translatesAutoresizingMaskIntoConstraints = false

        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.showsVerticalScrollIndicator = false
        scroll.contentInset = UIEdgeInsets(top: 24, left: 0, bottom: 16, right: 0)
        scroll.addSubview(content)
        view.addSubview(scroll)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: progressRail.bottomAnchor, constant: 26),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: backButton.topAnchor, constant: -16),
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            content.leadingAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.leadingAnchor, constant: 20),
            content.trailingAnchor.constraint(lessThanOrEqualTo: scroll.frameLayoutGuide.trailingAnchor, constant: -20),
            content.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            content.widthAnchor.constraint(lessThanOrEqualToConstant: 720),
            content.heightAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.heightAnchor, constant: -40),
        ])
        let fullWidth = content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40)
        fullWidth.priority = .defaultHigh
        fullWidth.isActive = true
    }

    private var journeyHeadlineFont: UIFont {
        Theme.Font.scaled(.largeTitle, 42, .heavy, maximum: 56)
    }

    // MARK: - Steps

    private func advance() {
        if stepIndex >= journey.steps.count - 1 {
            finish()
        } else {
            go(1)
        }
    }

    private func go(_ delta: Int) {
        let next = stepIndex + delta
        guard journey.steps.indices.contains(next) else { return }
        stepIndex = next
        Haptics.selection()
        render(animated: true)
    }

    @objc private func swiped(_ recognizer: UISwipeGestureRecognizer) {
        if recognizer.direction == .left {
            go(1)
        } else {
            go(-1)
        }
    }

    private func finish() {
        dismiss(animated: true) { [onFinish] in onFinish() }
    }

    private func render(animated: Bool) {
        guard journey.steps.indices.contains(stepIndex) else { return }
        let step = journey.steps[stepIndex]
        let isLast = stepIndex == journey.steps.count - 1

        eyebrowLabel.attributedText = NSAttributedString(string: step.eyebrow.uppercased(), attributes: [.kern: 1.6])
        headlineLabel.text = step.headline
        detailLabel.text = step.detail
        footnoteLabel.text = step.footnote
        footnoteLabel.isHidden = step.footnote?.isEmpty != false
        stepLabel.text = String(localized: "Step \(stepIndex + 1) of \(journey.steps.count)")

        backButton.isHidden = stepIndex == 0
        nextButton.configuration = isLast
            ? primaryConfig(title: String(localized: "Make your One View"), symbol: "square.grid.2x2")
            : primaryConfig(title: String(localized: "Keep going"), symbol: "arrow.right")
        nextButton.accessibilityHint = isLast ? String(localized: "Opens One View where you pick what goes on the card") : nil

        buildArt(step.art)
        buildRail()
        applyPalette(for: step.kind, animated: animated)
        view.accessibilityElements = [stepLabel, eyebrowLabel, headlineLabel, detailLabel, nextButton, backButton, closeButton]
        stepLabel.accessibilityLabel = String(localized: "Step \(stepIndex + 1) of \(journey.steps.count)")

        guard animated, !UIAccessibility.isReduceMotionEnabled else { return }
        let transition = CATransition()
        transition.type = .fade
        transition.duration = 0.28
        transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        content.layer.add(transition, forKey: "step")
        UIAccessibility.post(notification: .screenChanged, argument: headlineLabel)
    }

    private func buildRail() {
        progressRail.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for index in journey.steps.indices {
            let bar = UIView()
            bar.backgroundColor = index <= stepIndex ? UIColor(hex: 0xFFB340) : UIColor.white.withAlphaComponent(0.18)
            bar.layer.cornerRadius = 1.5
            bar.heightAnchor.constraint(equalToConstant: 3).isActive = true
            progressRail.addArrangedSubview(bar)
        }
        progressRail.accessibilityLabel = String(localized: "Step \(stepIndex + 1) of \(journey.steps.count)")
    }

    private func buildArt(_ art: StatsJourney.Art) {
        artTask?.cancel()
        artContainer.subviews.forEach { $0.removeFromSuperview() }
        let regular = traitCollection.horizontalSizeClass == .regular

        let view: UIView
        switch art {
        case .strip(let levels):
            view = JourneyStripView()
            (view as? JourneyStripView)?.levels = levels
        case .clock(let hours):
            let clock = RadialClockView()
            clock.setHours(hours)
            clock.isAccessibilityElement = false
            clock.accessibilityElementsHidden = true
            clock.translatesAutoresizingMaskIntoConstraints = false
            let side: CGFloat = regular ? 320 : 240
            let host = UIView()
            host.addSubview(clock)
            NSLayoutConstraint.activate([
                clock.centerXAnchor.constraint(equalTo: host.centerXAnchor),
                clock.centerYAnchor.constraint(equalTo: host.centerYAnchor),
                clock.widthAnchor.constraint(equalToConstant: side),
                clock.heightAnchor.constraint(equalToConstant: side),
                host.heightAnchor.constraint(equalToConstant: side + 10),
            ])
            view = host
        case .poster(let thumb, let symbol):
            view = makePoster(thumb: thumb, symbol: symbol, regular: regular)
        case .chips(let names):
            view = makeChips(names)
        case .trend(let values):
            let trend = TrendAreaView()
            trend.showsAxes = true
            trend.lineColor = UIColor(hex: 0xFFB340)
            trend.setValues(values, animated: true)
            trend.isAccessibilityElement = false
            trend.accessibilityElementsHidden = true
            trend.translatesAutoresizingMaskIntoConstraints = false
            trend.heightAnchor.constraint(equalToConstant: regular ? 220 : 170).isActive = true
            view = trend
        case .flame:
            let image = UIImageView(image: UIImage(systemName: "flame.fill"))
            image.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: regular ? 140 : 96, weight: .heavy)
            image.tintColor = UIColor(hex: 0xFFB340)
            image.contentMode = .center
            image.layer.shadowColor = UIColor(hex: 0xFF9F0A).cgColor
            image.layer.shadowOpacity = 0.5
            image.layer.shadowRadius = 30
            image.layer.shadowOffset = .zero
            image.heightAnchor.constraint(equalToConstant: regular ? 280 : 220).isActive = true
            view = image
        }

        view.translatesAutoresizingMaskIntoConstraints = false
        artContainer.addSubview(view)
        NSLayoutConstraint.activate([
            view.centerYAnchor.constraint(equalTo: artContainer.centerYAnchor),
            view.leadingAnchor.constraint(equalTo: artContainer.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: artContainer.trailingAnchor),
            view.topAnchor.constraint(greaterThanOrEqualTo: artContainer.topAnchor),
            view.bottomAnchor.constraint(lessThanOrEqualTo: artContainer.bottomAnchor),
        ])
    }

    private func makePoster(thumb: String?, symbol: String, regular: Bool) -> UIView {
        let width: CGFloat = regular ? 290 : 200
        let height = width * 1.5
        let image = UIImageView()
        image.contentMode = .scaleAspectFill
        image.clipsToBounds = true
        image.layer.cornerRadius = 16
        image.layer.cornerCurve = .continuous
        image.layer.borderWidth = 1
        image.layer.borderColor = UIColor.white.withAlphaComponent(0.16).cgColor
        image.backgroundColor = UIColor.white.withAlphaComponent(0.06)
        image.layer.shadowColor = UIColor.black.cgColor
        image.layer.shadowOpacity = 0.45
        image.layer.shadowRadius = 24
        image.layer.shadowOffset = CGSize(width: 0, height: 16)
        image.translatesAutoresizingMaskIntoConstraints = false
        image.widthAnchor.constraint(equalToConstant: width).isActive = true
        image.heightAnchor.constraint(equalToConstant: height).isActive = true

        let host = UIView()
        host.addSubview(image)
        NSLayoutConstraint.activate([
            image.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            image.centerYAnchor.constraint(equalTo: host.centerYAnchor),
            host.heightAnchor.constraint(equalToConstant: height + 10),
        ])
        if let thumb {
            artTask = Task { [weak image] in
                let loaded = await ImageLoader.shared.loadImage(path: thumb, width: 480)
                guard !Task.isCancelled else { return }
                image?.image = loaded
            }
        } else {
            image.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 44, weight: .light))
            image.tintColor = UIColor.white.withAlphaComponent(0.4)
            image.contentMode = .center
        }
        image.isAccessibilityElement = false
        return host
    }

    private func makeChips(_ names: [String]) -> UIView {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 10
        for (index, name) in names.enumerated() {
            let dot = UIView()
            dot.backgroundColor = StatsStyle.categoricalColor(index)
            dot.layer.cornerRadius = 4
            dot.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                dot.widthAnchor.constraint(equalToConstant: 8),
                dot.heightAnchor.constraint(equalToConstant: 8),
            ])

            let label = UILabel()
            label.text = name
            label.font = Theme.Font.scaled(.title3, 19, .semibold, maximum: 24)
            label.adjustsFontForContentSizeCategory = true
            label.textColor = UIColor(hex: 0xF6F3EF)

            let row = UIStackView(arrangedSubviews: [dot, label, UIView()])
            row.axis = .horizontal
            row.spacing = 10
            row.alignment = .center
            row.backgroundColor = UIColor.white.withAlphaComponent(0.07)
            row.isLayoutMarginsRelativeArrangement = true
            row.layoutMargins = UIEdgeInsets(top: 9, left: 14, bottom: 9, right: 14)
            row.layer.cornerRadius = 12
            row.layer.cornerCurve = .continuous
            stack.addArrangedSubview(row)
        }
        return stack
    }

    private func applyPalette(for kind: StatsJourney.Kind, animated: Bool) {
        let colors = palette(for: kind)
        if animated, !UIAccessibility.isReduceMotionEnabled {
            let animation = CABasicAnimation(keyPath: "colors")
            animation.preferredFrameRateRange = MidgarFrameRate.motion.range()
            animation.fromValue = background.colors
            animation.toValue = colors
            animation.duration = 0.5
            background.add(animation, forKey: "palette")
        }
        background.colors = colors
    }

    private func palette(for kind: StatsJourney.Kind) -> [CGColor] {
        let pair: (UInt32, UInt32, UInt32)
        switch kind {
        case .hours: pair = (0x241206, 0x4E2408, 0x8F4A11)
        case .personality: pair = (0x1B1024, 0x3B1730, 0x7A2F1A)
        case .title: pair = (0x141A26, 0x2C2233, 0x7A3B10)
        case .taste: pair = (0x26140A, 0x5A2A0C, 0xA34A12)
        case .rhythm: pair = (0x0F1C1A, 0x24301C, 0x7A4510)
        case .finale: pair = (0x2B1708, 0x6E3510, 0xC96A14)
        }
        return [UIColor(hex: pair.0).cgColor, UIColor(hex: pair.1).cgColor, UIColor(hex: pair.2).cgColor]
    }

    private func glassConfig(title: String, symbol: String, imageLeading: Bool) -> UIButton.Configuration {
        var config = UIButton.Configuration.plain()
        config.title = title
        config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold))
        config.imagePlacement = imageLeading ? .leading : .trailing
        config.imagePadding = 6
        config.baseForegroundColor = UIColor(hex: 0xF6F3EF)
        config.background.backgroundColor = UIColor.white.withAlphaComponent(0.12)
        config.background.cornerRadius = 26
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 18, bottom: 12, trailing: 18)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = Theme.Font.subheadlineSemibold
            return outgoing
        }
        return config
    }

    private func primaryConfig(title: String, symbol: String) -> UIButton.Configuration {
        var config = UIButton.Configuration.filled()
        config.title = title
        config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        config.imagePlacement = .trailing
        config.imagePadding = 8
        config.baseBackgroundColor = UIColor(hex: 0xFF9F0A)
        config.baseForegroundColor = UIColor(hex: 0x1B1204)
        config.background.cornerRadius = 26
        config.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 22, bottom: 14, trailing: 22)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = Theme.Font.buttonLabel
            return outgoing
        }
        return config
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        background.frame = view.bounds
        glow.frame = CGRect(x: view.bounds.width * 0.35, y: -view.bounds.width * 0.4, width: view.bounds.width * 1.3, height: view.bounds.width * 1.3)
        CATransaction.commit()
    }
}

/// The heat strip of the opening stop: 78 days, 26 columns by 3 rows, on the journey's dark ground.
private final class JourneyStripView: UIView {
    var levels: [Int] = [] {
        didSet { setNeedsDisplay() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: 120)
    }

    override func draw(_ rect: CGRect) {
        guard !levels.isEmpty else { return }
        let columns = 26
        let rows = 3
        let gap: CGFloat = 4
        let cellWidth = (bounds.width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        let cellHeight = min(cellWidth, (bounds.height - gap * CGFloat(rows - 1)) / CGFloat(rows))
        let ramp = Theme.Color.emberStripRamp
        for (index, level) in levels.suffix(columns * rows).enumerated() {
            let column = index / rows
            let row = index % rows
            let frame = CGRect(
                x: CGFloat(column) * (cellWidth + gap),
                y: CGFloat(row) * (cellHeight + gap),
                width: cellWidth,
                height: cellHeight
            )
            ramp[max(0, min(ramp.count - 1, level))].setFill()
            UIBezierPath(roundedRect: frame, cornerRadius: min(4, cellWidth * 0.28)).fill()
        }
    }
}
