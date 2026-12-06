import CrucibleDesign
import CrucibleStats
import UIKit

/// Top Shows as a podium: the leader gets a poster, a ghost "1" and the only completion readout,
/// the runners-up sit under it as quiet numbered lines. The shape says "one show won this" instead
/// of repeating the same row five times.
package final class StatsPodiumView: UIView {
    private let metrics: StatsMetrics
    private var imageTasks: [Task<Void, Never>] = []
    private var buttons: [UIButton] = []
    private var onSelect: ((String) -> Void)?

    package init(metrics: StatsMetrics = .platform) {
        self.metrics = metrics
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    package func configure(_ shows: [StatsPage.ShowRow], onSelect: ((String) -> Void)? = nil) {
        self.onSelect = onSelect
        subviews.forEach { $0.removeFromSuperview() }
        buttons.forEach { $0.removeFromSuperview() }
        buttons = []
        imageTasks.forEach { $0.cancel() }
        imageTasks = []
        guard let leader = shows.first else { return }

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])

        stack.addArrangedSubview(makeLeader(leader))
        for show in shows.dropFirst().prefix(4) {
            let divider = UIView()
            divider.backgroundColor = StatsStyle.hairline
            divider.translatesAutoresizingMaskIntoConstraints = false
            divider.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
            stack.addArrangedSubview(divider)
            stack.addArrangedSubview(makeRow(show))
        }
    }

    private func makeLeader(_ show: StatsPage.ShowRow) -> UIView {
        let well = UIView()
        well.backgroundColor = StatsStyle.insetBackground
        well.layer.cornerRadius = 12
        well.layer.cornerCurve = .continuous

        let ghost = UILabel()
        ghost.text = "1"
        ghost.font = rounded(58, .heavy)
        ghost.textColor = StatsStyle.accent.withAlphaComponent(0.16)
        ghost.translatesAutoresizingMaskIntoConstraints = false
        well.addSubview(ghost)

        let eyebrow = UILabel()
        eyebrow.attributedText = NSAttributedString(string: String(localized: "MOST WATCHED").uppercased(), attributes: [.kern: 1.2])
        eyebrow.font = Theme.Font.caption2
        eyebrow.adjustsFontForContentSizeCategory = true
        eyebrow.textColor = StatsStyle.accent

        let title = UILabel()
        title.text = show.title
        title.font = Theme.Font.title3
        title.adjustsFontForContentSizeCategory = true
        title.textColor = Theme.Color.label
        title.numberOfLines = 2

        let value = UILabel()
        value.text = show.valueText
        value.font = Theme.Font.subheadlineSemibold
        value.adjustsFontForContentSizeCategory = true
        value.textColor = Theme.Color.labelSecondary

        let meta = UIStackView(arrangedSubviews: [value])
        meta.axis = .horizontal
        meta.spacing = 8
        meta.alignment = .center
        if let completion = show.completion {
            meta.addArrangedSubview(makeCompletionPill(completion))
        }

        let track = UIView()
        track.backgroundColor = StatsStyle.trackBackground
        track.layer.cornerRadius = 2.5
        track.clipsToBounds = true
        let fill = UIView()
        fill.backgroundColor = StatsStyle.accent
        fill.translatesAutoresizingMaskIntoConstraints = false
        track.addSubview(fill)
        track.translatesAutoresizingMaskIntoConstraints = false
        fill.topAnchor.constraint(equalTo: track.topAnchor).isActive = true
        fill.bottomAnchor.constraint(equalTo: track.bottomAnchor).isActive = true
        fill.leadingAnchor.constraint(equalTo: track.leadingAnchor).isActive = true
        fill.widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: CGFloat(max(0.03, min(1, show.fraction)))).isActive = true
        track.heightAnchor.constraint(equalToConstant: 5).isActive = true

        let text = UIStackView(arrangedSubviews: [eyebrow, title, meta, track])
        text.axis = .vertical
        text.spacing = 5
        text.setCustomSpacing(6, after: eyebrow)
        text.setCustomSpacing(10, after: meta)

        let poster = makePoster(show.thumb, size: CGSize(width: 74, height: 111), symbol: "tv")

        let row = UIStackView(arrangedSubviews: [poster, text])
        row.axis = .horizontal
        row.spacing = 14
        row.alignment = .top
        row.translatesAutoresizingMaskIntoConstraints = false
        well.addSubview(row)

        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: well.topAnchor, constant: 12),
            row.bottomAnchor.constraint(equalTo: well.bottomAnchor, constant: -12),
            row.leadingAnchor.constraint(equalTo: well.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: well.trailingAnchor, constant: -12),
            poster.widthAnchor.constraint(equalToConstant: 74),
            poster.heightAnchor.constraint(equalToConstant: 111),
            ghost.trailingAnchor.constraint(equalTo: well.trailingAnchor, constant: -12),
            ghost.topAnchor.constraint(equalTo: well.topAnchor, constant: -6),
        ])
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        addButton(over: well, label: accessibilityLabel(rank: 1, show: show), key: show.ratingKey)
        return well
    }

    private func makeRow(_ show: StatsPage.ShowRow) -> UIView {
        let container = UIView()

        let rank = UILabel()
        rank.text = "\(show.rank)"
        rank.font = rounded(17, .heavy)
        rank.textColor = Theme.Color.labelTertiary
        rank.textAlignment = .center
        rank.translatesAutoresizingMaskIntoConstraints = false
        rank.widthAnchor.constraint(equalToConstant: 20).isActive = true

        let title = UILabel()
        title.text = show.title
        title.font = Theme.Font.subheadlineSemibold
        title.adjustsFontForContentSizeCategory = true
        title.textColor = Theme.Color.label
        title.numberOfLines = 1
        title.lineBreakMode = .byTruncatingTail

        let value = UILabel()
        value.text = show.valueText
        value.font = Theme.Font.footnote
        value.adjustsFontForContentSizeCategory = true
        value.textColor = Theme.Color.labelSecondary
        value.setContentHuggingPriority(.required, for: .horizontal)
        value.setContentCompressionResistancePriority(.required, for: .horizontal)

        let track = UIView()
        track.backgroundColor = StatsStyle.trackBackground
        track.layer.cornerRadius = 1.5
        track.clipsToBounds = true
        let fill = UIView()
        fill.backgroundColor = StatsStyle.accent.withAlphaComponent(0.55)
        fill.translatesAutoresizingMaskIntoConstraints = false
        track.addSubview(fill)
        track.translatesAutoresizingMaskIntoConstraints = false
        fill.topAnchor.constraint(equalTo: track.topAnchor).isActive = true
        fill.bottomAnchor.constraint(equalTo: track.bottomAnchor).isActive = true
        fill.leadingAnchor.constraint(equalTo: track.leadingAnchor).isActive = true
        fill.widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: CGFloat(max(0.02, min(1, show.fraction)))).isActive = true
        track.heightAnchor.constraint(equalToConstant: 3).isActive = true

        let text = UIStackView(arrangedSubviews: [title, track])
        text.axis = .vertical
        text.spacing = 6

        let row = UIStackView(arrangedSubviews: [rank, text, value])
        row.axis = .horizontal
        row.spacing = 10
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(row)

        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),
            row.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
            row.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 2),
            row.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -2),
        ])
        addButton(over: container, label: accessibilityLabel(rank: show.rank, show: show), key: show.ratingKey)
        return container
    }

    private func makeCompletionPill(_ completion: Double) -> UIView {
        let percent = Int((completion * 100).rounded())
        let label = UILabel()
        label.text = String(localized: "\(percent)% watched")
        label.font = Theme.Font.caption2
        label.adjustsFontForContentSizeCategory = true
        label.textColor = StatsStyle.accent
        label.translatesAutoresizingMaskIntoConstraints = false
        let pill = UIView()
        pill.backgroundColor = StatsStyle.accent.withAlphaComponent(0.12)
        pill.layer.cornerRadius = 8
        pill.layer.cornerCurve = .continuous
        pill.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: pill.topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -2),
            label.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 7),
            label.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -7),
        ])
        pill.setContentHuggingPriority(.required, for: .horizontal)
        return pill
    }

    private func makePoster(_ path: String?, size: CGSize, symbol: String) -> UIView {
        let image = UIImageView()
        image.contentMode = .scaleAspectFill
        image.clipsToBounds = true
        image.layer.cornerRadius = 8
        image.layer.cornerCurve = .continuous
        image.backgroundColor = StatsStyle.trackBackground
        image.translatesAutoresizingMaskIntoConstraints = false
        if let path {
            let width = Int(size.width * 2)
            imageTasks.append(Task { [weak image] in
                let loaded = await ImageLoader.shared.loadImage(path: path, width: width)
                guard !Task.isCancelled else { return }
                image?.image = loaded
            })
        } else {
            image.image = UIImage(systemName: symbol)
            image.tintColor = Theme.Color.labelTertiary
            image.contentMode = .center
        }
        return image
    }

    private func addButton(over view: UIView, label: String, key: String) {
        let button = UIButton(configuration: .plain())
        button.accessibilityLabel = label
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addAction(UIAction { [weak self] _ in
            Haptics.selection()
            self?.onSelect?(key)
        }, for: .primaryActionTriggered)
        #if os(iOS)
        button.isPointerInteractionEnabled = true
        #endif
        view.addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: view.topAnchor),
            button.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            button.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        view.isAccessibilityElement = false
        view.accessibilityElements = [button]
        buttons.append(button)
    }

    private func accessibilityLabel(rank: Int, show: StatsPage.ShowRow) -> String {
        var parts = [String(localized: "Number \(rank)"), show.title, show.valueText]
        if let completion = show.completion {
            parts.append(String(localized: "\(Int((completion * 100).rounded()))% watched"))
        }
        return parts.joined(separator: ", ")
    }

    private func rounded(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
        let base = Theme.Font.scaled(.title1, size, weight, maximum: size * 1.25)
        guard let descriptor = base.fontDescriptor.withDesign(.rounded) else { return base }
        return UIFont(descriptor: descriptor, size: base.pointSize)
    }

    package override func removeFromSuperview() {
        imageTasks.forEach { $0.cancel() }
        super.removeFromSuperview()
    }
}
