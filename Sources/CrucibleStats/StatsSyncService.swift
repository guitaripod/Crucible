import CrucibleCore
import Foundation
import MidgarCore

/// Mirrors Plex watch history into the local GRDB store (newest-first, incremental) and runs the
/// progressive runtime/genre/leafCount enrichment pass.
struct StatsSyncService: Sendable {
    let api: APIClient
    let store: StatsStore

    private static let pageSize = 100
    private static let maxPages = 400

    func sync() async {
        do {
            var state = try await store.syncState()

            let currentTz = TimeZone.current.identifier
            if state.tzIdentifier != currentTz {
                try await store.recomputeLocalTimeColumns()
                state.tzIdentifier = currentTz
                try await store.saveSyncState(state)
            }

            let sections = await loadSections()
            await MainActor.run { LibraryVisibility.record(directories: sections.directories) }
            let sectionTitles = sections.titles
            let time = StatsTime()
            let wasComplete = state.historyComplete
            let highWater = wasComplete ? (state.highWaterViewedAt ?? 0) : 0

            var start = wasComplete ? 0 : max(0, state.backfillOffset - Self.pageSize)
            var pages = 0
            var newHigh = state.highWaterViewedAt ?? 0
            var newLow = state.lowWaterViewedAt ?? Int.max
            var caughtUp = false

            while pages < Self.maxPages {
                let response: PlexHistoryResponse = try await api.request(.history(start: start, size: Self.pageSize))
                let metadata = response.MediaContainer.Metadata ?? []
                if metadata.isEmpty {
                    caughtUp = true
                    break
                }

                var plays = [Play]()
                plays.reserveCapacity(metadata.count)
                for entry in metadata {
                    guard let ratingKey = entry.ratingKey, !ratingKey.isEmpty,
                          let viewedAt = entry.viewedAt, viewedAt > 0 else { continue }
                    if wasComplete && viewedAt < highWater { caughtUp = true }
                    plays.append(makePlay(entry, ratingKey: ratingKey, viewedAt: viewedAt, time: time, sectionTitles: sectionTitles))
                    newHigh = max(newHigh, viewedAt)
                    newLow = min(newLow, viewedAt)
                }
                try await store.insertPlays(plays)

                pages += 1
                start += metadata.count

                if wasComplete && caughtUp { break }
                if metadata.count < Self.pageSize {
                    caughtUp = true
                    break
                }
                let total = response.MediaContainer.totalSize ?? 0
                if total > 0 && start >= total {
                    caughtUp = true
                    break
                }
                try? await Task.sleep(for: .milliseconds(150))
            }

            if let repeats = try? await store.collapseLoopRepeats(), repeats > 0 {
                MidgarLog.info("Stats: dropped \(repeats) plays a loop repeated", category: .stats)
            }
            let totalRows = try await store.totalRows()
            state.highWaterViewedAt = newHigh > 0 ? newHigh : state.highWaterViewedAt
            if newLow != Int.max {
                state.lowWaterViewedAt = min(state.lowWaterViewedAt ?? newLow, newLow)
            }
            state.totalRows = totalRows
            state.lastSyncAt = Int(Date().timeIntervalSince1970)
            if !wasComplete {
                state.backfillOffset = caughtUp ? 0 : start
            }
            if caughtUp { state.historyComplete = true }
            try await store.saveSyncState(state)

            MidgarLog.info("Stats sync: \(totalRows) rows, \(pages) pages, complete=\(state.historyComplete)", category: .stats)
        } catch {
            MidgarLog.error("Stats sync failed: \(error.localizedDescription)", category: .stats)
        }
    }

    /// Runs enrichment batches until nothing remains or the per-launch cap is hit. With `includeIDs` (Trakt is connected) it
    /// also learns the outside numbers of titles enriched before, which Statistics matches Trakt's plays by. Returns how many
    /// titles' numbers it learned.
    @discardableResult
    func enrichLoop(perLaunchCap: Int, includeIDs: Bool = false) async -> Int {
        var processed = 0
        var learned = 0
        while processed < perLaunchCap {
            let batch = await enrichOnce(itemBatch: 40, showBatch: 20, idBatch: includeIDs ? 40 : 0)
            if batch.processed == 0 { break }
            processed += batch.processed
            learned += batch.learnedIDs
        }
        if processed > 0 {
            MidgarLog.info("Stats enrichment processed \(processed) items, \(learned) with outside ids", category: .stats)
        }
        if let repeats = try? await store.collapseLoopRepeats(), repeats > 0 {
            MidgarLog.info("Stats: dropped \(repeats) plays a loop repeated", category: .stats)
        }
        return learned
    }

