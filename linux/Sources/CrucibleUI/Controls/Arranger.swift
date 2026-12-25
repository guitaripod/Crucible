import Foundation
import Kiln

/// Puts the buttons or rows of a container in another order by hand. Holding one down, with the mouse, a finger, Enter or a
/// gamepad's A, makes them all jiggle with that one picked up: the pointer drags it, the arrows move it a place at a time,
/// Enter or A puts it down or picks up another, and Escape, or the focus leaving the container, ends it. The container keeps
/// the order; this only asks for the next one and moves the views there.
@MainActor
public final class Arranger {
    /// Which way the views run: across the lines of a flow, or down a list.
    public enum Axis {
        case across, down
    }

    private static let holdDelay = Duration.milliseconds(420)
    private static let slop: Float = 8
    private static let settle = Animation.spring(response: 0.3, dampingFraction: 0.86)

    /// Whether holding a view starts arranging.
    public var isEnabled = false
    public private(set) var isArranging = false
    /// The view that is picked up.
    public private(set) var carriedID: String?

    /// The ids that can move, in the order they stand in now.
    var ids: () -> [String] = { [] }
    var view: (String) -> View? = { _ in nil }
    /// Stands the views in a new order; the container lays itself out in it.
    var apply: ([String]) -> Void = { _ in }
    /// A view was put down, or moved a place, in a new order worth keeping.
    var onMove: ([String]) -> Void = { _ in }
    /// Arranging started or ended, or another view was picked up.
    var onChange: () -> Void = {}

    private unowned let host: View
    private let axis: Axis
    private var slides: [String: (x: Animated, y: Animated)] = [:]
    private var clock: Float = 0
    private var pressedID: String?
    private var pressStart = Point(x: 0, y: 0)
    private var pointer = Point(x: 0, y: 0)
    private var grab = Point(x: 0, y: 0)
    private var isDragging = false
    private var orderBeforeDrag: [String] = []
    private var holding: Task<Void, Never>?
    /// The press turned into a hold or a drag, so letting go is not a click.
    private var consumedPress = false

    init(host: View, axis: Axis) {
        self.host = host
        self.axis = axis
    }

    // MARK: Starting and ending

    public func begin(carrying id: String? = nil) {
        guard isEnabled, !isArranging else { return }
        isArranging = true
        carriedID = id
        clock = 0
        if let id, let view = view(id) { host.window?.focus.focus(view, animated: true, reveal: false) }
        onChange()
        host.startAnimating()
    }

    public func end() {
        guard isArranging else { return }
        holding?.cancel()
        if isDragging { drop() }
        isArranging = false
        carriedID = nil
        onChange()
        for id in ids() { view(id)?.translation = .zero }
        slides = [:]
        host.setNeedsDisplay()
    }

    /// Enter, A or a hold on a view while arranging: puts down what is carried, or picks up `view`.
    func toggle(_ view: View) {
        guard isArranging, let id = id(of: view) else { return }
        carriedID = carriedID == id ? nil : id
        onChange()
    }

    /// The hold a key or a gamepad's A made.
    func held(_ view: View) {
        guard let id = id(of: view) else { return }
        isArranging ? toggle(view) : begin(carrying: id)
    }

    /// Whether `view` is one of those that move.
    func takes(_ view: View) -> Bool { id(of: view) != nil }

    func canHold(_ view: View) -> Bool { isEnabled && !isArranging && id(of: view) != nil }

    private func id(of view: View) -> String? {
        ids().first { self.view($0) === view }
    }

    // MARK: Pointer

    func pressed(_ view: View, at point: Point) {
        consumedPress = false
        guard isEnabled, let id = id(of: view) else { return }
        pressedID = id
        pressStart = point
        pointer = point
        holding?.cancel()
        guard !isArranging else { return }
        holding = Task { [weak self] in
            try? await Task.sleep(for: Self.holdDelay)
            guard !Task.isCancelled, let self, self.pressedID == id else { return }
            self.consumedPress = true
            self.begin(carrying: id)
        }
    }

    func dragged(to point: Point) {
        pointer = point
        guard let id = pressedID, let view = view(id) else { return }
        if !isDragging {
            guard hypotf(point.x - pressStart.x, point.y - pressStart.y) > Self.slop else { return }
            guard isArranging else {
                holding?.cancel()
                return
            }
            isDragging = true
            consumedPress = true
            orderBeforeDrag = ids()
            let frame = view.layoutFrameInWindow
            grab = Point(x: pressStart.x - frame.midX, y: pressStart.y - frame.midY)
            carriedID = id
            host.bringSubviewToFront(view)
            onChange()
        }
        follow(id, view)
    }

    /// Ends a press; returns whether it was a hold or a drag rather than a click.
    func released() -> Bool {
        holding?.cancel()
        pressedID = nil
        defer { consumedPress = false }
        if isDragging {
            drop()
        } else if isArranging, carriedID != nil {
            carriedID = nil
            onChange()
        }
        return consumedPress || isArranging
    }

