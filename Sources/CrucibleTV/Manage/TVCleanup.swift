import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// Clean Up on Apple TV (`CleanupViewController` on iPhone and iPad): a library's Manage menu lists each kind of trouble the
/// report found with how many, and each opens a grid of it under how much keeping only the best of each would free. A duplicate opens its copies, and a long press merges them or keeps
/// only the best; the other kinds offer the owner's tools for the title. The report the library read ahead shows at once, a
/// fresh one follows, and what an action did shows before it arrives.
@MainActor
enum TVCleanup {
    /// The Clean Up submenu of a library's Manage menu.
    static func menu(section: LibrarySection, env: TVAppEnvironment, host: UIViewController) -> UIMenuElement {
        let feed = TVCleanupFeed(section: section, api: env.api)
        let kinds = UIDeferredMenuElement.uncached { [weak host] completion in
            Task { @MainActor in
                guard let report = try? await feed.report() else {
                    completion([UIAction(title: ManageCopy.failed, attributes: .disabled) { _ in }])
                    return
                }
                guard !report.isClean else {
                    completion([UIAction(title: CleanupCopy.nothing, attributes: .disabled) { _ in }])
                    return
                }
                completion(report.kinds.map { kind in
                    UIAction(title: kind.title, subtitle: report.count(kind).formatted(), image: UIImage(systemName: kind.symbol)) { _ in
                        guard let host else { return }
                        TVNavigation.push(grid(kind, feed: feed, env: env), from: host)
                    }
                })
            }
        }
        return UIMenu(title: CleanupCopy.title, image: UIImage(systemName: "sparkles"), children: [kinds])
    }

    private static func grid(_ kind: CleanupKind, feed: TVCleanupFeed, env: TVAppEnvironment) -> TVMediaGridViewController {
        let grid = TVMediaGridViewController(
            title: kind.title,
            empty: .init(symbol: "sparkles", title: CleanupCopy.nothing, message: CleanupCopy.nothingMessage),
            card: { card($0, kind: kind, feed: feed) },
            load: { try await feed.items(kind) }
        )
        grid.sortable = .cleanup
        if kind == .duplicates {
            grid.sorting = { _ in SortableList.cleanup.sorted(feed.groups).map(\.keeper) }
        }
        grid.summary = { items in feed.progress ?? summary(items.count, freeing: feed.spareBytes(kind)) }
        feed.onFresh = { [weak grid] in grid?.reload() }
        grid.onSelect = { [weak grid] item in
            guard let grid else { return }
            if kind == .duplicates, let group = feed.group(item.id) {
                TVNavigation.push(copies(group, feed: feed, env: env, parent: grid), from: grid)
            } else if let destination = LibraryDestination(browsing: item) {
                TVScreens.open(destination, env: env, from: grid)
            }
        }
        grid.contextMenu = { [weak grid] item in
            guard let grid else { return nil }
            if kind == .duplicates, let group = feed.group(item.id) {
                return groupMenu(group, feed: feed, env: env, grid: grid)
            }
            return itemMenu(item, kind: kind, feed: feed, env: env, grid: grid)
        }
        return grid
    }

    /// How many titles the grid holds and, for copies and versions, the disk keeping only the best of each frees.
    private static func summary(_ count: Int, freeing bytes: Int64) -> String {
        let titles = count == 1 ? String(localized: "1 title") : String(localized: "\(count) titles")
        return bytes > 0 ? "\(titles) · \(CleanupCopy.toFree(bytes))" : titles
    }

    private static func card(_ item: PlexMetadata, kind: CleanupKind, feed: TVCleanupFeed) -> TVCardItem {
        var card = TVScreens.titleCard(item)
        card.title = item.shownTitle
        card.progress = nil
        card.isUnwatched = false
        switch kind {
        case .duplicates:
            guard let group = feed.group(item.id) else { break }
            card.subtitle = CleanupCopy.toFree(group.spareBytes)
            card.badgeText = "×\(group.copies.count)"
        case .versions:
            card.subtitle = CleanupCopy.toFree(LibraryCleanup.spareVersions(of: item).reduce(Int64(0)) { $0 + $1.size })
            card.badgeText = "×\(item.Media?.count ?? 0)"
        case .needsLook, .refused:
            card.subtitle = feed.note(item.id) ?? card.subtitle
        case .short:
            card.subtitle = [CleanupCopy.shortLength(item), LibraryDuplicates.label(of: item.Media?.first)].compactMap { $0 }.joined(separator: " · ")
        case .unmatched:
            card.subtitle = LibraryDuplicates.label(of: item.Media?.first) ?? card.subtitle
        }
        return card
    }

