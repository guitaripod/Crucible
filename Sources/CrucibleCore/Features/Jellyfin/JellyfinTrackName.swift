import Foundation

/// The names a file's tracks go by in a menu, written the way Plex writes them: "English (AAC Stereo)", "English SDH (SRT)",
/// "Commentary (English AAC Stereo)". Jellyfin's own name is a list of facts that begins with the codec when the language is
/// not known.
enum JellyfinTrackName {
    static func of(_ stream: JellyfinStream) -> String? {
        switch stream.type {
        case "Audio": return audio(stream)
        case "Subtitle": return subtitle(stream)
        default: return stream.displayTitle
        }
    }

    /// The language's name in the app's own language, nil where the file does not say one.
    static func language(_ stream: JellyfinStream) -> String? {
        guard let code = code(stream), let name = Formatters.displayLocale.localizedString(forLanguageCode: code), name != code else { return nil }
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    static func code(_ stream: JellyfinStream) -> String? {
        guard let code = stream.language?.lowercased(), !code.isEmpty, code != "und" else { return nil }
        return code
    }

    /// The code as a player compares it: two letters where the language has them.
    static func tag(_ stream: JellyfinStream) -> String? {
        guard let code = code(stream) else { return nil }
        let known = terminological[code] ?? code
        return Locale.Language(identifier: known).languageCode?.identifier(.alpha2) ?? known
    }

    private static func audio(_ stream: JellyfinStream) -> String {
        let codec = DetailFormat.audioCodecLabel(stream.codec)
        let isAtmos = [stream.profile, stream.displayTitle].contains { $0?.localizedCaseInsensitiveContains("atmos") == true }
        return joined(stream, kind: nil, facts: [codec, DetailFormat.channelLabel(stream.channels), isAtmos ? "Atmos" : nil])
    }

    private static func subtitle(_ stream: JellyfinStream) -> String {
        let kinds = [stream.isHearingImpaired == true ? "SDH" : nil, stream.isForced == true ? DetailFormat.forced : nil].compactMap { $0 }
        return joined(stream, kind: kinds.isEmpty ? nil : kinds.joined(separator: " "), facts: [subtitleFormat(stream.codec)])
    }

    private static func joined(_ stream: JellyfinStream, kind: String?, facts: [String?]) -> String {
        let facts = facts.compactMap { $0 }
        let language = [language(stream) ?? DetailFormat.unknownLanguage, kind].compactMap { $0 }.joined(separator: " ")
        if let title = ownTitle(stream, beside: [language] + facts) { return "\(title) (\(([language] + facts).joined(separator: " ")))" }
        return facts.isEmpty ? language : "\(language) (\(facts.joined(separator: " ")))"
    }

    /// What the file's maker called the track, unless that only says again what the name says anyway.
    private static func ownTitle(_ stream: JellyfinStream, beside facts: [String]) -> String? {
        guard let title = stream.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { return nil }
        let said = Set((facts + languageInEveryWriting(stream) + [stream.codec ?? ""]).flatMap(words))
        return words(title).allSatisfy(said.contains) ? nil : title
    }

    /// A file is usually labelled in English or in the language itself, whatever language the app is in.
    private static func languageInEveryWriting(_ stream: JellyfinStream) -> [String] {
        guard let code = code(stream), let tag = tag(stream) else { return [] }
        return [code, tag] + ["en", tag].compactMap { Locale(identifier: $0).localizedString(forLanguageCode: code) }
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "." }.map(String.init)
    }

    private static func subtitleFormat(_ codec: String?) -> String? {
        switch codec?.lowercased() {
        case "subrip", "srt": "SRT"
        case "pgssub", "hdmv_pgs_subtitle": "PGS"
        case "dvdsub", "dvd_subtitle": "VobSub"
        case "dvbsub", "dvb_subtitle": "DVB"
        case "webvtt", "vtt": "WebVTT"
        case "mov_text": "MP4"
        case let codec?: codec.uppercased()
        case nil: nil
        }
    }

    /// Files name twenty languages by an older code, which no table of two-letter codes knows.
    private static let terminological = [
        "alb": "sqi", "arm": "hye", "baq": "eus", "bur": "mya", "chi": "zho", "cze": "ces", "dut": "nld", "fre": "fra", "geo": "kat", "ger": "deu",
        "gre": "ell", "ice": "isl", "mac": "mkd", "mao": "mri", "may": "msa", "per": "fas", "rum": "ron", "slo": "slk", "tib": "bod", "wel": "cym",
    ]
}
