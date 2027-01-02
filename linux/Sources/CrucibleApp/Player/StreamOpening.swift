import CrucibleCore

/// Where a stream opens for a player whose clock starts at zero with the stream's first picture, as mpv's does.
struct StreamOpening: Equatable {
    /// Where on the title's timeline the stream itself begins.
    var offset: Double = 0
    /// Where in the stream the player opens it, which mpv seeks to before the first frame.
    var opensAt: Double = 0

    /// Where on the title's timeline playing starts.
    var start: Double { offset + opensAt }
}

/// A file mpv was just asked for. Until it plays, mpv tells the place in the last file and then none at all, so the title is where
/// this one opens.
struct ArrivingFile: Equatable {
    /// Where on the title's timeline it opens.
    let place: Double
    /// Whether mpv opens it at its first moment, where it goes on telling no place for as long as it is paused there.
    var opensAtItsStart = false
    /// mpv has it open and can be sent to another place in it.
    var isOpen = false
    /// mpv shows its first picture.
    var hasPicture = false

    /// Whether `position`, which mpv tells, is a place in this file.
    func hasArrived(at position: Double) -> Bool { isOpen && (position > 0 || opensAtItsStart && hasPicture) }
}

extension ResolvedStream {
    /// Opens the stream for `position` on the title's timeline: a file, and a playlist that is the whole title, is opened right
    /// there; a stream converted from a place on starts where the server can begin it.
    func opening(at position: Double) -> StreamOpening {
        guard needsSeek else { return StreamOpening(offset: ResumeStrategy.streamStart(resumePosition: position, isDirectPlay: false)) }
        return StreamOpening(opensAt: position.isFinite && position > 0 ? position : 0)
    }
}