    private static func groupMenu(_ group: DuplicateGroup, feed: TVCleanupFeed, env: TVAppEnvironment, grid: TVMediaGridViewController) -> UIMenu {
        UIMenu(title: group.keeper.shownTitle, children: [
            UIAction(title: CleanupCopy.merge, image: UIImage(systemName: "arrow.triangle.merge")) { [weak grid] _ in
                guard let grid else { return }
                feed.work([group], host: grid, change: LibraryCleanup.mergeChange) { try await LibraryCleanup.merge($0, api: $1) }
            },
            UIAction(title: CleanupCopy.showCopies, image: UIImage(systemName: "square.on.square")) { [weak grid] _ in
                guard let grid else { return }
                TVNavigation.push(copies(group, feed: feed, env: env, parent: grid), from: grid)
            },
            UIMenu(options: .displayInline, children: [
                UIAction(title: CleanupCopy.keepOnlyBest, image: UIImage(systemName: "trash"), attributes: .destructive) { [weak grid] _ in
                    grid?.presentConfirmation(title: CleanupCopy.keepOnlyBest, message: CleanupCopy.keepOnlyMessage(group.keeper, group),
                                              confirmTitle: String(localized: "Delete", comment: "Button that confirms deleting a title from the server")) {
                        guard let grid else { return }
                        feed.work([group], host: grid, change: { .gone(Set($0.spares.map(\.id))) }) { try await LibraryCleanup.keepOnly($0.keeper, of: $0, api: $1) }
                    }
                },
            ]),
            UIMenu(options: .displayInline, children: [
                UIAction(title: CleanupCopy.mergeAll, image: UIImage(systemName: "square.stack.3d.up")) { [weak grid] _ in
                    let groups = feed.groups
                    grid?.presentConfirmation(title: CleanupCopy.mergeAll, message: CleanupCopy.mergeAllMessage(groups.count), confirmTitle: CleanupCopy.mergeAll) {
                        guard let grid else { return }
                        feed.work(groups, host: grid, change: LibraryCleanup.mergeChange) { try await LibraryCleanup.merge($0, api: $1) }
                    }
                },
            ]),
        ])
    }

    private static func itemMenu(_ item: PlexMetadata, kind: CleanupKind, feed: TVCleanupFeed, env: TVAppEnvironment, grid: TVMediaGridViewController) -> UIMenu {
        var elements: [UIMenuElement] = [
            UIAction(title: String(localized: "Play", comment: "Button or menu label that starts playback"), image: UIImage(systemName: "play.fill")) { [weak grid] _ in
                guard let grid else { return }
                TVScreens.play(env, request: TVPlaybackRequest(item: item), from: grid)
            },
            UIAction(title: String(localized: "View Details"), image: UIImage(systemName: "info.circle")) { [weak grid] _ in
                guard let grid, let destination = LibraryDestination(browsing: item) else { return }
                TVScreens.open(destination, env: env, from: grid)
            },
        ]
        elements += TVArtworkMenu.elements(for: item, api: env.api, host: grid) { feed.changed() }
        let researched = feed.hasResearch && (feed.note(item.id) != nil || kind == .needsLook || kind == .refused)
        if let manage = TVManageMenus.itemMenu(for: item, env: env, host: grid, researched: researched, reload: { feed.changed() }) {
            elements.append(manage)
        }
        if kind == .versions {
            elements.append(UIMenu(options: .displayInline, children: [
                UIAction(title: CleanupCopy.keepBestAll, image: UIImage(systemName: "square.stack.3d.down.right"), attributes: .destructive) { [weak grid] _ in
                    let titles = feed.versions
                    grid?.presentConfirmation(title: CleanupCopy.keepBestAll, message: feed.keepBestAllMessage,
                                              confirmTitle: String(localized: "Delete", comment: "Button that confirms deleting a title from the server")) {
                        guard let grid else { return }
                        feed.work(titles, host: grid, change: { .oneVersion([$0.id]) }) { try await LibraryCleanup.keepBestVersion(of: $0, api: $1) }
                    }
                },
            ]))
        }
        return UIMenu(title: item.shownTitle, children: elements)
    }

