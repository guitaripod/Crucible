import Foundation
import MidgarCore

/// What research made of one file of a library, as Crucible Server reports it for the owner's clean-up.
package struct ResearchState: Decodable, Sendable, Hashable {
    package let ratingKey: String
    /// `matched`, `edited`, `attention`, `refused`, `failed` or `undone`.
    package let state: String
    package let note: String?

    package init(ratingKey: String, state: String, note: String?) {
        self.ratingKey = ratingKey
        self.state = state
        self.note = note
    }
}

/// The copies of one title a library lists apart, the one to keep first.
package struct DuplicateGroup: Sendable, Identifiable, ListSortable {
    package let copies: [PlexMetadata]

    package init(copies: [PlexMetadata]) {
        self.copies = copies
    }

    package var id: String { copies[0].id }
    package var keeper: PlexMetadata { copies[0] }
    package var spares: [PlexMetadata] { Array(copies.dropFirst()) }

    /// A group sorts as the copy it keeps, and by size as what every copy takes together.
    package func sortValue(_ field: ListSortField) -> ListSortValue? {
        field == .size ? .number(Double(copies.reduce(0) { $0 + LibraryCleanup.bytes(of: $1) })) : keeper.sortValue(field)
    }

    /// The disk the copies other than the one to keep take.
    package var spareBytes: Int64 { spares.reduce(0) { $0 + LibraryCleanup.bytes(of: $1) } }

    /// The copy a merge folds the others into, whose watch state the title keeps: the one watched most, then furthest, else
    /// the one to keep. Playback then picks the version that plays best whichever it is.
    package var mergeTarget: PlexMetadata {
        copies.max { lhs, rhs in
            ((lhs.viewCount ?? 0), (lhs.viewOffset ?? 0)) < ((rhs.viewCount ?? 0), (rhs.viewOffset ?? 0))
        }.flatMap { ($0.viewCount ?? 0) > 0 || ($0.viewOffset ?? 0) > 0 ? $0 : nil } ?? keeper
    }
}

/// A kind of trouble the Clean Up screen finds in a library.
package enum CleanupKind: String, CaseIterable, Sendable {
    case duplicates
    case versions
    case unmatched
    case needsLook
    case refused
    case short

    package var title: String {
        switch self {
        case .duplicates: String(localized: "Duplicates", comment: "Clean Up section: titles a library lists more than once")
        case .versions: String(localized: "Several Versions", comment: "Clean Up section: titles kept in more than one file")
        case .unmatched: String(localized: "Not Matched", comment: "Clean Up section: titles the server's agent could not match")
        case .needsLook: String(localized: "Needs a Look", comment: "Clean Up section: files Library Research could not identify")
        case .refused: String(localized: "Left Alone", comment: "Clean Up section: files Library Research refused, since something suggests someone in them is under 18")
        case .short: String(localized: "Under a Minute", comment: "Clean Up section: videos shorter than a minute, often samples or trailers")
        }
    }

    package var explanation: String {
        switch self {
        case .duplicates:
            String(localized: "The same title in two or more places. Merge makes them one title whose copies are versions, and the best one plays; Keep Only deletes the other files.", comment: "Clean Up explanation of the Duplicates section")
        case .versions:
            String(localized: "One title kept in more than one file. The best version plays; Keep Best deletes the rest, Split makes each file a title again.", comment: "Clean Up explanation of the Several Versions section")
        case .unmatched:
            String(localized: "Your server's agent found no match for these, so they show only what the file name says. Fix Match picks the right one.", comment: "Clean Up explanation of the Not Matched section")
        case .needsLook:
            String(localized: "Library Research could not tell what these files are. Rename a file so it says more, then research it again, or edit its details yourself.", comment: "Clean Up explanation of the Needs a Look section")
        case .refused:
            String(localized: "Library Research did not touch these, since something suggests someone in them is under 18. Check each one yourself.", comment: "Clean Up explanation of the Left Alone section")
        case .short:
            String(localized: "Videos shorter than a minute: often samples, trailers or broken files.", comment: "Clean Up explanation of the Under a Minute section")
        }
    }

    package var symbol: String {
        switch self {
        case .duplicates: "square.on.square"
        case .versions: "square.stack.3d.up"
        case .unmatched: "questionmark.circle"
        case .needsLook: "eye"
        case .refused: "hand.raised"
        case .short: "timer"
        }
    }
}

