import CrucibleCore
import MidgarCore
@preconcurrency import UIKit

/// A label whose words may be out of focus. It takes the room its text needs either way, so nothing on a screen moves when the
/// viewer covers it, and words shown again come into focus where they stand.
package final class CoverableLabel: UILabel {
    private let haze = CALayer()
    private var isFocusing = false

    /// The label belongs to one thing for as long as it lives, so words that replace a stand-in come into focus even when the
    /// stand-in was not made from them, as a score's is not. A label in a cell that is used again leaves this off.
    package var showsOneThing = false
    /// Whether the label draws its text out of focus.
    package private(set) var isCovered = false

    package override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = false
        haze.isHidden = true
        haze.contentsGravity = .resize
        layer.addSublayer(haze)
    }

    @available(*, unavailable)
    package required init?(coder: NSCoder) { fatalError() }

    /// Shows `words` in the label's own font and colour, or as `styled` makes them look.
    package func show(_ words: CoverableText?, styled: ((String) -> NSAttributedString)? = nil) {
        let wasCovered = isCovered, before = attributedText?.string
        isCovered = words?.isCovered ?? false
        if let styled { attributedText = words.map { styled($0.text) } } else { text = words?.text }
        guard isCovered != wasCovered || isFocusing else { return }
        stopFocusing()
        let isSameText = words != nil && (showsOneThing || words.map { CoverableText($0.text, isCovered: true).text } == before)
        if wasCovered, !isCovered, isSameText, window != nil { comeIntoFocus() }
        setNeedsDisplay()
    }

    package override func drawText(in rect: CGRect) {
        guard isCovered || isFocusing else {
            hideHaze()
            return super.drawText(in: rect)
        }
        guard isCovered else { return }
        let sigma = SoftFocus.sigma(for: font)
        let reach = SoftFocus.reach(sigma)
        let picture = SoftFocus.picture(of: bounds.size, sigma: sigma, reach: reach) { super.drawText(in: CGRect(origin: .zero, size: bounds.size)) }
        place(picture, reach: reach)
    }

    /// The text at three distances from sharp, each fading into the next, and then the text itself.
    private func comeIntoFocus() {
        layoutIfNeeded()
        guard !UIAccessibility.isReduceMotionEnabled, bounds.width > 0 else {
            let fade = CATransition()
            fade.duration = 0.25
            layer.add(fade, forKey: "crucible.uncover")
            return
        }
        let sigma = SoftFocus.sigma(for: font)
        let reach = SoftFocus.reach(sigma)
        let screen = max(traitCollection.displayScale, 1)
        let steps: [(CGFloat, CGFloat)] = [(1, 1), (0.5, min(2, screen)), (0.18, screen)]
        var frames = haze.contents.map { [$0] } ?? []
        for (share, scale) in steps {
            SoftFocus.picture(of: bounds.size, sigma: sigma * share, reach: reach, scale: scale) { super.drawText(in: CGRect(origin: .zero, size: bounds.size)) }
                .map { frames.append($0) }
        }
        guard let last = frames.last, frames.count > 1 else { return }
        isFocusing = true
        place(last, reach: reach)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated { self?.finishFocusing() }
        }
        let focus = CAKeyframeAnimation(keyPath: "contents")
        focus.preferredFrameRateRange = MidgarFrameRate.motion.range()
        focus.values = frames
        focus.duration = 0.42
        focus.timingFunction = CAMediaTimingFunction(name: .easeOut)
        haze.add(focus, forKey: "crucible.focus")
        CATransaction.commit()
    }

    private func finishFocusing() {
        guard isFocusing else { return }
        isFocusing = false
        hideHaze()
        setNeedsDisplay()
    }

    private func stopFocusing() {
        isFocusing = false
        haze.removeAllAnimations()
    }

    private func place(_ picture: Any?, reach: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        haze.isHidden = picture == nil
        haze.contents = picture
        haze.frame = CGRect(x: -reach, y: -reach, width: ceil(bounds.width + 2 * reach), height: ceil(bounds.height + 2 * reach))
        CATransaction.commit()
    }

    private func hideHaze() {
        guard !haze.isHidden else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        haze.isHidden = true
        haze.contents = nil
        CATransaction.commit()
    }
}
