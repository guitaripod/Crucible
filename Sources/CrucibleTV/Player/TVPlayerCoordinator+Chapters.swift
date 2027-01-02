import CrucibleCore
import MidgarCore
import UIKit

extension TVPlayerCoordinator {
    /// The title's chapters, when its file has more than one.
    var chapters: [PlexChapter] { session?.stream?.chapters ?? [] }

    /// Crucible's own Chapters tab. Chapters handed to the system player would bring up a tab of its own in front of every other,
    /// with nothing but a picture and a name.
    func refreshChapters() {
        panels.chapters.onOpen = { [weak self] in self?.drawChapters() }
        panels.chapters.onPick = { [weak self] id in
            guard let self, let chapter = chapters.first(where: { Self.cardID(chapter: $0) == id }) else { return }
            MidgarLog.notice("Chapter picked ratingKey=\(request.ratingKey) at \(Int(chapter.startSecs))", category: .playback)
            afterTabsClose { $0.play(from: chapter.startSecs) }
        }
        drawChapters()
    }

    /// Goes to a moment of the title and plays on from it.
    func play(from position: Double) {
        viewerActed()
        session?.seek(toAbsolute: position)
        session?.player?.play()
    }

    private func drawChapters() {
        let position = session?.absolutePosition ?? 0
        let current = ChapterList.current(chapters, at: position)
        let cards = chapters.map { chapter in card(of: chapter, isCurrent: chapter == current, position: position) }
        panels.chapters.show(cards.map(TVPlayerShelfPanel.Card.title), current: current.map(Self.cardID))
    }

    /// The chapter's picture, or the title's own where the server made none, its name, and when it starts and how long it is.
    private func card(of chapter: PlexChapter, isCurrent: Bool, position: Double) -> TVCardItem {
        let length = chapter.endSecs - chapter.startSecs
        var card = TVCardItem(
            id: Self.cardID(chapter: chapter),
            artworkPath: chapter.thumb ?? titleDetail?.art,
            title: chapter.title,
            subtitle: [Formatters.timestamp(chapter.startSecs), DetailFormat.runtime(length)].compactMap { $0 }.joined(separator: " · ")
        )
        guard isCurrent else { return card }
        card.isCurrent = true
        card.eyebrow = String(localized: "Now Playing", comment: "Accessibility label of the mini player bar")
        card.progress = length > 0 ? min(1, max(0, (position - chapter.startSecs) / length)) : nil
        return card
    }

    private static func cardID(chapter: PlexChapter) -> String { "chapter.\(Int(chapter.startSecs * 1_000))" }
}
