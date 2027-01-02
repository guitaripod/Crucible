@testable import CrucibleCore
import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The whole way from a screen's question to a real Jellyfin or Emby server and back:
///
///     CRUCIBLE_JELLYFIN=http://127.0.0.1:8096 CRUCIBLE_JELLYFIN_TOKEN=<file with a token> swift test --filter JellyfinLive
@Suite("Jellyfin live", .enabled(if: ProcessInfo.processInfo.environment["CRUCIBLE_JELLYFIN"] != nil), .serialized)
struct JellyfinLiveTests {
    private let second = ServerSeat(rawValue: 2)
    private let api: APIClient
    private let member: ServerMember
    private let token: String

    init() async throws {
        let environment = ProcessInfo.processInfo.environment
        let address = try #require(environment["CRUCIBLE_JELLYFIN"].flatMap(URL.init(string:)))
        token = try String(contentsOfFile: try #require(environment["CRUCIBLE_JELLYFIN_TOKEN"]), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let greeting = try #require(await ServerGreeting.from(address))
        let asker = JellyfinServer(kind: greeting.kind, address: address, token: token, userID: "", deviceID: "live") { request in
            let (data, response) = try await APIClient.send(request)
            return (data, response.statusCode)
        }
        let me = try #require(try await asker.ask([JellyfinAccount].self, "/Users").first(where: \.isOwner))
        member = ServerMember(seat: second, kind: greeting.kind, id: greeting.id, name: "Live", addresses: [URL(string: "http://127.0.0.1:9")!, address], userID: me.id)
        api = APIClient(baseURL: URL(string: "http://127.0.0.1:9")!, token: "none")
        startAfresh()
    }

    /// Knows nothing of the server but its addresses, as the app on a device that was just opened.
    private func startAfresh() {
        let (member, token) = (member, token)
        ServerFleet.install(ServerFleet(
            [.init(member: member, server: JellyfinPost(member: member, token: token) {
                ServerFleet.current?.moved(member.seat, to: ServerAddressBook(kind: member.kind, baseURL: $0, token: token))
            })],
            books: [second: ServerAddressBook(kind: member.kind, baseURL: member.addresses[0], token: token)]
        ))
    }

    private func status(_ url: URL?, range: String? = nil) async throws -> (Int, String, Int) {
        var request = URLRequest(url: try #require(url))
        request.setValue(range, forHTTPHeaderField: "Range")
        let (data, response) = try await APIClient.send(request)
        return (response.statusCode, response.value(forHTTPHeaderField: "Content-Type") ?? "", data.count)
    }

    @Test func aLibraryIsReadFromTheFirstAddressThatAnswersToTheVideoItself() async throws {
        defer { ServerFleet.install(nil) }
        let sections = try #require(try await api.requestContainer(.sections).Directory)
        #expect(!sections.isEmpty)
        let films = try #require(sections.first { $0.type == "movie" })
        let section = try #require(films.key)
        let titles = try #require(try await api.requestContainer(.sectionItems(sectionId: section, sort: "titleSort", size: 5)).Metadata)
        let film = try #require(titles.first)
        #expect(ServerSeat.of(film.ratingKey ?? "") == second)
        let detail = try #require(try await api.requestContainer(.metadata(ratingKey: film.ratingKey ?? "")).Metadata?.first)
        #expect(detail.title == film.title)

        let book = await api.addresses
        let thumb = try #require(detail.thumb)
        let poster = try await status(book.picture(thumb, width: 300, height: 450, carriesToken: true))
        #expect(poster.0 == 200 && poster.1.hasPrefix("image/") && poster.2 > 1000)
        let part = try #require(detail.Media?.first?.Part?.first)
        let file = try await status(book.file(part.key), range: "bytes=0-999")
        #expect(file.0 == 206 && file.2 == 1000)

        if let stills = part.Stills {
            let (sheet, answer) = try await APIClient.send(try #require(book.request(stills.path(of: stills.sheetCount - 1))))
            #expect(answer.statusCode == 200 && sheet.starts(with: [0xFF, 0xD8]))
        }

        let resolved = try await StreamResolver.resolve(api: api, ratingKey: film.ratingKey ?? "", startSecs: nil, selectedSubtitleId: nil, selectedAudioStreamId: nil, forceTranscode: true)
        #expect(ServerSeat.of(resolved.sessionId) == second)
        let playlist = try await status(resolved.url)
        #expect(playlist.0 == 200 && playlist.1.contains("mpegurl"))
        try await api.requestVoid(.stopTranscode(session: resolved.sessionId))
    }

    /// Of a title kept in more than one file, each can be had converted, and not only the first.
    @Test func everyVersionOfATitleIsConvertedFromItsOwnFile() async throws {
        defer { ServerFleet.install(nil) }
        let found = try await api.requestContainer(.search(query: "Moth Season")).Hub?.first { $0.type == "movie" }?.Metadata?.first
        guard let id = found?.ratingKey, let film = try await api.requestContainer(.metadata(ratingKey: id)).Metadata?.first else { return }
        let versions = try #require(film.Media)
        #expect(versions.count == 2)
        let book = await api.addresses
        for version in versions {
            let session = second.marked(id: UUID().uuidString)
            let key = try #require(version.Part?.first?.key)
            let url = StreamResolver.transcodeURL(from: book, ratingKey: film.ratingKey ?? "", file: key, session: session, startSecs: nil, subtitlesMode: "none")
            let (data, response) = try await APIClient.send(URLRequest(url: try #require(url)))
            let size = "\(try #require(version.width))x\(try #require(version.height))"
            #expect(response.statusCode == 200 && String(decoding: data, as: UTF8.self).contains("RESOLUTION=\(size)"))
            try await api.requestVoid(.stopTranscode(session: session))
        }
    }

    private func read(_ url: URL) async throws -> SubtitledPlaylist.Answer {
        let (data, response) = try await APIClient.send(URLRequest(url: url))
        try #require(response.statusCode == 200, "\(url.path) answered \(response.statusCode)")
        return SubtitledPlaylist.answer(data, from: url)
    }

    /// The film of `make_library.py --subtitles` with a text in two languages and a styled one: each that travels as text arrives in its
    /// own language, counted from the start of the picture.
    @Test func theSubtitleChosenIsTheOneThatArrivesAndInTime() async throws {
        defer { ServerFleet.install(nil) }
        let found = try await api.requestContainer(.search(query: "Zephyr Lane")).Hub?.first { $0.type == "movie" }?.Metadata?.first
        guard let id = found?.ratingKey, let film = try await api.requestContainer(.metadata(ratingKey: id)).Metadata?.first else { return }
        let subtitles = film.Media?.first?.Part?.first?.Stream?.filter { $0.streamType == 3 } ?? []
        #expect(subtitles.map(\.bcp47Language) == ["en", "fi", "en"])
        let phone = PlaybackCapabilities(decodesHEVC: true, decodesAV1: true, showsHDR: true)
        for (subtitle, line) in zip(subtitles, ["The tide keeps its own hours. 1", "Äänet vaimenevat ja yö jää. 1", "A sign placed at the top"]) {
            let stream = try await StreamResolver.resolve(api: api, ratingKey: id, startSecs: nil, selectedSubtitleId: subtitle.id, selectedAudioStreamId: nil, forceTranscode: true,
                                                          capabilities: phone)
            #expect(stream.needsSubtitlePutRight == !(subtitle.isStyled && member.kind == .emby))
            if stream.needsSubtitlePutRight {
                guard case .playlist(let master) = try await read(stream.url) else { Issue.record("no playlist"); continue }
                let lines = master.components(separatedBy: "\n")
                let listed = lines.filter { $0.contains("TYPE=SUBTITLES") }
                #expect(listed.count == 1)
                let picture = try #require(lines.first { $0.hasPrefix("http") }.flatMap(URL.init(string:)))
                let pieces = try await APIClient.send(URLRequest(url: picture)).0
                let first = try #require(String(decoding: pieces, as: UTF8.self).components(separatedBy: "\n").first { !$0.isEmpty && !$0.hasPrefix("#") })
                _ = try await APIClient.send(URLRequest(url: try #require(URL(string: first, relativeTo: picture))))
                let address = try #require(listed.first?.components(separatedBy: "URI=\"").last?.components(separatedBy: "\"").first.flatMap(URL.init(string:)))
                guard case .playlist(let list) = try await read(try #require(SubtitledPlaylist.server(of: address))) else { Issue.record("no list"); continue }
                let piece = try #require(list.components(separatedBy: "\n").first { $0.hasPrefix("crucible-") }.flatMap(URL.init(string:)).flatMap(SubtitledPlaylist.server))
                guard case .text(let text) = try await read(piece) else { Issue.record("no text"); continue }
                #expect(text.contains(line) && text.contains("00:01.") && text.contains(member.kind == .emby ? "MPEGTS:900000," : "MPEGTS:0,"))
            }
            try await api.requestVoid(.stopTranscode(session: stream.sessionId))
        }
    }

    /// The number that follows `name` in `data`, `skipping` bytes after it, as an MP4 writes one; `isLong` is of eight bytes.
    private func number(after name: String, in data: Data, skipping: Int, isLong: Bool) throws -> UInt64 {
        let place = try #require(data.range(of: Data(name.utf8))).upperBound + skipping
        return data[place..<(place + (isLong ? 8 : 4))].reduce(0) { $0 << 8 | UInt64($1) }
    }

    /// An MP4 with its text beside it is repackaged, and each piece begins where the list says it does, in whatever order they are asked for.
    @Test func everyPieceOfARepackagedFilmBeginsWhereItsListSays() async throws {
        defer { ServerFleet.install(nil) }
        guard member.kind == .jellyfin, let found = try await api.requestContainer(.search(query: "Undertow")).Hub?.first(where: { $0.type == "movie" })?.Metadata?.first(where: { $0.title == "Undertow" }),
              let id = found.ratingKey, let film = try await api.requestContainer(.metadata(ratingKey: id)).Metadata?.first else { return }
        let text = try #require(film.Media?.first?.Part?.first?.Stream?.first { $0.streamType == 3 }?.id)
        let stream = try await StreamResolver.resolve(api: api, ratingKey: id, startSecs: nil, selectedSubtitleId: text, selectedAudioStreamId: nil,
                                                      capabilities: PlaybackCapabilities(decodesHEVC: true, decodesAV1: true, showsHDR: true))
        #expect(stream.pieceFault == .even && !stream.isDirectPlay)
        guard case .playlist(let master) = SubtitledPlaylist.answer(try await APIClient.send(URLRequest(url: stream.url)).0, from: stream.url, fault: .even) else { return }
        let address = try #require(master.components(separatedBy: "\n").first { $0.hasPrefix("crucible-even-") }.flatMap(URL.init(string:)))
        let list = try #require(SubtitledPlaylist.server(of: address))
        let file = try #require(CutPlaylist.file(behind: list))
        let keys = try #require(try await KeyPictures.times { place, count in
            var request = URLRequest(url: file)
            request.setValue("bytes=\(place)-\(place + Int64(count) - 1)", forHTTPHeaderField: "Range")
            let (data, response) = try await APIClient.send(request)
            try #require(response.statusCode == 206)
            return data
        })
        let even = String(decoding: try await APIClient.send(URLRequest(url: list)).0, as: UTF8.self)
        let lines = CutPlaylist.exact(even, keys: keys).components(separatedBy: "\n")
        let pieces = lines.filter { !$0.isEmpty && !$0.hasPrefix("#") }
        #expect(pieces.count == keys.count)
        let map = try #require(lines.first { $0.hasPrefix("#EXT-X-MAP:") }?.components(separatedBy: "\"").dropFirst().first)
        let head = try await APIClient.send(URLRequest(url: try #require(URL(string: map, relativeTo: list)))).0
        let perSecond = Double(try number(after: "mdhd", in: head, skipping: 12, isLong: false))
        for number in [0, pieces.count / 2, pieces.count / 2 + 1, 3, pieces.count - 1, 4] {
            let (piece, response) = try await APIClient.send(URLRequest(url: try #require(URL(string: pieces[number], relativeTo: list))))
            try #require(response.statusCode == 200)
            let begins = Double(try self.number(after: "tfdt", in: piece, skipping: 4, isLong: true)) / perSecond
            #expect(abs(begins - keys[number]) < 0.15, "piece \(number) begins at \(begins), not \(keys[number])")
        }
        try await api.requestVoid(.stopTranscode(session: stream.sessionId))
    }

    /// A player that draws every text itself gets each as a file, in the look it was made with, and a stream without any.
    @Test func aDesktopGetsTheFileOfTheSubtitleChosen() async throws {
        defer { ServerFleet.install(nil) }
        let found = try await api.requestContainer(.search(query: "Zephyr Lane")).Hub?.first { $0.type == "movie" }?.Metadata?.first
        guard let id = found?.ratingKey, let film = try await api.requestContainer(.metadata(ratingKey: id)).Metadata?.first else { return }
        let desktop = PlaybackCapabilities(decodesHEVC: true, decodesAV1: true, showsHDR: true, playsEveryFile: true)
        let subtitles = film.Media?.first?.Part?.first?.Stream?.filter { $0.streamType == 3 } ?? []
        for (subtitle, line) in zip(subtitles, ["00:00:01,000 --> 00:00:05,000\nThe tide", "00:00:01,000 --> 00:00:05,000\nÄänet", "{\\pos(640,120)}A sign"]) {
            let stream = try await StreamResolver.resolve(api: api, ratingKey: id, startSecs: 600, selectedSubtitleId: subtitle.id, selectedAudioStreamId: nil, forceTranscode: true,
                                                          capabilities: desktop)
            #expect(stream.subtitleDelivery == .beside)
            let file = try #require(await api.addresses.subtitle(subtitle, of: stream.media?.Part?.first?.key))
            let text = String(decoding: try await APIClient.send(URLRequest(url: file)).0, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n")
            #expect(text.contains(line))
            let list = String(decoding: try await APIClient.send(URLRequest(url: stream.url)).0, as: UTF8.self)
            #expect(list.contains("RESOLUTION") && !list.contains("TYPE=SUBTITLES"))
            try await api.requestVoid(.stopTranscode(session: stream.sessionId))
        }
    }

    /// What the viewer chose on one device, off included, is what the next one opens with.
    @Test func theSubtitleChosenIsKnownToTheNextDevice() async throws {
        defer { ServerFleet.install(nil) }
        let found = try await api.requestContainer(.search(query: "Zephyr Lane")).Hub?.first { $0.type == "movie" }?.Metadata?.first
        guard let id = found?.ratingKey, let film = try await api.requestContainer(.metadata(ratingKey: id)).Metadata?.first else { return }
        let part = try #require(film.Media?.first?.Part?.first)
        let finnish = try #require(part.Stream?.first { $0.streamType == 3 && $0.bcp47Language == "fi" }?.id)
        for choice in [finnish, nil] {
            await StreamResolver.applyStreamSelection(api: api, ratingKey: id, partId: part.id ?? 0, audioStreamId: nil, subtitleStreamId: choice)
            for state in ["playing", "playing", "stopped"] { try await api.requestConfirmed(.timeline(ratingKey: id, state: state, timeMs: 90_000, durationMs: film.duration ?? 0)) }
            startAfresh()
            let streams = try await api.requestContainer(.metadata(ratingKey: id)).Metadata?.first?.Media?.first?.Part?.first?.Stream
            #expect(streams?.first { $0.streamType == 3 && $0.selected == true }?.id == choice)
        }
    }

    private actor Heard {
        private(set) var events: [ServerEvent] = []
        private(set) var isConnected = false
        func add(_ event: ServerEvent) { events.append(event) }
        private(set) var hasEnded = false
        func connect() { isConnected = true }
        func end() { hasEnded = true }
        func changed(_ title: String) -> Bool { events.contains { if case .watchState(let titles) = $0 { titles.contains(title) } else { false } } }
    }

    private struct Session: Decodable {
        let id: String
        let deviceId: String?
        let supportsRemoteControl: Bool?
    }

    private func wait(_ condition: () async -> Bool) async throws -> Bool {
        for _ in 0..<100 {
            if await condition() { return true }
            try await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    @Test func theServerTellsWhatAnotherDeviceDidAndPassesOnItsOrders() async throws {
        defer { ServerFleet.install(nil) }
        let address = try #require(member.addresses.last)
        let other = JellyfinServer(kind: member.kind, address: address, token: token, userID: member.userID ?? "", deviceID: "another-device") { request in
            let (data, response) = try await APIClient.send(request)
            return (data, response.statusCode)
        }
        let post = JellyfinPost(member: ServerMember(seat: second, kind: member.kind, id: member.id, name: "Live", addresses: [address], userID: member.userID), token: token) { _ in }
        let heard = Heard()
        let line = Task { await post.listen(connected: { await heard.connect() }, deliver: { await heard.add($0) }) }
        #expect(try await wait { await heard.isConnected })

        let sections = try #require(try await api.requestContainer(.sections).Directory)
        let films = try #require(sections.first { $0.type == "movie" }?.key)
        let film = try #require(try await api.requestContainer(.sectionItems(sectionId: films, sort: "titleSort", size: 1)).Metadata?.first?.ratingKey)
        let id = ServerSeat.bare(film)
        try await other.send("POST", "/UserPlayedItems/\(id)", ["userId": other.userID])
        try await other.send("DELETE", "/UserPlayedItems/\(id)", ["userId": other.userID])
        #expect(try await wait { await heard.changed(id) })

        let mine = try #require(try await other.ask([Session].self, "/Sessions").first { $0.deviceId == PlexHeaders.clientIdentifier })
        #expect(mine.supportsRemoteControl == true)
        try await other.send("POST", "/Sessions/\(mine.id)/Playing", ["itemIds": id, "playCommand": "PlayNow"])
        try await other.send("POST", "/Sessions/\(mine.id)/Playing/Seek", ["seekPositionTicks": "615000000"])
        try await other.send("POST", "/Sessions/\(mine.id)/Playing/Stop")
        #expect(try await wait { await heard.events.filter { if case .order = $0 { true } else { false } }.count >= 3 })
        let orders = await heard.events.compactMap { if case .order(let order) = $0 { order } else { nil } }
        #expect(orders == [.start(ratingKey: id), .seek(to: 61.5), .stop])

        line.cancel()
        let ended = await line.value
        #expect(ended != .refused)
    }

    /// The label of a title that will not play goes to an episode and comes back from it, as it would for another device. The episode
    /// has stills for seeking where the server made any, which it does not take back in an edit.
    @Test func aMarkIsKeptOnTheServerAndLiftedFromIt() async throws {
        defer { ServerFleet.install(nil) }
        let shows = try #require(try await api.requestContainer(.sections).Directory?.first { $0.type == "show" }?.key)
        let found = try await api.requestContainer(.sectionItems(sectionId: shows, size: 1, filters: ["type": "4"])).Metadata
        let episode = try #require(found?.first)
        #expect(episode.mediaType == "episode" && ServerSeat.of(episode.id) == second)
        await IncompatibleTitles.mark(episode, reason: .failedPlayback, api: api)
        #expect(IncompatibleTitles.isShared(episode.id))
        await api.invalidateCache()
        let labelled = try #require(await IncompatibleTitles.labelled(in: [shows], api: api))
        #expect(labelled.silent.isEmpty && labelled.marks.map(\.ratingKey) == [episode.id])
        let mark = try #require(IncompatibleTitles.marks.first { $0.ratingKey == episode.id })
        try await IncompatibleTitles.unmark(mark, api: api)
        await api.invalidateCache()
        #expect(await IncompatibleTitles.labelled(in: [shows], api: api)?.marks.isEmpty == true)
        #expect(!IncompatibleTitles.isHidden(episode.id))
    }

    /// Moments marked on a television wait on the server their titles are on, another device hears of each within seconds, and the last
    /// one leaves nothing behind.
    @Test func aMomentMarkedForAClipWaitsOnTheServerOfItsTitle() async throws {
        defer { ServerFleet.install(nil) }
        let address = try #require(member.addresses.last)
        let post = JellyfinPost(member: ServerMember(seat: second, kind: member.kind, id: member.id, name: "Live", addresses: [address], userID: member.userID), token: token) { _ in }
        let heard = Heard()
        let line = Task { await post.listen(connected: { await heard.connect() }, deliver: { await heard.add($0) }) }
        #expect(try await wait { await heard.isConnected })
        let films = try #require(try await api.requestContainer(.sections).Directory?.first { $0.type == "movie" }?.key)
        let titles = try #require(try await api.requestContainer(.sectionItems(sectionId: films, sort: "titleSort", size: 2)).Metadata).map(\.id)
        let desk = ClipMarkDesk()
        let marks = [ClipMark(ratingKey: titles[0], seconds: 12.34, made: 1), ClipMark(ratingKey: titles[0], seconds: 80, made: 2), ClipMark(ratingKey: titles[1], seconds: 5, made: 3)]
        for mark in marks {
            let before = await heard.events.count
            try await desk.add(mark, api: api)
            #expect(try await wait { await heard.events.count > before }, "nobody was told of \(mark.id)")
            await api.invalidateCache()
            #expect(try await desk.waiting(api: api).first?.id == mark.id)
        }
        startAfresh()
        await api.invalidateCache()
        #expect(try await desk.waiting(api: api).map(\.id) == marks.reversed().map(\.id))
        #expect(try await PlaylistsFeed.playlists(api: api).allSatisfy { $0.title != ClipMarkCopy.playlist }, "it is no playlist to browse")
        for mark in marks {
            try await desk.remove(mark.id, api: api)
            await api.invalidateCache()
        }
        #expect(try await desk.waiting(api: api).isEmpty)
        #expect(try await PlaylistsFeed.all(api: api).allSatisfy { $0.title != ClipMarkCopy.playlist })
        line.cancel()
    }

    /// A line with nothing to say is not taken for a dead one.
    @Test func aQuietLineStands() async throws {
        defer { ServerFleet.install(nil) }
        let post = JellyfinPost(member: ServerMember(seat: second, kind: member.kind, id: member.id, name: "Live", addresses: [try #require(member.addresses.last)], userID: member.userID), token: token) { _ in }
        let heard = Heard()
        let line = Task { await post.listen(connected: { await heard.connect() }, deliver: { await heard.add($0) }) }
        #expect(try await wait { await heard.isConnected })
        let ended = Task { _ = await line.value; await heard.end() }
        try await Task.sleep(for: .seconds(65))
        #expect(await !heard.hasEnded)
        let film = try #require(try await api.requestContainer(.search(query: "Afterglow")).Hub?.first { $0.type == "movie" }?.Metadata?.first?.ratingKey)
        try await api.requestVoid(.scrobble(ratingKey: film))
        try await api.requestVoid(.unscrobble(ratingKey: film))
        #expect(try await wait { await heard.changed(ServerSeat.bare(film)) })
        line.cancel()
        await ended.value
    }

    /// Emby lets anyone hold a line and tells a stranger nothing on it; Jellyfin turns them away.
    @Test func aServerThatTookTheProofBackRefusesTheLine() async throws {
        defer { ServerFleet.install(nil) }
        let post = JellyfinPost(member: ServerMember(seat: second, kind: member.kind, id: member.id, name: "Live", addresses: [try #require(member.addresses.last)], userID: member.userID), token: "gone") { _ in }
        let line = Task { await post.listen(connected: {}, deliver: { _ in }) }
        guard member.kind == .jellyfin else { return line.cancel() }
        if case .dropped(let lasted) = await line.value { #expect(lasted < .seconds(10)) }
    }

    /// Needs a tuner and a guide on the server; without them there is nothing to ask.
    @Test func televisionIsListedWatchedAndRecorded() async throws {
        defer { ServerFleet.install(nil) }
        guard let dvr = try await PlexDVR.list(api: api).first else { return }
        #expect(ServerSeat.of(dvr.key) == second)
        let source = PlexDVRSource(api: api, dvr: dvr, machineIdentifier: member.id, serverName: "Live")
        let channels = try await source.channels()
        let channel = try #require(channels.first)
        #expect(!channel.title.isEmpty && channel.number != nil)
        let logo = try await status(channel.logo)
        #expect(logo.0 == 200 && logo.1.hasPrefix("image/"))

        let now = Date()
        let guide = try await source.programs(for: channels, in: DateInterval(start: now, duration: 6 * 3600))
        #expect(Set(guide.keys) == Set(channels.map(\.id)))
        let airings = try #require(guide[channel.id])
        #expect(airings.contains { $0.start <= now && $0.end > now } && airings.count > 2)

        let plan = try await LivePlayback.plan(for: channel, token: "none", api: api)
        #expect(ServerSeat.of(plan.transcodeSession ?? "") == second)
        if plan.format == .transportStream {
            let (bytes, response) = try await HTTPSession.current.bytes(for: URLRequest(url: plan.url))
            #expect((response as? HTTPURLResponse)?.statusCode == 200)
            var first: [UInt8] = []
            for try await byte in bytes { first.append(byte); if first.count == 3 * 188 { break } }
            #expect((0..<188).contains { first[$0] == 0x47 && first[$0 + 188] == 0x47 })
        }
        let book = await api.addresses
        let converted = try #require(LivePlayback.transcodeURL(from: book, path: "/2~/livetv/sessions/" + plan.url.livePlace, session: "2~conversion"))
        let playlist = try await status(converted)
        #expect(playlist.0 == 200 && playlist.1.contains("mpegurl"))
        await LivePlayback.stop(plan, api: api)

        let next = try #require(airings.first { $0.start > now.addingTimeInterval(600) && $0.record != nil })
        let hint = try #require(next.record)
        let options = try await LiveRecordings.options(for: hint, api: api)
        #expect(options.contains { !$0.isSeries })
        let once = try #require(options.first { !$0.isSeries })
        try await LiveRecordings.record(once, api: api)
        let scheduled = try await LiveRecordings.scheduled(api: api)
        let recording = try #require(scheduled.first { $0.title == next.title && $0.start == next.start })
        #expect(recording.status == .scheduled && recording.channel == channel.title)
        try await LiveRecordings.cancel(recording, api: api)
        let left = try await LiveRecordings.scheduled(api: api)
        #expect(!left.contains { $0.id == recording.id })

        let series = try #require(options.first { $0.isSeries })
        try await LiveRecordings.record(series, values: ["RecordNewOnly": "true"], api: api)
        let rules = try await LiveRecordings.rules(api: api)
        let rule = try #require(rules.first { $0.title == next.title })
        #expect(rule.isSeries && rule.settings.first { $0.id == "RecordNewOnly" }?.value == "true")
        try await LiveRecordings.deleteRule(rule.id, api: api)
        let rest = try await LiveRecordings.rules(api: api)
        #expect(rest.isEmpty)
    }

    @Test func homeAndSearchComeBackInTime() async throws {
        defer { ServerFleet.install(nil) }
        let clock = ContinuousClock()
        _ = try await api.requestContainer(.hubs())
        for endpoint in [PlexEndpoint.hubs(), .recentlyAdded(start: 0, size: 50), .search(query: "the")] {
            let began = clock.now
            let (data, _) = try await ServerFleet.current!.answer(endpoint) { _ in throw URLError(.cannotConnectToHost) }
            print("\(endpoint.path): \(clock.now - began), \(data.count) bytes")
        }
    }

    /// What the owner may do, on a library made for it: `CRUCIBLE_JELLYFIN_SCRATCH` names an empty folder here and what the server calls
    /// it, with a colon between, and `CRUCIBLE_JELLYFIN_FILM` a short video to fill it with. Asks the online catalogues too.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CRUCIBLE_JELLYFIN_SCRATCH"] != nil))
    func theOwnerScansEditsMatchesPicturesMergesSplitsAndDeletes() async throws {
        let environment = ProcessInfo.processInfo.environment
        let folders = try #require(environment["CRUCIBLE_JELLYFIN_SCRATCH"]).split(separator: ":").map(String.init)
        let film = URL(fileURLWithPath: try #require(environment["CRUCIBLE_JELLYFIN_FILM"])), here = URL(fileURLWithPath: folders[0])
        for name in ["Metropolis (1927)", "Nosferatu (1922)"] { try put(film, "\(name)/\(name)", in: here) }
        let address = member.addresses[1]
        let server = JellyfinServer(kind: member.kind, address: address, token: token, userID: member.userID ?? "", deviceID: "live") { request in
            let (data, response) = try await APIClient.send(request)
            return (data, response.statusCode)
        }
        let library = ["name": "Scratch", "collectionType": "movies", "paths": folders[1], "refreshLibrary": "false"]
        let online: [String: Any] = ["type": "Movie", "imageFetchers": ["TheMovieDb"]]
        let inBody: [String: Any] = ["name": "Scratch", "collectionType": "movies", "paths": [folders[1]], "refreshLibrary": false, "libraryOptions": ["enableInternetProviders": true, "typeOptions": [online]]]
        try await server.send("POST", "/Library/VirtualFolders", member.kind == .emby ? [:] : library, body: member.kind == .emby ? inBody : nil)
        do {
            try await own(here)
            try await part(film, here)
        } catch { Issue.record(error) }
        if member.kind == .emby {
            let made = try await server.ask(JellyfinPage.self, "/UserViews", ["userId": server.userID]).items.first { $0.name == "Scratch" }
            try await server.send("POST", "/Library/VirtualFolders/Delete", body: ["id": made?.id ?? ""])
        } else {
            try await server.send("DELETE", "/Library/VirtualFolders", ["name": "Scratch", "refreshLibrary": "true"])
        }
        ServerFleet.install(nil)
        for name in try FileManager.default.contentsOfDirectory(atPath: here.path) { try FileManager.default.removeItem(at: here.appending(path: name)) }
    }

    private func own(_ folder: URL) async throws {
        let library = try #require(try await api.requestContainer(.sections).Directory?.first { $0.title == "Scratch" }?.key)
        func titles() async throws -> [PlexMetadata] { try await api.requestContainer(.sectionItems(sectionId: library, sort: "titleSort", size: 50)).Metadata ?? [] }
        func title(_ id: String) async throws -> PlexMetadata? { try await api.requestContainer(.metadata(ratingKey: id)).Metadata?.first }

        try await LibraryManagement.scan(sectionId: library, force: false, api: api)
        try await until("both films are in") { try await titles().count == 2 }
        let first = try #require(try await titles().first), second = try #require(try await titles().last)

        var edit = MetadataEdit(item: first, sectionId: library)
        edit.title = "A Name of My Own"
        edit.summary = "Words & more, in plain Ääkköset."
        edit.year = "1931"
        try await LibraryManagement.edit(edit, api: api)
        let edited = try #require(try await title(first.id))
        #expect(edited.title == "A Name of My Own" && edited.summary == "Words & more, in plain Ääkköset." && edited.year == 1931)
        try await LibraryManagement.refresh(ratingKey: first.id, api: api)
        try await Task.sleep(for: .seconds(5))
        #expect(try await title(first.id)?.title == "A Name of My Own", "what the owner wrote stays")

        let matches = try await LibraryManagement.matches(ratingKey: second.id, title: "Metropolis", year: 1927, api: api)
        let match = try #require(matches.first { ["tmdb", "imdb"].contains($0.guid.prefix(4)) })
        #expect(match.thumb?.hasPrefix("https://") == true && match.year == 1927)
        try await LibraryManagement.match(ratingKey: second.id, to: match, api: api)
        try await until("the match is taken") { try await title(second.id)?.externalGuids?.contains { $0.id == match.guid } == true }

        for kind in [ArtworkKind.poster, .background] {
            let choices = try await LibraryManagement.artwork(ratingKey: second.id, kind: kind, api: api)
            let other = try #require(choices.last { $0.selected != true })
            let before = try await title(second.id)
            try await LibraryManagement.select(other, kind: kind, ratingKey: second.id, api: api)
            try await until("the \(kind) is another") {
                let after = try await title(second.id)
                return kind == .poster ? after?.thumb != before?.thumb : after?.art != before?.art
            }
        }

        try await LibraryManagement.merge([first.id], into: second.id, api: api)
        try await until("the two are one") { try await titles().count == 1 }
        let merged = try #require(try await titles().first)
        #expect(try await title(merged.id)?.Media?.count == 2)
        try await LibraryManagement.split(ratingKey: merged.id, api: api)
        try await until("the one is two again") { try await titles().count == 2 }
        try await LibraryManagement.merge([first.id], into: second.id, api: api)
        try await until("the two are one again") { try await titles().count == 1 }
        let one = try #require(try await titles().first)
        let whole = try #require(try await title(one.id))
        try await LibraryCleanup.keepBestVersion(of: whole, api: api)
        try await until("one file is left") { try await titles().first?.Media?.count == 1 }
        let last = try #require(try await titles().first)
        try await LibraryManagement.delete(ratingKey: last.id, api: api)
        try await until("nothing is left") { try await titles().isEmpty }
        #expect(FileManager.default.enumerator(atPath: folder.path)?.contains { ($0 as? String)?.hasSuffix(".mp4") == true } == false)
    }

    private func put(_ film: URL, _ name: String, in folder: URL) throws {
        let file = folder.appending(path: name + ".mp4")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: film, to: file)
    }

    /// One version goes alone or not at all: two in a film's own folder would both go, two films in a shared folder are two files.
    private func part(_ film: URL, _ folder: URL) async throws {
        for name in ["Faust (1926)/Faust (1926) - 1080p", "Faust (1926)/Faust (1926) - 4K", "Michael (1924)", "Destiny (1921)"] { try put(film, name, in: folder) }
        let library = try #require(try await api.requestContainer(.sections).Directory?.first { $0.title == "Scratch" }?.key)
        func titles() async throws -> [PlexMetadata] { try await api.requestContainer(.sectionItems(sectionId: library, sort: "titleSort", size: 50)).Metadata ?? [] }
        func files() -> Set<String> { Set((FileManager.default.enumerator(atPath: folder.path)?.allObjects as? [String] ?? []).filter { $0.hasSuffix(".mp4") }) }
        func isIn(_ file: String) -> (PlexMetadata) -> Bool { { title in (title.Media ?? []).contains { $0.Part?.first?.file?.contains(file) == true } } }
        try await LibraryManagement.scan(sectionId: library, force: false, api: api)
        try await until("the three films are in") { try await titles().count == 3 }

        let faust = try #require(try await titles().first(where: isIn("Faust")))
        #expect(faust.Media?.count == 2 && !LibraryCleanup.canKeepOne(faust) && !LibraryCleanup.canSplit(faust))
        await #expect(throws: DeletingError.sharedFolder) { try await LibraryCleanup.keepBestVersion(of: faust, api: api) }
        #expect(files().count == 4, "nothing was deleted")
        let michael = try #require(try await titles().first(where: isIn("Michael")))
        try await LibraryManagement.delete(ratingKey: michael.id, api: api)
        try await until("only Michael is gone") { files() == ["Faust (1926)/Faust (1926) - 1080p.mp4", "Faust (1926)/Faust (1926) - 4K.mp4", "Destiny (1921).mp4"] }

        let destiny = try #require(try await titles().first(where: isIn("Destiny")))
        try await LibraryManagement.merge([destiny.id], into: faust.id, api: api)
        try await until("the two are one") { try await titles().count == 1 }
        let all = try #require(try await titles().first)
        try await LibraryManagement.delete(ratingKey: all.id, api: api)
        try await until("the title is gone with all its files") { try await titles().isEmpty && files().isEmpty }
    }

    private func until(_ what: String, _ isSo: () async throws -> Bool) async throws {
        for _ in 0..<60 {
            await api.invalidateCache()
            if try await isSo() { return }
            try await Task.sleep(for: .milliseconds(500))
        }
        Issue.record("never: \(what)")
        throw APIError.timedOut
    }
}

/// Jellyfin as the only server: signed in to, opened with and found again after its address changed. Changes the saved server, so it
/// runs alone in a throwaway profile.
@Suite("Jellyfin first, live", .enabled(if: ProcessInfo.processInfo.environment["CRUCIBLE_JELLYFIN_PASSWORD"] != nil), .serialized)
struct JellyfinFirstLiveTests {
    /// Connects to the Seerr at `CRUCIBLE_SEERR`, set up for the same server: to Jellyfin's with no password and no key, to Emby's once
    /// the password was given.
    @MainActor
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CRUCIBLE_SEERR"] != nil))
    func seerrTakesTheJellyfinSignIn() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard case .open(let door) = await ServerDoor.find(try #require(environment["CRUCIBLE_JELLYFIN"])) else { Issue.record("nobody there"); return }
        _ = try await door.enter(name: "Marcus", password: try #require(environment["CRUCIBLE_JELLYFIN_PASSWORD"])).becomeFirst()
        ServerFleet.disband()
        defer { ServerBootstrap.clear() }
        let (address, settings) = try await SeerrDiscovery.resolve(typed: try #require(environment["CRUCIBLE_SEERR"])).get()
        #expect(settings.serves == door.server.kind)
        var proof: SeerrAccount.Proof?
        if door.server.kind == .emby {
            await #expect(throws: SeerrError.needsPassword) { try await SeerrAccount.shared.connect(address: address, settings: settings) }
            proof = .password(try #require(environment["CRUCIBLE_JELLYFIN_PASSWORD"]))
        }
        try await SeerrAccount.shared.connect(address: address, settings: settings, with: proof)
        #expect(SeerrAccount.shared.connection?.user?.name == "Marcus" && SeerrAccount.shared.connection?.auth == (door.server.kind == .emby ? .emby : .jellyfin))
        #expect(SeerrAccount.shared.managesRequests)
        await SeerrAccount.shared.disconnect()
        #expect(SeerrAccount.shared.status == .disconnected)
    }

    @Test func theAppOpensWithJellyfinAlone() async throws {
        let environment = ProcessInfo.processInfo.environment
        let typed = try #require(environment["CRUCIBLE_JELLYFIN"])
        guard case .open(let door) = await ServerDoor.find(typed.replacingOccurrences(of: "http://", with: "")) else { Issue.record("nobody at \(typed)"); return }
        let pass = try await door.enter(name: "Marcus", password: try #require(environment["CRUCIBLE_JELLYFIN_PASSWORD"]))
        defer { ServerBootstrap.clear() }
        let connection = try #require(pass.becomeFirst())
        #expect(connection.kind == door.server.kind && connection.plexTVToken.isEmpty && ServerBootstrap.accountToken == nil)

        let clock = ContinuousClock()
        let began = clock.now
        let payload = try await AppLaunchSession.run(connection: connection) { _ in }.get()
        print("launch: \(clock.now - began)")
        #expect(payload.sections.Directory?.isEmpty == false && payload.hubs.Hub?.isEmpty == false)
        let title = try #require(payload.hubs.Hub?.compactMap(\.Metadata).joined().first { $0.thumb != nil })
        #expect(ServerSeat.of(title.ratingKey ?? "") == .first)
        let poster = try #require(await payload.api.addresses.picture(title.thumb ?? "", width: 200, height: 300))
        #expect(try await APIClient.send(URLRequest(url: poster)).1.statusCode == 200)

        ServerBootstrap.saveServer(connection.kind, uri: URL(string: "http://127.0.0.1:9")!, name: connection.serverName, id: connection.machineIdentifier,
                                   candidates: connection.candidateURIs, userID: connection.userID ?? "", token: connection.authToken)
        let moved = try #require(ServerBootstrap.connection())
        let again = try await AppLaunchSession.run(connection: moved) { _ in }.get()
        #expect(again.connection.serverURI == connection.serverURI && again.connection.kind == connection.kind)
        #expect(ServerBootstrap.connection()?.serverURI == connection.serverURI)
    }
}

private extension URL {
    /// The channel, the source and the stream a broadcast's address names.
    var livePlace: String {
        let query = URLComponents(url: self, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return [pathComponents.dropLast().last, query.first { $0.name == "mediaSourceId" }?.value, query.first { $0.name == "liveStreamId" }?.value].compactMap { $0 }.joined(separator: "/")
    }
}
