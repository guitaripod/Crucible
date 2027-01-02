import CrucibleCore
import CrucibleStats
import MidgarCore
import UIKit

extension TVAppCoordinator {
    /// Watches for the moments Crucible Pro speaks up: the end of a playback, where the Pro Week is announced and its last day told,
    /// and the last days of a free trial.
    func installProMoments() {
        TVPlayerCoordinator.onEnded = { [weak self] finishedAnItem in
            self?.playbackEnded(finishedAnItem: finishedAnItem)
        }
        proMomentObserver = ProAccess.shared.observe { [weak self] _ in
            Task { await self?.presentTrialNoticeIfDue() }
        }
    }

    func removeProMoments() {
        TVPlayerCoordinator.onEnded = nil
        if let proMomentObserver { ProAccess.shared.stopObserving(proMomentObserver) }
        proMomentObserver = nil
    }

    /// A trial about to end outranks every other note, so only one of them speaks after a playback.
    private func playbackEnded(finishedAnItem: Bool) {
        Task {
            if await presentTrialNoticeIfDue() { return }
            presentNoteIfDue(finishedAnItem: finishedAnItem)
        }
    }

    /// Shows the trial note when a trial ends within two days and the viewer has not seen it for that end date. Reports whether it
    /// was shown.
    @discardableResult
    func presentTrialNoticeIfDue() async -> Bool {
        guard canPresentProMoment, ProAccess.shared.status.entitlement?.isTrial == true else { return false }
        let week = await StatsManager.shared.store?.homeWeekSummaryOrNil()
        guard let moment = ProTVMoments.trialEnding(status: ProAccess.shared.status, weekWatchSeconds: week?.thisWeekSeconds) else { return false }
        return present(moment)
    }

    /// A trial viewer hears once, after a finished video, what the trial unlocked. A free viewer is told about the Pro Week after the
    /// play that began it, and once more on its last day.
    private func presentNoteIfDue(finishedAnItem: Bool) {
        let access = ProAccess.shared
        if finishedAnItem, let moment = ProTVMoments.firstFinish(status: access.status, isStoreBacked: access.isStoreBacked, isDemo: DemoMode.shared.isActive) {
            present(moment)
            return
        }
        switch PlaybackOffer.afterPlaying() {
        case .nothing:
            break
        case .proWeekStarted(let endsAt):
            guard show(ProTVMoments.proWeekStarted(endsAt: endsAt, earlyPrice: access.earlyPrice)) else { return }
            access.markProWeekAnnounced()
        case .proWeekLastDay(let endsAt):
            guard show(ProTVMoments.proWeekLastDay(endsAt: endsAt)) else { return }
            access.markProWeekLastDayNoticeShown()
        }
    }

    /// Only the main screens qualify: nothing is presented over them, so a note never lands on the player, the paywall or another
    /// alert, and never in the demo unless it previews the free version.
    private var canPresentProMoment: Bool {
        guard !DemoMode.shared.isActive || DemoMode.shared.previewsFreeVersion,
              let root = window.rootViewController as? TVRootTabBarController else { return false }
        return root.presentedViewController == nil
    }

    /// Shows a moment that appears once, and remembers it.
    @discardableResult
    private func present(_ moment: ProMoment) -> Bool {
        let ledger = ProMomentLedger()
        guard !ledger.hasShown(moment.kind), show(moment) else { return false }
        ledger.markShown(moment.kind)
        return true
    }

    private func show(_ moment: ProMoment) -> Bool {
        guard canPresentProMoment, let presenter = topViewController else { return false }
        let alert = UIAlertController(title: moment.title, message: moment.message, preferredStyle: .alert)
        let action = UIAlertAction(title: moment.actionTitle, style: .default) { [weak self] _ in self?.perform(moment.action) }
        alert.addAction(action)
        if moment.action != .acknowledge {
            alert.addAction(UIAlertAction(title: String(localized: "Not Now"), style: .cancel))
        }
        alert.preferredAction = action
        presenter.present(alert, animated: true)
        MidgarLog.notice("Pro moment shown: \(moment.kind)", category: .store)
        return true
    }

    private func perform(_ action: ProMoment.Action) {
        switch action {
        case .openStatistics: router.showStatistics(entry: .yearRecap)
        case .seePro: presentPaywall(PaywallRequest(placement: .moment)) { _ in }
        case .acknowledge: break
        }
    }
}
