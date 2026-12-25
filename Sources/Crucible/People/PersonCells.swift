import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// One filmography row: the title's still, its name, the character or job, the year and whether the server has it, read
/// as one sentence.
struct PersonCreditRowConfiguration: UIContentConfiguration, Hashable {
    /// Whether a finger or pointer holds the card down.
    var isPressed = false
    var imagePath: String?
    var title = ""
    var role: String?
    var year: String?
    var isOnServer = false
    var isShow = false
    var progress: Double?
    var spokenText = ""

    func makeContentView() -> UIView & UIContentView {
        PersonCreditRowView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> PersonCreditRowConfiguration {
        var updated = self
        updated.isPressed = state.isPressed
        return updated
    }

    init(card: PersonCreditCard) {
        imagePath = card.backdropPath
        title = card.title
        role = card.role.flatMap { $0.isEmpty ? nil : PersonCopy.spokenRole($0) }
        year = card.year.map(String.init)
        isOnServer = card.isOnServer
        isShow = card.isShow
        progress = card.progress
        spokenText = card.spokenText
    }

    init() {}
}

final class PersonCreditRowView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private static let imageSize = CGSize(width: 112, height: 63)
    private let still = UIImageView()
    /// The rounded frame around the still, which sinks while the row is held.
    private weak var stillFrame: UIView?
    private let placeholder = UIImageView()
    private let progressBar = ProgressBar()
    private let titleLabel = UILabel()
    private let roleLabel = UILabel()
    private let yearLabel = UILabel()
    private let badge = UILabel()
    private var imageTask: Task<Void, Never>?
    private var shownPath: String? = "__unset__"

    init(configuration: PersonCreditRowConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        setupViews()
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { imageTask?.cancel() }

    private func setupViews() {
        let frame = UIView()
        stillFrame = frame
        frame.liftsOnHover(cornerRadius: Theme.Radius.xs)
        frame.backgroundColor = Theme.Color.surfaceRaised
        frame.layer.cornerRadius = Theme.Radius.xs
        frame.layer.cornerCurve = .continuous
        frame.layer.borderWidth = 1
        frame.layer.borderColor = Theme.Color.artHairline.cgColor
        frame.clipsToBounds = true
        still.contentMode = .scaleAspectFill
        still.clipsToBounds = true
        placeholder.contentMode = .center
        placeholder.tintColor = Theme.Color.labelTertiary
        placeholder.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 18, weight: .light)
        [placeholder, still, progressBar].forEach { view in
            view.translatesAutoresizingMaskIntoConstraints = false
            frame.addSubview(view)
        }

        titleLabel.font = Theme.Font.headline
        titleLabel.textColor = Theme.Color.label
        titleLabel.numberOfLines = 2
        titleLabel.adjustsFontForContentSizeCategory = true
        roleLabel.font = Theme.Font.subheadline
        roleLabel.textColor = Theme.Color.labelSecondary
        roleLabel.numberOfLines = 2
        roleLabel.adjustsFontForContentSizeCategory = true
        yearLabel.font = Theme.Font.scaled(.footnote, UIFont.systemFont(ofSize: 13, weight: .semibold).roundedDesign)
        yearLabel.textColor = Theme.Color.labelTertiary
        yearLabel.adjustsFontForContentSizeCategory = true
        badge.font = Theme.Font.caption2
        badge.textColor = Theme.Color.accentText
        badge.adjustsFontForContentSizeCategory = true
        badge.text = PersonCopy.onServer.localizedUppercase

        let meta = UIStackView(arrangedSubviews: [yearLabel, badge])
        meta.axis = .horizontal
        meta.spacing = Theme.Space.xs
        meta.alignment = .firstBaseline
        let text = UIStackView(arrangedSubviews: [titleLabel, roleLabel, meta])
        text.axis = .vertical
        text.spacing = 2
        text.setCustomSpacing(Theme.Space.xxs, after: roleLabel)
        let row = UIStackView(arrangedSubviews: [frame, text])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Theme.Space.s
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            frame.widthAnchor.constraint(equalToConstant: Self.imageSize.width),
            frame.heightAnchor.constraint(equalToConstant: Self.imageSize.height),
            still.topAnchor.constraint(equalTo: frame.topAnchor),
            still.leadingAnchor.constraint(equalTo: frame.leadingAnchor),
            still.trailingAnchor.constraint(equalTo: frame.trailingAnchor),
            still.bottomAnchor.constraint(equalTo: frame.bottomAnchor),
            placeholder.centerXAnchor.constraint(equalTo: frame.centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: frame.centerYAnchor),
            progressBar.leadingAnchor.constraint(equalTo: frame.leadingAnchor),
            progressBar.trailingAnchor.constraint(equalTo: frame.trailingAnchor),
            progressBar.bottomAnchor.constraint(equalTo: frame.bottomAnchor),
            progressBar.heightAnchor.constraint(equalToConstant: Theme.Metric.progressBarThickness),
            row.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Space.xs),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Space.xs),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            text.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    private func apply() {
        guard let config = configuration as? PersonCreditRowConfiguration else { return }
        stillFrame?.showsPress(config.isPressed)
        titleLabel.text = config.title
        roleLabel.text = config.role
        roleLabel.isHidden = config.role == nil
        yearLabel.text = config.year
        yearLabel.isHidden = config.year == nil
        badge.isHidden = !config.isOnServer
        progressBar.isHidden = config.progress == nil
        progressBar.progress = config.progress ?? 0
        placeholder.image = UIImage(systemName: config.isShow ? "tv" : "film")
        accessibilityLabel = config.spokenText
        load(config.imagePath)
    }

    private func load(_ path: String?) {
        guard path != shownPath else { return }
        shownPath = path
        imageTask?.cancel()
        still.image = path.flatMap { ImageLoader.shared.cachedBackdrop(path: $0, width: 360) }
        guard let path, still.image == nil else { return }
        imageTask = Task { [weak self] in
            let image = await ImageLoader.shared.loadBackdrop(path: path, width: 360)
            guard !Task.isCancelled, let self else { return }
            self.still.image = image
        }
    }
}

