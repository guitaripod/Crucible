import Foundation

/// What a discovery title's page adds to the shared detail page: the hero's words, the Details rows, the translation that
/// says something new and the trailer, all from what Trakt answered for the title.
package struct DiscoveryDetailModel: Sendable {
    package let detail: DiscoveryDetail
    package var heroInfo: DetailHeroInfo { Self.heroInfo(for: detail) }
    package var facts: [DetailFact]
    package var translation: DiscoveryTranslation?
    package var trailerURL: URL?

    package init(detail: DiscoveryDetail) {
        self.detail = detail
        facts = Self.facts(for: detail)
        translation = Self.translation(for: detail)
        trailerURL = (detail.videos.first { $0.kind == "trailer" } ?? detail.videos.first)?.url
    }

    private static func heroInfo(for detail: DiscoveryDetail) -> DetailHeroInfo {
        let item = detail.item
        let kind = item.kind.singularTitle
        var leading: [String] = item.year.map { [$0.description] } ?? []
        if let runtime = duration(of: item), let text = DetailFormat.runtime(runtime) {
            leading.append(text)
        }
        let ratings = DetailFormat.ratings(
            audience: nil,
            audienceImage: nil,
            critic: nil,
            criticImage: nil,
            trakt: detail.scores.filter { $0.source == .trakt }
        ).covered(for: CoverSubject(item))
        let badges = DetailFormat.technicalBadges(for: nil, contentRating: item.certification, audio: nil)
        var spoken = [item.title, kind.lowercased()]
        if let year = item.year { spoken.append(year.description) }
        if let runtime = duration(of: item), let length = DetailFormat.spokenDuration(runtime) {
            spoken.append(length)
        }
        spoken.append(contentsOf: ratings.spoken)
        return DetailHeroInfo(
            eyebrow: kind.localizedUppercase,
            title: item.title,
            meta: DetailMeta(leading: leading, ratings: ratings),
            badges: badges,
            accessibilityText: spoken.joined(separator: ", ")
        )
    }

    private static func facts(for detail: DiscoveryDetail) -> [DetailFact] {
        let item = detail.item
        var facts: [DetailFact] = []
        func add(_ key: String, _ value: String?) {
            guard let value, !value.isEmpty else { return }
            facts.append(DetailFact(key: key, value: value))
        }
        add(DiscoveryCopy.runtime, item.runtimeText)
        add(DiscoveryCopy.certification, item.certification)
        add(DiscoveryCopy.country, item.country.map(regionName))
        add(DiscoveryCopy.language, item.language.map(languageName))
        add(DiscoveryCopy.network, item.network)
        let date = item.kind == .movie ? item.released ?? item.firstAired : item.firstAired ?? item.released
        add(item.kind == .movie ? DiscoveryCopy.released : DiscoveryCopy.firstAired, date?.formatted(date: .long, time: .omitted))
        if item.kind == .show {
            add(DiscoveryCopy.airs, airsLine(item))
        }
        add(DiscoveryCopy.status, item.status.map(sentenceCase))
        let studios = detail.studios.map(\.name).filter { !$0.isEmpty }
        add(DiscoveryCopy.studios, studios.isEmpty ? nil : studios.joined(separator: ", "))
        return facts
    }

    private static func translation(for detail: DiscoveryDetail) -> DiscoveryTranslation? {
        guard let translation = detail.translation else { return nil }
        let title = translation.title.flatMap { $0 == detail.item.title ? nil : $0 }
        let overview = translation.overview.flatMap { $0 == (detail.item.overview ?? "") ? nil : $0 }
        guard title != nil || overview != nil else { return nil }
        return DiscoveryTranslation(language: translation.language, title: title, overview: overview)
    }

    private static func duration(of item: DiscoveryItem) -> TimeInterval? {
        item.runtime.map { TimeInterval($0 * 60) }
    }

    private static func airsLine(_ item: DiscoveryItem) -> String? {
        let parts = [item.airsDay, item.airsTime]
            .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private static func regionName(_ code: String) -> String {
        guard code.count == 2, let name = Locale.current.localizedString(forRegionCode: code.uppercased()) else {
            return code
        }
        return name
    }

    private static func languageName(_ code: String) -> String {
        guard let name = Locale.current.localizedString(forLanguageCode: code.lowercased()) else {
            return sentenceCase(code)
        }
        return sentenceCase(name)
    }

    private static func sentenceCase(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + String(text.dropFirst())
    }
}

extension DiscoveryItem {
    /// The Trakt community around the title, when Trakt knows it by an id.
    package var communitySubject: TraktCommunitySubject? {
        guard let id = ids.trakt else { return nil }
        switch kind {
        case .movie: return .movie(id: id, slug: ids.slug)
        case .show: return .show(id: id, slug: ids.slug)
        }
    }
}

extension DiscoveryAvailability {
    /// Where a discovery title stands once the server's book and Seerr have both answered: Seerr's own state names the
    /// server under a rating key or the request it holds, while a book that found the title on the server keeps that over
    /// Seerr's not-requested, or over a state that says the title arrived but not the key it plays under.
    package static func merging(_ book: DiscoveryAvailability, seerr state: SeerrTitleState?) -> DiscoveryAvailability {
        guard let state else { return book }
        let fromState = availability(of: state)
        if fromState.ratingKey == nil, book.ratingKey != nil { return book }
        if case .inSeerr(.notRequested) = fromState, book.isOnServer { return book }
        return fromState
    }

    private static func availability(of state: SeerrTitleState) -> DiscoveryAvailability {
        if let ratingKey = state.ratingKey, state.availability == .available || state.availability == .partiallyAvailable {
            return .onServer(ratingKey: ratingKey)
        }
        return .inSeerr(state.availability)
    }
}
