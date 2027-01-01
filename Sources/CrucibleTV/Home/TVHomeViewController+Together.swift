import CrucibleCore
import CrucibleDesign
import UIKit

/// The groups on the viewer's servers that they could join, looked for while Home is on screen.
extension TVHomeViewController {
    func watchInvitations() {
        invitationsTask?.cancel()
        invitationsTask = Task { [weak self] in
            await Together.shared.watchOffers { [weak self] in self?.show(invitations: $0) }
        }
    }

    private func show(invitations found: [TogetherGroup]) {
        guard invitations != found else { return }
        invitations = found
        guard !feed.isEmpty else { return }
        applySnapshot(animated: true, redrawingCards: false)
    }

    func makeInvitationTile(for item: TVHomeItem) -> UIView {
        guard case .invitation(let id) = item, let group = invitations.first(where: { $0.id == id }) else { return UIView() }
        let tile = TVHomeInvitationSurface(group)
        tile.accessibilityIdentifier = "home.invitation"
        tile.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            Together.shared.enter(group, api: env.api) { [weak self] in TogetherMenu.alert($0, over: self) }
        }, for: .primaryActionTriggered)
        return tile
    }
}

/// The invitation to a group that watches something on the server now: what it watches, who is there and Join. Select joins.
final class TVHomeInvitationSurface: TVFocusableSurface {
    init(_ group: TogetherGroup) {
        super.init(cornerRadius: Theme.Radius.l)
        restingColor = Theme.Color.veil
        accessibilityLabel = [TogetherCopy.title, group.name, TogetherCopy.with(group.people)].joined(separator: ", ")
        accessibilityHint = TogetherCopy.join
        build(group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func build(_ group: TogetherGroup) {
        let symbol = UIImageView(image: UIImage(systemName: "person.2.fill"))
        symbol.tintColor = Theme.Color.accent
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 52, weight: .medium)
        symbol.setContentHuggingPriority(.required, for: .horizontal)
        symbol.setContentCompressionResistancePriority(.required, for: .horizontal)

        let eyebrow = UILabel()
        eyebrow.attributedText = NSAttributedString(string: TogetherCopy.eyebrow, attributes: [.kern: 1.2])
        eyebrow.font = Theme.Font.caption1
        eyebrow.textColor = Theme.Color.accentText
        let name = UILabel()
        name.text = group.name
        name.font = Theme.Font.headline
        name.textColor = Theme.Color.label
        let people = UILabel()
        people.text = TogetherCopy.with(group.people)
        people.font = Theme.Font.callout
        people.textColor = Theme.Color.labelSecondary
        let text = UIStackView(arrangedSubviews: [eyebrow, name, people])
        text.axis = .vertical
        text.alignment = .leading
        text.spacing = Theme.Space.xxs

        let join = UILabel()
        join.text = TogetherCopy.join
        join.font = Theme.Font.headline
        join.textColor = Theme.Color.accentText
        join.setContentHuggingPriority(.required, for: .horizontal)
        join.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [symbol, text, join])
        row.alignment = .center
        row.spacing = Theme.Space.l
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            row.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
    }
}