/// One of the person's photographs as a large rounded 3:4 card, opening full screen.
struct PersonPortraitConfiguration: UIContentConfiguration, Hashable {
    /// Whether a finger or pointer holds the card down.
    var isPressed = false
    var path = ""
    var label = ""

    func makeContentView() -> UIView & UIContentView {
        PersonPortraitView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> PersonPortraitConfiguration {
        var updated = self
        updated.isPressed = state.isPressed
        return updated
    }
}

final class PersonPortraitView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let imageView = UIImageView()
    private var imageTask: Task<Void, Never>?
    private var shownPath: String?

    init(configuration: PersonPortraitConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = Theme.Color.surfaceRaised
        imageView.layer.cornerRadius = Theme.Radius.m
        imageView.layer.cornerCurve = .continuous
        imageView.layer.borderWidth = 1
        imageView.layer.borderColor = Theme.Color.artHairline.cgColor
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        imageView.liftsOnHover(cornerRadius: Theme.Radius.m)
        isAccessibilityElement = true
        accessibilityTraits = [.image, .button]
        accessibilityHint = PersonCopy.openPortrait
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { imageTask?.cancel() }

    private func apply() {
        guard let config = configuration as? PersonPortraitConfiguration else { return }
        imageView.showsPress(config.isPressed)
        accessibilityLabel = config.label
        guard config.path != shownPath else { return }
        shownPath = config.path
        imageTask?.cancel()
        imageView.image = ImageLoader.shared.cachedImage(path: config.path, width: 720)
        guard imageView.image == nil else { return }
        imageTask = Task { [weak self] in
            let image = await ImageLoader.shared.loadImage(path: config.path, width: 720)
            guard !Task.isCancelled, let self else { return }
            self.imageView.image = image
        }
    }
}

/// A quiet line of text across the page: the source credit, the biography's licence, a note on what the page could not
/// read, or a button that shows the rest of a list.
struct PersonNoteConfiguration: UIContentConfiguration, Hashable {
    enum Style: Hashable { case footnote, source, message, button }

