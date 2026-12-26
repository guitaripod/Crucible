#if DEBUG
import MidgarCore
import QuartzCore
import UIKit

/// Runs a list downwards at a steady speed for a while, as a thumb that flings again and again does, following it as pages arrive,
/// and counts what a person would see go wrong on the way: cards without their picture, cards that lose the picture they had
/// (a flash), cards already placed that move (a jump), and frames spent waiting at the end of what is loaded (a stop).
@MainActor
final class PhoneDebugRush: NSObject {
    private struct Seen {
        let artwork: String
        let hasPicture: Bool
        let frame: CGRect
    }

    private static var running: PhoneDebugRush?

    private let list: UICollectionView
    private let speed: CGFloat
    private let duration: TimeInterval
    private var link: CADisplayLink?
    private var began: CFTimeInterval = 0
    private var last: CFTimeInterval = 0
    private var offset: CGFloat
    private var seen: [IndexPath: Seen] = [:]
    private var cardFrames = 0
    private var blankFrames = 0
    private var flashes = 0
    private var jumps = 0
    private var stops = 0

    private init(list: UICollectionView, speed: CGFloat, duration: TimeInterval) {
        self.list = list
        self.speed = speed
        self.duration = duration
        offset = list.contentOffset.y
    }

    /// Runs `list` at `speed` points a second (negative goes back up) for `duration` seconds and logs what it saw.
    static func run(on list: UICollectionView, speed: CGFloat, for duration: TimeInterval) {
        PhoneFrameWatch.shared.report("until the rush")
        PhoneFrameWatch.shared.disregardWhatJustRan()
        let rush = PhoneDebugRush(list: list, speed: speed, duration: duration)
        running = rush
        let link = CADisplayLink(target: rush, selector: #selector(step))
        link.preferredFrameRateRange = MidgarFrameRate.motion.range()
        link.add(to: .main, forMode: .common)
        rush.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        if began == 0 {
            began = link.timestamp
            last = link.timestamp
        }
        look()
        let top = -list.adjustedContentInset.top
        let end = max(top, list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom)
        let wanted = offset + speed * CGFloat(link.timestamp - last)
        last = link.timestamp
        offset = min(max(wanted, top), end)
        if wanted > end { stops += 1 }
        list.contentOffset.y = offset
        guard link.timestamp - began >= duration else { return }
        link.invalidate()
        self.link = nil
        report()
        Self.running = nil
    }

    /// Compares the cards on screen with how they stood a frame ago.
    private func look() {
        var now: [IndexPath: Seen] = [:]
        for cell in list.visibleCells {
            guard let card = cell.contentView as? PosterContentView, let artwork = card.debugArtwork, let path = list.indexPath(for: cell),
                  cell.frame.intersects(list.bounds) else { continue }
            let current = Seen(artwork: artwork, hasPicture: card.debugHasPicture, frame: cell.frame)
            now[path] = current
            cardFrames += 1
            if !current.hasPicture { blankFrames += 1 }
            guard let before = seen[path], before.artwork == artwork else { continue }
            if before.hasPicture, !current.hasPicture { flashes += 1 }
            if abs(before.frame.minY - current.frame.minY) > 0.5 || abs(before.frame.width - current.frame.width) > 0.5 { jumps += 1 }
        }
        seen = now
    }

    private func report() {
        let blank = cardFrames == 0 ? 0 : Double(blankFrames) / Double(cardFrames) * 100
        let items = (0..<list.numberOfSections).map(list.numberOfItems(inSection:)).max() ?? 0
        PhoneFrameWatch.shared.report("the rush at \(Int(speed)) points a second")
        MidgarLog.notice(
            "Rush: \(items) cards loaded, \(String(format: "%.1f", blank)) % of card frames without a picture, \(flashes) flashes, \(jumps) jumps, \(stops) frames stopped at the end",
            category: .lifecycle
        )
    }
}
#endif
