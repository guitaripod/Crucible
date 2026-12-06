import CrucibleCore
import CrucibleDesign
import UIKit

/// One step of setting Crucible Server up: its number in a badge that turns into a tick once the step is behind, a
/// line down to the next step, and beside them the step's title, what to do, and whatever the step is done with.
final class CompanionSetupStepView: UIView {
    private static let badgeSide: CGFloat = 30

    private let badge = UIView()
    private let numberLabel = UILabel()
    private let tick = UIImageView(image: UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)))
    private let line = UIView()
    private let titleLabel = UILabel()
    private let bodyLabel = UILabel()
    private let column = UIStackView()
    private let number: Int

    /// - Parameter isLast: The last step has no line under its badge.
    init(number: Int, title: String, body: String, isLast: Bool = false) {
        self.number = number
        super.init(frame: .zero)
        badge.layer.cornerRadius = Self.badgeSide / 2
        badge.layer.borderWidth = 2
        numberLabel.font = Theme.Font.footnoteSemibold
        numberLabel.text = number.formatted()
        numberLabel.textAlignment = .center
        tick.tintColor = Theme.Color.onAccent
        tick.contentMode = .center
        line.backgroundColor = Theme.Color.label.withAlphaComponent(0.14)
        line.isHidden = isLast

        titleLabel.font = Theme.Font.headline
        titleLabel.textColor = Theme.Color.label
        titleLabel.numberOfLines = 0
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.text = title
        titleLabel.accessibilityTraits = .header
        bodyLabel.font = Theme.Font.subheadline
        bodyLabel.textColor = Theme.Color.labelSecondary
        bodyLabel.numberOfLines = 0
        bodyLabel.adjustsFontForContentSizeCategory = true
        bodyLabel.text = body

        column.axis = .vertical
        column.spacing = Theme.Space.xs
        column.addArrangedSubview(titleLabel)
        column.addArrangedSubview(bodyLabel)
        column.setCustomSpacing(Theme.Space.s, after: bodyLabel)

        for view in [line, badge, column] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        for view in [numberLabel, tick] {
            view.translatesAutoresizingMaskIntoConstraints = false
            badge.addSubview(view)
        }
        NSLayoutConstraint.activate([
            badge.topAnchor.constraint(equalTo: topAnchor),
            badge.leadingAnchor.constraint(equalTo: leadingAnchor),
            badge.widthAnchor.constraint(equalToConstant: Self.badgeSide),
            badge.heightAnchor.constraint(equalToConstant: Self.badgeSide),
            numberLabel.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            numberLabel.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            tick.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            tick.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            line.topAnchor.constraint(equalTo: badge.bottomAnchor, constant: 4),
            line.bottomAnchor.constraint(equalTo: bottomAnchor, constant: 4),
            line.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            line.widthAnchor.constraint(equalToConstant: 2),
            column.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            column.leadingAnchor.constraint(equalTo: badge.trailingAnchor, constant: Theme.Space.s),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Space.l),
        ])
        show(.ahead)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Adds what the step is done with under its words.
    func add(_ view: UIView, spaceAfter: CGFloat = Theme.Space.xs) {
        column.addArrangedSubview(view)
        column.setCustomSpacing(spaceAfter, after: view)
    }

    /// A step behind shows a green tick, the step to do now an accent ring, and one still ahead a quiet ring. Every
    /// step stays usable whatever it shows: a code can be scanned before the app has found the server.
    func show(_ phase: CompanionSetup.Phase) {
        tick.isHidden = phase != .finished
        numberLabel.isHidden = phase == .finished
        switch phase {
        case .finished:
            badge.backgroundColor = Theme.Color.statusOK
            badge.layer.borderColor = Theme.Color.statusOK.cgColor
        case .now:
            badge.backgroundColor = Theme.accentSubtle
            badge.layer.borderColor = Theme.Color.accent.cgColor
            numberLabel.textColor = Theme.Color.accentText
        case .ahead:
            badge.backgroundColor = .clear
            badge.layer.borderColor = Theme.Color.label.withAlphaComponent(0.2).cgColor
            numberLabel.textColor = Theme.Color.labelSecondary
        }
        titleLabel.textColor = phase == .ahead ? Theme.Color.labelSecondary : Theme.Color.label
        badge.accessibilityLabel = phase == .finished ? String(localized: "Done") : nil
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) else { return }
        let border = badge.layer.borderColor.map(UIColor.init(cgColor:))
        badge.layer.borderColor = border?.resolvedColor(with: traitCollection).cgColor
    }
}

/// A line under a step that says how it stands: a spinner while something is awaited, a green tick once it is there, a
/// red mark with why it failed.
final class CompanionSetupStatusView: UIView {
    enum State: Equatable {
        case waiting(String)
        case good(String)
        case bad(String)
    }

    private let spinner = UIActivityIndicatorView(style: .medium)
    private let mark = UIImageView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = Theme.Font.footnote
        label.numberOfLines = 0
        label.adjustsFontForContentSizeCategory = true
        mark.contentMode = .center
        mark.setContentHuggingPriority(.required, for: .horizontal)
        spinner.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [spinner, mark, label])
        row.axis = .horizontal
        row.spacing = Theme.Space.xs
        row.alignment = .firstBaseline
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private(set) var state: State?

    /// Shows `state`, or hides the line for nil. A change that matters is told to VoiceOver.
    func show(_ state: State?) {
        guard state != self.state else { return }
        self.state = state
        isHidden = state == nil
        guard let state else { return }
        let configuration = UIImage.SymbolConfiguration(font: Theme.Font.footnoteSemibold)
        switch state {
        case .waiting(let text):
            spinner.startAnimating()
            spinner.isHidden = false
            mark.isHidden = true
            label.text = text
            label.textColor = Theme.Color.labelSecondary
        case .good(let text):
            spinner.stopAnimating()
            spinner.isHidden = true
            mark.isHidden = false
            mark.image = UIImage(systemName: "checkmark.circle.fill", withConfiguration: configuration)
            mark.tintColor = Theme.Color.statusOK
            label.text = text
            label.textColor = Theme.Color.label
            UIAccessibility.post(notification: .announcement, argument: text)
        case .bad(let text):
            spinner.stopAnimating()
            spinner.isHidden = true
            mark.isHidden = false
            mark.image = UIImage(systemName: "exclamationmark.circle.fill", withConfiguration: configuration)
            mark.tintColor = Theme.Color.destructive
            label.text = text
            label.textColor = Theme.Color.destructive
            UIAccessibility.post(notification: .announcement, argument: text)
        }
        accessibilityLabel = label.text
    }
}