    private func enrichOnce(itemBatch: Int, showBatch: Int, idBatch: Int) async -> (processed: Int, learnedIDs: Int) {
        var processed = 0
        var learned = 0
        let now = Int(Date().timeIntervalSince1970)

        if let items = try? await store.itemsNeedingRuntime(limit: itemBatch) {
            for item in items {
                if Task.isCancelled { return (processed, learned) }
                try? await Task.sleep(for: .milliseconds(250))
                guard let meta = await fetchMetadata(ratingKey: item.ratingKey) else { continue }
                let isMovie = (meta.type ?? item.type) == "movie"
                let record = ItemMeta(ratingKey: item.ratingKey, durationMs: meta.duration, year: meta.year, enrichedAt: now)
                try? await store.saveItemMeta(record, genres: isMovie ? meta.genres : [])
                try? await store.saveItemIDs(item.ratingKey, ids: TraktResolver.ids(of: meta))
                processed += 1
                learned += 1
            }
        }

        if let shows = try? await store.showsNeedingMeta(limit: showBatch) {
            for showKey in shows {
                if Task.isCancelled { return (processed, learned) }
                try? await Task.sleep(for: .milliseconds(250))
                guard let meta = await fetchMetadata(ratingKey: showKey) else { continue }
                let record = ShowMeta(ratingKey: showKey, leafCount: meta.leafCount, title: meta.title, thumb: meta.thumb, enrichedAt: now)
                try? await store.saveShowMeta(record, genres: meta.genres)
                try? await store.saveItemIDs(showKey, ids: TraktResolver.ids(of: meta))
                processed += 1
                learned += 1
            }
        }

        if idBatch > 0, let keys = try? await store.itemsNeedingIDs(limit: idBatch) {
            for key in keys {
                if Task.isCancelled { return (processed, learned) }
                try? await Task.sleep(for: .milliseconds(250))
                guard let ids = await outsideIDs(ratingKey: key) else { continue }
                try? await store.saveItemIDs(key, ids: ids)
                processed += 1
                learned += 1
            }
        }

        return (processed, learned)
    }

    /// The outside numbers Plex holds for an item, none for one the server no longer has (so it is not asked again), or nil
    /// when the server could not be asked.
    private func outsideIDs(ratingKey: String) async -> ExternalIDs? {
        do {
            let container = try await api.requestContainer(.metadata(ratingKey: ratingKey))
            return container.Metadata?.first.map(TraktResolver.ids(of:)) ?? ExternalIDs()
        } catch APIError.httpError(let status, _) where status == 404 {
            return ExternalIDs()
        } catch {
            return nil
        }
    }

    private func fetchMetadata(ratingKey: String) async -> PlexMetadata? {
        do {
            let container = try await api.requestContainer(.metadata(ratingKey: ratingKey))
            return container.Metadata?.first
        } catch {
            return nil
        }
    }

    /// The server's libraries and their titles by id; empty when the listing could not be fetched.
    private func loadSections() async -> (titles: [Int: String], directories: [PlexDirectory]) {
        do {
            let container = try await api.requestContainer(.sections)
            let directories = container.Directory ?? []
            var titles = [Int: String]()
            for dir in directories {
                if let key = dir.key, let id = Int(key), let title = dir.title { titles[id] = title }
            }
            return (titles, directories)
        } catch {
            return ([:], [])
        }
    }

    private func makePlay(_ entry: PlexHistoryEntry, ratingKey: String, viewedAt: Int, time: StatsTime, sectionTitles: [Int: String]) -> Play {
        let c = time.components(forViewedAt: viewedAt)
        let sectionTitle = entry.librarySectionTitle ?? entry.librarySectionID.flatMap { sectionTitles[$0] }
        return Play(
            id: nil,
            ratingKey: ratingKey,
            type: entry.type,
            title: entry.title,
            grandparentTitle: entry.grandparentTitle,
            grandparentRatingKey: entry.grandparentRatingKey,
            grandparentThumb: entry.grandparentThumb,
            thumb: entry.thumb,
            parentIndex: entry.parentIndex,
            idx: entry.index,
            viewedAt: viewedAt,
            dayEpoch: c.dayEpoch,
            hourLocal: c.hourLocal,
            weekday: c.weekday,
            monthEpoch: c.monthEpoch,
            monthDay: c.monthDay,
            year: c.year,
            librarySectionID: entry.librarySectionID,
            librarySectionTitle: sectionTitle,
            accountID: entry.accountID,
            deviceID: entry.deviceID
        )
    }
}
