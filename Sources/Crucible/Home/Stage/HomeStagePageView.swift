import CrucibleCore
import CrucibleDesign
import UIKit

/// The words of one title on the stage: why it is there, its logo or name, its facts, how far the viewer is, and Resume or
/// Play beside Details. The picture behind them belongs to `HomeStageBackdrop`.
final class HomeStagePageView: UIView {
    private let eyebrowLabel = UILabel()
    private let titleLabel = UILabel()
    private let logoView = UIImageView()
    private let factsLabel = UILabel()
    private let progressBar = ProgressBar()
    private let timeLabel = UILabel()
    private let progressRow = UIStackView()
    private let primaryButton = UIButton()
    private let detailsButton = UIButton()
    private let actionRow = UIStackView()
    private let words = UIStackView()
    /// The words over the buttons, or beside them in a short window.
    private let stack = UIStackView()
    private var logoWidth: NSLayoutConstraint!
    private var logoHeight: NSLayoutConstraint!
    private var uprightEdges: [NSLayoutConstraint] = []
    private var sideEdges: [NSLayoutConstraint] = []
    private var shortEdges: [NSLayoutConstraint] = []
    private var leading: NSLayoutConstraint!
    private var logoTask: Task<Void, Never>?
    private var model: HomeHeroModel?
    private var geometry: HomeStageGeometry?
    private var actions: HomeStageConfiguration.Actions?

    override init(frame: CGRect) {
        super.init(frame: frame)
        overrideUserInterfaceStyle = .dark
        buildLabels()
        buildButtons()
        buildStack()
        isAccessibilityElement = true
        accessibilityTraits = .button
        addGestureRecognizer(TapGesture { [weak self] in self?.perform(\.onDetails) })
        addInteraction(UIContextMenuInteraction(delegate: self))
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: HomeStagePageView, _: UITraitCollection) in view.fit() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { logoTask?.cancel() }

    private func buildLabels() {
        eyebrowLabel.font = Theme.Font.scaled(.caption2, 11, .bold, maximum: 18)
        eyebrowLabel.textColor = Theme.Color.accent
        titleLabel.font = Theme.Font.scaled(.largeTitle, 38, .heavy, maximum: 60)
        titleLabel.textColor = Theme.Color.onArt
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.7
        factsLabel.font = Theme.Font.scaled(.subheadline, 15, .medium, maximum: 26)
        factsLabel.textColor = Theme.Color.onArtMuted
        timeLabel.font = Theme.Font.scaled(.footnote, 13, .medium, maximum: 22)
        timeLabel.textColor = Theme.Color.onArtSecondary
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        [eyebrowLabel, titleLabel, factsLabel, timeLabel].forEach { $0.adjustsFontForContentSizeCategory = true }
        logoView.contentMode = .scaleAspectFit
        logoWidth = logoView.widthAnchor.constraint(equalToConstant: 0)
        logoHeight = logoView.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([logoWidth, logoHeight, progressBar.widthAnchor.constraint(equalToConstant: 132)])
        progressRow.addArrangedSubview(progressBar)
        progressRow.addArrangedSubview(timeLabel)
        progressRow.alignment = .center
        progressRow.spacing = Theme.Space.s
    }

