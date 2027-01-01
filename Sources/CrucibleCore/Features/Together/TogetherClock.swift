import Foundation

/// How far a group's clock is ahead of this device's, learned by asking it the time. The quickest answer says it best, since whatever else
/// took time on the way did so on one side only.
struct TogetherClock: Sendable {
    private static let mostKept = 8

    private var answers: [(ahead: Double, took: Double)] = []

    /// This device's own steady clock, which no change of the time of day moves. It is the one the system's players are timed by.
    static var now: Double { ProcessInfo.processInfo.systemUptime }

    var isSet: Bool { !answers.isEmpty }

    /// How long an answer is on its way there and back.
    var ping: Double { answers.map(\.took).min() ?? 0.5 }

    /// The question left at `asked` and was answered at `answered` on this device's clock; there it came at `heard` and the answer left at `said`.
    mutating func learn(asked: Double, heard: Double, said: Double, answered: Double) {
        answers.append((ahead: (heard - asked + said - answered) / 2, took: max(0, answered - asked - (said - heard))))
        if answers.count > Self.mostKept { answers.removeFirst() }
    }

    func here(_ there: Double) -> Double { there - ahead }

    func there(_ here: Double) -> Double { here + ahead }

    private var ahead: Double { answers.min { $0.took < $1.took }?.ahead ?? Date().timeIntervalSince1970 - Self.now }
}
