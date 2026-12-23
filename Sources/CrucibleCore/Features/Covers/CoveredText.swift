import Foundation

/// Words that may be covered. While they are, a screen draws `text`, which has the shape of the words but none of them, out of
/// focus, so nothing can be read through the blur, copied, or spoken.
package struct CoverableText: Hashable, Sendable {
    package let text: String
    package let isCovered: Bool

    package init(_ text: String, isCovered: Bool = false) {
        self.text = isCovered ? CoverDisguise.words(like: text) : text
        self.isCovered = isCovered
    }

    /// Words that already are a stand-in while they are covered, as the numbers of a covered community are.
    package init(standIn text: String, isCovered: Bool) {
        self.text = text
        self.isCovered = isCovered
    }

    package init?(_ text: String?, isCovered: Bool = false) {
        guard let text, !text.isEmpty else { return nil }
        self.init(text, isCovered: isCovered)
    }
}

/// Stand-ins with the shape of what they cover.
package enum CoverDisguise {
    private static let narrow = Array("rtsfjil")
    private static let wide = Array("nouaehvc")
    private static let ideographs = Array("的一是在人有我他这中大来上国个到说们为子")
    private static let kana = Array("のにはをたがでてとしれさあい")
    private static let hangul = Array("이다는을가에서의도로한고하지")

    /// Text with the same words' lengths, spaces and marks, and other letters: the same every time for the same text.
    package static func words(like text: String) -> String {
        var seed = text.unicodeScalars.reduce(UInt64(5381)) { $0 &* 33 &+ UInt64($1.value) }
        func pick(_ letters: [Character]) -> Character {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return letters[Int((seed >> 33) % UInt64(letters.count))]
        }
        return String(text.map { character in
            if character.isEmojiPicture { return "o" }
            guard character.isLetter || character.isNumber, let scalar = character.unicodeScalars.first else { return character }
            switch scalar.value {
            case 0x3040...0x30FF: return pick(kana)
            case 0x3400...0x9FFF, 0xF900...0xFAFF: return pick(ideographs)
            case 0xAC00...0xD7AF: return pick(hangul)
            default:
                let letter = "iljtfrI1".contains(character) ? pick(narrow) : pick(wide)
                return character.isUppercase ? Character(letter.uppercased()) : letter
            }
        })
    }

    /// A score that is nobody's, written the way `source` writes one, or Plex without one.
    package static func score(_ source: TraktScore.Source?) -> String {
        source.map { TraktCopy.value(TraktScore(source: $0, value: 0, votes: nil, link: nil).disguised) } ?? "8.8"
    }
}

extension Character {
    /// Drawn as a picture, which says something even out of focus.
    fileprivate var isEmojiPicture: Bool {
        unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xFE0F }
    }
}

extension DetailRating {
    /// The same source's mark beside a score that is nobody's.
    package var covered: DetailRating {
        let mark: Mark = if case .score(let score) = mark {
            .score(score.disguised)
        } else {
            mark
        }
        return DetailRating(mark: mark, text: CoverDisguise.score(scoreSource), spoken: CoverCopy.spokenScores, isCovered: true)
    }
}

extension PlexMetadata {
    package var coverSubject: CoverSubject { CoverSubject(self) }

    /// Episode topics are about episodes alone, and the synopsis topic about everything else.
    private func isCovered(_ topic: CoverTopic) -> Bool {
        (mediaType == "episode") == CoverTopic.episodeDetails.contains(topic) && CoverBook.shared.covers(topic, of: coverSubject)
    }

    /// The title to show: an episode whose title is covered goes by its number.
    package var visibleTitle: String {
        isCovered(.episodeTitles) ? CoverCopy.episode(index) : title
    }

    /// The synopsis to draw, covered or not.
    package var visibleSynopsis: CoverableText? {
        CoverableText(summary, isCovered: isCovered(mediaType == "episode" ? .episodeSynopses : .synopses))
    }

    /// The synopsis for a place that cannot blur it, such as the Top Shelf or a screen reader: none while it is covered.
    package var plainSynopsis: String? {
        visibleSynopsis.flatMap { $0.isCovered ? nil : $0.text }
    }

    /// The item's own picture, marked so the image loaders blur an episode's still while it is covered.
    package var visibleThumb: String? {
        thumb.map { isCovered(.episodePictures) ? CoveredPicture.mark($0) : $0 }
    }

    /// The item's own picture for a place that cannot blur it: none while it is covered.
    package var plainThumb: String? {
        isCovered(.episodePictures) ? nil : thumb
    }

    /// The viewer's stars, unless they are covered.
    package var visibleRating: UserRating? {
        CoverBook.shared.covers(.stars, of: coverSubject) ? nil : UserRating(plexValue: userRating)
    }
}

extension MissingEpisode {
    package func visibleTitle(showKey: String) -> String {
        CoverBook.shared.covers(.episodeTitles, of: CoverSubject(self, showKey: showKey)) ? CoverCopy.episode(episode) : title
    }

    package func visibleThumb(showKey: String) -> String? {
        thumb.map { CoverBook.shared.covers(.episodePictures, of: CoverSubject(self, showKey: showKey)) ? CoveredPicture.mark($0) : $0 }
    }

    package func visibleSynopsis(showKey: String) -> CoverableText? {
        CoverableText(summary, isCovered: CoverBook.shared.covers(.episodeSynopses, of: CoverSubject(self, showKey: showKey)))
    }
}

/// A picture the image loaders hand out blurred past recognition. The mark is part of the picture's path, so a covered picture
/// has its own place in every cache and is never mistaken for the clear one.
package enum CoveredPicture {
    private static let suffix = "#covered"

    package static func mark(_ path: String) -> String {
        path.hasSuffix(suffix) ? path : path + suffix
    }

    /// The path the server knows, and whether what it holds is to be blurred.
    package static func resolve(_ path: String) -> (path: String, isCovered: Bool) {
        path.hasSuffix(suffix) ? (String(path.dropLast(suffix.count)), true) : (path, false)
    }
}

extension HistoryItem {
    /// A play in the history is of something watched.
    package var coverSubject: CoverSubject {
        CoverSubject(plexKey: ratingKey, showKey: grandparentRatingKey, isWatched: true)
    }

    package var visibleTitle: String {
        type == "episode" && CoverBook.shared.covers(.episodeTitles, of: coverSubject) ? CoverCopy.episode(index) : title
    }

    package var visibleThumb: String? {
        thumb.map { type == "episode" && CoverBook.shared.covers(.episodePictures, of: coverSubject) ? CoveredPicture.mark($0) : $0 }
    }
}