/// What the Clean Up screen finds in one library.
package struct LibraryCleanupReport: Sendable {
    package var total = 0
    package var duplicates: [DuplicateGroup] = []
    package var versions: [PlexMetadata] = []
    package var unmatched: [PlexMetadata] = []
    package var needsLook: [PlexMetadata] = []
    package var refused: [PlexMetadata] = []
    package var short: [PlexMetadata] = []
    /// Why research left each file it could not finish, by rating key.
    package var notes: [String: String] = [:]
    /// Whether Crucible Server said what research made of the library.
    package var hasResearch = false

    package init() {}

    /// The titles of `kind`; a duplicate group counts as its copies.
    package func items(_ kind: CleanupKind) -> [PlexMetadata] {
        switch kind {
        case .duplicates: duplicates.flatMap(\.copies)
        case .versions: versions
        case .unmatched: unmatched
        case .needsLook: needsLook
        case .refused: refused
        case .short: short
        }
    }

    /// How many findings of `kind` there are; a duplicate group counts once.
    package func count(_ kind: CleanupKind) -> Int {
        kind == .duplicates ? duplicates.count : items(kind).count
    }

    /// The kinds with something in them, in the order the screen shows them.
    package var kinds: [CleanupKind] { CleanupKind.allCases.filter { count($0) > 0 } }

    /// The disk every duplicate's spare copies take.
    package var spareBytes: Int64 { duplicates.reduce(0) { $0 + $1.spareBytes } }

    /// The disk the versions other than each title's best take.
    package var spareVersionBytes: Int64 {
        versions.reduce(0) { total, item in
            total + LibraryCleanup.spareVersions(of: item).reduce(0) { $0 + $1.size }
        }
    }

    package var isClean: Bool { kinds.isEmpty }
}