    /// The copies of one title, the best first: Select opens one, a long press plays it, keeps only it or merges them all.
    private static func copies(_ group: DuplicateGroup, feed: TVCleanupFeed, env: TVAppEnvironment, parent: TVMediaGridViewController) -> TVMediaGridViewController {
        let grid = TVMediaGridViewController(
            title: group.keeper.shownTitle,
            card: { copy in
                let media = copy.Media?.first
                var card = TVScreens.titleCard(copy)
                card.title = LibraryDuplicates.label(of: media) ?? copy.shownTitle
                let watched = (copy.viewCount ?? 0) > 0 || (copy.viewOffset ?? 0) > 0
                card.subtitle = [media.map { CleanupCopy.bytesText($0.size) }, CleanupCopy.shortLength(copy), watched ? CleanupCopy.watchedHere : nil]
                    .compactMap { $0 }.joined(separator: " · ")
                card.detail = media?.Part?.first?.file.map { ($0 as NSString).deletingLastPathComponent }
                card.eyebrow = copy.id == group.keeper.id ? CleanupCopy.best : nil
                card.progress = nil
                card.isUnwatched = false
                return card
            },
            load: { group.copies }
        )
        grid.summary = { _ in [CleanupCopy.groupDetail(group), CleanupCopy.copiesExplanation].joined(separator: " · ") }
        grid.onSelect = { [weak grid] copy in
            guard let grid, let destination = LibraryDestination(browsing: copy) else { return }
            TVScreens.open(destination, env: env, from: grid)
        }
        grid.contextMenu = { [weak grid] copy in
            guard let grid else { return nil }
            return UIMenu(title: LibraryDuplicates.label(of: copy.Media?.first) ?? copy.shownTitle, children: [
                UIAction(title: String(localized: "Play", comment: "Button or menu label that starts playback"), image: UIImage(systemName: "play.fill")) { [weak grid] _ in
                    guard let grid else { return }
                    TVScreens.play(env, request: TVPlaybackRequest(item: copy), from: grid)
                },
                UIAction(title: CleanupCopy.merge, image: UIImage(systemName: "arrow.triangle.merge")) { [weak grid, weak parent] _ in
                    guard let grid, let parent else { return }
                    feed.work([group], host: parent, leaving: grid, change: LibraryCleanup.mergeChange) { try await LibraryCleanup.merge($0, api: $1) }
                },
                UIMenu(options: .displayInline, children: [
                    UIAction(title: CleanupCopy.keepOnly, image: UIImage(systemName: "trash"), attributes: .destructive) { [weak grid, weak parent] _ in
                        grid?.presentConfirmation(title: CleanupCopy.keepOnly, message: CleanupCopy.keepOnlyMessage(copy, group),
                                                  confirmTitle: String(localized: "Delete", comment: "Button that confirms deleting a title from the server")) {
                            guard let grid, let parent else { return }
                            let others = Set(group.copies.map(\.id)).subtracting([copy.id])
                            feed.work([group], host: parent, leaving: grid, change: { _ in .gone(others) }) { try await LibraryCleanup.keepOnly(copy, of: $0, api: $1) }
                        }
                    },
                ]),
            ])
        }
        return grid
    }
}

/// One library's Clean Up report for the Apple TV screens: the kept report at once, a fresh read behind it, and actions run a
/// few at a time with what went through applied before the server is read again.
@MainActor
final class TVCleanupFeed {
    private let section: LibrarySection
    private let api: APIClient
    private var isFresh = false
    private(set) var progress: String?
    private var isWorking = false
    var onFresh: (() -> Void)?

    init(section: LibrarySection, api: APIClient) {
        self.section = section
        self.api = api
    }

    private var kept: LibraryCleanupReport? { CleanupReports.shared.report(sectionId: section.id, api: api) }

