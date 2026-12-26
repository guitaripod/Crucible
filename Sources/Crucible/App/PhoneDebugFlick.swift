#if DEBUG
import MidgarCore
import QuartzCore
import UIKit

/// Drives a list the way a finger's fling does: every frame moves the offset along a decelerating curve, so the list builds,
/// sizes and recycles rows at the pace a thumb makes it, which the scroll view's own animated jump does not.
@MainActor
final class PhoneDebugFlick: NSObject {
    private static var running: PhoneDebugFlick?

    private let list: UIScrollView
    private let from: CGFloat
    private let to: CGFloat
    private let duration: TimeInterval
    private let finished: () -> Void
    private var link: CADisplayLink?
    private var began: CFTimeInterval = 0

    private init(list: UIScrollView, from: CGFloat, to: CGFloat, duration: TimeInterval, finished: @escaping () -> Void) {
        self.list = list
        self.from = from
        self.to = to
        self.duration = duration
        self.finished = finished
    }

    /// Flicks the list down to `place` (0 to 1 of its length) and back to the top, `rounds` times, naming each leg in the frame
    /// watch's report as `flick down 1` and `flick up 1`.
    static func run(on list: UIScrollView, to place: Double, rounds: Int) {
        let top = -list.adjustedContentInset.top
        let end = max(top, list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom)
        let far = top + (end - top) * CGFloat(min(max(place, 0), 1))
        down(list, top: top, far: far, round: 1, rounds: rounds)
    }

    private static func down(_ list: UIScrollView, top: CGFloat, far: CGFloat, round: Int, rounds: Int) {
        fling(list, from: top, to: far, name: "down \(round)") {
            up(list, top: top, far: far, round: round, rounds: rounds)
        }
    }

    private static func up(_ list: UIScrollView, top: CGFloat, far: CGFloat, round: Int, rounds: Int) {
        fling(list, from: far, to: top, name: "up \(round)") {
            if round < rounds { down(list, top: top, far: far, round: round + 1, rounds: rounds) }
        }
    }

    private static func fling(_ list: UIScrollView, from: CGFloat, to: CGFloat, name: String, then next: @escaping () -> Void) {
        PhoneFrameWatch.shared.disregardWhatJustRan()
        running = PhoneDebugFlick(list: list, from: from, to: to, duration: 1.1) {
            PhoneFrameWatch.shared.report("flick \(name)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: next)
        }
        running?.start()
    }

    private func start() {
        let link = CADisplayLink(target: self, selector: #selector(step))
        link.preferredFrameRateRange = MidgarFrameRate.motion.range()
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        if began == 0 { began = link.timestamp }
        let progress = min((link.timestamp - began) / duration, 1)
        let eased = 1 - pow(1 - progress, 3)
        list.contentOffset.y = from + (to - from) * CGFloat(eased)
        guard progress >= 1 else { return }
        link.invalidate()
        self.link = nil
        finished()
    }
}
#endif
