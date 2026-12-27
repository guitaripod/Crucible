import CrucibleCore
import MidgarCore
import UIKit

extension PlaybackOffer {
    /// A player has closed over `host`. A moment later it shows what that led to: the announcement of the Pro Week after the first
    /// play, or the plans on the week's last day. A note that could not be shown stays due for the next time. A title watched to the
    /// end with no note to show is the peak a rating can be asked at; one that leads to a note speaks for that ending, so the two
    /// never share one.
    static func playerClosed(finished: Bool, over host: UIViewController?) {
        guard let host else { return }
        let outcome = afterPlaying()
        guard outcome != .nothing else {
            if finished { ReviewMoments.finishedTitle(over: host) }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard host.presentedViewController == nil, host.view.window != nil else { return }
            show(outcome, over: host)
        }
    }

    private static func show(_ outcome: Outcome, over host: UIViewController) {
        let access = ProAccess.shared
        switch outcome {
        case .nothing:
            break
        case .proWeekStarted(let endsAt):
            access.markProWeekAnnounced()
            MidgarLog.info("Pro Week announced after a playback", category: .store)
            host.present(ProWeekStartViewController(endsAt: endsAt, earlyPrice: access.earlyPrice), animated: true)
        case .proWeekLastDay:
            access.markProWeekLastDayNoticeShown()
            MidgarLog.info("Plans shown on the Pro Week's last day", category: .store)
            PaywallPresenter.showOffer(from: host, placement: .moment)
        }
    }
}
