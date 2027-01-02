import Foundation

/// An explanation said in a line or two under a setting's name, for a list on a phone or a tablet. The full text stays with the row for
/// VoiceOver and for the search in Settings.
package enum SettingsGist {
    /// A sentence up to this long is shown whole.
    static let wholeSentence = 100
    /// Where a longer one is cut at the latest, and the least that is left of it.
    private static let latestCut = 60
    private static let leastKept = 24

    private static let breaks = [
        ", ", "; ", " so ", " when ", " while ", " because ", " where ", " if ", " before ", " after ", " instead of ", " rather than ", " until ",
    ]

    /// The first sentence of `explanation`; one longer than `wholeSentence` ends at its last natural clause, or ahead of the list it opens
    /// with a colon, so that no list stops after its first entry.
    package static func of(_ explanation: String?) -> String? {
        guard let explanation, !explanation.isEmpty else { return nil }
        let end = [". ", "。"].compactMap { explanation.range(of: $0)?.lowerBound }.min() ?? explanation.endIndex
        let sentence = String(explanation[..<end])
        let text = (sentence.count > wholeSentence ? clause(of: sentence) : sentence).trimmingCharacters(in: CharacterSet(charactersIn: " \u{a0},;:\n"))
        guard let last = text.last else { return explanation }
        if ".!?。！？".contains(last) { return text }
        return text + (explanation[end...].hasPrefix("。") || explanation.hasSuffix("。") ? "。" : ".")
    }

    private static func clause(of sentence: String) -> String {
        let reach = sentence.prefix(latestCut)
        let cut = reach.range(of: ": ")?.lowerBound ?? breaks.compactMap { reach.range(of: $0, options: .backwards)?.lowerBound }.max()
        guard let cut, sentence.distance(from: sentence.startIndex, to: cut) >= leastKept else { return sentence }
        return String(sentence[..<cut])
    }
}
