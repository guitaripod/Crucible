import CrucibleCore
import CrucibleWeb
import Foundation
import Kiln
import MidgarCore

/// A scheduled web broadcast or premiere that has not begun: the player waits with its countdown and asks the site again on
/// `WebUpcoming`'s schedule, and plays the broadcast as soon as the site has it live.
extension PlayerScreen {
    /// Shows the waiting card for `entry`, which starts at `startsAt` (nil when the site named no time), or moves the card
    /// already up to a start time learned since.
    func presentUpcoming(_ entry: WebEntry, startsAt: Date?) {
        guard !closed, let window else { return }
        revealTask?.cancel()
        preroll?.removeFromSuperview()
        preroll = nil
        if let waiting {
            waiting.refresh(startsAt: startsAt, now: Date())
        } else {
            let card = UpcomingCard(entry: entry, startsAt: startsAt)
            card.onCheck = { [weak self] in self?.checkUpcoming() }
            card.onLeave = { [weak self] in self?.close() }
            waiting = card
            addSubview(card)
            card.appearNow()
            window.focus.focus(card, animated: false)
            MidgarLog.notice("Waiting for a scheduled web video to begin (\(entry.id))", category: .playback)
        }
        chrome.reset(0)
        setNeedsLayout()
        scheduleUpcomingCheck()
    }

    /// Stops waiting: the broadcast has begun, or the player is leaving.
    func dismissUpcoming() {
        waitingTask?.cancel()
        waitingTask = nil
        waiting?.removeFromSuperview()
        waiting = nil
    }

    /// Asks the site now, as Check Now does.
    func checkUpcoming() {
        resolveWeb(fresh: true, at: nil)
    }

    /// Redraws the countdown each second and asks the site whenever `WebUpcoming` says the next ask is due.
    private func scheduleUpcomingCheck() {
        waitingTask?.cancel()
        waitingTask = Task { [weak self] in
            guard let self else { return }
            var askAt = Date().addingTimeInterval(WebUpcoming.recheckInterval(startsAt: self.waiting?.startsAt, now: Date()))
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, !self.closed, let card = self.waiting else { return }
                let now = Date()
                card.refresh(startsAt: card.startsAt, now: now)
                if now >= askAt {
                    askAt = now.addingTimeInterval(WebUpcoming.recheckInterval(startsAt: card.startsAt, now: now))
                    self.checkUpcoming()
                }
            }
        }
    }
}
