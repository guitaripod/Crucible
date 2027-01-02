import CrucibleCore
import Foundation
import MidgarCore
import os

/// Deterministic on-disk locations for downloaded media. Kept nonisolated so the background
/// URLSession delegate can move a finished temp file synchronously without hopping actors.
enum DownloadPaths {
    private static let log = Logger(subsystem: "com.guitaripod.crucible", category: "downloads")

    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Downloads", isDirectory: true)
    }

    static var manifestURL: URL { directory.appendingPathComponent("manifest.json") }

    static func mediaURL(ratingKey: String, ext: String) -> URL {
        directory.appendingPathComponent("\(ratingKey).\(ext)")
    }

    /// Folder holding a downloaded HLS asset (local playlist + segments) for one item.
    static func assetDir(ratingKey: String) -> URL {
        directory.appendingPathComponent(ratingKey, isDirectory: true)
    }

    static let playlistName = "index.m3u8"

    static func playlistURL(ratingKey: String) -> URL {
        assetDir(ratingKey: ratingKey).appendingPathComponent(playlistName)
    }

    /// The file this title's folder holds, whole or as far as it has come; nil for a converted copy.
    static func file(ratingKey: String) -> DownloadedFile? {
        let record = assetDir(ratingKey: ratingKey).appendingPathComponent(DownloadedFile.recordName)
        return (try? Data(contentsOf: record)).flatMap { try? JSONDecoder().decode(DownloadedFile.self, from: $0) }
    }

    /// Makes the title's folder ready for `file`, emptied of anything that is not of it.
    static func begin(_ file: DownloadedFile, ratingKey: String) throws {
        let folder = assetDir(ratingKey: ratingKey)
        guard self.file(ratingKey: ratingKey)?.goesOn(as: file) != true else { return }
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        excludeFromBackup(folder)
        try JSONEncoder().encode(file).write(to: folder.appendingPathComponent(DownloadedFile.recordName), options: .atomic)
    }

    /// Empties the title's folder of a file that is not gone on with.
    static func forgetFile(ratingKey: String) {
        guard file(ratingKey: ratingKey) != nil else { return }
        try? FileManager.default.removeItem(at: assetDir(ratingKey: ratingKey))
    }

    /// The subtitles beside `file` that the server gave.
    static func subtitles(of file: DownloadedFile, ratingKey: String) -> Set<String> {
        let folder = assetDir(ratingKey: ratingKey)
        return Set(file.names.filter(DownloadedFile.isSpare).filter { name in
            ((try? folder.appendingPathComponent(name).resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) > 0
        })
    }

    static func posterURL(ratingKey: String) -> URL {
        directory.appendingPathComponent("\(ratingKey).jpg")
    }

    static func resumeURL(ratingKey: String) -> URL {
        directory.appendingPathComponent("\(ratingKey).resume")
    }

    /// Keeps what a server sent for `name` if it is what `request` asked for. A file the film plays without is kept empty when the server has
    /// none, so it is not asked for again.
    static func keep(_ sent: URL, of response: URLResponse?, to request: URLRequest?, ratingKey: String, name: String) -> Bool {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let size = (try? sent.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard DownloadedFile.isAnswer(Int64(size), status: status, to: request) else {
            MidgarLog.error("Piece refused status=\(status) size=\(size) key=\(ratingKey) name=\(name)", category: .persistence)
            guard DownloadedFile.isSpare(name) else { return false }
            return FileManager.default.createFile(atPath: assetDir(ratingKey: ratingKey).appendingPathComponent(name).path, contents: nil)
        }
        return commitSegment(tempURL: sent, ratingKey: ratingKey, name: name)
    }

    /// Synchronously moves a finished segment temp file into the item's asset folder. Safe to call
    /// from the background URLSession delegate queue (the temp file is valid only until it returns).
    private static func commitSegment(tempURL: URL, ratingKey: String, name: String) -> Bool {
        let dir = assetDir(ratingKey: ratingKey)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: dest)
        do {
            try FileManager.default.moveItem(at: tempURL, to: dest)
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    static func ensureDirectory() -> Bool {
        let dir = directory
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir.path) {
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            } catch {
                log.error("Create downloads dir failed: \(error.localizedDescription, privacy: .public)")
                return false
            }
        }
        excludeFromBackup(dir)
        return true
    }

    static func excludeFromBackup(_ url: URL) {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutable = url
        try? mutable.setResourceValues(values)
    }

    /// Synchronously moves a finished temp download to its final location, replacing any existing file.
    /// Returns the destination URL on success. Safe to call from the URLSession delegate queue.
    static func commit(tempURL: URL, ratingKey: String, ext: String) -> URL? {
        ensureDirectory()
        let dest = mediaURL(ratingKey: ratingKey, ext: ext)
        let fm = FileManager.default
        do {
            if fm.fileExists(atPath: dest.path) {
                try fm.removeItem(at: dest)
            }
            try fm.moveItem(at: tempURL, to: dest)
            excludeFromBackup(dest)
            return dest
        } catch {
            log.error("Commit download \(ratingKey, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}

/// Owns the on-disk manifest, posters and resume blobs. The in-memory authoritative list lives
/// on `DownloadManager` (MainActor); this actor performs all file I/O off the main thread.
actor DownloadStore {
    private static let log = Logger(subsystem: "com.guitaripod.crucible", category: "downloads")

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()
    private let decoder = JSONDecoder()

    func load() -> [DownloadItem] {
        DownloadPaths.ensureDirectory()
        guard let data = try? Data(contentsOf: DownloadPaths.manifestURL) else { return [] }
        do {
            return try decoder.decode([DownloadItem].self, from: data)
        } catch {
            Self.log.error("Manifest decode failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    func save(_ items: [DownloadItem]) {
        DownloadPaths.ensureDirectory()
        do {
            let data = try encoder.encode(items)
            try data.write(to: DownloadPaths.manifestURL, options: .atomic)
        } catch {
            Self.log.error("Manifest save failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func savePoster(_ data: Data, ratingKey: String) {
        DownloadPaths.ensureDirectory()
        let url = DownloadPaths.posterURL(ratingKey: ratingKey)
        try? data.write(to: url, options: .atomic)
        DownloadPaths.excludeFromBackup(url)
    }

    func deletePoster(ratingKey: String) {
        try? FileManager.default.removeItem(at: DownloadPaths.posterURL(ratingKey: ratingKey))
    }

    func deleteFiles(ratingKey: String, ext: String) {
        let fm = FileManager.default
        for url in [
            DownloadPaths.mediaURL(ratingKey: ratingKey, ext: ext),
            DownloadPaths.posterURL(ratingKey: ratingKey),
            DownloadPaths.resumeURL(ratingKey: ratingKey),
        ] {
            try? fm.removeItem(at: url)
        }
    }

    func saveResumeData(_ data: Data, ratingKey: String) {
        DownloadPaths.ensureDirectory()
        let url = DownloadPaths.resumeURL(ratingKey: ratingKey)
        try? data.write(to: url, options: .atomic)
        DownloadPaths.excludeFromBackup(url)
    }

    func loadResumeData(ratingKey: String) -> Data? {
        try? Data(contentsOf: DownloadPaths.resumeURL(ratingKey: ratingKey))
    }

    func deleteResumeData(ratingKey: String) {
        try? FileManager.default.removeItem(at: DownloadPaths.resumeURL(ratingKey: ratingKey))
    }

    /// Sum of all bytes the downloads directory actually occupies on disk.
    func bytesOnDisk() -> Int64 {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: DownloadPaths.directory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for url in contents {
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    /// Free space available on the volume backing the downloads directory. Volume capacity is a property
    /// of the volume, so it is read from a guaranteed-existing parent directory when the downloads
    /// directory has not been created yet.
    func availableCapacityBytes() -> Int64 {
        let probe = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let values = try? probe.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    /// Removes any media/poster files not referenced by the manifest (e.g. interrupted moves).
    func reconcile(keepRatingKeys: Set<String>) {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(at: DownloadPaths.directory, includingPropertiesForKeys: nil) else { return }
        for url in contents where url.lastPathComponent != "manifest.json" {
            let key = url.deletingPathExtension().lastPathComponent
            if !keepRatingKeys.contains(key) {
                try? fm.removeItem(at: url)
            }
        }
    }
}
