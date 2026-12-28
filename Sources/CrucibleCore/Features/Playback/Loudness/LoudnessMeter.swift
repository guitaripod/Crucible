import Foundation

/// The K-weighting of ITU-R BS.1770 for one channel: a high shelf for the head and a high pass for the ear's deafness to
/// deep bass, so what is measured is how loud a sound seems rather than how much electricity it takes.
struct KWeighting {
    private struct Stage {
        var b0, b1, b2, a1, a2: Double
        var z1 = 0.0
        var z2 = 0.0

        mutating func run(_ x: Double) -> Double {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
    }

    private var shelf: Stage
    private var highPass: Stage

    init(sampleRate: Double) {
        let shelfK = tan(.pi * 1681.974450955533 / sampleRate)
        let shelfQ = 0.7071752369554196
        let high = pow(10, 3.999843853973347 / 20)
        let band = pow(high, 0.4996667741545416)
        let shelfScale = 1 + shelfK / shelfQ + shelfK * shelfK
        shelf = Stage(
            b0: (high + band * shelfK / shelfQ + shelfK * shelfK) / shelfScale,
            b1: 2 * (shelfK * shelfK - high) / shelfScale,
            b2: (high - band * shelfK / shelfQ + shelfK * shelfK) / shelfScale,
            a1: 2 * (shelfK * shelfK - 1) / shelfScale,
            a2: (1 - shelfK / shelfQ + shelfK * shelfK) / shelfScale
        )
        let passK = tan(.pi * 38.13547087602444 / sampleRate)
        let passQ = 0.5003270373238773
        let passScale = 1 + passK / passQ + passK * passK
        highPass = Stage(b0: 1, b1: -2, b2: 1, a1: 2 * (passK * passK - 1) / passScale, a2: (1 - passK / passQ + passK * passK) / passScale)
    }

    mutating func run(_ sample: Double) -> Double { highPass.run(shelf.run(sample)) }

    mutating func reset() {
        shelf.z1 = 0
        shelf.z2 = 0
        highPass.z1 = 0
        highPass.z2 = 0
    }
}

/// How loud the sound is right now, in LUFS, kept from the energy of the last blocks of a tenth of a second: over 0.4 s
/// (momentary) and over 3 s (short-term), the two windows of EBU R128.
package struct LoudnessWindows: Sendable {
    package static let blockSeconds = 0.1
    package static let silence = -100.0
    private static let momentaryBlocks = 4
    private static let shortTermBlocks = 30

    private var energies = [Double](repeating: 0, count: shortTermBlocks)
    private var next = 0
    private var filled = 0

    package init() {}

    /// Takes the mean K-weighted energy of the next block, summed over the channels.
    package mutating func add(energy: Double) {
        energies[next] = energy
        next = (next + 1) % energies.count
        filled = min(filled + 1, energies.count)
    }

    package mutating func reset() {
        next = 0
        filled = 0
    }

    package var momentary: Double { loudness(overLast: Self.momentaryBlocks) }
    package var shortTerm: Double { loudness(overLast: Self.shortTermBlocks) }

    private func loudness(overLast blocks: Int) -> Double {
        let count = min(blocks, filled)
        guard count > 0 else { return Self.silence }
        var sum = 0.0
        for back in 1...count { sum += energies[(next - back + energies.count) % energies.count] }
        return Self.lufs(energy: sum / Double(count))
    }

    package static func lufs(energy: Double) -> Double {
        energy > 0 ? max(-0.691 + 10 * log10(energy), silence) : silence
    }
}
