import CrucibleCore
import Foundation

/// What the show or movie playing keeps for itself over Settings (`TitlePlaybackRules`): how each kind of stretch is
/// skipped, and what the credits and the end do. A show's episodes share one set of rules; a trailer or extra has none.
/// The player's This Show (or This Movie) menu, the title's page and Settings set them, and the session takes a change up
/// at once, wherever it was made.
extension PlaybackSession {
    /// The key the show (for an episode) or the title itself keeps its rules under; nil for an extra.
    package var titleRulesKey: String? {
        guard !request.isExtra else { return nil }
        return TitleRulesStore.key(ratingKey: request.showRatingKey ?? request.ratingKey)
    }

    package var titleRules: TitlePlaybackRules {
        if let keptTitleRules { return keptTitleRules }
        let rules = titleRulesKey.map { TitleRulesStore.rules(for: $0) } ?? TitlePlaybackRules()
        keptTitleRules = rules
        return rules
    }

    /// How `kind` is skipped now: this title's own mode, else Settings'.
    package func skipRule(for kind: SkipKind) -> MarkerTracker.Rule {
        Self.skipRule(for: kind, in: titleRules)
    }

    /// Changes this show's or movie's rules, then hands them to Up Next and to the skip control showing now.
    package func changeTitleRules(_ change: (inout TitlePlaybackRules) -> Void) {
        guard let key = titleRulesKey else { return }
        let name = request.isEpisode ? request.metadata?.showName : request.metadata?.title
        TitleRulesStore.update(key, name: name, isShow: request.isEpisode, change)
        titleRulesChanged()
    }

    /// Follows a change made anywhere (`TitleRulesStore.didChange`), such as the title's page in a split view or Settings.
    func observeTitleRules() {
        if let titleRulesObserver { NotificationCenter.default.removeObserver(titleRulesObserver) }
        titleRulesObserver = NotificationCenter.default.addObserver(forName: TitleRulesStore.didChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.titleRulesChanged() }
        }
    }

    /// Reads the rules again, then hands them to Up Next and to the skip control showing now.
    private func titleRulesChanged() {
        keptTitleRules = nil
        applyTitleRules()
        guard !isStopped, let position = absolutePosition else { return }
        evaluateMarkers(at: position)
    }

    /// Hands this title's credits and autoplay rules to Up Next; a rule it does not keep follows Settings.
    func applyTitleRules() {
        let rules = titleRules
        upNext.creditsMode = isTogether ? Self.skipRule(for: .credits, in: rules).mode.creditsMode : rules[.credits]?.creditsMode
        upNext.autoplaysNext = rules.autoplay
    }

    static func skipRule(for kind: SkipKind, in rules: TitlePlaybackRules) -> MarkerTracker.Rule {
        if let own = rules[kind] { return MarkerTracker.Rule(Together.skipping(own), isTitlesOwn: true) }
        return MarkerTracker.Rule(Together.skipping(SkipSettings.mode(for: kind)))
    }
}
