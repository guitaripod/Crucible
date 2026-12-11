import Foundation
import Testing
@testable import CrucibleWeb

@Suite struct WebWatchLayoutTests {
    @Test func aDeskStartsWithTheBarAndACouchWithout() {
        #expect(WebWatchLayout.standard(desk: true).isShown)
        #expect(!WebWatchLayout.standard(desk: false).isShown)
        #expect(WebWatchLayout.standard(desk: true).panels.map(\.panel) == WebWatchLayout.Panel.order)
        #expect(WebWatchLayout.standard(desk: true).panels.allSatisfy { $0.isShown })
    }

    @Test func sanitizingKeepsOneOfEachPanelAndAddsWhatIsMissing() {
        var layout = WebWatchLayout(isShown: true, panels: [
            .init(panel: .transcript, isShown: false),
            .init(panel: .comments),
            .init(panel: .transcript, isShown: true),
        ])
        layout = layout.sanitized()
        #expect(layout.panels.map(\.panel) == [.transcript, .comments, .upNext, .description, .channel])
        #expect(layout.placement(of: .transcript)?.isShown == false)
    }

    @Test func theWidthStaysInItsRange() {
        var layout = WebWatchLayout.standard(desk: true)
        layout.setWidth(100)
        #expect(layout.width == 380)
        layout.setWidth(1200)
        #expect(layout.width == 760)
        layout.setWidth(412.6)
        #expect(layout.width == 413)
    }

    @Test func movingAPanelStopsAtTheEnds() {
        var layout = WebWatchLayout.standard(desk: true)
        layout.move(.comments, by: 1)
        #expect(layout.panels.map(\.panel) == [.upNext, .comments, .description, .transcript, .channel])
        layout.move(.comments, by: -5)
        #expect(layout.panels.map(\.panel) == [.comments, .upNext, .description, .transcript, .channel])
        layout.move(.channel, by: 9)
        #expect(layout.panels.map(\.panel) == [.comments, .upNext, .description, .transcript, .channel])
    }

    @Test func hidingAPanelKeepsItsPlaceOnTheBar() {
        var layout = WebWatchLayout.standard(desk: true)
        layout.setShown(false, for: .comments)
        #expect(layout.isShown(.comments) == false)
        #expect(layout.shown.map(\.panel) == [.upNext, .description, .transcript, .channel])
        layout.move(.channel, by: -1)
        #expect(layout.panels.map(\.panel) == [.comments, .upNext, .description, .channel, .transcript])
    }

    @Test func aSavedLayoutReadsBackAsItWasLeft() throws {
        var layout = WebWatchLayout.standard(desk: true)
        layout.side = .left
        layout.setWidth(640)
        layout.move(.transcript, by: -2)
        layout.docksPicture = false
        let data = try JSONEncoder().encode(layout)
        let read = try JSONDecoder().decode(WebWatchLayout.self, from: data)
        #expect(read == layout.sanitized())
    }

    @Test func aLayoutFromTheRailKeepsWhatStillMeansSomething() throws {
        let json = #"{"isShown":true,"side":"right","width":400,"panels":[{"panel":"comments","isShown":true,"isExpanded":true},{"panel":"transcript","isShown":false,"isExpanded":false}]}"#
        let layout = try JSONDecoder().decode(WebWatchLayout.self, from: Data(json.utf8))
        #expect(layout.width == 400)
        #expect(layout.panels.map(\.panel) == [.comments, .transcript, .upNext, .description, .channel])
        #expect(layout.isShown(.transcript) == false)
        #expect(layout.isShown(.upNext))
    }

    @Test func aLayoutFromBeforeAPanelExistedGainsIt() throws {
        let json = #"{"isShown":true,"side":"right","width":520,"panels":[{"panel":"comments","isShown":true}]}"#
        let layout = try JSONDecoder().decode(WebWatchLayout.self, from: Data(json.utf8))
        #expect(layout.panels.map(\.panel) == [.comments, .upNext, .description, .transcript, .channel])
        #expect(layout.panels.allSatisfy { $0.isShown })
        #expect(layout.docksPicture)
    }
}

