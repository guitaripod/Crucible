import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

extension TVDetailViewController {
    // MARK: - Fight card

    /// Each part of the page's fight card as a shelf of its bouts, a bout the server lists twice shown once.
    func fightCardSections() -> [(Section, [Item])] {
        guard let fightCard else { return [] }
        var seen = Set<String>()
        return fightCard.segments.enumerated().compactMap { part, segment in
            let bouts = segment.bouts.filter { seen.insert($0.id).inserted }
            return bouts.isEmpty ? nil : (.fightCard(part), bouts.map { .bout($0.id) })
        }
    }

    /// A shelf of bout cards, each as wide as its card asks: the bout that tops the night is wider.
    static func fightCardSection() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .estimated(TVFightBoutCard.width(headline: false)), heightDimension: .absolute(TVFightBoutCard.height))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
        section.interGroupSpacing = TVMetrics.gutter
        section.contentInsets = NSDirectionalEdgeInsets(top: TVMetrics.shelfTopInset, leading: 0, bottom: TVMetrics.shelfBottomInset, trailing: 0)
        section.boundarySupplementaryItems = [communityHeader()]
        return section
    }

    /// The heading of part `part` of the card: its name, then whether the open video holds it, when and where it airs,
    /// and on the first part where the night is held.
    func fightCardHeader(_ part: Int) -> TVSectionHeader? {
        guard let fightCard, fightCard.segments.indices.contains(part) else { return nil }
        let segment = fightCard.segments[part]
        let isFirst = fightCardSections().first?.0 == .fightCard(part)
        let details = [segment.isThisVideo ? fightCard.thisVideoBadge : nil, segment.detail, isFirst ? fightCard.place : nil].compactMap { $0 }
        return TVSectionHeader(title: segment.title, secondaryText: details.isEmpty ? nil : details.joined(separator: " · "))
    }

    /// Fills a bout's cell, updating the card it already hosts so a refresh never takes the focus off it.
    func configureBout(_ cell: TVHostCell, id: String) {
        guard let bout = fightCard?.bouts.first(where: { $0.id == id }) else { return }
        if let existing = cell.hosted as? TVFightBoutCard, existing.boutID == id {
            existing.show(bout)
            return
        }
        let card = TVFightBoutCard(bout)
        card.addAction(UIAction { [weak self] _ in self?.openTape(id) }, for: .primaryActionTriggered)
        cell.host(card)
    }

    private func openTape(_ id: String) {
        guard let fightCard, let bout = fightCard.bouts.first(where: { $0.id == id }), presentedViewController == nil else { return }
        present(TVTaleOfTheTapeViewController(bout: bout, note: fightCard.note), animated: TVMotion.animationsEnabled)
    }

    // MARK: - Crucible Server invitation

    /// The invitation to set up Crucible Server this page shows where what a server adds would be, for the Plex server's owner
    /// while none is paired and they have not put it away.
    var serverInvite: ServerInvite? {
        serverInvitePlace.flatMap { ServerInvite.current($0) }
    }

    /// Fills the invitation's cell, updating the panel it already hosts so a refresh keeps the focus on its button.
    func configureServerInvite(_ cell: TVHostCell) {
        guard let invite = serverInvite else { return }
        let panel: TVInvitePanel
        if let existing = cell.hosted as? TVInvitePanel {
            panel = existing
        } else {
            panel = TVInvitePanel(
                look: .ember,
                art: TVInvitePanel.tile(symbol: "server.rack"),
                identifier: "detail.serverInvite",
                primaryID: "setUp",
                onPrimary: { [weak self] in self?.openServerSetup() },
                onNotNow: { [weak self] in self?.putServerInviteAway() }
            )
            cell.host(panel)
        }
        panel.apply(title: invite.title, message: invite.message, action: invite.action, chips: invite.benefits.map { TVInvitePanel.Chip(symbol: $0.symbol, title: $0.title) })
    }

    private func openServerSetup() {
        MidgarLog.notice("Crucible Server invitation opened from a title page", category: .lifecycle)
        TVNavigation.push(TVCompanionViewController(), from: self)
    }

    /// Not Now puts the invitation of this kind of page away on this Apple TV for good and dissolves it out of the page; the
    /// focus moves on to what follows it, or back to the page's buttons when nothing does.
    private func putServerInviteAway() {
        guard let place = serverInvitePlace else { return }
        ServerInviteLedger.shared.dismiss(place)
        MidgarLog.notice("Crucible Server invitation put away place=\(place.rawValue)", category: .lifecycle)
        focusAfterInvite = itemAfterServerInvite
        refreshCommunity()
    }

    /// The first thing under the invitation that takes focus: an extra, else the cast, else More Like This, else Information.
    private var itemAfterServerInvite: Item? {
        guard let content else { return nil }
        if let extra = content.extras.first { return .extra(extra.id) }
        if let person = content.cast.first { return .person(person.id) }
        if let related = content.related.first { return .related(related.id) }
        return content.facts.isEmpty ? nil : .information
    }
}
