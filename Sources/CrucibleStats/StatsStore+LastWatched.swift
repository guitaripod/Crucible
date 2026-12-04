import CrucibleCore
import Foundation
import GRDB
import MidgarCore

extension StatsStore {
    /// The poster paths of the titles the viewer watched last, newest first, for the Pro sheet's stage. A show stands for all its
    /// episodes with its own poster and a film with its own, each title once, read from the Plex mirror for the account and the
    /// libraries Statistics counts. A title whose poster is not known is left out.
    package func lastWatchedPosters(limit: Int) async throws -> [String] {
        guard limit > 0 else { return [] }
        return try await dbQueue.read { db in
            let scope = try Self.scope(db)
            let account = scope.clause()
            return try String.fetchAll(db, sql: """
                SELECT poster FROM (
                    SELECT MAX(grandparentThumb) AS poster, MAX(viewedAt) AS last
                    FROM \(scope.table)
                    WHERE type = 'episode' AND grandparentRatingKey IS NOT NULL\(account)
                    GROUP BY grandparentRatingKey
                    UNION ALL
                    SELECT MAX(thumb) AS poster, MAX(viewedAt) AS last
                    FROM \(scope.table)
                    WHERE type = 'movie'\(account)
                    GROUP BY ratingKey
                )
                WHERE poster IS NOT NULL AND poster != ''
                ORDER BY last DESC, poster
                LIMIT ?
                """, arguments: [limit])
        }
    }

    /// `lastWatchedPosters` with a failure logged and reported as none, which leaves the Pro sheet's stage on the crystal.
    package func lastWatchedPostersOrEmpty(limit: Int) async -> [String] {
        do {
            return try await lastWatchedPosters(limit: limit)
        } catch is CancellationError {
            return []
        } catch {
            MidgarLog.error("Last watched posters for the Pro sheet failed: \(error.localizedDescription)", category: .stats)
            return []
        }
    }
}
