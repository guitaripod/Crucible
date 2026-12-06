import CrucibleCore
import CrucibleDesign
import UIKit

/// A row of the sidebar drawn as a card: a filled, rounded well where the system's sidebar draws a row's highlight, so
/// it lines up with the rows around it, darker while pressed.
class SidebarCardCell: UICollectionViewListCell {
    private static let radius: CGFloat = 18

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func updateConfiguration(using state: UICellConfigurationState) {
        super.updateConfiguration(using: state)
        var background = HomeSidebarPanel.rowBackground()
        background.backgroundColor = Theme.Color.label.withAlphaComponent(state.isHighlighted || state.isSelected ? 0.14 : 0.07)
        background.cornerRadius = Self.radius
        backgroundConfiguration = background
    }

    /// Fills the card with `content`, a little inside the well on every side.
    func hold(_ content: UIView) {
        content.translatesAutoresizingMaskIntoConstraints = false
        content.isUserInteractionEnabled = false
        contentView.addSubview(content)
        let margins = contentView.layoutMarginsGuide
        let bottom = content.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Theme.Space.s)
        bottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Theme.Space.s),
            bottom,
            content.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
        ])
    }

    static func label(_ font: UIFont, _ color: UIColor, lines: Int) -> UILabel {
        let label = UILabel()
        label.font = font
        label.textColor = color
        label.numberOfLines = lines
        label.adjustsFontForContentSizeCategory = true
        return label
    }
}

/// The first row of the sidebar: a still of the title Home leads with over how far in it is, beside what a tap does,
/// the title and what is left of it. A tap plays it.
final class SidebarLeadCell: SidebarCardCell {
    private static let stillSize = CGSize(width: 104, height: 58.5)

    private let still = UIImageView()
    private let track = UIView()
    private let fill = UIView()
    private let actionLabel = SidebarCardCell.label(Theme.Font.caption1, Theme.Color.accentText, lines: 1)
    private let titleLabel = SidebarCardCell.label(Theme.Font.subheadlineSemibold, Theme.Color.label, lines: 2)
    private let detailLabel = SidebarCardCell.label(Theme.Font.caption1Regular, Theme.Color.labelSecondary, lines: 2)
    private var fillWidth: NSLayoutConstraint?
    private var artPath: String?
    private var loading: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        still.contentMode = .scaleAspectFill
        still.clipsToBounds = true
        still.backgroundColor = Theme.Color.label.withAlphaComponent(0.08)
        still.layer.cornerRadius = Theme.Radius.s
        still.layer.cornerCurve = .continuous
        track.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        fill.backgroundColor = Theme.Color.accent
        for view in [track, fill] {
            view.translatesAutoresizingMaskIntoConstraints = false
            still.addSubview(view)
        }

        let text = UIStackView(arrangedSubviews: [actionLabel, titleLabel, detailLabel])
        text.axis = .vertical
        text.spacing = 2
        text.setCustomSpacing(3, after: actionLabel)
        let row = UIStackView(arrangedSubviews: [still, text])
        row.axis = .horizontal
        row.spacing = Theme.Space.s
        row.alignment = .center
        hold(row)

        let stillHeight = still.heightAnchor.constraint(equalToConstant: Self.stillSize.height)
        stillHeight.priority = .init(999)
        NSLayoutConstraint.activate([
            still.widthAnchor.constraint(equalToConstant: Self.stillSize.width),
            stillHeight,
            track.leadingAnchor.constraint(equalTo: still.leadingAnchor),
            track.trailingAnchor.constraint(equalTo: still.trailingAnchor),
            track.bottomAnchor.constraint(equalTo: still.bottomAnchor),
            track.heightAnchor.constraint(equalToConstant: 3),
            fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
            fill.topAnchor.constraint(equalTo: track.topAnchor),
            fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
        ])
    }

    func show(_ lead: SidebarOutline.Lead) {
        actionLabel.attributedText = Self.action(lead.action)
        titleLabel.text = lead.title
        detailLabel.text = lead.detail
        detailLabel.isHidden = lead.detail == nil
        track.isHidden = lead.progress == nil
        fill.isHidden = lead.progress == nil
        fillWidth?.isActive = false
        fillWidth = fill.widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: min(max(lead.progress ?? 0, 0), 1))
        fillWidth?.isActive = true
        accessibilityLabel = lead.spokenLabel
        load(lead.artPath)
    }

    /// "▶ Resume": a small play mark before what a tap does.
    private static func action(_ title: String) -> NSAttributedString {
        let mark = NSTextAttachment(image: UIImage(systemName: "play.fill", withConfiguration: UIImage.SymbolConfiguration(font: Theme.Font.caption2))?
            .withTintColor(Theme.Color.accentText, renderingMode: .alwaysOriginal) ?? UIImage())
        let text = NSMutableAttributedString(attachment: mark)
        text.append(NSAttributedString(string: " " + title))
        return text
    }

    private func load(_ path: String?) {
        guard path != artPath else { return }
        artPath = path
        loading?.cancel()
        still.image = nil
        guard let path else { return }
        loading = Task { [weak self] in
            let image = await ImageLoader.shared.loadBackdrop(path: path, width: 480)
            guard !Task.isCancelled, let self, artPath == path else { return }
            still.image = image
        }
    }
}

