import Foundation

/// A title's community as a screen may draw it: what the viewer has covered is replaced by numbers and words that are nobody's,
/// for the screen to draw out of focus.
package struct CoveredCommunity: Equatable, Sendable {
    package let snapshot: TraktCommunity.Snapshot
    package let coversScore: Bool
    package let coversVotes: Bool
    package let coversSentiments: Bool

    package init(_ snapshot: TraktCommunity.Snapshot, book: CoverBook = .shared) {
        let subject = CoverSubject(snapshot.subject)
        coversScore = snapshot.score != nil && book.covers(.scores, of: subject)
        coversVotes = snapshot.distribution != nil && book.covers(.votes, of: subject)
        coversSentiments = snapshot.sentiments?.isEmpty == false && book.covers(.sentiments, of: subject)
        var drawn = snapshot
        if coversScore { drawn.score = snapshot.score?.disguised }
        if coversVotes { drawn.distribution = .nobodys }
        if coversSentiments { drawn.sentiments = snapshot.sentiments?.disguised }
        self.snapshot = drawn
    }

    /// What a panel says over what it covers of the score and the votes; nil while both can be seen.
    package var pulseCover: String? {
        coversScore ? CoverCopy.cover(.scores) : coversVotes ? CoverCopy.cover(.votes) : nil
    }
}

extension TraktRatingDistribution {
    /// Votes nobody gave, to draw out of focus.
    package static let nobodys = TraktRatingDistribution(counts: [3, 2, 4, 6, 10, 17, 26, 30, 19, 13])
}

extension TraktScore {
    /// The same source with a score nobody gave, to draw out of focus.
    package var disguised: TraktScore {
        let value: Double = switch source {
        case .trakt, .imdb, .tmdb, .myAnimeList: 8.8
        case .rottenTomatoes, .metascore: 88
        case .letterboxd: 3.8
        }
        return TraktScore(source: source, value: value, votes: votes.map { _ in 8888 }, link: nil)
    }
}

extension DiscoveryDetail {
    /// The scores as they may be drawn, each source's own or one that is nobody's.
    package var visibleScores: (scores: [TraktScore], distribution: TraktRatingDistribution?, coversScores: Bool, coversVotes: Bool) {
        let subject = CoverSubject(item)
        let coversScores = CoverBook.shared.covers(.scores, of: subject)
        let coversVotes = distribution != nil && CoverBook.shared.covers(.votes, of: subject)
        return (coversScores ? scores.map(\.disguised) : scores, coversVotes ? .nobodys : distribution, coversScores, coversVotes)
    }
}

extension DiscoveryItem {
    /// Trakt's score as a card shows it, "84%", or one that is nobody's while scores are covered.
    package var visibleRating: CoverableText? {
        DiscoveryCopy.rating(rating).map { text in
            CoverBook.shared.covers(.scores, of: CoverSubject(self)) ? CoverableText(standIn: CoverDisguise.score(.trakt), isCovered: true) : CoverableText(text)
        }
    }

    /// The synopsis to draw, covered or not.
    package var visibleOverview: CoverableText? {
        CoverableText(overview, isCovered: CoverBook.shared.covers(.synopses, of: CoverSubject(self)))
    }
}

extension TraktSentiments {
    fileprivate var disguised: TraktSentiments {
        func disguise(_ aspects: [Aspect]) -> [Aspect] { aspects.map { Aspect(text: CoverDisguise.words(like: $0.text)) } }
        return TraktSentiments(good: disguise(good), bad: disguise(bad), commentCount: commentCount, analyzedAt: analyzedAt)
    }
}

/// Why a comment cannot be read yet.
package enum CommentCover: Hashable, Sendable {
    /// Its writer marked it as a spoiler.
    case spoiler
    /// The viewer has comments blurred.
    case comments

    package var title: String {
        switch self {
        case .spoiler: TraktCommunityCopy.spoilerCover
        case .comments: CoverCopy.cover(.comments)
        }
    }
}

extension TraktComment {
    /// What covers the comment, or nothing. `isRevealed` is whether the viewer opened its spoilers, `areCommentsCovered` whether
    /// they have every comment on its title blurred (`CoverBook.coversComments`).
    package func cover(isRevealed: Bool, areCommentsCovered: Bool) -> CommentCover? {
        if areCommentsCovered { return .comments }
        return isSpoiler && !isRevealed ? .spoiler : nil
    }

    /// Whether choosing the comment shows what is hidden in it before it opens its thread.
    package func hidesSomething(isRevealed: Bool, areCommentsCovered: Bool) -> Bool {
        areCommentsCovered || (!isRevealed && (isSpoiler || TraktCommentText(text).hasInlineSpoilers))
    }

    /// The comment to draw out of focus while `cover` is over it: as long, by the same person, saying nothing. What the writer
    /// scored the title stays beside a spoiler and goes with comments the viewer has blurred.
    package func disguised(by cover: CommentCover) -> TraktComment {
        TraktComment(
            id: id, parentID: parentID, createdAt: createdAt, updatedAt: updatedAt, text: CoverDisguise.words(like: TraktCommentText(text).plainText),
            isSpoiler: isSpoiler, isReview: isReview, replyCount: replyCount, likeCount: likeCount, language: language, authorRating: cover == .spoiler ? authorRating : nil,
            authorPlays: authorPlays, user: user
        )
    }
}

extension CoverBook {
    /// Whether every comment on `subject` is covered.
    package func coversComments(on subject: TraktCommunitySubject?) -> Bool {
        subject.map { covers(.comments, of: CoverSubject($0)) } ?? false
    }

    /// Shows the comments on `subject` until the app closes.
    package func openComments(on subject: TraktCommunitySubject) {
        open(.comments, of: CoverSubject(subject))
    }

    /// Shows the score and the votes of `subject` until the app closes.
    package func openPulse(of subject: TraktCommunitySubject) {
        open(.scores, of: CoverSubject(subject))
        open(.votes, of: CoverSubject(subject))
    }

    /// Shows what people say about `subject` until the app closes.
    package func openSentiments(of subject: TraktCommunitySubject) {
        open(.sentiments, of: CoverSubject(subject))
    }
}
