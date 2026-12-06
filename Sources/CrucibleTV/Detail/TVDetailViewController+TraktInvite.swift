import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

extension TVDetailViewController {
    /// The invitation to connect Trakt shown where this title's community would be, while Trakt is not connected and the viewer has
    /// not put it away. Only a page that has a community has one, and a page asks one thing at a time, so it waits while the page
    /// invites the viewer to Crucible Server.
    var traktInvite: TraktInvite? {
        guard communityKey != nil, serverInvite == nil else { return nil }
        return TraktInvite.current(titleName: content?.header.title ?? "")
    }

    /// A full-width invitation, under the Community heading when it stands where the community would be.
    static func traktInviteSection(header: Bool) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(320))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = NSDirectionalEdgeInsets(top: TVMetrics.shelfTopInset, leading: 0, bottom: TVMetrics.shelfBottomInset, trailing: 0)
        if header { section.boundarySupplementaryItems = [communityHeader()] }
        return section
    }

    /// Fills the invitation's cell, updating the panel it already hosts so a refresh keeps the focus on its button.
    func configureTraktInvite(_ cell: TVHostCell) {
        guard let invite = traktInvite else { return }
        let panel: TVInvitePanel
        if let existing = cell.hosted as? TVInvitePanel {
            panel = existing
        } else {
            let mark = UIImageView(image: BrandMark.trakt.image)
            mark.contentMode = .scaleAspectFit
            panel = TVInvitePanel(
                look: .plain,
                art: mark,
                identifier: "detail.traktInvite",
                primaryID: "connect",
                symbol: "link",
                onPrimary: { [weak self] in self?.openTraktFromInvite() },
                onNotNow: { [weak self] in self?.putTraktInviteAway() }
            )
            cell.host(panel)
        }
        panel.apply(title: invite.title, message: invite.message, action: invite.action)
    }

    /// Trakt's account changed while the page exists. A page on screen lays the invitation out again on every change, since the
    /// account may only now have loaded, and reads itself again when the status changed, so the scores and the community come or
    /// go; a page under another screen does both when it comes back.
    func traktAccountChanged() {
        let status = TraktAccount.shared.status
        defer { shownTraktStatus = status }
        guard viewIfLoaded?.window != nil else { return }
        if status != shownTraktStatus { reload() }
        refreshCommunity()
    }

    private func openTraktFromInvite() {
        MidgarLog.notice("Trakt invitation opened from a title page", category: .trakt)
        TVNavigation.push(TVTraktSettingsViewController(), from: self)
    }

    /// Not Now puts the invitation away on this Apple TV and dissolves it out of the page; the focus moves on to what follows it
    /// instead of jumping back to the top.
    private func putTraktInviteAway() {
        WelcomeLedger.shared.dismissTraktInvite()
        MidgarLog.notice("Trakt invitation put away", category: .trakt)
        focusAfterInvite = itemAfterTraktInvite
        refreshCommunity()
    }

    /// The first thing under the invitation that takes focus: More Like This, else Information, else the last of the cast.
    private var itemAfterTraktInvite: Item? {
        guard let content else { return nil }
        if let related = content.related.first { return .related(related.id) }
        if !content.facts.isEmpty { return .information }
        return content.cast.last.map { .person($0.id) }
    }
}