/// A rounded tile with a symbol, the mark of Crucible Server's cards, with a dot at its corner that says how the server
/// is when it is told.
private final class SidebarServerTile: UIView {
    private static let side: CGFloat = 44
    private let symbol = UIImageView(image: UIImage(systemName: "server.rack", withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .semibold)))
    private let dot = UIView()
    private let ring = UIView()

    init() {
        super.init(frame: .zero)
        backgroundColor = Theme.accentSubtle
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        symbol.tintColor = Theme.Color.accentText
        symbol.contentMode = .center
        ring.backgroundColor = Theme.Color.surface
        ring.layer.cornerRadius = 8
        dot.layer.cornerRadius = 5
        for view in [symbol, ring, dot] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.side),
            heightAnchor.constraint(equalToConstant: Self.side),
            symbol.centerXAnchor.constraint(equalTo: centerXAnchor),
            symbol.centerYAnchor.constraint(equalTo: centerYAnchor),
            ring.widthAnchor.constraint(equalToConstant: 16),
            ring.heightAnchor.constraint(equalToConstant: 16),
            ring.centerXAnchor.constraint(equalTo: trailingAnchor, constant: -3),
            ring.centerYAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            dot.widthAnchor.constraint(equalToConstant: 10),
            dot.heightAnchor.constraint(equalToConstant: 10),
            dot.centerXAnchor.constraint(equalTo: ring.centerXAnchor),
            dot.centerYAnchor.constraint(equalTo: ring.centerYAnchor),
        ])
        show(nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Green while the server answers, red when it or its model does not, grey while it is being asked; no dot at all
    /// before there is a server.
    func show(_ health: ServerCard.Health?) {
        dot.isHidden = health == nil
        ring.isHidden = health == nil
        switch health {
        case .ready: dot.backgroundColor = Theme.Color.statusOK
        case .trouble: dot.backgroundColor = Theme.Color.destructive
        case .asking, nil: dot.backgroundColor = Theme.Color.labelTertiary
        }
    }
}

/// A view that stays a capsule at any height: it rounds itself whenever its own bounds settle, which a cell's layout pass on iOS 18 runs ahead of.
final class SidebarCapsule: UIView {
    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }
}

/// Crucible Server's card before this device has one: what it would give, and Set Up. A tap starts the guided setup.
final class SidebarServerInvitationCell: SidebarCardCell {
    private let tile = SidebarServerTile()
    private let titleLabel = SidebarCardCell.label(Theme.Font.subheadlineSemibold, Theme.Color.label, lines: 2)
    private let bodyLabel = SidebarCardCell.label(Theme.Font.caption1Regular, Theme.Color.labelSecondary, lines: 0)
    private let action = UILabel()
    private let pill = SidebarCapsule()

    override init(frame: CGRect) {
        super.init(frame: frame)
        action.font = Theme.Font.footnoteSemibold
        action.textColor = Theme.Color.onAccent
        action.adjustsFontForContentSizeCategory = true
        action.translatesAutoresizingMaskIntoConstraints = false
        pill.backgroundColor = Theme.Color.accent
        pill.layer.cornerCurve = .continuous
        pill.addSubview(action)
        NSLayoutConstraint.activate([
            action.topAnchor.constraint(equalTo: pill.topAnchor, constant: 6),
            action.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -6),
            action.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 14),
            action.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -14),
        ])

        let head = UIStackView(arrangedSubviews: [tile, titleLabel])
        head.axis = .horizontal
        head.spacing = Theme.Space.s
        head.alignment = .center
        let pillRow = UIStackView(arrangedSubviews: [pill, UIView()])
        let column = UIStackView(arrangedSubviews: [head, bodyLabel, pillRow])
        column.axis = .vertical
        column.spacing = Theme.Space.xs
        column.setCustomSpacing(Theme.Space.s, after: bodyLabel)
        hold(column)
    }

    func show() {
        titleLabel.text = ServerCardCopy.invitationTitle
        bodyLabel.text = ServerCardCopy.invitationBody
        action.text = ServerCardCopy.invitationAction
        accessibilityLabel = ServerCardCopy.setUp
        accessibilityValue = "\(ServerCardCopy.invitationTitle). \(ServerCardCopy.invitationBody)"
    }
}

/// The paired Crucible Server at a glance: its name, whether it answers and with which model, and what it has done. A
/// tap opens its page.
final class SidebarServerCell: SidebarCardCell {
    private let tile = SidebarServerTile()
    private let nameLabel = SidebarCardCell.label(Theme.Font.subheadlineSemibold, Theme.Color.label, lines: 1)
    private let statusLabel = SidebarCardCell.label(Theme.Font.caption1Regular, Theme.Color.labelSecondary, lines: 2)
    private let talliesLabel = SidebarCardCell.label(Theme.Font.caption1Regular, Theme.Color.labelTertiary, lines: 2)

    override init(frame: CGRect) {
        super.init(frame: frame)
        let text = UIStackView(arrangedSubviews: [nameLabel, statusLabel, talliesLabel])
        text.axis = .vertical
        text.spacing = 2
        let chevron = UIImageView(image: UIImage(systemName: "chevron.forward", withConfiguration: UIImage.SymbolConfiguration(font: Theme.Font.footnoteSemibold)))
        chevron.tintColor = Theme.Color.labelTertiary
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [tile, text, chevron])
        row.axis = .horizontal
        row.spacing = Theme.Space.s
        row.alignment = .center
        hold(row)
    }

    func show(_ card: ServerCard) {
        tile.show(card.health)
        nameLabel.text = card.name.isEmpty ? CompanionCopy.title : card.name
        statusLabel.text = card.status
        statusLabel.textColor = card.health == .trouble ? Theme.Color.destructive : Theme.Color.labelSecondary
        talliesLabel.text = card.tallies.joined(separator: " · ")
        talliesLabel.isHidden = card.tallies.isEmpty
        accessibilityLabel = card.spokenLabel
    }
}