    private func buildButtons() {
        primaryButton.addAction(UIAction { [weak self] _ in self?.perform(\.onPrimary) }, for: .primaryActionTriggered)
        primaryButton.addAction(UIAction { [weak self] _ in self?.perform(\.onPrimaryTouch) }, for: .touchDown)
        primaryButton.isPointerInteractionEnabled = true
        primaryButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        primaryButton.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Size.primaryButtonHeight).isActive = true
        var details = ThemeButton.glassConfiguration(symbol: "info.circle")
        details.baseForegroundColor = Theme.Color.onArt
        details.contentInsets = .zero
        detailsButton.configuration = details
        detailsButton.isPointerInteractionEnabled = true
        detailsButton.addAction(UIAction { [weak self] _ in self?.perform(\.onDetails) }, for: .primaryActionTriggered)
        NSLayoutConstraint.activate([
            detailsButton.widthAnchor.constraint(equalToConstant: Theme.Size.primaryButtonHeight),
            detailsButton.heightAnchor.constraint(equalToConstant: Theme.Size.primaryButtonHeight),
        ])
        actionRow.addArrangedSubview(primaryButton)
        actionRow.addArrangedSubview(detailsButton)
        actionRow.spacing = Theme.Space.s
        actionRow.alignment = .center
    }

    private func buildStack() {
        [eyebrowLabel, logoView, titleLabel, factsLabel, progressRow].forEach(words.addArrangedSubview)
        words.axis = .vertical
        words.spacing = 10
        [words, actionRow].forEach(stack.addArrangedSubview)
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        leading = stack.leadingAnchor.constraint(equalTo: leadingAnchor)
        uprightEdges = [
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -Theme.Space.l * 2),
            actionRow.widthAnchor.constraint(equalToConstant: 300),
        ]
        sideEdges = [
            leading,
            stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.6),
        ]
        shortEdges = [
            leading,
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
        ]
        NSLayoutConstraint.activate([
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: Theme.Space.m),
        ])
    }

    private func perform(_ action: KeyPath<HomeStageConfiguration.Actions, (String) -> Void>) {
        guard let model, let actions else { return }
        actions[keyPath: action](model.id)
    }

    func show(_ model: HomeHeroModel, geometry: HomeStageGeometry, gutter: CGFloat, actions: HomeStageConfiguration.Actions) {
        self.actions = actions
        leading.constant = gutter
        guard model != self.model || geometry != self.geometry else { return }
        let logoStays = model.logoPath == self.model?.logoPath && geometry == self.geometry
        self.model = model
        self.geometry = geometry
        eyebrowLabel.isHidden = geometry.isShort
        eyebrowLabel.attributedText = NSAttributedString(string: model.eyebrow.localizedUppercase, attributes: [.kern: 1.2])
        titleLabel.text = model.title
        factsLabel.text = model.stageFacts
        factsLabel.isHidden = model.stageFacts.isEmpty
        let progress = model.progress ?? 0
        progressRow.isHidden = progress <= 0
        progressBar.progress = progress
        timeLabel.text = model.trailingText
        primaryButton.configuration = ThemeButton.primaryConfiguration(title: model.actionTitle, symbol: "play.fill")
        accessibilityIdentifier = "home.card.hero.\(model.id)"
        accessibilityLabel = model.accessibilityText
        accessibilityHint = model.actionTitle
        accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: String(localized: "View Details")) { [weak self] _ in
                self?.perform(\.onDetails)
                return true
            },
        ]
        fit()
        if !logoStays { loadLogo() }
    }

    override func accessibilityActivate() -> Bool {
        perform(\.onPrimary)
        return true
    }

    private func fit() {
        guard let geometry else { return }
        let large = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        NSLayoutConstraint.deactivate(uprightEdges + sideEdges + shortEdges)
        NSLayoutConstraint.activate(geometry.isUpright ? uprightEdges : geometry.isShort ? shortEdges : sideEdges)
        words.alignment = geometry.isUpright ? .center : .leading
        words.spacing = geometry.isShort ? 6 : 10
        words.setCustomSpacing(geometry.isShort ? 12 : 14, after: logoView)
        stack.axis = geometry.isShort ? .horizontal : .vertical
        stack.distribution = geometry.isShort ? .equalSpacing : .fill
        stack.alignment = geometry.isShort ? .bottom : words.alignment
        [eyebrowLabel, titleLabel, factsLabel].forEach { $0.textAlignment = geometry.isUpright ? .center : .natural }
        titleLabel.numberOfLines = large ? 4 : 2
        factsLabel.numberOfLines = large ? 4 : 2
        progressRow.axis = large ? .vertical : .horizontal
        progressRow.alignment = large ? (geometry.isUpright ? .center : .leading) : .center
    }

    private func loadLogo() {
        logoTask?.cancel()
        guard let path = model?.logoPath else { return showLogo(nil) }
        if let known = ImageLoader.shared.cachedLogo(path: path) { return showLogo(known) }
        showLogo(nil)
        logoTask = Task { [weak self] in
            guard let logo = await ImageLoader.shared.loadLogo(path: path), !Task.isCancelled, let self else { return }
            guard window != nil, !UIAccessibility.isReduceMotionEnabled else { return showLogo(logo) }
            UIView.transition(with: self, duration: 0.25, options: [.transitionCrossDissolve, .allowUserInteraction]) { self.showLogo(logo) }
        }
    }

    private func showLogo(_ logo: TitleLogoImage?) {
        logoView.isHidden = logo == nil
        titleLabel.isHidden = logo != nil
        guard let logo, let geometry else { return }
        let size = logo.size(in: geometry.logoBox)
        logoWidth.constant = size.width
        logoHeight.constant = size.height
        logoView.image = logo.image(onDark: true)
    }
}

extension HomeStagePageView: UIContextMenuInteractionDelegate {
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let model, let actions else { return nil }
        return actions.menu(model.id)
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configuration: UIContextMenuConfiguration,
        highlightPreviewForItemWithIdentifier identifier: any NSCopying
    ) -> UITargetedPreview? {
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        return UITargetedPreview(view: stack, parameters: parameters)
    }
}
