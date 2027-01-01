import Foundation
import MidgarCore

/// Starting a group from a title's menu or from the player, the same on every platform.
extension Together {
    /// Whether a group could watch `item`: something that plays, where its server keeps groups or this device can call someone.
    package static func canStart(_ item: PlexMetadata) -> Bool { DeepLink.isPlayableType(item.mediaType) && shared.canGather(for: item.id) }

    /// Whether a group could watch what `request` plays.
    package static func canStart(_ request: PlaybackRequest) -> Bool { !request.isExtra && shared.canGather(for: request.ratingKey) }

    /// Starts a group with `item` from `place` and plays it here. Joining is for everyone; starting is part of Crucible Pro.
    package func begin(_ item: PlexMetadata, at place: Double, api: APIClient, failed: @escaping @MainActor (String) -> Void) {
        let name = TogetherCopy.name(show: item.grandparentTitle, title: item.title)
        begin(failed: failed) { try await $0.start(item.id, at: place, named: name, api: api) }
    }

    /// Starts a group with the title on the player.
    package func beginHere(_ title: PlaybackMetadata?, api: APIClient, failed: @escaping @MainActor (String) -> Void) {
        let name = TogetherCopy.name(show: title?.showName, title: title?.title ?? TogetherCopy.title)
        begin(failed: failed) { try await $0.startHere(named: name, api: api) }
    }

    private func begin(failed: @escaping @MainActor (String) -> Void, _ start: @escaping @MainActor (Together) async throws -> Void) {
        MidgarLog.notice("A group is asked for playing=\(playing ?? "nothing")", category: .playback)
        ProAccess.shared.requestUnlock(.watchTogether) { [weak self] isUnlocked in
            guard isUnlocked, let self else { return }
            attempt(failed: failed, start)
        }
    }

    /// Joins `group` and plays what it watches.
    package func enter(_ group: TogetherGroup, api: APIClient, failed: @escaping @MainActor (String) -> Void) {
        attempt(failed: failed) { try await $0.join(group, api: api) }
    }

    private func attempt(failed: @escaping @MainActor (String) -> Void, _ step: @escaping @MainActor (Together) async throws -> Void) {
        Task {
            do { try await step(self) } catch { failed(TogetherCopy.failure(error)) }
        }
    }
}

/// What the player says over the picture about the group.
package enum TogetherWord: Sendable, Equatable {
    /// For a moment.
    case say(String, symbol: String)
    /// Until the next word.
    case stand(String, symbol: String)
    /// The word that stands is over.
    case rest
}

/// Hears of every change of the group for as long as it is kept.
@MainActor
package final class TogetherWatch {
    private let together: Together
    private let id: UUID

    package init(_ together: Together = .shared, _ changed: @escaping @MainActor (Together.Change) -> Void) {
        self.together = together
        id = together.observe(changed)
    }

    deinit { Task { @MainActor [together, id] in together.stopObserving(id) } }
}

extension Together {
    /// What a change is worth saying; nil for one that only a menu shows.
    package func word(for change: Change) -> TogetherWord? {
        switch change {
        case .group: nil
        case .started: .say(TogetherCopy.startHint, symbol: TogetherCopy.symbol)
        case .person(let name, let isHere):
            isHere ? .say(TogetherCopy.joined(name), symbol: "person.badge.plus") : .say(TogetherCopy.left(name), symbol: "person.badge.minus")
        case .waiting: isWaiting ? .stand(TogetherCopy.waiting, symbol: "hourglass") : .rest
        case .over(let end): .say(TogetherCopy.over(end), symbol: TogetherCopy.symbol)
        }
    }
}
