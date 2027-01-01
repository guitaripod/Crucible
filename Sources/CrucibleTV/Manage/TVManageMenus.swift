import CrucibleCore
import CrucibleDesign
import UIKit

/// The server owner's tools on Apple TV, the same ones the iPhone offers: a title's Manage menu (refresh, analyze, Fix Match,
/// Edit Details, research again or take it back, split or trim its versions, delete) and a
/// library's (Clean Up, scan, refresh, analyze, empty the trash). Nobody else sees them: the server would refuse them anyway.
@MainActor
enum TVManageMenus {
    /// `researched` is for a file Library Research has seen, which can be researched again or given back. `leavesScreenWhenDeleted`
    /// is for a title's own screen, which has nothing left to show once the title is gone; a list just reloads.
    static func itemMenu(
        for item: PlexMetadata,
        env: TVAppEnvironment,
        host: UIViewController,
        researched: Bool = false,
        leavesScreenWhenDeleted: Bool = false,
        reload: @escaping @MainActor () -> Void
    ) -> UIMenu? {
        let tools = ServerOwnership.tools(on: item.id)
        guard !tools.isEmpty, ["movie", "show", "season", "episode"].contains(item.mediaType) else { return nil }
        let api = env.api
        let key = item.id
        var actions: [UIMenuElement] = [
            UIAction(title: ManageCopy.refreshMetadata, image: UIImage(systemName: "arrow.clockwise")) { _ in
                run(host: host, reloadAfter: .seconds(3), reload: reload) { try await LibraryManagement.refresh(ratingKey: key, api: api) }
            },
        ]
        if tools.contains(.analyze) {
            actions.append(UIAction(title: ManageCopy.analyze, image: UIImage(systemName: "waveform.badge.magnifyingglass")) { _ in
                run(host: host, reloadAfter: .seconds(3), reload: reload) { try await LibraryManagement.analyze(ratingKey: key, api: api) }
            })
        }
        let isMatchable = item.mediaType == "movie" || item.mediaType == "show"
        if isMatchable, tools.contains(.match) {
            actions.append(UIAction(title: ManageCopy.fixMatch, image: UIImage(systemName: "link")) { _ in
                TVNavigation.push(TVFixMatchViewController(item: item, api: api, onMatched: reload), from: host)
            })
        }
        if isMatchable, tools.contains(.unmatch) {
            actions.append(UIAction(title: ManageCopy.unmatch, image: UIImage(systemName: "minus.circle")) { _ in
                run(host: host, reloadAfter: .seconds(2), reload: reload) { try await LibraryManagement.unmatch(ratingKey: key, api: api) }
            })
        }
        if item.mediaType == "show", tools.contains(.showSettings) {
            actions.append(UIAction(title: ManageCopy.showSettings, image: UIImage(systemName: "slider.horizontal.3")) { _ in
                TVNavigation.push(TVShowSettingsViewController(ratingKey: key, api: api), from: host)
            })
        }
        if let section = item.librarySectionID.map(String.init) {
            actions.append(UIAction(title: ManageCopy.editDetails, image: UIImage(systemName: "pencil")) { _ in
                TVNavigation.push(TVEditDetailsViewController(edit: MetadataEdit(item: item, sectionId: section), api: api, onSaved: reload), from: host)
            })
        }
        if researched {
            actions.append(contentsOf: researchActions(ratingKey: key, host: host, reload: reload))
        }
        var removals: [UIMenuElement] = []
        if LibraryCleanup.canSplit(item) {
            actions.append(UIAction(title: CleanupCopy.split, image: UIImage(systemName: "square.split.2x1")) { _ in
                run(host: host, reloadAfter: .seconds(1), reload: reload) { try await LibraryManagement.split(ratingKey: key, api: api) }
            })
        }
        if LibraryCleanup.canKeepOne(item) {
            removals.append(UIAction(title: CleanupCopy.keepBest, image: UIImage(systemName: "square.stack.3d.down.right"), attributes: .destructive) { _ in
                host.presentConfirmation(
                    title: CleanupCopy.keepBest,
                    message: CleanupCopy.keepBestMessage(item),
                    confirmTitle: String(localized: "Delete", comment: "Button that confirms deleting a title from the server")
                ) {
                    run(host: host, reloadAfter: .seconds(1), reload: reload) { try await LibraryCleanup.keepBestVersion(of: item, api: api) }
                }
            })
        }
        let delete = UIAction(title: ManageCopy.delete, image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
            host.presentConfirmation(
                title: ManageCopy.delete,
                message: ManageCopy.deleteMessage(item.title),
                confirmTitle: String(localized: "Delete", comment: "Button that confirms deleting a title from the server")
            ) {
                if leavesScreenWhenDeleted {
                    Task { @MainActor [weak host] in
                        do {
                            try await LibraryManagement.delete(ratingKey: key, api: api)
                            if let host { TVNavigation.pop(from: host) }
                        } catch {
                            host?.presentAlert(title: ManageCopy.failed, message: ConnectionError.message(for: error))
                        }
                    }
                } else {
                    run(host: host, reloadAfter: .zero, reload: reload) { try await LibraryManagement.delete(ratingKey: key, api: api) }
                }
            }
        }
        return UIMenu(title: ManageCopy.menuTitle, image: UIImage(systemName: "wrench.and.screwdriver"), children: [
            UIMenu(options: .displayInline, children: actions),
            UIMenu(options: .displayInline, children: removals + [delete]),
        ])
    }

