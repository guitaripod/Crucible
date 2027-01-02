import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import MidgarCore

/// What the server sent for a montage's stills: one still, or a sheet with the places on it the stills are cut from.
package enum MontagePicture: Sendable {
    case still(Data)
    case sheet(Data, StillSheets, [StillSheets.Place])

    var count: Int {
        switch self {
        case .still: 1
        case .sheet(_, _, let places): places.count
        }
    }
}

/// A montage ready to show: its scenes, and the pictures that hold the still of each in their order, or none where the server has
/// made none.
package struct Montage: Sendable {
    package let scenes: [MontageScene]
    package let pictures: [MontagePicture]
}

/// Works out a title's montage and fetches its stills: the title, its episodes when it is a show, the table of each file's
/// preview index, then the bytes of the stills chosen and nothing else of the index, about a hundred kilobytes in all.
package struct MontageFeed: Sendable {
    package let api: APIClient
    /// Fewer stills than this are a slideshow of nothing.
    private static let fewestStills = 3
    private static let headLength = 64 << 10

    package init(api: APIClient) {
        self.api = api
    }

    package func montage(of subject: MontageSubject) async -> Montage? {
        guard let titles = try? await titles(of: subject), !titles.isEmpty else { return nil }
        let shares = MontagePlan.share(among: titles.count)
        let scenes = await inOrder(Array(zip(titles, shares))) { item, count in
            MontagePlan.scenes(of: item, index: await index(of: item), count: count)
        }.flatMap { $0 }
        guard !scenes.isEmpty, !Task.isCancelled else { return nil }
        let pictures = await inOrder(Self.wanted(for: scenes)) { await picture($0) }.compactMap { $0 }
        guard !Task.isCancelled else { return nil }
        return Montage(scenes: scenes, pictures: pictures.reduce(0) { $0 + $1.count } >= Self.fewestStills ? pictures : [])
    }

    /// The films or episodes the scenes come from, each with its file and markers.
    private func titles(of subject: MontageSubject) async throws -> [PlexMetadata] {
        switch subject.kind {
        case .single:
            return try await titles(ids: [subject.id])
        case .series:
            let leaves = try await api.requestContainer(.folderPath("/library/metadata/\(subject.id)/allLeaves")).Metadata ?? []
            return try await titles(ids: MontagePlan.episodes(of: leaves).map(\.id))
        }
    }

    private func titles(ids: [String]) async throws -> [PlexMetadata] {
        let found = await inOrder(ids) { id in try? await api.requestContainer(.metadata(ratingKey: id)).Metadata?.first }
        return found.compactMap { $0 }.filter { !MontagePlan.isCovered($0) }
    }

    /// The table of the preview index of the item's file; nil when the server has made none.
    private func index(of item: PlexMetadata) async -> BIFIndex? {
        guard let part = ScrubStills.part(of: item.Media?.first), part.Stills == nil, let head = await bytes(of: part.stillsPath, 0..<Self.headLength),
              let length = BIFIndex.tableLength(header: head) else { return nil }
        if head.count >= length { return BIFIndex(table: head) }
        guard let rest = await bytes(of: part.stillsPath, head.count..<length) else { return nil }
        return BIFIndex(table: head + rest)
    }

    /// One thing to ask the server for: a still's bytes, or a sheet and where on it the stills lie.
    private enum Wanted: Sendable {
        case bytes(index: String, Range<Int>)
        case sheet(StillSheets, number: Int, [StillSheets.Place])
    }

    /// What the scenes' stills lie in, each thing once: scenes that follow each other on a sheet share it. Sheets are ten times what
    /// single stills are, so none is fetched over mobile data or in Low Data Mode.
    private static func wanted(for scenes: [MontageScene]) -> [Wanted] {
        scenes.reduce(into: []) { wanted, scene in
            switch scene.still {
            case .bytes(let range, let index): wanted.append(.bytes(index: index, range))
            case .place(let place, let sheets) where !NetworkConditions.isMetered:
                if case .sheet(sheets, place.sheet, let places)? = wanted.last {
                    wanted[wanted.count - 1] = .sheet(sheets, number: place.sheet, places + [place])
                } else {
                    wanted.append(.sheet(sheets, number: place.sheet, [place]))
                }
            case .place, nil: break
            }
        }
    }

    private func picture(_ wanted: Wanted) async -> MontagePicture? {
        switch wanted {
        case .bytes(let index, let range):
            return await bytes(of: index, range).map(MontagePicture.still)
        case .sheet(let sheets, let number, let places):
            guard var request = await api.addresses.request(sheets.path(of: number)) else { return nil }
            request.timeoutInterval = 10
            guard let (data, response) = try? await HTTPSession.current.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return .sheet(data, sheets, places)
        }
    }

    /// `range` of the preview index at `path`, or its start when the file is shorter. A server that sends the whole file to a
    /// request for a part of it is cut to the part.
    private func bytes(of path: String, _ range: Range<Int>) async -> Data? {
        guard var request = await api.addresses.request(path) else { return nil }
        request.timeoutInterval = 10
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)", forHTTPHeaderField: "Range")
        guard let (data, response) = try? await HTTPSession.current.data(for: request), !Task.isCancelled else { return nil }
        switch (response as? HTTPURLResponse)?.statusCode {
        case 206: return data
        case 200 where data.count > range.lowerBound: return Data(data.dropFirst(range.lowerBound).prefix(range.count))
        default: return nil
        }
    }

    /// `work` on every one of `inputs` at once, its answers in their order.
    private func inOrder<Input: Sendable, Answer: Sendable>(_ inputs: [Input], _ work: @escaping @Sendable (Input) async -> Answer) async -> [Answer] {
        await withTaskGroup(of: (Int, Answer).self) { group in
            for (number, input) in inputs.enumerated() { group.addTask { (number, await work(input)) } }
            var answers: [(Int, Answer)] = []
            for await answer in group { answers.append(answer) }
            return answers.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }
}

