/// Which part of a picture a room narrower than it shows.
package enum StageFocus {
    /// Slides a window over the picture's columns, `weights` telling how much each draws the eye, and answers where the best
    /// one lies: 0 at the leading edge, 1 at the trailing one. The middle wins unless another place is clearly better, since
    /// that is where most backdrops were composed.
    package static func offset(weights: [Double], shownShare: Double) -> Double {
        let shown = Int((Double(weights.count) * shownShare).rounded())
        guard shown > 0, shown < weights.count else { return 0.5 }
        let slack = weights.count - shown
        var sum = weights[..<shown].reduce(0, +)
        var sums = [sum]
        for start in 1...slack {
            sum += weights[start + shown - 1] - weights[start - 1]
            sums.append(sum)
        }
        guard let best = sums.indices.max(by: { sums[$0] < sums[$1] }), sums[best] > sums[slack / 2] * 1.12 else { return 0.5 }
        return Double(best) / Double(slack)
    }
}
