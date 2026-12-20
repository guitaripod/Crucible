import Foundation
import MidgarCore

/// Fills a person's page: Plex's profile, credits and Known For and the server's own titles are read side by side, and the
/// page is handed back each time one arrives, so it opens with the bubble's face and grows. A part that fails leaves the
/// rest in place: no profile still shows the credits, no Plex at all still shows the server's titles.
@MainActor
package enum PersonPageLoader {
    package static func pages(
        _ seed: PersonSeed,
        api: APIClient,
        store: PersonProfileStore = .shared,
        force: Bool = false,
        library: @escaping @Sendable (PlexRole, APIClient) async throws -> [PlexMetadata] = { try await PersonFilmography.titles(of: $0, api: $1) },
        grokipedia: @escaping @Sendable (URL) async -> Bool = { await GrokipediaLookup.shared.hasPage($0) },
        now: Date = Date()
    ) -> AsyncStream<PersonPage> {
        AsyncStream { continuation in
            let task = Task { @MainActor in
                await run(seed, api: api, store: store, force: force, library: library, grokipedia: grokipedia, now: now) { continuation.yield($0) }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private enum Arrival: Sendable {
        case profile(PlexPersonProfile?, failed: Bool)
        case credits([PlexPersonCreditGroup], failed: Bool)
        case knownFor([PlexPersonCredit])
        case library([PlexMetadata])
        case grokipedia(URL, found: Bool)
    }

    private static func profileArrival(_ tagKey: String, store: PersonProfileStore) async -> Arrival {
        do {
            return .profile(try await store.profile(tagKey), failed: false)
        } catch {
            return .profile(nil, failed: true)
        }
    }

    private static func creditsArrival(_ tagKey: String, store: PersonProfileStore) async -> Arrival {
        do {
            return .credits(try await store.credits(tagKey), failed: false)
        } catch {
            return .credits([], failed: true)
        }
    }

    private static func knownForArrival(_ tagKey: String, store: PersonProfileStore) async -> Arrival {
        .knownFor((try? await store.knownFor(tagKey)) ?? [])
    }

    private static func run(
        _ seed: PersonSeed,
        api: APIClient,
        store: PersonProfileStore,
        force: Bool,
        library: @escaping @Sendable (PlexRole, APIClient) async throws -> [PlexMetadata],
        grokipedia: @escaping @Sendable (URL) async -> Bool,
        now: Date,
        yield: @MainActor (PersonPage) -> Void
    ) async {
        let tagKey = seed.tagKey.flatMap { store.hasAccount ? $0 : nil }
        if force, let tagKey { store.invalidate(tagKey) }
        let cached = tagKey.flatMap { store.cachedProfile($0) } ?? nil
        let readsLibrary = PersonFilmography.canOpen(seed.role)
        var page = PersonPage(
            seed: seed, profile: cached, isLoadingProfile: tagKey != nil, isLoadingCredits: tagKey != nil,
            isLoadingLibrary: readsLibrary, isFallback: tagKey == nil, now: now
        )
        yield(page)
        var plexFailed = false
        var askedGrokipedia: URL?
        await withTaskGroup(of: Arrival.self) { group in
            askGrokipedia(page, asked: &askedGrokipedia, group: &group, grokipedia: grokipedia)
            if let tagKey {
                group.addTask { await profileArrival(tagKey, store: store) }
                group.addTask { await creditsArrival(tagKey, store: store) }
                group.addTask { await knownForArrival(tagKey, store: store) }
            }
            if readsLibrary {
                let role = seed.role
                group.addTask {
                    do {
                        return .library(try await library(role, api))
                    } catch {
                        if !(error is CancellationError) { MidgarLog.notice("Person titles on server failed: \(error)", category: .networking) }
                        return .library([])
                    }
                }
            }
            while let arrival = await group.next() {
                guard !Task.isCancelled else { return }
                switch arrival {
                case .profile(let profile, let failed):
                    page.profile = profile ?? page.profile
                    page.isLoadingProfile = false
                    plexFailed = plexFailed || failed
                    askGrokipedia(page, asked: &askedGrokipedia, group: &group, grokipedia: grokipedia)
                case .credits(let groups, let failed):
                    page.groups = groups
                    page.isLoadingCredits = false
                    plexFailed = plexFailed || failed
                case .knownFor(let credits):
                    page.knownForCredits = credits
                case .library(let titles):
                    page.library = titles
                    page.isLoadingLibrary = false
                case .grokipedia(let url, let found):
                    guard url == page.grokipediaCandidate else { continue }
                    page.grokipedia = found ? url : nil
                }
                page.isFallback = tagKey == nil || (plexFailed && page.profile == nil && page.groups.isEmpty)
                yield(page)
            }
        }
    }

    /// Asks Grokipedia, beside the rest of the page, whether it holds the person's page, once for each article the
    /// profile names, so the page never waits on it and gains the link only when the answer is yes.
    private static func askGrokipedia(
        _ page: PersonPage,
        asked: inout URL?,
        group: inout TaskGroup<Arrival>,
        grokipedia: @escaping @Sendable (URL) async -> Bool
    ) {
        guard let candidate = page.grokipediaCandidate, candidate != asked else { return }
        asked = candidate
        group.addTask { .grokipedia(candidate, found: await grokipedia(candidate)) }
    }
}