/// The owner's Clean Up of one library: every title read once, then the copies of one title the library lists apart, the titles
/// kept in more than one file, those the agent could not match, what Library Research could not identify or left alone, and
/// videos under a minute; with what fixes each.
package enum LibraryCleanup {
    package static let shortSeconds = 60
    private static let page = 500

    /// The library's report: its titles from the server and, when Crucible Server is paired, what research made of them.
    package static func load(sectionId: String, matchesTitles: Bool, api: APIClient, research: (any SportsSource)?) async throws -> LibraryCleanupReport {
        async let states = researchStates(sectionId: sectionId, research: research)
        let items = try await allItems(sectionId: sectionId, api: api)
        return report(items: items, states: await states, matchesTitles: matchesTitles)
    }

    /// Every title of the library, by sort title, read `page` at a time.
    package static func allItems(sectionId: String, api: APIClient) async throws -> [PlexMetadata] {
        var items: [PlexMetadata] = []
        var total = Int.max
        while items.count < total {
            let container = try await api.requestContainer(.sectionItems(sectionId: sectionId, sort: "titleSort", start: items.count, size: page))
            let found = container.Metadata ?? []
            guard !found.isEmpty else { break }
            items += found
            total = container.totalSize ?? items.count
        }
        return items
    }

    package static func report(items: [PlexMetadata], states: [ResearchState]?, matchesTitles: Bool) -> LibraryCleanupReport {
        var report = LibraryCleanupReport()
        report.total = items.count
        report.duplicates = biggestFirst(duplicateGroups(items))
        report.versions = items.filter(canKeepOne)
        report.short = items.filter { isVideo($0) && (1..<(shortSeconds * 1000)).contains($0.duration ?? 0) }
        if matchesTitles {
            report.unmatched = items.filter { ["movie", "show"].contains($0.mediaType) && !LibraryDuplicates.isMatched($0) }
        }
        guard let states else { return report }
        report.hasResearch = true
        let byKey = Dictionary(items.map { ($0.id, $0) }) { first, _ in first }
        for state in states {
            guard let item = byKey[state.ratingKey] else { continue }
            switch state.state {
            case "attention": report.needsLook.append(item)
            case "refused": report.refused.append(item)
            default: continue
            }
            if let note = state.note, !note.isEmpty { report.notes[item.id] = note }
        }
        let byTitle: (PlexMetadata, PlexMetadata) -> Bool = { ($0.titleSort ?? $0.title).localizedStandardCompare($1.titleSort ?? $1.title) == .orderedAscending }
        report.needsLook.sort(by: byTitle)
        report.refused.sort(by: byTitle)
        return report
    }

    /// What merging `group` does to the report: every copy but the one merged into is gone as a title of its own.
    package static func mergeChange(_ group: DuplicateGroup) -> CleanupChange {
        .gone(Set(group.copies.map(\.id)).subtracting([group.mergeTarget.id]))
    }

    /// `groups` with the one whose spare copies take the most room first, so the cleanup that frees most leads; equal ones
    /// keep their order.
    private static func biggestFirst(_ groups: [DuplicateGroup]) -> [DuplicateGroup] {
        groups.enumerated().map { (bytes: $1.spareBytes, index: $0, group: $1) }
            .sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.index < $1.index }
            .map(\.group)
    }

    /// The copies of each title among `items` that the library lists apart, each group's best copy first, in the order the
    /// title first came.
    package static func duplicateGroups(_ items: [PlexMetadata]) -> [DuplicateGroup] {
        var groups: [[PlexMetadata]] = []
        var slots: [String: [Int]] = [:]
        for item in items {
            guard let key = LibraryDuplicates.key(of: item) else { continue }
            if let slot = slots[key]?.first(where: { LibraryDuplicates.areCopies(groups[$0][0], item) }) {
                groups[slot].append(item)
            } else {
                slots[key, default: []].append(groups.count)
                groups.append([item])
            }
        }
        return groups.filter { $0.count > 1 }.map { DuplicateGroup(copies: $0.sorted(by: LibraryDuplicates.outranks)) }
    }

    /// The bytes of every file of a title.
    package static func bytes(of item: PlexMetadata) -> Int64 {
        (item.Media ?? []).reduce(0) { $0 + $1.size }
    }

    /// A title's versions, the one that plays best anywhere first.
    package static func rankedVersions(of item: PlexMetadata) -> [PlexMedia] {
        (item.Media ?? []).enumerated().sorted { lhs, rhs in
            let (a, b) = (LibraryDuplicates.quality(of: lhs.element), LibraryDuplicates.quality(of: rhs.element))
            return a != b ? a > b : lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// Whether one version of a title can go and leave the others. Plex deletes a file. Jellyfin and Emby fold the files of a film's own
    /// folder whose names begin with the folder's, and delete such a film only with the folder.
    package static func canKeepOne(_ item: PlexMetadata) -> Bool {
        guard (item.Media?.count ?? 0) > 1 else { return false }
        return ServerFleet.kind(of: item.id) == .plex || !folders(of: item).contains { folder, names in
            names.count > 1 && names.allSatisfy { $0.hasPrefix(FilePlace.name(of: folder)) }
        }
    }

    /// Whether the versions of a title can be made titles of their own. Jellyfin and Emby fold those in one folder again at every scan.
    package static func canSplit(_ item: PlexMetadata) -> Bool {
        guard (item.Media?.count ?? 0) > 1 else { return false }
        return ServerFleet.kind(of: item.id) == .plex || folders(of: item).values.allSatisfy { $0.count == 1 }
    }

    /// The names of a title's files by the folder they are in, one for each version.
    private static func folders(of item: PlexMetadata) -> [String: [String]] {
        Dictionary(grouping: (item.Media ?? []).compactMap { $0.Part?.first?.file }, by: FilePlace.folder).mapValues { $0.map(FilePlace.name) }
    }

    /// The versions of a title other than its best.
    package static func spareVersions(of item: PlexMetadata) -> [PlexMedia] {
        Array(rankedVersions(of: item).dropFirst())
    }

    /// Folds a group's copies into one title whose files are its versions.
    package static func merge(_ group: DuplicateGroup, api: APIClient) async throws {
        let target = group.mergeTarget
        try await LibraryManagement.merge(group.copies.map(\.id).filter { $0 != target.id }, into: target.id, api: api)
    }

    /// Deletes the files of every copy in the group but `kept`.
    package static func keepOnly(_ kept: PlexMetadata, of group: DuplicateGroup, api: APIClient) async throws {
        for copy in group.copies where copy.id != kept.id {
            try await LibraryManagement.delete(ratingKey: copy.id, api: api)
        }
    }

    /// Deletes the files of every version of a title but its best.
    package static func keepBestVersion(of item: PlexMetadata, api: APIClient) async throws {
        for media in spareVersions(of: item) {
            guard let mediaId = media.id else { continue }
            try await LibraryManagement.deleteVersion(mediaId, of: item.id, api: api)
        }
    }

    private static func isVideo(_ item: PlexMetadata) -> Bool {
        ["movie", "clip", "video", "episode"].contains(item.mediaType)
    }

    /// What research made of the library, or nil when no server is paired or it cannot say (one from before 0.11.0).
    private static func researchStates(sectionId: String, research: (any SportsSource)?) async -> [ResearchState]? {
        guard let research else { return nil }
        do {
            return try await research.researchStates(library: sectionId)
        } catch {
            MidgarLog.notice("Clean Up has no research states for section \(sectionId): \(error.message)", category: .networking)
            return nil
        }
    }
}

/// The words of the Clean Up screen, which every platform shares.
package enum CleanupCopy {
    package static let title = String(localized: "Clean Up", comment: "Title of the owner's screen that finds duplicates and other trouble in a library")
    package static let merge = String(localized: "Merge", comment: "Clean Up action: fold copies of one title into one title with several versions")
    package static let mergeAll = String(localized: "Merge All", comment: "Clean Up action: merge every group of duplicates")
    package static let keepOnly = String(localized: "Keep Only This…", comment: "Clean Up action: delete every other copy of a title")
    package static let keepBest = String(localized: "Keep Best Version…", comment: "Clean Up action: delete every version of a title but the best one")
    package static let keepBestAll = String(localized: "Keep Best of Each…", comment: "Clean Up action: for every title kept in several files, delete all but the best version")
    package static let split = String(localized: "Split Versions", comment: "Clean Up action: make each file of a title a title of its own again")
    package static let nothing = String(localized: "Nothing to Clean Up", comment: "Clean Up empty state title")
    package static let nothingMessage = String(localized: "No duplicates, stray clips or titles that need a look in this library.", comment: "Clean Up empty state message")
    package static let reading = String(localized: "Reading the whole library…", comment: "Clean Up loading state")
    package static let best = String(localized: "Best", comment: "Tag on the copy or version of a title that plays best")
    package static let watchedHere = String(localized: "Watched", comment: "Tag on the copy of a title someone has watched or started")

    /// The headline of the report: how many titles it covers and what their spare copies take.
    package static func summary(_ report: LibraryCleanupReport) -> String {
        let titles = report.total.formatted()
        guard report.spareBytes > 0 else {
            return String(localized: "\(titles) titles", comment: "Clean Up summary, e.g. 4,183 titles")
        }
        return String(localized: "\(titles) titles · \(bytesText(report.spareBytes)) in spare copies", comment: "Clean Up summary, e.g. 4,183 titles · 210 GB in spare copies")
    }

    /// One duplicate group's line: how many copies and what the spare ones take.
    package static func groupDetail(_ group: DuplicateGroup) -> String {
        String(localized: "\(group.copies.count) copies · \(bytesText(group.spareBytes)) spare", comment: "Clean Up duplicate group detail, e.g. 3 copies · 1.2 GB spare")
    }

    /// A card's line under a title kept more than once: what keeping only its best file frees.
    package static func toFree(_ bytes: Int64) -> String {
        String(localized: "\(bytesText(bytes)) to free", comment: "Clean Up card detail: the disk space keeping only the best copy frees, e.g. 1.2 GB to free")
    }

    package static let keepOnlyBest = String(localized: "Keep Only the Best…", comment: "Clean Up action on a group of duplicates: delete every copy but the best")
    package static let showCopies = String(localized: "Show Copies", comment: "Clean Up action: open the copies of one title side by side")
    package static let copiesExplanation = String(localized: "The best copy is first. Merge keeps every file as a version of one title; Keep Only This deletes the files of the others.", comment: "Explanation above the copies of one title in Clean Up")

    /// A running time as minutes and seconds ("0:12").
    package static func shortLength(_ item: PlexMetadata) -> String {
        let seconds = (item.duration ?? 0) / 1000
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// One copy or version's line: its format, picture and folder, and its size.
    package static func copyDetail(_ media: PlexMedia?) -> String {
        [LibraryDuplicates.label(of: media), media.map { bytesText($0.size) }].compactMap { $0 }.joined(separator: " · ")
    }

    package static func mergeAllMessage(_ count: Int) -> String {
        String(localized: "\(count) titles each become one title with several versions. Nothing is deleted, and Split Versions undoes it.", comment: "Confirmation message for merging every duplicate group")
    }

    package static func keepOnlyMessage(_ kept: PlexMetadata, _ group: DuplicateGroup) -> String {
        let others = group.copies.filter { $0.id != kept.id }
        let bytes = others.reduce(Int64(0)) { $0 + LibraryCleanup.bytes(of: $1) }
        return String(localized: "This deletes the files of the \(others.count) other copies (\(bytesText(bytes))) from your server's disk. It cannot be undone, and the server only allows it when Allow Media Deletion is on in its settings.", comment: "Confirmation message for deleting every other copy of a title")
    }

    package static func keepBestMessage(_ item: PlexMetadata) -> String {
        let spare = LibraryCleanup.spareVersions(of: item)
        let bytes = spare.reduce(Int64(0)) { $0 + $1.size }
        return String(localized: "This deletes \(spare.count) other files (\(bytesText(bytes))) of \(item.title) from your server's disk. It cannot be undone, and the server only allows it when Allow Media Deletion is on in its settings.", comment: "Confirmation message for deleting every version of a title but the best")
    }

    package static func keepBestAllMessage(_ report: LibraryCleanupReport) -> String {
        String(localized: "This deletes every version but the best of \(report.versions.count) titles (\(bytesText(report.spareVersionBytes))) from your server's disk. It cannot be undone, and the server only allows it when Allow Media Deletion is on in its settings.", comment: "Confirmation message for keeping only the best version of every title")
    }

    package static func bytesText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