/// The moving montages Crucible Server cut for this device: silent MP4s of a megabyte or two that play again without asking.
/// They can all be cut again, so they are kept for two weeks after they were last watched and within a size, the ones
/// watched longest ago going first.
package actor MontageReels {
    package static let shared = MontageReels()

    private static let lifetime: TimeInterval = 14 * 24 * 60 * 60
    private static let pruneEvery: TimeInterval = 60 * 60

    private let directory: URL
    private let byteCap: Int
    private let now: @Sendable () -> Date
    private var prunedAt = Date.distantPast
    /// Servers from before 0.18.0, by certificate, which are asked once.
    private var withoutMontages: Set<String> = []

    package init(
        directory: URL = AppPlatform.cachesDirectory.appendingPathComponent("Montages", isDirectory: true),
        byteCap: Int = 200 << 20,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.directory = directory
        self.byteCap = byteCap
        self.now = now
    }

    /// The film of `scenes`: the kept one, else one the paired server cuts now. Nil without a server that can.
    package func reel(of scenes: [MontageScene], plexToken: String) async -> URL? {
        guard !scenes.isEmpty, let server = CompanionStore.current() else { return nil }
        let file = file(for: scenes, server: server.fingerprint)
        if let kept = kept(file) { return kept }
        guard !withoutMontages.contains(server.fingerprint) else { return nil }
        do throws(CompanionError) {
            let data = try await CompanionClient(server: server, plexToken: plexToken).montage(scenes)
            return keep(data, at: file)
        } catch {
            if case .refused = error, (try? await CompanionClient(server: server, plexToken: plexToken).hello())?.montage != true {
                withoutMontages.insert(server.fingerprint)
            }
            if !Task.isCancelled { MidgarLog.info("No moving montage: \(error.message)", category: .networking) }
            return nil
        }
    }

    func file(for scenes: [MontageScene], server: String) -> URL {
        let told = server + scenes.map { "|\($0.item):\($0.part)@\(Int($0.seconds * 1000))" }.joined()
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in told.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        return directory.appendingPathComponent(String(hash, radix: 16)).appendingPathExtension("mp4")
    }

    func kept(_ file: URL) -> URL? {
        prune()
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        try? FileManager.default.setAttributes([.modificationDate: now()], ofItemAtPath: file.path)
        return file
    }

    func keep(_ data: Data, at file: URL) -> URL? {
        guard !data.isEmpty else { return nil }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.modificationDate: now()], ofItemAtPath: file.path)
        } catch {
            MidgarLog.notice("A montage was not kept: \(error.localizedDescription)", category: .ui)
            return nil
        }
        prune()
        return file
    }

    /// Every read and write asks, so a process that never ends still prunes once an hour.
    private func prune() {
        guard now().timeIntervalSince(prunedAt) >= Self.pruneEvery else { return }
        prunedAt = now()
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        let files = ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))) ?? []).compactMap { file in
            (try? file.resourceValues(forKeys: keys)).map { (file, $0.contentModificationDate ?? .distantPast, $0.fileSize ?? 0) }
        }
        var bytes = 0
        for (file, watchedAt, size) in files.sorted(by: { $0.1 > $1.1 }) {
            bytes += size
            if now().timeIntervalSince(watchedAt) > Self.lifetime || bytes > byteCap { try? FileManager.default.removeItem(at: file) }
        }
    }
}

