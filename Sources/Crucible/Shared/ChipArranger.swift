import CrucibleCore
import CrucibleDesign
import UIKit

/// Moves the buttons of a scrolling row by hand. Touching and holding one makes them all wiggle with the held one under the
/// finger; it can be dragged on at once or let go and any other picked up, until Done.
@MainActor
final class ChipArranger: NSObject, UIGestureRecognizerDelegate {
    private static let holdToStart = 0.42
    private static let holdToLift = 0.12
    private static let edge: CGFloat = 44
    private static let slop: CGFloat = 8

    private(set) var isArranging = false
    var isEnabled = false {
        didSet { hold.isEnabled = isEnabled }
    }
    /// A chip was let go in a new place.
    var onMove: (() -> Void)?
    /// Wiggling started or ended.
    var onArranging: ((Bool) -> Void)?

    private let scrollView: UIScrollView
    private let stack: UIStackView
    private let hold = UILongPressGestureRecognizer()
    private var lifted: UIView?
    private var grab: CGFloat = 0
    private var startIndex = 0
    private var liftPoint: CGPoint = .zero
    private var isDragging = false
    private var scrolling: Task<Void, Never>?

    init(scrollView: UIScrollView, stack: UIStackView) {
        self.scrollView = scrollView
        self.stack = stack
        super.init()
        hold.minimumPressDuration = Self.holdToStart
        hold.isEnabled = false
        hold.delegate = self
        hold.addTarget(self, action: #selector(held))
        scrollView.addGestureRecognizer(hold)
    }

    deinit { scrolling?.cancel() }

    func begin() {
        guard isEnabled, !isArranging else { return }
        isArranging = true
        hold.minimumPressDuration = Self.holdToLift
        for (index, chip) in stack.arrangedSubviews.enumerated() {
            chip.isUserInteractionEnabled = false
            Wiggle.start(chip, index: index)
        }
        Haptics.medium()
        onArranging?(true)
    }

    func end() {
        guard isArranging else { return }
        drop()
        isArranging = false
        hold.minimumPressDuration = Self.holdToStart
        for chip in stack.arrangedSubviews {
            chip.isUserInteractionEnabled = true
            Wiggle.stop(chip)
        }
        onArranging?(false)
    }

    /// Moves one chip by `offset` places without a finger, for VoiceOver. False at either end of the row.
    func step(_ chip: UIView, by offset: Int) -> Bool {
        guard let index = stack.arrangedSubviews.firstIndex(of: chip), stack.arrangedSubviews.indices.contains(index + offset) else { return false }
        stack.insertArrangedSubview(chip, at: index + offset)
        onMove?()
        return true
    }

    /// The gesture recogniser's target: it has no closure of its own.
    @objc private func held() {
        let point = hold.location(in: stack)
        switch hold.state {
        case .began:
            guard let chip = chip(at: point) else { return }
            begin()
            lift(chip, at: point)
        case .changed:
            noteDrag()
            if isDragging { follow(point) }
        case .ended, .cancelled, .failed:
            drop()
        default:
            break
        }
    }

    private func chip(at point: CGPoint) -> UIView? {
        stack.arrangedSubviews.first { $0.frame.insetBy(dx: -Theme.Space.xs / 2, dy: -Theme.Space.xs).contains(point) }
    }

    private func lift(_ chip: UIView, at point: CGPoint) {
        lifted = chip
        grab = point.x - chip.center.x
        liftPoint = hold.location(in: nil)
        isDragging = false
        startIndex = stack.arrangedSubviews.firstIndex(of: chip) ?? 0
        chip.layer.zPosition = 1
        Wiggle.stop(chip)
        UIView.animate(withDuration: 0.18, delay: 0, options: [.beginFromCurrentState]) {
            chip.transform = CGAffineTransform(scaleX: 1.08, y: 1.08)
        }
        startScrolling()
    }

    /// Lets a chip leave its place once the finger has travelled: a hold near an end of the row moves nothing by itself.
    private func noteDrag() {
        let point = hold.location(in: nil)
        if hypot(point.x - liftPoint.x, point.y - liftPoint.y) > Self.slop { isDragging = true }
    }

    private func follow(_ point: CGPoint) {
        guard let chip = lifted else { return }
        let wanted = point.x - grab
        place(chip, at: wanted)
        let chips = stack.arrangedSubviews
        guard let index = chips.firstIndex(of: chip) else { return }
        let half = chip.bounds.width / 2
        if index + 1 < chips.count, wanted + half > chips[index + 1].center.x {
            swap(chip, to: index + 1, wanted: wanted)
        } else if index > 0, wanted - half < chips[index - 1].center.x {
            swap(chip, to: index - 1, wanted: wanted)
        }
    }

    private func swap(_ chip: UIView, to index: Int, wanted: CGFloat) {
        Haptics.selection()
        stack.insertArrangedSubview(chip, at: index)
        let settle = { self.stack.layoutIfNeeded() }
        if UIAccessibility.isReduceMotionEnabled {
            settle()
        } else {
            UIView.animate(withDuration: 0.24, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: settle)
        }
        chip.layer.removeAnimation(forKey: "position")
        place(chip, at: wanted)
    }

    private func place(_ chip: UIView, at wanted: CGFloat) {
        chip.transform = CGAffineTransform(translationX: wanted - chip.center.x, y: 0).scaledBy(x: 1.08, y: 1.08)
    }

    private func drop() {
        scrolling?.cancel()
        scrolling = nil
        guard let chip = lifted else { return }
        lifted = nil
        let index = stack.arrangedSubviews.firstIndex(of: chip) ?? 0
        UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState]) {
            chip.transform = .identity
        } completion: { [weak self] _ in
            chip.layer.zPosition = 0
            if self?.isArranging == true { Wiggle.start(chip, index: index) }
        }
        if index != startIndex {
            Haptics.light()
            onMove?()
        }
    }

    /// Runs the row along while a chip is held near either end of it.
    private func startScrolling() {
        scrolling?.cancel()
        scrolling = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(8))
                self?.scrollStep()
            }
        }
    }

    private func scrollStep() {
        guard lifted != nil, isDragging else { return }
        let inset = scrollView.adjustedContentInset
        let x = hold.location(in: scrollView).x - scrollView.contentOffset.x
        let leading = inset.left + Self.edge
        let trailing = scrollView.bounds.width - inset.right - Self.edge
        let pull = x < leading ? x - leading : x > trailing ? x - trailing : 0
        guard pull != 0 else { return }
        let lowest = -inset.left
        let highest = max(lowest, scrollView.contentSize.width + inset.right - scrollView.bounds.width)
        let next = min(highest, max(lowest, scrollView.contentOffset.x + max(-6, min(6, pull / 8))))
        guard next != scrollView.contentOffset.x else { return }
        scrollView.contentOffset.x = next
        follow(hold.location(in: stack))
    }

    /// Lets the row scroll until a chip is picked up, and holds it still from then on.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        false
    }
}
