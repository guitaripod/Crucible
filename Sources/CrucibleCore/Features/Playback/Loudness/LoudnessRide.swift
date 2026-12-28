import Foundation

/// How loud a title should end up where it is heard, and how far past full volume it may be lifted to get there.
package struct LoudnessTarget: Equatable, Sendable {
    /// Where the title's usual level, which is mostly its voices, is brought to, in LUFS.
    package let level: Double
    /// How far over `level` a loud scene is still lifted to, in dB: beyond it the lift gives way, down to none.
    package let loudRoom: Double
    /// The most a title is ever lifted, in dB.
    package let ceiling: Double

    package init(level: Double, loudRoom: Double, ceiling: Double) {
        self.level = level
        self.loudRoom = loudRoom
        self.ceiling = ceiling
    }

    /// A phone, a tablet or headphones, whose volume runs out: as loud as music apps play.
    package static let personal = LoudnessTarget(level: -14, loudRoom: 4, ceiling: 18)
    /// A television or a receiver, which has volume to spare and sits beside other apps: near them, with a film's loud
    /// scenes left well above its voices.
    package static let room = LoudnessTarget(level: -20, loudRoom: 9, ceiling: 12)
}

/// Decides how much a title is lifted, a tenth of a second at a time. It learns the title's usual level from a histogram of
/// how loud its moments are, which forgets slowly, so a loud studio logo or a silent opening does not decide for the film
/// behind it. Quiet scenes keep the title's lift, so they stay quieter than the rest and no hiss is pumped up; loud ones
/// take only what they have room for. A title is never turned down.
package struct LoudnessRide: Sendable {
    /// What was learned about a title, handed on to its next stream, or to the show's next episode, so that one starts at the
    /// right level.
    package struct Learned: Equatable, Sendable {
        package let level: Double
        package let gain: Double

        package init(level: Double, gain: Double) {
            self.level = level
            self.gain = gain
        }
    }

    private static let floor = -55
    private static let memorySeconds = 90.0
    private static let relativeGate = 15.0
    private static let usualShare = 0.65
    private static let sureAfter = 8.0
    private static let risePerSecond = 3.0
    private static let fallPerSecond = 12.0
    private static let momentaryRoom = 4.0

    package let target: LoudnessTarget
    /// The lift now, in dB.
    package private(set) var gain: Double
    /// Seconds of sound heard at each whole LUFS from `floor` up, fading over `memorySeconds`.
    private var heard = [Double](repeating: 0, count: 1 - floor)
    private var heardSeconds = 0.0
    private static let binEnergy: [Double] = (floor...0).map { pow(10, Double($0) / 10) }

    package init(target: LoudnessTarget, learned: Learned? = nil) {
        self.target = target
        gain = min(max(learned?.gain ?? 0, 0), target.ceiling)
        guard let level = learned?.level, level.isFinite, level >= Double(Self.floor) else { return }
        heard[Self.bin(level)] = Self.sureAfter
        heardSeconds = Self.sureAfter
    }

    package var learned: Learned? {
        heardSeconds >= Self.sureAfter / 2 ? usualLevel.map { Learned(level: $0, gain: gain) } : nil
    }

    /// Moves the lift on by one block of `LoudnessWindows.blockSeconds`. Silence teaches nothing and leaves the lift alone.
    @discardableResult
    package mutating func advance(momentary: Double, shortTerm: Double) -> Double {
        guard momentary >= Double(Self.floor) else { return gain }
        learn(momentary)
        guard let usual = usualLevel else { return gain }
        let sureness = min(heardSeconds / Self.sureAfter, 1)
        let wanted = min(max(target.level - usual, 0), target.ceiling) * sureness
        let loudest = target.level + target.loudRoom
        let room = min(loudest - shortTerm, loudest + Self.momentaryRoom - momentary)
        let goal = min(wanted, max(room, 0))
        let rise = Self.risePerSecond * LoudnessWindows.blockSeconds
        let fall = Self.fallPerSecond * LoudnessWindows.blockSeconds
        gain = min(max(goal, gain - fall), gain + rise)
        return gain
    }

    private mutating func learn(_ loudness: Double) {
        let kept = 1 - LoudnessWindows.blockSeconds / Self.memorySeconds
        for index in heard.indices { heard[index] *= kept }
        heard[Self.bin(loudness)] += LoudnessWindows.blockSeconds
        heardSeconds = heardSeconds * kept + LoudnessWindows.blockSeconds
    }

    /// The level the title is at or under for `usualShare` of the time, once what is far under its mean, such as the air
    /// between two lines, is left out.
    private var usualLevel: Double? {
        guard heardSeconds > 0 else { return nil }
        var energy = 0.0
        for index in heard.indices { energy += heard[index] * Self.binEnergy[index] }
        let gate = 10 * log10(energy / heardSeconds) - Self.relativeGate
        let first = Self.bin(max(gate, Double(Self.floor)))
        var counted = 0.0
        for index in first..<heard.count { counted += heard[index] }
        var passed = 0.0
        for index in first..<heard.count {
            passed += heard[index]
            if passed >= counted * Self.usualShare { return Double(index + Self.floor) }
        }
        return nil
    }

    private static func bin(_ loudness: Double) -> Int {
        min(max(Int(loudness.rounded()) - floor, 0), -floor)
    }
}
