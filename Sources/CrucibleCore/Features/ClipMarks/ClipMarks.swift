import Foundation
import MidgarCore

/// The moments waiting to be made into clips, as this device last heard of them: read when a session begins and the app comes back,
/// and again whenever the server says a playlist changed, which is a second or two after a button was pressed on a TV.
@MainActor
package final class ClipMarks {
    package static let shared = ClipMarks()

    package private(set) var waiting: [WaitingClip] = []
    private var observers: [UUID: @MainActor () -> Void] = [:]
    private var api: APIClient?
    private var reading: Task<Void, Never>?
    /// Moments being taken back, which a look at the server meanwhile may still find there.
    private var leaving: Set<WaitingClip.ID> = []
    private let desk: ClipMarkDesk

    package init(desk: ClipMarkDesk = .shared) { self.desk = desk }

    package func addObserver(_ handler: @escaping @MainActor () -> Void) -> UUID {
        let token = UUID()
        observers[token] = handler
        return token
    }

    package func removeObserver(_ token: UUID) { observers[token] = nil }

    package func attach(api: APIClient) {
        self.api = api
        refresh()
    }

    package func detach() {
        reading?.cancel()
        reading = nil
        api = nil
        show([])
    }

    /// Reads the list again. What is shown stays when the server cannot be reached.
    package func refresh() {
        guard let api else { return }
        reading?.cancel()
        reading = Task { [weak self, desk] in
            do {
                let found = try await desk.waiting(api: api)
                guard !Task.isCancelled else { return }
                self?.show(found)
            } catch {
                guard !Task.isCancelled else { return }
                MidgarLog.notice("Clip marks could not be read: \(error.localizedDescription)", category: .networking)
            }
        }
    }

    /// Takes `clip` off the list, here at once and on the server as soon as it answers. One it could not take back returns with the
    /// next look.
    package func finish(_ id: WaitingClip.ID) {
        guard let api else { return }
        leaving.insert(id)
        show(waiting)
        Task { [weak self, desk] in
            do {
                try await desk.remove(id, api: api)
            } catch {
                MidgarLog.error("Clip mark could not be taken back: \(error.localizedDescription)", category: .networking)
            }
            self?.leaving.remove(id)
            self?.refresh()
        }
    }

    private func show(_ found: [WaitingClip]) {
        let clips = found.filter { !leaving.contains($0.id) && LibraryVisibility.shows(section: $0.item.librarySectionID) }
        guard clips.map(\.id) != waiting.map(\.id) else { return }
        waiting = clips
        observers.values.forEach { $0() }
    }
}
