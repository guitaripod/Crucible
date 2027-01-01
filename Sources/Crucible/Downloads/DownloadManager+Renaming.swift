import CrucibleCore
import Foundation

extension DownloadManager {
    /// Another server became the one the app opens with, so every download goes by its title's new name, its files with it. One that is
    /// under way stops and begins again under that name.
    func rename(_ change: SeatChange) {
        let names = items.map { (old: $0.ratingKey, new: change.id($0.ratingKey)) }.filter { $0.old != $0.new }
        guard !names.isEmpty else { return }
        let underWay = items.filter { $0.state.isActive }.map(\.ratingKey)
        underWay.forEach(pause)
        DownloadPaths.rename(names)
        items = items.map { $0.renamed(by: change) }
        resolveRetries.removeAll()
        lastProgressEmit.removeAll()
        persist()
        emit(.changed)
        underWay.map(change.id).forEach(resume)
    }
}

private extension DownloadItem {
    func renamed(by change: SeatChange) -> DownloadItem {
        var item = self
        item.ratingKey = change.id(ratingKey)
        item.grandparentRatingKey = grandparentRatingKey.map(change.id)
        item.parentRatingKey = parentRatingKey.map(change.id)
        item.plexThumbPath = plexThumbPath.map(change.path)
        return item
    }
}

private extension DownloadPaths {
    /// Two servers change names, so a file waits beside the others until every one of them has left its old name.
    static func rename(_ names: [(old: String, new: String)]) {
        let manager = FileManager.default
        func files(_ name: String) -> [URL] { [assetDir(ratingKey: name), posterURL(ratingKey: name), resumeURL(ratingKey: name)] }
        func waiting(_ url: URL) -> URL { url.deletingLastPathComponent().appendingPathComponent("moving-\(url.lastPathComponent)") }
        let moves = names.flatMap { name in zip(files(name.old), files(name.new)) }.filter { manager.fileExists(atPath: $0.0.path) }
        for (old, new) in moves { try? manager.moveItem(at: old, to: waiting(new)) }
        for (_, new) in moves {
            try? manager.removeItem(at: new)
            try? manager.moveItem(at: waiting(new), to: new)
        }
    }
}