    var text = ""
    var style: Style = .footnote
    var symbol: String?

    func makeContentView() -> UIView & UIContentView {
        PersonNoteView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> PersonNoteConfiguration {
        self
    }
}

final class PersonNoteView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let icon = UIImageView()
    private let label = UILabel()

    init(configuration: PersonNoteConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        label.numberOfLines = 0
        label.adjustsFontForContentSizeCategory = true
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .subheadline)
        let row = UIStackView(arrangedSubviews: [icon, label])
        row.axis = .horizontal
        row.spacing = Theme.Space.xs
        row.alignment = .firstBaseline
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Space.xs),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Space.xs),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
        isAccessibilityElement = true
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let config = configuration as? PersonNoteConfiguration else { return }
        label.text = config.text
        icon.image = config.symbol.flatMap { UIImage(systemName: $0) }
        icon.isHidden = config.symbol == nil
        accessibilityLabel = config.text
        switch config.style {
        case .footnote, .source:
            label.font = Theme.Font.footnote
            label.textColor = Theme.Color.labelTertiary
            icon.tintColor = Theme.Color.labelTertiary
            accessibilityTraits = config.style == .source ? .link : .staticText
        case .message:
            label.font = Theme.Font.subheadline
            label.textColor = Theme.Color.labelSecondary
            icon.tintColor = Theme.Color.labelSecondary
            accessibilityTraits = .staticText
        case .button:
            label.font = Theme.Font.subheadlineSemibold
            label.textColor = Theme.Color.accentText
            icon.tintColor = Theme.Color.accentText
            accessibilityTraits = .button
        }
    }
}

/// The departments of a filmography as a segmented control, Acting first; a single department shows its name alone.
struct PersonDepartmentsConfiguration: UIContentConfiguration {
    var titles: [String] = []
    var selected = 0
    var onSelect: ((Int) -> Void)?

    func makeContentView() -> UIView & UIContentView {
        PersonDepartmentsView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> PersonDepartmentsConfiguration {
        self
    }
}

final class PersonDepartmentsView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let control = UISegmentedControl()
    private var shownTitles: [String] = []

    init(configuration: PersonDepartmentsConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        control.selectedSegmentTintColor = Theme.Color.accent
        control.setTitleTextAttributes([.foregroundColor: Theme.Color.onAccent, .font: Theme.Font.footnoteSemibold], for: .selected)
        control.setTitleTextAttributes([.font: Theme.Font.footnoteSemibold], for: .normal)
        control.translatesAutoresizingMaskIntoConstraints = false
        addSubview(control)
        NSLayoutConstraint.activate([
            control.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Space.xxs),
            control.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Space.xs),
            control.leadingAnchor.constraint(equalTo: leadingAnchor),
            control.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            control.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
        ])
        control.addAction(UIAction { [weak self] _ in
            guard let self, let config = self.configuration as? PersonDepartmentsConfiguration else { return }
            Haptics.selection()
            config.onSelect?(self.control.selectedSegmentIndex)
        }, for: .valueChanged)
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let config = configuration as? PersonDepartmentsConfiguration else { return }
        if config.titles != shownTitles {
            shownTitles = config.titles
            control.removeAllSegments()
            for (index, title) in config.titles.enumerated() {
                control.insertSegment(withTitle: title, at: index, animated: false)
            }
        }
        if config.titles.indices.contains(config.selected) { control.selectedSegmentIndex = config.selected }
        control.isHidden = config.titles.count < 2
    }
}

private extension UIFont {
    /// The same font in the rounded design, which the page's years and counts are set in.
    var roundedDesign: UIFont {
        guard let descriptor = fontDescriptor.withDesign(.rounded) else { return self }
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}