    /// Keeps the dragged view under the pointer and gives it the place its middle has reached.
    private func follow(_ id: String, _ view: View) {
        let middle = Point(x: pointer.x - grab.x, y: pointer.y - grab.y)
        var order = ids()
        if let from = order.firstIndex(of: id), let to = place(for: middle, from: from, in: order) {
            order.remove(at: from)
            order.insert(id, at: to)
            restand(order, except: id)
        }
        let frame = view.layoutFrameInWindow
        slides[id] = (Animated(axis == .down ? 0 : middle.x - frame.midX), Animated(middle.y - frame.midY))
        host.startAnimating()
    }

    /// The place a view dragged to `middle` takes: that of the view it is over, once it is past the middle of it.
    private func place(for middle: Point, from: Int, in order: [String]) -> Int? {
        for (index, id) in order.enumerated() where index != from {
            guard let frame = view(id)?.layoutFrameInWindow else { continue }
            switch axis {
            case .down:
                guard middle.y >= frame.minY, middle.y <= frame.maxY else { continue }
                if index > from ? middle.y > frame.midY : middle.y < frame.midY { return index }
            case .across:
                guard middle.y >= frame.minY, middle.y <= frame.maxY, middle.x >= frame.minX, middle.x <= frame.maxX else { continue }
                if index > from ? middle.x > frame.midX : middle.x < frame.midX { return index }
            }
        }
        return nil
    }

    private func drop() {
        isDragging = false
        if let id = carriedID, let slide = slides[id] {
            var landing = slide
            landing.x.set(0, animation: Self.settle)
            landing.y.set(0, animation: Self.settle)
            slides[id] = landing
        }
        carriedID = nil
        let order = ids()
        if order != orderBeforeDrag { onMove(order) }
        onChange()
        host.startAnimating()
    }

    // MARK: Keys

    /// Arrows move what is carried, and Escape ends arranging. Returns whether it took the key.
    func keyPressed(_ event: KeyEvent) -> Bool {
        guard isArranging else { return false }
        if event.key == .escape || event.key == .back {
            end()
            return true
        }
        guard let direction = event.key.direction, let carriedID else { return false }
        switch (axis, direction) {
        case (.across, .left), (.down, .up): step(carriedID, by: -1)
        case (.across, .right), (.down, .down): step(carriedID, by: 1)
        default: break
        }
        return true
    }

    private func step(_ id: String, by offset: Int) {
        var order = ids()
        guard let index = order.firstIndex(of: id), order.indices.contains(index + offset) else { return }
        order.swapAt(index, index + offset)
        restand(order, except: nil)
        onMove(order)
        if let view = view(id) { host.reveal(view.frame, of: view, animated: true) }
    }

    // MARK: Motion

    /// Stands the views in `order` and lets each slide there from where it was; `held` follows the pointer instead.
    private func restand(_ order: [String], except held: String?) {
        let before = Dictionary(uniqueKeysWithValues: order.compactMap { id in view(id).map { (id, $0.frame) } })
        apply(order)
        host.layoutIfNeeded()
        for id in order where id != held {
            guard let old = before[id], let now = view(id)?.frame, old != now else { continue }
            let from = slides[id]
            var slide = (x: Animated(old.x - now.x + (from?.x.value ?? 0)), y: Animated(old.y - now.y + (from?.y.value ?? 0)))
            slide.x.set(0, animation: Self.settle)
            slide.y.set(0, animation: Self.settle)
            slides[id] = slide
        }
        host.startAnimating()
    }

    /// Moves every view for one frame; the container calls it from its own `advanceAnimations`.
    func advance(_ dt: Float) -> Bool {
        guard isArranging || !slides.isEmpty else { return false }
        clock += dt
        for (index, id) in ids().enumerated() {
            guard let view = view(id) else { continue }
            var shift = Point(x: 0, y: 0)
            if var slide = slides[id] {
                _ = slide.x.advance(dt)
                _ = slide.y.advance(dt)
                shift = Point(x: slide.x.value, y: slide.y.value)
                let isDone = !slide.x.isAnimating && !slide.y.isAnimating && !(isDragging && id == carriedID)
                slides[id] = isDone ? nil : slide
            }
            if isArranging, id != carriedID, !Animation.reduceMotion {
                let jiggle = jiggle(index)
                shift = Point(x: shift.x + jiggle.x, y: shift.y + jiggle.y)
            }
            view.translation = shift
        }
        return isArranging || !slides.isEmpty
    }

    /// Where the view at `index` is on its small round trip, every view on its own beat.
    private func jiggle(_ index: Int) -> Point {
        let reach = Theme.current.metrics.tv(3)
        let turn = (clock * (3.6 + Float(index % 3) * 0.35) + Float(index) * 0.37) * 2 * .pi
        return Point(x: sinf(turn) * reach * 0.8, y: cosf(turn) * reach)
    }
}
