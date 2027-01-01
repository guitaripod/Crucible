import AetherEngine

/// Which of the file's subtitles each line of the system player's own subtitle menu is. The engine lists text before pictures there, and
/// puts the one in the language asked for first.
struct SubtitleMenu {
    private let tracks: [Int?]

    @MainActor
    init(_ engine: AetherEngine) {
        let pictures = ["pgssub", "hdmv_pgs_subtitle", "dvbsub", "dvb_subtitle", "dvdsub", "dvd_subtitle", "xsub"]
        let captions = ["eia_608", "eia_708", "cc_dec"]
        let all = engine.subtitleTracks
        self.init(
            lines: engine.nativeSubtitleTracks.map { Line(language: $0.language, name: $0.displayName) },
            text: all.filter { !pictures.contains($0.codec) && !captions.contains($0.codec) }.map { Subtitle(id: $0.id, language: $0.language, name: $0.name) },
            pictures: all.filter { pictures.contains($0.codec) }.map { Subtitle(id: $0.id, language: $0.language, name: $0.name) }
        )
    }

    struct Line {
        let language: String?
        let name: String
    }

    struct Subtitle {
        let id: Int
        let language: String?
        let name: String
    }

    init(lines: [Line], text: [Subtitle], pictures: [Subtitle]) {
        var left = text
        tracks = lines.enumerated().map { place, line in
            if place >= lines.count - pictures.count { return pictures[place - (lines.count - pictures.count)].id }
            let spoken = left.indices.filter { left[$0].language == line.language }
            guard let found = spoken.first(where: { left[$0].name == line.name }) ?? spoken.first else { return nil }
            return left.remove(at: found).id
        }
    }

    func place(of track: Int) -> Int? { tracks.firstIndex(of: track) }

    func track(at place: Int) -> Int? { tracks.indices.contains(place) ? tracks[place] : nil }
}
