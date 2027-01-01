import Foundation

/// Change Artwork's state, the same on every platform: which picture of the title is being changed, what the server offers
/// for it, and the one looked at now, which becomes the title's only once it is used.
@MainActor
package final class ArtworkChooser {
    package enum Phase: Equatable {
        case loading
        case ready([PlexArtworkChoice])
        case failed(String)
    }

    package let places: [ArtworkPlace]
    package private(set) var place: ArtworkPlace
    /// Called whenever `place`, `phase` or `looked` changed.
    package var onChange: (() -> Void)?

    private let api: APIClient
    private var phases: [ArtworkPlace: Phase] = [:]
    private var lookedAt: [ArtworkPlace: String] = [:]
    private var loads: [ArtworkPlace: Task<Void, Never>] = [:]

    /// Nil when `item` has no picture the signed-in account may change. `asPoster` is for a card that stands for an
    /// episode with its show's poster, so the poster is what opens.
    package init?(item: PlexMetadata, asPoster: Bool = false, api: APIClient, isOwner: Bool = ServerOwnership.isOwner()) {
        let places = ArtworkPlace.places(of: item, isOwner: isOwner)
        guard let first = places.first else { return nil }
        self.places = places
        self.api = api
        place = (asPoster ? places.first { $0.role == .show } : nil) ?? first
    }

    package var phase: Phase { phases[place] ?? .loading }

    package var choices: [PlexArtworkChoice] {
        if case .ready(let choices) = phase { choices } else { [] }
    }

    /// The picture shown large: the one last looked at, or the one in use.
    package var looked: PlexArtworkChoice? {
        choices.first { $0.id == lookedAt[place] } ?? choices.first { $0.selected == true } ?? choices.first
    }

    package var canUse: Bool { looked.map { $0.selected != true } ?? false }

    package func show(_ place: ArtworkPlace) {
        guard places.contains(place) else { return }
        self.place = place
        load()
        onChange?()
    }

    package func look(at id: String) {
        guard looked?.id != id, choices.contains(where: { $0.id == id }) else { return }
        lookedAt[place] = id
        onChange?()
    }

    /// Asks the server for the pictures of the place shown, once; again after a failure.
    package func load() {
        let place = place
        if case .ready = phases[place] { return }
        guard loads[place] == nil else { return }
        phases[place] = .loading
        loads[place] = Task { [weak self, api] in
            let phase: Phase
            do {
                phase = .ready(Self.distinct(try await LibraryManagement.artwork(ratingKey: place.ratingKey, kind: place.kind, api: api)))
            } catch {
                phase = .failed(ConnectionError.message(for: error))
            }
            guard let self, !Task.isCancelled else { return }
            loads[place] = nil
            phases[place] = phase
            if self.place == place { onChange?() }
        }
    }

    /// Makes the picture looked at the title's.
    package func use() async throws {
        guard let choice = looked, choice.selected != true else { return }
        try await LibraryManagement.select(choice, kind: place.kind, ratingKey: place.ratingKey, api: api)
    }

    /// `choice` as whoever made it left it, never the smaller copy the screen shows. Several are fetched with the `place`
    /// they were picked in, since the viewer may turn to another before the last one is here.
    package func original(of choice: PlexArtworkChoice, in place: ArtworkPlace? = nil) async throws -> ArtworkOriginal {
        guard let address = ArtworkOriginal.address(of: choice, ratingKey: (place ?? self.place).ratingKey) else { throw APIError.invalidURL }
        return try ArtworkOriginal(data: await api.file(at: address))
    }

    package func stop() {
        loads.values.forEach { $0.cancel() }
        loads = [:]
    }

    /// The server lists a picture once for every agent that found it; the one in use comes first.
    static func distinct(_ choices: [PlexArtworkChoice]) -> [PlexArtworkChoice] {
        var seen = Set<String>()
        let once = choices.filter { seen.insert($0.id).inserted }
        return once.filter { $0.selected == true } + once.filter { $0.selected != true }
    }
}