@Suite struct WebTranscriptTests {
    @Test func readsWebVTTWithNotesIdentifiersAndSettings() {
        let text = """
        WEBVTT
        Kind: captions
        Language: en

        NOTE This is a note
        that spans two lines

        intro
        00:00:01.000 --> 00:00:04.500 align:start position:0%
        <c>Hello</c> there,

        00:00:04.500 --> 00:00:08.000
        this is a
        second line

        00:01:02.250 --> 00:01:05.000
        A minute in &amp; going
        """
        let transcript = WebTranscript(text: text)
        #expect(transcript.cues.count == 3)
        #expect(transcript.cues[0].text == "Hello there,")
        #expect(transcript.cues[0].start == 1 && transcript.cues[0].end == 4.5)
        #expect(transcript.cues[1].text == "this is a second line")
        #expect(transcript.cues[2].text == "A minute in & going")
        #expect(transcript.cues[2].start == 62.25)
    }

    @Test func readsSRTWithCommasAndNumbering() {
        let text = """
        1
        00:00:00,000 --> 00:00:02,400
        First line

        2
        00:00:02,400 --> 00:00:06,000
        Second line
        continues here
        """
        let transcript = WebTranscript(text: text)
        #expect(transcript.cues.map(\.text) == ["First line", "Second line continues here"])
        #expect(transcript.cues[1].start == 2.4 && transcript.cues[1].end == 6)
    }

    @Test func dropsTheRepeatedLinesOfRollingCaptions() {
        let text = """
        WEBVTT

        00:00:01.000 --> 00:00:03.000
        one two

        00:00:03.000 --> 00:00:05.000
        one two

        00:00:05.000 --> 00:00:07.000
        three four
        """
        #expect(WebTranscript(text: text).cues.map(\.text) == ["one two", "three four"])
    }

    @Test func findsTheCueThePlayheadIsInAndNothingInAGap() {
        let transcript = WebTranscript(cues: [
            .init(id: 0, start: 0, end: 2, text: "a"),
            .init(id: 1, start: 3, end: 5, text: "b"),
            .init(id: 2, start: 8, end: 9, text: "c"),
        ])
        #expect(transcript.index(at: 1) == 0)
        #expect(transcript.index(at: 2.5) == nil)
        #expect(transcript.index(at: 4) == 1)
        #expect(transcript.index(at: 8.5) == 2)
        #expect(transcript.index(at: 20) == nil)
        #expect(transcript.index(atOrAfter: 2.5) == 1)
        #expect(transcript.index(atOrAfter: 9) == nil)
    }

    @Test func leavesOutWhatIsNotACue() {
        #expect(WebTranscript(text: "WEBVTT\n\nNOTE nothing here").isEmpty)
        #expect(WebTranscript(text: "00:00:01.000 --> \nno end time").isEmpty)
    }
}

@Suite struct WebCommentThreadTests {
    private func comment(_ id: String, parent: String? = nil, likes: Int = 0) -> WebComment {
        let json = """
        {"id":"\(id)","parent":"\(parent ?? "root")","author":"A","text":"t","like_count":\(likes)}
        """
        return try! JSONDecoder().decode(WebComment.self, from: Data(json.utf8))
    }

    @Test func groupsRepliesUnderTheirComment() {
        let threads = WebCommentThread.threads([comment("a"), comment("a.1", parent: "a"), comment("b"), comment("a.2", parent: "a")])
        #expect(threads.map(\.id) == ["a", "b"])
        #expect(threads[0].replies.map(\.id) == ["a.1", "a.2"])
        #expect(threads[1].replies.isEmpty)
    }

