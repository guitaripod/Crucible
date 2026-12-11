import Foundation

/// A cast member as a title lists them, with the person's character or job.
package struct PlexRole: Decodable, Sendable, Hashable {
    package let id: Int?
    package let tag: String?
    package let role: String?
    package let thumb: String?
    /// The person's Plex metadata id, which their Discover profile is read by; legacy agents and personal media send none.
    package let tagKey: String?
    /// The library filter that lists the person's titles, such as `actor=465` or `director=12`.
    package let filter: String?

    package init(id: Int?, tag: String?, role: String?, thumb: String?, tagKey: String? = nil, filter: String? = nil) {
        self.id = id
        self.tag = tag
        self.role = role
        self.thumb = thumb
        self.tagKey = tagKey
        self.filter = filter
    }

    private enum CodingKeys: String, CodingKey { case id, tag, role, thumb, tagKey, filter }

    /// Each field on its own, so one of an unexpected type (Plex's catalogue sends string ids) costs that field, not the cast.
    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = PlexTag.flexibleInt(container, .id)
        tag = try? container.decodeIfPresent(String.self, forKey: .tag)
        role = try? container.decodeIfPresent(String.self, forKey: .role)
        thumb = try? container.decodeIfPresent(String.self, forKey: .thumb)
        tagKey = (try? container.decodeIfPresent(String.self, forKey: .tagKey))?.nonEmptyTagValue
        filter = (try? container.decodeIfPresent(String.self, forKey: .filter))?.nonEmptyTagValue
    }
}

package struct PlexTag: Decodable, Sendable {
    package let tag: String
    package let id: Int?
    package let tagKey: String?
    package let thumb: String?
    package let filter: String?

    package init(tag: String, id: Int? = nil, tagKey: String? = nil, thumb: String? = nil, filter: String? = nil) {
        self.tag = tag
        self.id = id
        self.tagKey = tagKey
        self.thumb = thumb
        self.filter = filter
    }

    private enum CodingKeys: String, CodingKey { case tag, id, tagKey, thumb, filter }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tag = try container.decode(String.self, forKey: .tag)
        id = Self.flexibleInt(container, .id)
        tagKey = (try? container.decodeIfPresent(String.self, forKey: .tagKey))?.nonEmptyTagValue
        thumb = (try? container.decodeIfPresent(String.self, forKey: .thumb))?.nonEmptyTagValue
        filter = (try? container.decodeIfPresent(String.self, forKey: .filter))?.nonEmptyTagValue
    }

    /// A tag's numeric id, which a server sends as a number and some answers as a numeric string.
    static func flexibleInt<Key: CodingKey>(_ container: KeyedDecodingContainer<Key>, _ key: Key) -> Int? {
        if let number = try? container.decodeIfPresent(Int.self, forKey: key) { return number }
        return (try? container.decodeIfPresent(String.self, forKey: key)).flatMap { $0.flatMap(Int.init) }
    }
}

extension String {
    fileprivate var nonEmptyTagValue: String? { isEmpty ? nil : self }
}
