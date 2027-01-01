import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// A title watched with others (`Together`): this player says what its viewer does to it and does what the group does, and its menu and its
/// line over the picture say who is there.
extension PlayerScreen: TogetherPlayer {
    /// The title and the place it is asked to start at, when it is one a group can watch.
    private var shared: (item: PlexMetadata, api: APIClient, resume: Double)? {
        guard case .plex(let api, let item, let resume) = source, !isOnLibraryChannel, Together.canStart(item) else { return nil }
        return (item, api, resume)
    }

    /// Whether the group says when this title runs.
    var isTogether: Bool { shared != nil && Together.shared.group != nil }

    /// Where this title begins: where the group is, or the viewer's own place.
    var firstPlace: Double? { shared.flatMap { Together.shared.place(toBegin: $0.item.id) } }

    /// This is the player on screen now.
    func beginTogether() {
        togetherWatch = TogetherWatch { [weak self] change in self?.groupSays(change) }
        guard let shared else { return }
        Together.shared.began(self, of: shared.item.id, at: firstPlace ?? shared.resume)
    }

    /// Goes on to `ratingKey` when that is the episode this player has next, and says whether it does.
    func goesOn(to ratingKey: String) -> Bool {
        guard let card, card.offer.episode.id == ratingKey, !closed else { return false }
        playNext(card.offer, byViewer: true)
        return true
    }

    /// What the player does now; nil while it says nothing of what its viewer wants.
    private var togetherMotion: TogetherReading.Motion? {
        guard !closed, !isAtItsEnd else { return nil }
        guard let player, stream != nil, arriving == nil, scrubOrigin == nil, scan == nil, !player.isSettling else { return .busy }
        return player.state.isPaused ? .still : player.state.isBuffering ? .starved : .running
    }

    var togetherReading: TogetherReading? {
        if !closed { player?.catchUp() }
        return togetherMotion.map { TogetherReading(place: position, motion: $0) }
    }

    /// The group looks at this player in a rhythm of its own, and at once when the player does something else than before.
    func tellGroup() {
        let motion = togetherMotion
        guard motion != lastTogetherMotion else { return }
        lastTogetherMotion = motion
        Together.shared.look()
    }

    /// The last moments of a title, in which players stop by themselves one after another.
    private var isAtItsEnd: Bool { duration > 0 && position > duration - 1 }

    func take(_ step: TogetherStep) {
        guard let player, !closed else { return }
        switch step {
        case .play: player.setPausedLater(false)
        case .pause: player.setPausedLater(true)
        case .move(let place): seek(to: place)
        case .pace(let pace): player.setLater("speed", String(isTogether ? pace : speed))
        case .ask, .ready, .waiting: break
        }
    }

    /// In a group nothing skips by itself and everyone runs at the same speed, and out of one this title's rules and the viewer's speed hold again.
    func groupChanged() {
        player?.set("speed", String(isTogether ? 1 : speed))
        applyTitleRules()
        updateSkip()
    }

    private func groupSays(_ change: Together.Change) {
        guard !closed, let word = Together.shared.word(for: change) else { return }
        switch word {
        case .say(let text, let symbol): say(text, symbol: Symbol(symbol))
        case .stand(let text, let symbol): say(text, symbol: Symbol(symbol), stays: true)
        case .rest: toast?.hide()
        }
    }

    /// Who is in the group and the way out of it, or the start of one. Nil where the title's server keeps none.
    func togetherEntry() -> ContextMenuView.Entry? {
        typealias Action = ContextMenuView.Action
        let symbol = Symbol(TogetherCopy.symbol)
        guard let status = Together.shared.status else {
            guard let shared else { return nil }
            return .action(Action(TogetherCopy.title, symbol: symbol) { [weak self] in
                guard let title = self?.shared?.item else { return }
                Together.shared.beginHere(PlaybackMetadata(item: title), api: shared.api) { self?.say($0, symbol: symbol) }
            })
        }
        return .submenu(TogetherCopy.title, detail: status, symbol: symbol) {
            [.section(status), .action(Action(TogetherCopy.leave, symbol: "rectangle.portrait.and.arrow.right") { Together.shared.leave() })]
        }
    }
}