    @Test func dropsAnswersWhoseCommentIsNotThereAndKeepsTheLimits() {
        let comments = [comment("orphan", parent: "gone"), comment("a")] + (1...5).map { comment("a.\($0)", parent: "a") }
        let threads = WebCommentThread.threads(comments, limit: 1, replyLimit: 3)
        #expect(threads.count == 1)
        #expect(threads[0].replies.count == 3)
        #expect(WebCommentThread.threads(comments).first?.replies.count == 5)
    }
}

@Suite struct WebCommentStampTests {
    @Test func findsTheMomentsACommentNames() {
        let stamps = WebCommentStamp.stamps(in: "The bit at 1:23 is great, and 1:02:03 too, then 1:23 again.")
        #expect(stamps.map(\.seconds) == [83, 3723])
        #expect(stamps.map(\.text) == ["1:23", "1:02:03"])
    }

    @Test func leavesOutWhatOnlyLooksLikeATime() {
        #expect(WebCommentStamp.stamps(in: "In 2024:10 I saw 123:45 and 1:2 and 12:345").isEmpty)
        #expect(WebCommentStamp.stamps(in: "0:00 is the start").isEmpty)
    }

    @Test func keepsOnlyMomentsInsideTheVideo() {
        let stamps = WebCommentStamp.stamps(in: "at 2:00 and 9:00", duration: 300)
        #expect(stamps.map(\.seconds) == [120])
    }
}

@Suite struct WebWatchPanesTests {
    @Test func panelsOpenTogetherInTheBarsOrder() {
        var layout = WebWatchLayout.standard(desk: true)
        layout.toggleOpen(.transcript)
        layout.toggleOpen(.comments)
        #expect(layout.openPanels == [.comments, .transcript])
        #expect(layout.openPanes.map(\.share) == [0.5, 0.5])
        layout.move(.transcript, by: -9)
        #expect(layout.openPanels == [.transcript, .comments])
        layout.toggleOpen(.transcript)
        #expect(layout.openPanels == [.comments])
        #expect(layout.openPanes.map(\.share) == [1])
    }

    @Test func hidingAPanelClosesItAndHidingTheBarKeepsThemOpen() {
        var layout = WebWatchLayout.standard(desk: true)
        layout.setOpen(true, for: .comments)
        layout.setOpen(true, for: .description)
        layout.isShown = false
        #expect(layout.openPanels == [.comments, .description])
        layout.setShown(false, for: .comments)
        #expect(layout.openPanels == [.description])
        layout.setShown(true, for: .comments)
        #expect(layout.openPanels == [.description])
        layout.setOpen(true, for: .channel)
        layout.setShown(false, for: .upNext)
        layout.setOpen(true, for: .upNext)
        #expect(layout.openPanels == [.description, .channel])
    }

    @Test func aDividerSharesTheHeightAndStopsAtTheLeastShare() {
        var layout = WebWatchLayout.standard(desk: true)
        layout.setOpen(true, for: .comments)
        layout.setOpen(true, for: .upNext)
        layout.setOpen(true, for: .description)
        layout.moveDivider(below: 0, by: 0.1)
        let shares = layout.openPanes.map(\.share)
        #expect(abs(shares[0] - (1.0 / 3 + 0.1)) < 0.0001)
        #expect(abs(shares[1] - (1.0 / 3 - 0.1)) < 0.0001)
        #expect(abs(shares[2] - 1.0 / 3) < 0.0001)
        layout.moveDivider(below: 0, by: 5)
        #expect(abs(layout.openPanes[1].share - WebWatchLayout.leastShare) < 0.0001)
        #expect(abs(layout.openPanes.map(\.share).reduce(0, +) - 1) < 0.0001)
        layout.moveDivider(below: 2, by: 0.1)
        layout.moveDivider(below: 0, by: .nan)
        #expect(abs(layout.openPanes.map(\.share).reduce(0, +) - 1) < 0.0001)
    }

    @Test func aPanelOpenedBesideOthersTakesTheirAverage() {
        var layout = WebWatchLayout.standard(desk: true)
        layout.setOpen(true, for: .comments)
        layout.setOpen(true, for: .upNext)
        layout.moveDivider(below: 0, by: 0.3)
        layout.setOpen(true, for: .transcript)
        let shares = layout.openPanes.map(\.share)
        #expect(abs(shares[2] - 1.0 / 3) < 0.0001)
        #expect(shares[0] > shares[1])
    }