    /// The kept report, or the library read now; a kept one not read since the last change is read again behind it.
    func report() async throws -> LibraryCleanupReport {
        if let kept {
            if !isFresh { refresh() }
            return kept
        }
        let report = try await read()
        isFresh = true
        return report
    }

    func items(_ kind: CleanupKind) async throws -> [PlexMetadata] {
        let report = try await report()
        return kind == .duplicates ? report.duplicates.map(\.keeper) : report.items(kind)
    }

    var groups: [DuplicateGroup] { kept?.duplicates ?? [] }

    /// What keeping only the best copy or version of each title of `kind` frees.
    func spareBytes(_ kind: CleanupKind) -> Int64 {
        switch kind {
        case .duplicates: kept?.spareBytes ?? 0
        case .versions: kept?.spareVersionBytes ?? 0
        default: 0
        }
    }
    var versions: [PlexMetadata] { kept?.versions ?? [] }
    var hasResearch: Bool { kept?.hasResearch ?? false }
    var keepBestAllMessage: String { kept.map(CleanupCopy.keepBestAllMessage) ?? "" }

    func group(_ id: String) -> DuplicateGroup? {
        kept?.duplicates.first { $0.id == id }
    }

    /// Research's note on a file without the words that only repeat its state.
    func note(_ id: String) -> String? {
        guard let note = kept?.notes[id] else { return nil }
        guard let colon = note.firstIndex(of: ":") else { return note }
        let rest = note[note.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? note : rest
    }

    private func read() async throws -> LibraryCleanupReport {
        try await CleanupReports.shared.read(sectionId: section.id, matchesTitles: section.matchesTitles, api: api,
                                             research: ServerOwnership.allows(.crucibleServer, on: section.id) ? CompanionClient.paired() : nil)
    }

    private func refresh() {
        isFresh = true
        Task { [weak self] in
            guard let self else { return }
            let clock = ContinuousClock()
            let start = clock.now
            guard let report = try? await read() else { return }
            MidgarLog.notice("TV Clean Up section=\(section.id) titles=\(report.total) duplicates=\(report.duplicates.count) load=\((clock.now - start).milliseconds)ms", category: .ui)
            onFresh?()
        }
    }

    /// Something changed the library: `change` shows at once and the library is read again.
    func changed(_ change: CleanupChange? = nil) {
        CleanupReports.shared.changed(sectionId: section.id, api: api, by: change)
        isFresh = false
        onFresh?()
    }

    /// Runs `step` on each of `targets` a few at a time, the progress in the grid's summary; `leaving`, a screen above `host`,
    /// closes once it is done. What went through shows at once, an alert names what failed, and the library is read again.
    func work<Target: Sendable>(_ targets: [Target], host: UIViewController, leaving: UIViewController? = nil, change: (Target) -> CleanupChange,
                                _ step: @escaping @Sendable (Target, APIClient) async throws -> Void) {
        guard !isWorking, !targets.isEmpty else { return }
        isWorking = true
        let api = api
        let total = targets.count
        let jobs = targets.map { (target: $0, change: change($0)) }
        let done = Done()
        progress = SelectionCopy.working(0, of: total)
        onFresh?()
        let report: @Sendable (Int) async -> Void = { [weak self] count in await self?.showProgress(count, of: total) }
        Task { [weak self, weak host, weak leaving] in
            let outcome = await LibraryBatch.each(jobs, progress: report) { job in
                try await step(job.target, api)
                await done.add(job.change)
            }
            await api.invalidateCache()
            guard let self else { return }
            isWorking = false
            progress = nil
            for change in await done.changes { CleanupReports.shared.changed(sectionId: section.id, api: api, by: change) }
            if let leaving { TVNavigation.pop(from: leaving) }
            changed()
            if outcome.failed > 0 {
                host?.presentAlert(title: outcome.title, message: outcome.firstError)
            }
        }
    }

    private func showProgress(_ count: Int, of total: Int) {
        progress = SelectionCopy.working(count, of: total)
        onFresh?()
    }

    private actor Done {
        var changes: [CleanupChange] = []
        func add(_ change: CleanupChange) { changes.append(change) }
    }
}
