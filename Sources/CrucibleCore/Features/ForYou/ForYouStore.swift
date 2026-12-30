import Foundation
import MidgarCore

/// What is kept of one library's For You order between visits, so the library opens on it at once and what was learned is not
/// learned again until there is something new to learn from.
package struct ForYouRecord: Codable, Equatable, Sendable {
    /// How often a title led the library without being watched, and the last day it did.
    package struct Pass: Codable, Equatable, Sendable {
        package var days: Int
        package var last: Int
    }

    package var order: [String] = []
    package var rankedAt = Date.distantPast
    package var weights: [Double] = []
    /// The history the weights were learned from, told apart by its size and its newest play.
    package var learnedFrom = ""
    /// What the fit of the weights said of itself; nil on records kept before it was, and until an order is worked out again.
    package var learning: ForYouLearner.Learning?
    package var passes: [String: Pass] = [:]

    package init() {}

    /// How many titles at the top count as seen when the library is opened.
    package static let led = 12
    /// A title that has not led for this many days gets a fresh start.
    package static let forgiven = 30

    /// Counts today for the titles at the top, once a day however often the library is opened.
    package mutating func pass(over ids: [String], on day: Int) {
        for id in ids.prefix(Self.led) where passes[id]?.last != day {
            passes[id] = Pass(days: (passes[id]?.days ?? 0) + 1, last: day)
        }
    }

    /// Starts afresh for titles that were watched since, or have not led for a while.
    package mutating func forgive(watched: (String) -> TimeInterval?, today: Int) {
        passes = passes.filter { id, pass in
            today - pass.last < Self.forgiven && Self.day(watched(id) ?? 0) < pass.last
        }
    }

    package static func day(_ time: TimeInterval) -> Int { Int((time / ForYouTaste.day).rounded(.down)) }
}

/// The records on disk, one file for each library of the server. They can all be worked out again, so they are kept for three
/// months after they were last read and within a few megabytes, the ones read longest ago going first.
@MainActor
package final class ForYouStore {
    package static let shared = ForYouStore()

    private static let lifetime: TimeInterval = 90 * 24 * 60 * 60
    private static let byteCap = 4_000_000
    private static let pruneEvery: TimeInterval = 60 * 60

    private let directory: URL?
    private let now: () -> Date
    private let server: () -> String?
    private var memory: [String: ForYouRecord] = [:]
    private var prunedAt = Date.distantPast

    package init(
        directory: URL? = AppPlatform.cachesDirectory.appendingPathComponent("ForYou", isDirectory: true),
        server: @escaping () -> String? = { ServerBootstrap.savedMachineIdentifier },
        now: @escaping () -> Date = Date.init
    ) {
        self.directory = directory
        self.server = server
        self.now = now
    }

    package func record(_ sectionId: String) -> ForYouRecord {
        pruneIfDue()
        let name = name(sectionId)
        if let kept = memory[name] {
            touch(name)
            return kept
        }
        guard let file = file(name), let data = try? Data(contentsOf: file), let kept = try? JSONDecoder().decode(ForYouRecord.self, from: data) else { return ForYouRecord() }
        touch(name)
        memory[name] = kept
        return kept
    }

    package func save(_ record: ForYouRecord, for sectionId: String) {
        let name = name(sectionId)
        memory[name] = record
        guard let directory, let file = file(name) else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(record).write(to: file, options: .atomic)
        } catch {
            MidgarLog.notice("For You order of section \(sectionId) not kept: \(error.localizedDescription)", category: .ui)
        }
        pruneIfDue()
    }

    /// Forgets every order, for the viewer or the server before.
    package func forgetAll() {
        memory = [:]
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    private func name(_ sectionId: String) -> String {
        "\(server() ?? "unpaired")-\(sectionId)".filter { $0.isLetter || $0.isNumber || $0 == "-" }
    }

    private func file(_ name: String) -> URL? {
        directory?.appendingPathComponent(name).appendingPathExtension("json")
    }

    private func touch(_ name: String) {
        guard let file = file(name) else { return }
        try? FileManager.default.setAttributes([.modificationDate: now()], ofItemAtPath: file.path)
    }

    /// Every read and write asks, so a process that never ends still prunes once an hour.
    private func pruneIfDue() {
        guard let directory, now().timeIntervalSince(prunedAt) >= Self.pruneEvery else { return }
        prunedAt = now()
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        let files = ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))) ?? []).compactMap { file in
            (try? file.resourceValues(forKeys: keys)).map { (file, $0.contentModificationDate ?? .distantPast, $0.fileSize ?? 0) }
        }
        var bytes = 0
        for (file, readAt, size) in files.sorted(by: { $0.1 > $1.1 }) {
            bytes += size
            if now().timeIntervalSince(readAt) > Self.lifetime || bytes > Self.byteCap { try? FileManager.default.removeItem(at: file) }
        }
    }
}
