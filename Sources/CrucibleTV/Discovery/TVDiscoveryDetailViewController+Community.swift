import CrucibleCore
import CrucibleDesign
import CrucibleIntelligence
import MidgarCore
import UIKit

extension TVDiscoveryDetailViewController {
    // MARK: - Trakt community

    func communitySnapshot(from detail: DiscoveryDetail) -> TraktCommunity.Snapshot? {
        guard let subject = detail.subject else { return nil }
        return TraktCommunity.Snapshot(
            subject: subject,
            stats: detail.stats,
            score: detail.scores.first { $0.source == .trakt },
            distribution: detail.distribution,
            sentiments: detail.sentiments,
            watching: detail.watching,
            comments: detail.comments,
            commentCount: detail.commentCount
        )
    }

    var communityTitle: String {
        model?.heroInfo.title ?? detail?.item.title ?? item.title
    }

    var hasPulse: Bool {
        guard let community else { return false }
        return community.score != nil || community.distribution != nil
            || !(community.stats?.isEmpty ?? true) || !community.watching.isEmpty
    }

    func communitySections() -> [(Section, [Item])] {
        guard let community, TraktCommunity.shared.isAvailable else { return [] }
        var sections: [(Section, [Item])] = []
        if hasPulse { sections.append((.communityPulse, [.communityPulse])) }
        if let sentiments = community.sentiments, !sentiments.isEmpty {
            let aspects = sentiments.good.indices.map { Item.communityAspect("good.\($0)") }
                + sentiments.bad.indices.map { Item.communityAspect("bad.\($0)") }
            sections.append((.communityAspects, aspects))
        }
        var cards: [Item]
        let unlocked = TraktCommunity.shared.isUnlocked
        if unlocked {
            cards = community.comments.map { .communityComment($0.id) }
            if community.commentCount > community.comments.count { cards.append(.communityAction("more")) }
        } else {
            cards = community.comments.prefix(TraktCommunity.freeCommentCount).map { .communityComment($0.id) }
            if community.commentCount > cards.count { cards.append(.communityAction("more")) }
        }
        cards.append(.communityAction("write"))
        sections.append((.communityComments, Self.unique(cards)))
        return sections
    }

    var communityHeadedSection: Section? {
        communitySections().first?.0
    }

    func refreshCommunity() {
        guard detail != nil else { return }
        applySnapshot()
    }

    func communityChanged(_ change: TraktCommunity.Change) {
        guard let current = community, let result = current.applying(change, isBlocked: TraktCommunity.shared.isBlocked) else { return }
        community = result.snapshot
        applySnapshot()
    }

    func configureCommunity(_ cell: TVHostCell, item: Item) {
        guard let community else { return }
        switch item {
        case .communityPulse:
            let pulse: TVCommunityPulseView
            if let existing = cell.hosted as? TVCommunityPulseView {
                pulse = existing
            } else {
                pulse = TVCommunityPulseView()
                pulse.addAction(UIAction { [weak self] _ in
                    guard let self, let watching = self.community?.watching, !watching.isEmpty else { return }
                    TVCommunityScreens.openWatching(watching, titleName: self.communityTitle, from: self)
                }, for: .primaryActionTriggered)
                cell.host(pulse)
            }
            pulse.apply(community, animatesBars: !communityBarsAnimated)
            communityBarsAnimated = true
        case .communityComment(let id):
            guard let comment = community.comments.first(where: { $0.id == id }) else { return }
            let card: TVCommentCardView
            if let existing = cell.hosted as? TVCommentCardView, existing.commentID == id {
                card = existing
            } else {
                card = TVCommentCardView(commentID: id)
                card.addAction(UIAction { [weak self] _ in self?.selectComment(id) }, for: .primaryActionTriggered)
                card.contextMenuProvider = { [weak self] in
                    guard let self, let current = self.community?.comments.first(where: { $0.id == id }) else { return nil }
                    return TVCommunityScreens.menu(for: current, from: self)
                }
                cell.host(card)
            }
            let shared = TraktCommunity.shared
            card.apply(
                comment: comment,
                isRevealed: revealedComments.contains(id),
                isLiked: shared.isLiked(id),
                summary: shared.cachedSummary(id),
                mine: shared.reactions(of: id),
                isMine: shared.isMine(comment)
            )
            guard shared.cachedSummary(id) == nil else { return }
            Task { [weak self] in
                guard await shared.summary(for: id) != nil, let self else { return }
                self.reconfigure([.communityComment(id)])
            }
        case .communityAction(let kind):
            let shown: TVCommunityActionCard.Kind
            if kind == "more" {
                shown = TraktCommunity.shared.isUnlocked ? .seeAll(community.commentCount) : .unlock(community.commentCount)
            } else {
                shown = .write
            }
            if let existing = cell.hosted as? TVCommunityActionCard, existing.slot == kind {
                existing.apply(shown)
            } else {
                let card = TVCommunityActionCard(shown)
                card.slot = kind
                card.addAction(UIAction { [weak self] _ in self?.selectCommunityAction(kind) }, for: .primaryActionTriggered)
                cell.host(card)
            }
        default:
            break
        }
    }

    func aspect(_ id: String) -> TraktSentiments.Aspect? {
        guard let sentiments = community?.sentiments else { return nil }
        let parts = id.split(separator: ".")
        guard parts.count == 2, let index = Int(parts[1]) else { return nil }
        let list = parts[0] == "good" ? sentiments.good : sentiments.bad
        return list.indices.contains(index) ? list[index] : nil
    }

    func aspectChip(_ id: String) -> TVChipItem {
        let good = id.hasPrefix("good.")
        let text = aspect(id).map(TraktSentimentsTranslation.text) ?? ""
        return TVChipItem(
            id: id,
            title: "\(good ? "\u{1F44D}" : "\u{1F44E}")  \(text)",
            isTrakt: true,
            accessibilityLabel: "\(good ? TraktCommunityCopy.theGood : TraktCommunityCopy.theBad), \(text)"
        )
    }

    func selectAspect(_ id: String) {
        guard let aspect = aspect(id), let subject = community?.subject else { return }
        TVCommunityScreens.openAspect(aspect, on: subject, titleName: communityTitle, from: self)
    }

    func selectComment(_ id: Int) {
        guard let comment = community?.comments.first(where: { $0.id == id }) else { return }
        if comment.isSpoiler || TraktCommentText(comment.text).hasInlineSpoilers, !revealedComments.contains(id) {
            revealedComments.insert(id)
            reconfigure([.communityComment(id)])
            return
        }
        let isFree = community?.comments.prefix(TraktCommunity.freeCommentCount).contains { $0.id == id } ?? false
        TVCommunityScreens.openThread(comment, subject: community?.subject, titleName: communityTitle, isFree: isFree, from: self)
    }

    func selectCommunityAction(_ kind: String) {
        guard let subject = community?.subject else { return }
        switch kind {
        case "more":
            if TraktCommunity.shared.isUnlocked {
                TVCommunityScreens.openComments(on: subject, titleName: communityTitle, from: self)
            } else {
                ProAccess.shared.requestUnlock(.traktCommunity)
            }
        default:
            TVCommunityScreens.compose(.new(subject, titleName: communityTitle), from: self)
        }
    }
}
