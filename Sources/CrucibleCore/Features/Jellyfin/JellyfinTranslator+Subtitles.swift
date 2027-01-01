import Foundation

private struct JellyfinSubtitle: Decodable {
    let id: String
    let name: String?
    let format: String?
    let providerName: String?
    let threeLetterISOLanguageName: String?
    let communityRating: Double?
    let downloadCount: Int?
    let isHashMatch: Bool?
    let forced: Bool?
    let hearingImpaired: Bool?
}

/// Subtitles a Jellyfin server finds online for a title, and keeping one of them beside the file.
extension JellyfinTranslator {
    func subtitles(for id: String, _ question: JellyfinQuestion) async throws -> JellyfinAnswer {
        let path = "/Items/\(id)/RemoteSearch/Subtitles/", file = try await file(of: id)
        guard question.method == "GET" else {
            guard let key = question.query["key"]?.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return .unavailable }
            try await server.send("POST", path + key, file)
            return .done
        }
        let asked = question.query["language"] ?? "en"
        let language = Locale.Language(identifier: asked).languageCode?.identifier(.alpha3) ?? asked
        let wantsForced = question.flag("forced"), wantsImpaired = question.flag("hearingImpaired")
        let found = try await server.ask([JellyfinSubtitle].self, path + language, file)
            .filter { (!wantsForced || $0.forced == true) && (!wantsImpaired || $0.hearingImpaired == true) }
        return .container(["size": found.count, "Stream": found.map { subtitle in
            var fields: Fields = [
                "key": subtitle.id, "title": subtitle.name ?? "", "languageCode": asked, "score": subtitle.communityRating ?? Double(subtitle.downloadCount ?? 0),
                "perfectMatch": subtitle.isHashMatch ?? false, "forced": subtitle.forced ?? false, "hearingImpaired": subtitle.hearingImpaired ?? false,
            ]
            fields["codec"] = subtitle.format?.lowercased()
            fields["format"] = subtitle.format?.lowercased()
            fields["providerTitle"] = subtitle.providerName
            return fields
        }])
    }

    /// Emby looks for subtitles for one file of a title, and has to be told which. Jellyfin picks it itself.
    private func file(of id: String) async throws -> [String: String] {
        guard server.kind == .emby else { return [:] }
        let title = try await server.ask(JellyfinItem.self, "/Items/\(id)", ["userId": server.userID, "fields": "MediaSources"])
        return ["mediaSourceId": title.mediaSources?.first?.id ?? ""]
    }
}
