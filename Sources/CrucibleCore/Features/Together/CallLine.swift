import Foundation
import MidgarCore

/// A group that lives in a call between Apple devices. No server keeps it, so everyone plays their own copy from their own server, whichever
/// kind that is, and the titles are told apart by what they are.
///
/// The system keeps the playhead of two or more. It has whoever is alone wait some ten seconds for company before anything runs, so this line
/// gives the orders itself until someone comes, and again once everyone else is gone.
@MainActor
final class CallLine: TogetherLine {
    /// How long the others may take to be seen by someone who came to them, before they are taken for gone.
    private static let arrival: Duration = .seconds(3)

    var onNews: (@MainActor (TogetherNews) -> Void)?

    private let call: any SharedCall
    private let titles: CalledTitles
    /// The title this device is in.
    private var current: String?
    private var turning: Task<Void, Never>?
    private var arriving: Task<Void, Never>?
    private var order = TogetherOrder.hold(place: 0)
    /// Whether the call keeps the playhead.
    private var hasCompany = false
    /// What the call waits to hear once this device's picture could run.
    private var owed: [@MainActor () -> Void] = []
    private var isStalled = false

    init(call: any SharedCall, titles: CalledTitles) {
        self.call = call
        self.titles = titles
    }

    /// Comes into the call's group: with the title this device offered to it, or with its own copy of what the others watch.
    func open(with offered: (ratingKey: String, place: Double)?) async throws {
        call.onNews = { [weak self] in self?.hear($0) }
        call.join()
        let title = call.title
        hasCompany = offered == nil || call.others > 0
        onNews?(.joined(TogetherGroup(id: call.id, name: title.name, people: [], unnamed: call.others)))
        if let offered { return begin(title, as: offered.ratingKey, at: offered.place, runs: true) }
        arriving = Task { [weak self] in
            try? await Task.sleep(for: Self.arrival)
            guard !Task.isCancelled, let self else { return }
            count(call.others)
        }
        guard let copy = try await titles.copy(of: title) else { throw Together.Trouble.over(.missing(title.name)) }
        guard current == nil, turning == nil else { return }
        begin(title, as: copy, at: title.place, runs: false)
    }

    private func begin(_ title: CalledTitle, as ratingKey: String, at place: Double, runs: Bool) {
        current = title.identifier
        order = .gather(place: place)
        onNews?(.title(ratingKey: ratingKey, place: place))
        guard hasCompany else { return }
        call.follow(title.identifier, from: .hold(place: place))
        if runs { call.run() }
    }

    func canShow(_ ratingKey: String) -> Bool { true }

    /// Turns everyone to `ratingKey`, unless they went there by themselves: after an episode every device goes on to the next.
    func show(_ ratingKey: String, at place: Double) {
        turn { [self] in
            let title = try await titles.title(ratingKey, at: place)
            guard !Task.isCancelled else { return }
            current = title.identifier
            if title.identifier != call.title.identifier { call.title = title }
            begin(title, as: ratingKey, at: place, runs: true)
        }
    }

    private func followOthers(to title: CalledTitle) {
        guard title.identifier != current else { return }
        turn { [self] in
            let copy = try await titles.copy(of: title)
            guard !Task.isCancelled else { return }
            guard let copy else { throw Together.Trouble.over(.missing(title.name)) }
            begin(title, as: copy, at: title.place, runs: false)
        }
    }

    private func turn(_ step: @escaping @MainActor () async throws -> Void) {
        turning?.cancel()
        settle()
        turning = Task { [weak self] in
            do { try await step() } catch {
                guard !Task.isCancelled else { return }
                MidgarLog.error("The group's title is not here: \(error)", category: .playback)
                if case Together.Trouble.over(let end) = error { self?.onNews?(.over(end)) } else { self?.onNews?(.over(.left)) }
            }
        }
    }

    // MARK: What the viewer wants

    func ask(_ wish: TogetherWish) {
        recover()
        guard hasCompany else { return give(order(for: wish)) }
        switch wish {
        case .run: call.run()
        case .hold: call.hold()
        case .move(let place): call.move(to: place)
        }
        if settle() { call.recall() }
    }

    /// What a group of one does next.
    private func order(for wish: TogetherWish) -> TogetherOrder {
        switch wish {
        case .run: .run(from: standing, at: TogetherClock.now)
        case .hold: .hold(place: standing)
        case .move(let place): if case .hold = order { .hold(place: place) } else { .gather(place: place) }
        }
    }

    func ready(at place: Double) {
        recover()
        settle()
        guard !hasCompany else { return }
        give(.run(from: place, at: TogetherClock.now))
    }

    func waiting(at place: Double) {
        guard hasCompany, !isStalled else { return }
        isStalled = true
        call.stall()
    }

    func leave() {
        turning?.cancel()
        arriving?.cancel()
        settle()
        call.onNews = nil
        call.leave()
    }

    private func recover() {
        guard isStalled else { return }
        isStalled = false
        call.recover()
    }

    /// Everything the call waits for from this device is done, or has been overtaken. Says whether there was anything.
    @discardableResult
    private func settle() -> Bool {
        let answers = owed
        owed = []
        answers.forEach { $0() }
        return !answers.isEmpty
    }

    // MARK: What the call says

    private func hear(_ news: SharedCallNews) {
        switch news {
        case .title(let title): followOthers(to: title)
        case .others(let count): self.count(count)
        case .run(let place, let when): give(.run(from: place, at: when))
        case .hold(let place): give(.hold(place: place ?? standing))
        case .gather(let place, let isReady):
            give(.gather(place: place ?? standing)) { self.owed.append(isReady) }
        case .over: onNews?(.over(.gone))
        }
    }

    private func count(_ others: Int) {
        arriving?.cancel()
        onNews?(.others(others))
        guard others > 0 else { return carryOnAlone() }
        guard !hasCompany else { return }
        hasCompany = true
        guard let current else { return }
        call.follow(current, from: order)
        if case .hold = order { return }
        call.run()
    }

    private func carryOnAlone() {
        guard hasCompany else { return }
        hasCompany = false
        isStalled = false
        settle()
        call.unfollow()
        if case .gather(let place) = order { onNews?(.order(.gather(place: place))) }
    }

    /// The order before is overtaken, which the call hears before this device may be ready for the new one.
    private func give(_ order: TogetherOrder, _ promise: () -> Void = {}) {
        settle()
        self.order = order
        promise()
        onNews?(.order(order))
    }

    /// Where the group's playhead is, as far as the last order says.
    private var standing: Double {
        switch order {
        case .run(let from, let at): from + max(0, TogetherClock.now - at)
        case .hold(let place), .gather(let place): place
        }
    }
}