    /// Research Again and Take Back Research for a file Library Research has seen, sent to the paired Crucible Server.
    private static func researchActions(ratingKey: String, host: UIViewController, reload: @escaping @MainActor () -> Void) -> [UIMenuElement] {
        [
            UIAction(title: LibraryBatchAction.researchAgain.title, image: UIImage(systemName: LibraryBatchAction.researchAgain.symbol)) { _ in
                run(host: host, reloadAfter: .seconds(2), reload: reload) { try await research { try await $0.redoSports(ratingKey: ratingKey) } }
            },
            UIAction(title: LibraryBatchAction.takeBack.title, image: UIImage(systemName: LibraryBatchAction.takeBack.symbol)) { _ in
                host.presentConfirmation(title: LibraryBatchAction.takeBack.title, message: SportsCopy.takeBackQuestion, confirmTitle: LibraryBatchAction.takeBack.title) {
                    run(host: host, reloadAfter: .seconds(2), reload: reload) { try await research { try await $0.undoSports(ratingKey: ratingKey) } }
                }
            },
        ]
    }

    /// Sends `work` to the paired Crucible Server, or fails as unpaired when there is none.
    private static func research(_ work: (CompanionClient) async throws -> Void) async throws {
        guard let client = CompanionClient.paired() else { throw CompanionError.notPaired }
        try await work(client)
    }

    /// Clean Up (`cleanUp`, the kinds of trouble the library has, each opening its titles), then scan, refresh, analyze and
    /// empty the trash of a library.
    static func libraryMenu(sectionId: String, env: TVAppEnvironment, host: UIViewController, cleanUp: UIMenuElement? = nil) -> UIMenu? {
        let tools = ServerOwnership.tools(on: sectionId)
        guard !tools.isEmpty else { return nil }
        let api = env.api
        return UIMenu(title: ManageCopy.menuTitle, image: UIImage(systemName: "wrench.and.screwdriver"), children: (cleanUp.map { [$0] } ?? []) + [
            UIAction(title: ManageCopy.scanLibrary, image: UIImage(systemName: "arrow.triangle.2.circlepath")) { _ in
                run(host: host) { try await LibraryManagement.scan(sectionId: sectionId, force: false, api: api) }
            },
            UIAction(title: ManageCopy.refreshLibrary, image: UIImage(systemName: "arrow.clockwise")) { _ in
                host.presentConfirmation(title: ManageCopy.refreshLibrary, message: ManageCopy.refreshLibraryMessage, confirmTitle: ManageCopy.refreshLibrary) {
                    run(host: host) { try await LibraryManagement.scan(sectionId: sectionId, force: true, api: api) }
                }
            },
        ] + (tools.contains(.analyze) ? [
            UIAction(title: ManageCopy.analyzeLibrary, image: UIImage(systemName: "waveform.badge.magnifyingglass")) { _ in
                run(host: host) { try await LibraryManagement.analyze(sectionId: sectionId, api: api) }
            },
        ] : []) + (tools.contains(.emptyTrash) ? [
            UIAction(title: ManageCopy.emptyTrash, image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
                host.presentConfirmation(title: ManageCopy.emptyTrash, message: ManageCopy.emptyTrashMessage, confirmTitle: ManageCopy.emptyTrash) {
                    run(host: host) { try await LibraryManagement.emptyTrash(sectionId: sectionId, api: api) }
                }
            },
        ] : []))
    }

    /// Sends a tool to the server: an alert says it went, or that the server refused it, and the screen reloads once the
    /// server has had a moment to do it.
    static func run(
        host: UIViewController,
        reloadAfter delay: Duration? = nil,
        reload: (@MainActor () -> Void)? = nil,
        _ work: @escaping @MainActor () async throws -> Void
    ) {
        Task { @MainActor [weak host] in
            do {
                try await work()
                host?.presentAlert(title: ManageCopy.done)
                if let delay, let reload {
                    try? await Task.sleep(for: delay)
                    reload()
                }
            } catch {
                host?.presentAlert(title: ManageCopy.failed, message: ConnectionError.message(for: error))
            }
        }
    }
}