/// Follows what the viewer rests on and brings its montage: the stills first, a moment after they settle, then the moving
/// one from Crucible Server when this device is paired with one. One title at a time; moving on drops what was on its way.
@MainActor
package final class MontageDirector {
    package enum Arrival: Sendable {
        case stills([MontagePicture])
        case moving(URL)
    }

    /// How long a montage is remembered: long enough to run along a shelf and back, short enough to follow what was watched.
    private static let memory: TimeInterval = 5 * 60
    private static let mostRemembered = 24
    /// How long after the stills the server is asked for the moving one, so a pointer crossing a shelf asks for none.
    private static let beforeAsking = Duration.milliseconds(500)

    private struct Key: Hashable {
        let subject: MontageSubject
        let token: String
    }

    private var remembered: [Key: (montage: Montage, at: Date)] = [:]
    private var task: Task<Void, Never>?
    package private(set) var subject: MontageSubject?

    package init() {}

    /// The viewer rests on `subject`, and its stills come once they have for as long as `settling`. `savesPower` keeps to the
    /// stills, as mobile data and Low Data Mode do.
    package func rest(on subject: MontageSubject, api: APIClient, settling: Duration = MontageMotion.rest, savesPower: Bool = false,
                      deliver: @escaping @MainActor (Arrival) -> Void) {
        guard subject != self.subject else { return }
        leave()
        guard Preferences.playsMontages else { return }
        self.subject = subject
        task = Task { [weak self] in
            try? await Task.sleep(for: settling)
            guard !Task.isCancelled, let montage = await self?.montage(of: subject, api: api), !Task.isCancelled else { return }
            if !montage.pictures.isEmpty { deliver(.stills(montage.pictures)) }
            guard !savesPower, !NetworkConditions.isMetered else { return }
            try? await Task.sleep(for: Self.beforeAsking)
            guard !Task.isCancelled, let film = await MontageReels.shared.reel(of: montage.scenes, plexToken: api.token), !Task.isCancelled else { return }
            deliver(.moving(film))
        }
    }

    package func leave() {
        task?.cancel()
        task = nil
        subject = nil
    }

    private func montage(of subject: MontageSubject, api: APIClient) async -> Montage? {
        let key = Key(subject: subject, token: api.token)
        remembered = remembered.filter { Date().timeIntervalSince($0.value.at) < Self.memory }
        if let kept = remembered[key] { return kept.montage }
        guard let made = await MontageFeed(api: api).montage(of: subject) else { return nil }
        if remembered.count >= Self.mostRemembered, let oldest = remembered.min(by: { $0.value.at < $1.value.at })?.key { remembered[oldest] = nil }
        remembered[key] = (made, Date())
        return made
    }
}
