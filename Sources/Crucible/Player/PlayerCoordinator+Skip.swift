import AVKit
import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import UIKit

/// Skip Intro, Recap and Credits on the picture: the button that offers one and the toast that takes one back.
extension PlayerCoordinator {
    func showSkipToast(returningTo position: Double) {
        guard let host = playerVC?.contentOverlayView else { return }
        removeSkipToast(animated: false)
        let toast = SkipToastView(message: String(localized: "Skipped intro")) { [weak self] in
            Haptics.light()
            self?.viewerActed()
            self?.undoSkip(returningTo: position)
        }
        toast.present(in: host, above: deck)
        skipToast = toast
    }

    private func undoSkip(returningTo position: Double) {
        removeSkipToast(animated: true)
        removeSkipButton()
        session.undoAutoSkip(returnTo: position)
    }

    func removeSkipToast(animated: Bool) {
        skipToast?.dismiss(animated: animated)
        skipToast = nil
    }

    func showSkipButton(for marker: SkipMarker, progress: Double) {
        let target = marker.endSecs
        shownSkip = (marker.title, target, SkipKind(marker.kind))
        deck?.show(skip: PlayerDeck.Skip(
            title: marker.title,
            compactTitle: Self.compactSkipTitle(marker.title),
            progress: progress
        ))
        showFloatingSkip(title: marker.title, progress: progress)
    }

    /// Where no deck is on screen, on an iPad and on an iPhone held flat, the skip floats over the system player above its
    /// transport, as it did before the deck: the deck is only laid out under a fold.
    private func showFloatingSkip(title: String, progress: Double) {
        guard screen == nil || surface != nil, let host = playerVC?.contentOverlayView else { return }
        let pill: SkipPillView
        if let floatingSkip {
            pill = floatingSkip
        } else {
            pill = SkipPillView()
            pill.onTap = { [weak self] in self?.performShownSkip() }
            pill.menuElements = { [weak self] in self?.skipRuleMenu() ?? [] }
            pill.onMenu = { [weak self] open in self?.surface?.menuIs(open: open) }
            pill.present(in: host)
            floatingSkip = pill
        }
        pill.update(title: title, accessibilityTitle: title, progress: progress)
    }

    /// The short word the skip falls back to on a narrow deck: "Skip Intro" becomes "Skip".
    private static func compactSkipTitle(_ title: String) -> String {
        title.split(separator: " ").first.map(String.init) ?? title
    }

    func skip(to target: Double) {
        removeSkipButton()
        session.seek(toAbsolute: target)
    }

    func removeSkipButton() {
        shownSkip = nil
        deck?.show(skip: nil)
        floatingSkip?.dismiss(animated: true)
        floatingSkip = nil
    }
}