    @Test func theOpenPanelsReadBackAsTheyWereLeft() throws {
        var layout = WebWatchLayout.standard(desk: true)
        layout.setOpen(true, for: .comments)
        layout.setOpen(true, for: .transcript)
        layout.moveDivider(below: 0, by: 0.25)
        let read = try JSONDecoder().decode(WebWatchLayout.self, from: try JSONEncoder().encode(layout))
        #expect(read.openPanels == [.comments, .transcript])
        #expect(abs(read.openPanes[0].share - 0.75) < 0.0001)
    }

    @Test func savedPanesAreCleanedOnRead() throws {
        let json = #"{"isShown":true,"side":"right","width":520,"panels":[{"panel":"comments","isShown":true},{"panel":"upNext","isShown":false}],"panes":[{"panel":"comments","share":-3},{"panel":"comments","share":2},{"panel":"upNext","share":1},{"panel":"nope","share":1}]}"#
        let layout = try JSONDecoder().decode(WebWatchLayout.self, from: Data(json.utf8))
        #expect(layout.openPanels == [.comments])
        #expect(layout.openPanes.map(\.share) == [1])
    }

    @Test func aLayoutFromBeforePanesOpensNothing() throws {
        let json = #"{"isShown":true,"side":"left","width":520,"panels":[{"panel":"comments","isShown":true}]}"#
        let layout = try JSONDecoder().decode(WebWatchLayout.self, from: Data(json.utf8))
        #expect(layout.openPanels.isEmpty)
        #expect(layout.side == .left)
    }
}

@Suite struct WebRatingTests {
    @Test func pressingTheSameRatingTakesItBack() {
        #expect(WebRating.none.pressing(.like) == .like)
        #expect(WebRating.like.pressing(.like) == .none)
        #expect(WebRating.like.pressing(.dislike) == .dislike)
        #expect(WebRating.dislike.pressing(.dislike) == .none)
    }

    @Test func countsFollowTheViewersRating() {
        let read = WebVotes(likes: 10, dislikes: 2)
        #expect(read.rerated(from: .none, to: .like) == WebVotes(likes: 11, dislikes: 2))
        #expect(read.rerated(from: .like, to: .dislike) == WebVotes(likes: 9, dislikes: 3))
        #expect(read.rerated(from: .dislike, to: .none) == WebVotes(likes: 10, dislikes: 1))
        #expect(WebVotes(likes: 0, dislikes: nil).rerated(from: .like, to: .none) == WebVotes(likes: 0, dislikes: nil))
    }

    @Test func readsTheAccountsRatingFromTheWatchPage() throws {
        let page = #"{"responseContext":{"mainAppWebResponseContext":{"loggedOut":false}},"contents":{"likeStatusEntity":{"key":"x","likeStatus":"DISLIKE"}},"later":{"likeStatus":"LIKE"}}"#
        #expect(try YouTubeRatings.rating(in: Data(page.utf8)) == .dislike)
        let signedOut = #"{"responseContext":{"mainAppWebResponseContext":{"loggedOut":true}},"likeStatus":"INDIFFERENT"}"#
        #expect(throws: YouTubeError.signedOut) { try YouTubeRatings.rating(in: Data(signedOut.utf8)) }
        #expect(throws: YouTubeError.unreadable) { try YouTubeRatings.rating(in: Data("{}".utf8)) }
    }

    @Test func readsTheArchivesCounts() throws {
        let body = #"{"id":"dQw4w9WgXcQ","likes":19528381,"rawDislikes":6755,"dislikes":522534,"rating":4.89,"deleted":false}"#
        #expect(try ReturnYouTubeDislike.votes(in: Data(body.utf8)) == WebVotes(likes: 19528381, dislikes: 522534))
    }
}
