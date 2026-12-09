import CrucibleCore
import Foundation

/// A studio behind one of the stand-in Trakt's titles.
struct DemoDiscoveryStudio: Sendable {
    let name: String
    let country: String
}

/// One title of the stand-in Trakt's catalogue: a film or show the demo server does not have, with the ids, facts and
/// artwork both stand-ins agree on.
struct DemoDiscoveryTitle: Sendable {
    let kind: DiscoveryKind
    let trakt: Int
    let slug: String
    let tmdb: Int
    let imdb: String
    let tvdb: Int
    let title: String
    let year: Int
    let runtime: Int
    let certification: String
    let country: String
    let language: String
    let status: String
    var network: String? = nil
    let genres: [String]
    let rating: Double
    let votes: Int
    let commentCount: Int
    let tagline: String
    let overview: String
    var seasons: Int = 0
    var episodeCount: Int = 0
    var discoverKey: String? = nil
    var inSeerr: Bool = true
    let studio: DemoDiscoveryStudio
    var translatedTitles: [String: String] = [:]

    var isShow: Bool { kind == .show }

    var key: String { kind.rawValue }

    var ids: DemoJSON {
        ["trakt": trakt, "slug": slug, "tmdb": tmdb, "imdb": imdb, "tvdb": tvdb]
    }

    var releaseDay: String {
        String(format: "%04d-%02d-%02d", year, (trakt % 12) + 1, (trakt % 25) + 1)
    }

    var firstAired: String { "\(releaseDay)T20:00:00.000Z" }

    var airsDay: String {
        ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"][trakt % 7]
    }

    var airsTime: String { ["20:00", "21:00", "22:00"][trakt % 3] }

    var timeZone: String {
        switch country {
        case "gb": return "Europe/London"
        case "fr": return "Europe/Paris"
        case "jp": return "Asia/Tokyo"
        case "no": return "Europe/Oslo"
        case "es": return "Europe/Madrid"
        case "se": return "Europe/Stockholm"
        case "fi": return "Europe/Helsinki"
        case "dk": return "Europe/Copenhagen"
        case "ca": return "America/Toronto"
        default: return "America/New_York"
        }
    }

    var watchers: Int { votes / 3 + commentCount * 5 + 640 }

    var watcherCount: Int { votes / 4 + commentCount * 2 + 1_200 }

    var playCount: Int { votes * 3 + commentCount * 11 + 5_000 }

    var collectorCount: Int { votes / 2 + commentCount * 3 + 400 }

    var listCount: Int { max(18, votes / 70 + commentCount / 4) }

    var favoriteCount: Int { votes / 5 + commentCount + 300 }

    var revenue: Int { votes * 14_000 + year * 1_500_000 }

    var noise: Int { (trakt * 37) % 997 }

    var trendingScore: Int { votes + noise * 130 + commentCount * 21 }

    var popularScore: Int { votes * 2 + noise * 31 }

    var hotScore: Int { Int((rating * 12_000).rounded()) + noise * 17 }

    var anticipatedScore: Int { listCount * 400 + noise * 7 }

    var streamingScore: Int { votes + noise * 211 }

    var watchedScore: Int { watcherCount + noise * 53 }

    var playedScore: Int { playCount + noise * 97 }

    var collectedScore: Int { collectorCount + noise * 61 }

    var favoritedScore: Int { favoriteCount + noise * 43 }

    var posterPath: String { "/remote/\(tmdb).jpg" }

    var fanartPath: String { "/remote/fanart/\(tmdb).jpg" }

    /// The title as Trakt sends it with `extended=full,images`, its artwork absolute for the host that asked.
    func itemJSON(baseURL: String) -> DemoJSON {
        var json: DemoJSON = [
            "title": title, "year": year, "type": key, "ids": ids,
            "tagline": tagline, "overview": overview, "runtime": runtime,
            "certification": certification, "country": country, "language": language,
            "status": status, "genres": genres, "rating": rating, "votes": votes,
            "comment_count": commentCount, "trailer": "aqz-KE-bpKQ",
            "images": [
                "poster": ["full": baseURL + posterPath] as DemoJSON,
                "fanart": ["full": baseURL + fanartPath] as DemoJSON,
                "thumb": ["full": baseURL + fanartPath] as DemoJSON,
            ] as DemoJSON,
        ]
        if let network { json["network"] = network }
        if isShow {
            json["first_aired"] = firstAired
            json["airs"] = ["day": airsDay, "time": airsTime, "timezone": timeZone] as DemoJSON
        } else {
            json["released"] = releaseDay
        }
        return json
    }

    /// One title of a chart, under the counts Trakt ranks that chart by.
    func chartEntry(_ chart: DiscoveryChart, baseURL: String, rank: Int, delta: Int) -> DemoJSON {
        var entry: DemoJSON = [:]
        switch chart {
        case .trending:
            entry["watchers"] = watchers
        case .popular, .hot:
            break
        case .anticipated:
            entry["list_count"] = listCount
        case .streaming:
            entry["rank"] = rank
            entry["delta"] = delta
        case .boxOffice:
            entry["revenue"] = revenue
        case .watched:
            entry["watcher_count"] = watcherCount
            entry["play_count"] = playCount
        case .played:
            entry["play_count"] = playCount
            entry["watcher_count"] = watcherCount
        case .collected:
            entry["collector_count"] = collectorCount
        case .favorited:
            entry["watcher_count"] = favoriteCount
        }
        entry[key] = itemJSON(baseURL: baseURL)
        return entry
    }

    func searchHit(baseURL: String, score: Int) -> DemoJSON {
        var hit: DemoJSON = ["type": key, "score": score]
        hit[key] = itemJSON(baseURL: baseURL)
        return hit
    }
}

/// A person of the stand-in Trakt: the actors the demo's own headshots show, and the biographies their pages read.
struct DemoDiscoveryPerson: Sendable {
    let id: Int
    let name: String
    let slug: String
    let biography: String
    let birthday: String
    let birthplace: String
    let imageFile: String

    func json(baseURL: String) -> DemoJSON {
        [
            "name": name, "ids": ["trakt": id, "slug": slug] as DemoJSON,
            "biography": biography, "birthday": birthday, "birthplace": birthplace,
            "images": ["headshot": ["full": "\(baseURL)/actors/\(imageFile).jpg"] as DemoJSON] as DemoJSON,
        ]
    }
}

/// The stand-in Trakt's whole discovery catalogue and the orders its charts keep.
enum DemoDiscoveryCatalogue {
    static func translations(_ fi: String, _ sv: String, _ de: String) -> [String: String] {
        ["fi": fi, "sv": sv, "de": de]
    }

    static let people: [DemoDiscoveryPerson] = [
        DemoDiscoveryPerson(
            id: 770_001, name: "Maren Vale", slug: "maren-vale",
            biography: "Maren Vale is a Danish stage actor known for restrained performances in family dramas. She trained in Aarhus and has worked in television for fifteen years.",
            birthday: "1981-04-17", birthplace: "Aarhus, Denmark", imageFile: "maren-vale"
        ),
        DemoDiscoveryPerson(
            id: 770_002, name: "Oskar Lindqvist", slug: "oskar-lindqvist",
            biography: "Oskar Lindqvist is a Swedish character actor who moves between crime series and historical drama. He is known for playing men who say very little.",
            birthday: "1976-11-02", birthplace: "Gothenburg, Sweden", imageFile: "oskar-lindqvist"
        ),
        DemoDiscoveryPerson(
            id: 770_003, name: "Nia Haddad", slug: "nia-haddad",
            biography: "Nia Haddad is a British actor and voice performer. Her work ranges from animated features to tense three-hander plays.",
            birthday: "1988-06-23", birthplace: "Bristol, England", imageFile: "nia-haddad"
        ),
        DemoDiscoveryPerson(
            id: 770_004, name: "Teo Brandt", slug: "teo-brandt",
            biography: "Teo Brandt is a German actor and musician. He began in theatre in Hamburg before moving into international productions.",
            birthday: "1983-02-08", birthplace: "Hamburg, Germany", imageFile: "teo-brandt"
        ),
        DemoDiscoveryPerson(
            id: 770_005, name: "Freya Bellamy", slug: "freya-bellamy",
            biography: "Freya Bellamy is a British actor known for comedy and for playing the person who keeps a group together.",
            birthday: "1992-09-30", birthplace: "Leeds, England", imageFile: "freya-bellamy"
        ),
        DemoDiscoveryPerson(
            id: 770_006, name: "Idris Koh", slug: "idris-koh",
            biography: "Idris Koh is a Singaporean actor and occasional director. He works across English and Mandarin productions.",
            birthday: "1979-12-11", birthplace: "Singapore", imageFile: "idris-koh"
        ),
        DemoDiscoveryPerson(
            id: 770_007, name: "Sana Moreau", slug: "sana-moreau",
            biography: "Sana Moreau is a French actor from Marseille. She is known for romantic leads and for a long-running role in a police procedural.",
            birthday: "1985-07-05", birthplace: "Marseille, France", imageFile: "sana-moreau"
        ),
        DemoDiscoveryPerson(
            id: 770_008, name: "Luca Solberg", slug: "luca-solberg",
            biography: "Luca Solberg is a Norwegian actor and documentary narrator. He grew up on a fishing island and still lives there part of the year.",
            birthday: "1990-03-19", birthplace: "Alesund, Norway", imageFile: "luca-solberg"
        ),
        DemoDiscoveryPerson(
            id: 770_009, name: "Yara Solberg", slug: "yara-solberg",
            biography: "Yara Solberg is a Norwegian actor and dancer. She is known for physical roles in fantasy and action.",
            birthday: "1993-10-27", birthplace: "Bergen, Norway", imageFile: "yara-solberg"
        ),
        DemoDiscoveryPerson(
            id: 770_010, name: "Rafi Fenwick", slug: "rafi-fenwick",
            biography: "Rafi Fenwick is a Canadian actor and sound designer. His film work often involves isolation and technology.",
            birthday: "1987-05-14", birthplace: "Halifax, Canada", imageFile: "rafi-fenwick"
        ),
        DemoDiscoveryPerson(
            id: 770_011, name: "Tove Lund", slug: "tove-lund",
            biography: "Tove Lund is a Finnish actor who works in Finnish, Swedish and English. She is known for war dramas and quiet thrillers.",
            birthday: "1984-01-21", birthplace: "Turku, Finland", imageFile: "tove-lund"
        ),
        DemoDiscoveryPerson(
            id: 770_012, name: "Jonah Bellamy", slug: "jonah-bellamy",
            biography: "Jonah Bellamy is a British actor with a long career in theatre. He plays authority figures who are not entirely in control.",
            birthday: "1975-08-09", birthplace: "Sheffield, England", imageFile: "jonah-bellamy"
        ),
        DemoDiscoveryPerson(
            id: 770_013, name: "Elin Ferreira", slug: "elin-ferreira",
            biography: "Elin Ferreira is a Portuguese Canadian actor known for documentary drama and for ensemble comedy.",
            birthday: "1991-11-16", birthplace: "Toronto, Canada", imageFile: "elin-ferreira"
        ),
        DemoDiscoveryPerson(
            id: 770_014, name: "Bram Mbeki", slug: "bram-mbeki",
            biography: "Bram Mbeki is a South African actor based in London. He works in genre television and independent film.",
            birthday: "1982-04-03", birthplace: "Johannesburg, South Africa", imageFile: "bram-mbeki"
        ),
    ]

    private static let characters = [
        "Mara Voss", "Emil Grant", "Ada Reyes", "Milo Chen", "Ruth Kessler", "Jonah Pike",
        "Leonie Marchetti", "Darius Webb", "Nell Okafor", "Felix Arden", "Ines Calder", "Samir Haddad",
        "Greta Holm", "Pavel Orlov", "June Allard", "Cassian Reed", "Nora Lind", "Elias Vance",
        "Priya Nair", "Tomas Varga", "Wren Halloway", "Silas Moreau", "Anouk de Vries", "Kofi Mensah",
    ]

    static let titles: [DemoDiscoveryTitle] = [
        DemoDiscoveryTitle(
            kind: .movie, trakt: 880_001, slug: "night-train-to-nowhere", tmdb: 980_001,
            imdb: "tt1430001", tvdb: 480_001, title: "Night Train to Nowhere", year: 2024, runtime: 108,
            certification: "R", country: "us", language: "en", status: "released",
            genres: ["thriller", "mystery", "crime"], rating: 7.4, votes: 18_420, commentCount: 214,
            tagline: "Every carriage keeps a secret.",
            overview: "A courier boards the last train out of Chicago with a ledger she was paid to forget. By dawn, three passengers are dead and the conductor knows her name.",
            discoverKey: "demo-night-train",
            studio: DemoDiscoveryStudio(name: "Kestrel Films", country: "us"),
            translatedTitles: translations("Yöjuna ei minnekään", "Nattåget till ingenstans", "Nachtzug nach Nirgendwo")
        ),
        DemoDiscoveryTitle(
            kind: .show, trakt: 880_002, slug: "glass-orchard", tmdb: 980_002,
            imdb: "tt1430002", tvdb: 480_002, title: "Glass Orchard", year: 2023, runtime: 52,
            certification: "TV-MA", country: "gb", language: "en", status: "returning series", network: "Meridian",
            genres: ["drama", "mystery"], rating: 8.6, votes: 42_300, commentCount: 612,
            tagline: "Nothing ripens here without a price.",
            overview: "When a botanist inherits a failing greenhouse estate, she finds the family's famous apple was bred to keep a much darker promise.",
            seasons: 3, episodeCount: 8, discoverKey: "demo-glass-orchard",
            studio: DemoDiscoveryStudio(name: "Meridian Television", country: "gb"),
            translatedTitles: translations("Lasipuutarha", "Glasodlingen", "Der Glasgarten")
        ),
        DemoDiscoveryTitle(
            kind: .movie, trakt: 880_003, slug: "lowland-choir", tmdb: 980_003,
            imdb: "tt1430003", tvdb: 480_003, title: "Lowland Choir", year: 2025, runtime: 126,
            certification: "PG-13", country: "gb", language: "en", status: "released",
            genres: ["drama", "music"], rating: 8.1, votes: 9_870, commentCount: 143,
            tagline: "Every voice carries a debt.",
            overview: "A disgraced choirmaster returns to the mining town that ruined him, and the only singers who will still stand beside him are the ones he left behind.",
            studio: DemoDiscoveryStudio(name: "Lowland Pictures", country: "gb"),
            translatedTitles: translations("Alamaan kuoro", "Låglandskören", "Der Chor im Tiefland")
        ),
        DemoDiscoveryTitle(
            kind: .show, trakt: 880_004, slug: "the-long-signal", tmdb: 980_004,
            imdb: "tt1430004", tvdb: 480_004, title: "The Long Signal", year: 2022, runtime: 48,
            certification: "TV-14", country: "ca", language: "en", status: "ended", network: "Northlight",
            genres: ["science-fiction", "mystery"], rating: 8.3, votes: 31_600, commentCount: 488,
            tagline: "The message was never meant for us.",
            overview: "A radio astronomer picks up a transmission that predicts the next forty years of her life, one ordinary Tuesday at a time.",
            seasons: 2, episodeCount: 10,
            studio: DemoDiscoveryStudio(name: "Northlight Studios", country: "ca"),
            translatedTitles: translations("Pitkä signaali", "Den långa signalen", "Das lange Signal")
        ),
        DemoDiscoveryTitle(
            kind: .movie, trakt: 880_005, slug: "vantablack", tmdb: 981_001,
            imdb: "tt1430005", tvdb: 480_005, title: "Vantablack", year: 2024, runtime: 132,
            certification: "PG-13", country: "gb", language: "en", status: "released",
            genres: ["science-fiction", "thriller"], rating: 7.9, votes: 26_540, commentCount: 301,
            tagline: "Light has nowhere left to go.",
            overview: "A materials engineer invents a coating that swallows every wavelength, then discovers the lab's first successful sample is slowly erasing the room around it.",
            studio: DemoDiscoveryStudio(name: "Vanta House", country: "gb"),
            translatedTitles: translations("Vantablack", "Vantablack", "Vantablack")
        ),
        DemoDiscoveryTitle(
            kind: .movie, trakt: 880_006, slug: "the-cartographers-daughter", tmdb: 981_002,
            imdb: "tt1430006", tvdb: 480_006, title: "The Cartographer's Daughter", year: 2023, runtime: 118,
            certification: "PG-13", country: "fr", language: "fr", status: "released",
            genres: ["drama", "romance"], rating: 8.0, votes: 14_220, commentCount: 198,
            tagline: "Some borders are drawn in ink. Others in blood.",
            overview: "A mapmaker's daughter crosses wartime France with an atlas of roads that no longer exist, guided by a smuggler who cannot read a single page.",
            studio: DemoDiscoveryStudio(name: "Atelier Marais", country: "fr"),
            translatedTitles: translations("Kartanpiirtäjän tytär", "Kartritarens dotter", "Die Tochter des Kartografen")
        ),
        DemoDiscoveryTitle(
            kind: .movie, trakt: 880_007, slug: "hollow-season", tmdb: 981_003,
            imdb: "tt1430007", tvdb: 480_007, title: "Hollow Season", year: 2022, runtime: 101,
            certification: "R", country: "us", language: "en", status: "released",
            genres: ["horror", "mystery"], rating: 7.1, votes: 21_900, commentCount: 377,
            tagline: "The harvest is never late.",
            overview: "A grieving family rents a farmhouse for the winter. The orchard outside fruits every night, and the trees remember everyone who ever ate from them.",
            studio: DemoDiscoveryStudio(name: "Harrow Lane", country: "us"),
            translatedTitles: translations("Ontto kausi", "Den ihåliga säsongen", "Die hohle Jahreszeit")
        ),
        DemoDiscoveryTitle(
            kind: .movie, trakt: 880_008, slug: "paper-kingdom", tmdb: 981_004,
            imdb: "tt1430008", tvdb: 480_008, title: "Paper Kingdom", year: 2023, runtime: 94,
            certification: "PG", country: "jp", language: "ja", status: "released",
            genres: ["animation", "family", "fantasy"], rating: 8.7, votes: 35_800, commentCount: 256,
            tagline: "A kingdom folded from a single sheet.",
            overview: "A lonely girl folds a paper kingdom that comes alive after midnight, and its tiny queen asks her to save a world that fits inside a shoebox.",
            studio: DemoDiscoveryStudio(name: "Kami Paper Works", country: "jp"),
            translatedTitles: translations("Paperivaltakunta", "Pappersriket", "Das Papierkönigreich")
        ),
        DemoDiscoveryTitle(
            kind: .movie, trakt: 880_009, slug: "the-quiet-fleet", tmdb: 981_005,
            imdb: "tt1430009", tvdb: 480_009, title: "The Quiet Fleet", year: 2024, runtime: 88,
            certification: "PG", country: "no", language: "no", status: "released",
            genres: ["documentary", "history"], rating: 8.4, votes: 6_310, commentCount: 97,
            tagline: "The war that never reached shore.",
            overview: "Fishermen on a Norwegian island kept a fleet of requisitioned boats hidden for four years, and the archive of what they carried has only now been opened.",
            studio: DemoDiscoveryStudio(name: "Fjord Documentary", country: "no"),
            translatedTitles: translations("Hiljainen laivasto", "Den tysta flottan", "Die stille Flotte")
        ),
        DemoDiscoveryTitle(
            kind: .movie, trakt: 880_010, slug: "salt-and-ceremony", tmdb: 981_006,
            imdb: "tt1430010", tvdb: 480_010, title: "Salt & Ceremony", year: 2021, runtime: 104,
            certification: "PG-13", country: "es", language: "es", status: "released",
            genres: ["romance", "drama"], rating: 7.6, votes: 11_450, commentCount: 165,
            tagline: "Two kitchens, one recipe, no permission.",
            overview: "Two rival chefs inherit the same seaside tavern and a notebook of recipes written in a hand neither of them recognises.",
            studio: DemoDiscoveryStudio(name: "Casa Sal", country: "es"),
            translatedTitles: translations("Suola ja seremonia", "Salt och ceremoni", "Salz und Zeremonie")
        ),
        DemoDiscoveryTitle(
            kind: .movie, trakt: 880_011, slug: "red-meridian", tmdb: 981_007,
            imdb: "tt1430011", tvdb: 480_011, title: "Red Meridian", year: 2024, runtime: 119,
            certification: "R", country: "us", language: "en", status: "released",
            genres: ["action", "thriller"], rating: 7.2, votes: 29_700, commentCount: 412,
            tagline: "Cross the line and the line crosses back.",
            overview: "A demoted intelligence officer has nine hours to stop a satellite from falling into the wrong hands, and every ally she trusts is already on the other side.",
            studio: DemoDiscoveryStudio(name: "Redline Pictures", country: "us"),
            translatedTitles: translations("Punainen meridiaani", "Den röda meridianen", "Der rote Meridian")
        ),
        DemoDiscoveryTitle(
            kind: .movie, trakt: 880_012, slug: "winter-orchard", tmdb: 981_008,
            imdb: "tt1430012", tvdb: 480_012, title: "Winter Orchard", year: 2020, runtime: 113,
            certification: "PG-13", country: "se", language: "sv", status: "released",
            genres: ["mystery", "drama"], rating: 7.8, votes: 8_940, commentCount: 134,
            tagline: "The snow keeps what the town buries.",
            overview: "A detective returns to her childhood orchard after thirty years and finds a body in the ice house that has been waiting for her.",
            studio: DemoDiscoveryStudio(name: "Norrsken Film", country: "se"),
            translatedTitles: translations("Talviomenatarha", "Vinterfruktodlingen", "Der Winterobstgarten")
        ),
        DemoDiscoveryTitle(
            kind: .show, trakt: 880_013, slug: "harbour-lights", tmdb: 981_009,
            imdb: "tt1430013", tvdb: 480_013, title: "Harbour Lights", year: 2020, runtime: 55,
            certification: "TV-MA", country: "gb", language: "en", status: "ended", network: "Kestrel",
            genres: ["crime", "thriller"], rating: 8.2, votes: 24_700, commentCount: 540,
            tagline: "Every lighthouse has a keeper. Every keeper has a secret.",
            overview: "A detective sergeant polices a port town where the smuggling routes are older than the streets, and the harbour master knows every one of them.",
            seasons: 4, episodeCount: 8,
            studio: DemoDiscoveryStudio(name: "Kestrel Television", country: "gb"),
            translatedTitles: translations("Sataman valot", "Hamnljusen", "Hafenlichter")
        ),
        DemoDiscoveryTitle(
            kind: .show, trakt: 880_014, slug: "little-comets", tmdb: 981_010,
            imdb: "tt1430014", tvdb: 480_014, title: "Little Comets", year: 2021, runtime: 28,
            certification: "TV-14", country: "gb", language: "en", status: "returning series", network: "Beacon",
            genres: ["comedy"], rating: 7.7, votes: 13_600, commentCount: 289,
            tagline: "A tiny town with a very big sky.",
            overview: "The amateur astronomers of a failing seaside observatory try to save their club, their friendships and one very stubborn telescope.",
            seasons: 3, episodeCount: 6,
            studio: DemoDiscoveryStudio(name: "Beacon Comedy", country: "gb"),
            translatedTitles: translations("Pienet komeetat", "Små kometer", "Kleine Kometen")
        ),
        DemoDiscoveryTitle(
            kind: .show, trakt: 880_015, slug: "the-salt-road", tmdb: 981_011,
            imdb: "tt1430015", tvdb: 480_015, title: "The Salt Road", year: 2022, runtime: 58,
            certification: "TV-MA", country: "dk", language: "da", status: "ended", network: "Tidewater",
            genres: ["drama", "mystery"], rating: 8.0, votes: 9_220, commentCount: 176,
            tagline: "The desert remembers every caravan.",
            overview: "A Danish nurse joins a humanitarian convoy across the Sahara and discovers the route is run by the same family that raised her.",
            seasons: 2, episodeCount: 8,
            studio: DemoDiscoveryStudio(name: "Tidewater Drama", country: "dk"),
            translatedTitles: translations("Suolatie", "Saltvägen", "Die Salzstraße")
        ),
        DemoDiscoveryTitle(
            kind: .show, trakt: 880_016, slug: "moth-and-lantern", tmdb: 981_012,
            imdb: "tt1430016", tvdb: 480_016, title: "Moth & Lantern", year: 2024, runtime: 50,
            certification: "TV-14", country: "gb", language: "en", status: "returning series", network: "Meridian",
            genres: ["fantasy", "adventure"], rating: 8.5, votes: 19_800, commentCount: 331,
            tagline: "Follow the light. Feed the dark.",
            overview: "A lamplighter and a thief share a city where the streetlights are alive, and one of them has started going out.",
            seasons: 2, episodeCount: 10,
            studio: DemoDiscoveryStudio(name: "Meridian Television", country: "gb"),
            translatedTitles: translations("Koi ja lyhty", "Mal och lykta", "Motte und Laterne")
        ),
        DemoDiscoveryTitle(
            kind: .movie, trakt: 880_017, slug: "a-field-of-static", tmdb: 981_013,
            imdb: "tt1430017", tvdb: 480_017, title: "A Field of Static", year: 2022, runtime: 111,
            certification: "PG-13", country: "ca", language: "en", status: "released",
            genres: ["science-fiction", "drama"], rating: 7.5, votes: 7_660, commentCount: 118,
            tagline: "Some frequencies remember you.",
            overview: "A widowed sound engineer records a field at night and hears her husband's voice in the interference, warning her about the morning.",
            inSeerr: false,
            studio: DemoDiscoveryStudio(name: "Prairie Static", country: "ca"),
            translatedTitles: translations("Staattinen kenttä", "Ett fält av statik", "Ein Feld aus Rauschen")
        ),
        DemoDiscoveryTitle(
            kind: .movie, trakt: 880_018, slug: "the-understudy", tmdb: 981_014,
            imdb: "tt1430018", tvdb: 480_018, title: "The Understudy", year: 2023, runtime: 97,
            certification: "PG-13", country: "us", language: "en", status: "released",
            genres: ["comedy", "drama"], rating: 7.3, votes: 5_980, commentCount: 102,
            tagline: "The show must go on. Someone else's show.",
            overview: "A lifelong understudy finally gets the lead the night the star returns, and decides the curtain is not coming up for either of them.",
            inSeerr: false,
            studio: DemoDiscoveryStudio(name: "Second Call Productions", country: "us"),
            translatedTitles: translations("Varajäsen", "Understudien", "Die Zweitbesetzung")
        ),
        DemoDiscoveryTitle(
            kind: .movie, trakt: 880_019, slug: "signal-fires", tmdb: 981_015,
            imdb: "tt1430019", tvdb: 480_019, title: "Signal Fires", year: 2024, runtime: 128,
            certification: "R", country: "fi", language: "fi", status: "released",
            genres: ["war", "drama"], rating: 8.2, votes: 4_720, commentCount: 88,
            tagline: "The line is only as strong as the person holding it.",
            overview: "Two Finnish signallers keep a radio relay alive through a frozen winter, trading messages from strangers who may already be gone.",
            inSeerr: false,
            studio: DemoDiscoveryStudio(name: "Pohjola Films", country: "fi"),
            translatedTitles: translations("Merkkitulet", "Signalbål", "Signalfeuer")
        ),
        DemoDiscoveryTitle(
            kind: .movie, trakt: 880_020, slug: "copper-sky", tmdb: 981_016,
            imdb: "tt1430020", tvdb: 480_020, title: "Copper Sky", year: 2019, runtime: 121,
            certification: "PG-13", country: "us", language: "en", status: "released",
            genres: ["western", "adventure"], rating: 7.0, votes: 10_300, commentCount: 141,
            tagline: "A map, a mule and a very bad idea.",
            overview: "A retired marshal and a teenage prospector cross the territory with a claim that three railroads would kill for.",
            inSeerr: true,
            studio: DemoDiscoveryStudio(name: "Copperline", country: "us"),
            translatedTitles: translations("Kuparinen taivas", "Kopparhimlen", "Kupferhimmel")
        ),
        DemoDiscoveryTitle(
            kind: .show, trakt: 880_021, slug: "atlas-of-small-things", tmdb: 981_017,
            imdb: "tt1430021", tvdb: 480_021, title: "Atlas of Small Things", year: 2021, runtime: 44,
            certification: "TV-PG", country: "us", language: "en", status: "ended", network: "Lumen",
            genres: ["documentary", "history"], rating: 8.8, votes: 3_950, commentCount: 64,
            tagline: "The world is made of what we almost lost.",
            overview: "Each episode follows one object through a museum's back rooms: a button, a ticket, a kitchen table, and the century it quietly survived.",
            seasons: 1, episodeCount: 6, inSeerr: false,
            studio: DemoDiscoveryStudio(name: "Lumen Documentaries", country: "us"),
            translatedTitles: translations("Pienten asioiden atlas", "Atlas över små saker", "Atlas der kleinen Dinge")
        ),
        DemoDiscoveryTitle(
            kind: .show, trakt: 880_022, slug: "neon-pilgrims", tmdb: 981_018,
            imdb: "tt1430022", tvdb: 480_022, title: "Neon Pilgrims", year: 2023, runtime: 46,
            certification: "TV-MA", country: "us", language: "en", status: "returning series", network: "Northlight",
            genres: ["science-fiction", "action"], rating: 7.9, votes: 16_400, commentCount: 274,
            tagline: "The city never sleeps. It waits.",
            overview: "Three couriers run contraband memories across a flooded megacity, until one delivery starts remembering them back.",
            seasons: 2, episodeCount: 8, inSeerr: false,
            studio: DemoDiscoveryStudio(name: "Northlight Studios", country: "ca"),
            translatedTitles: translations("Neonpyhiinvaeltajat", "Neonpilgrimerna", "Neonpilger")
        ),
        DemoDiscoveryTitle(
            kind: .show, trakt: 880_023, slug: "the-last-broadcast", tmdb: 981_019,
            imdb: "tt1430023", tvdb: 480_023, title: "The Last Broadcast", year: 2025, runtime: 42,
            certification: "TV-14", country: "us", language: "en", status: "in production", network: "Beacon",
            genres: ["thriller", "mystery"], rating: 7.6, votes: 6_120, commentCount: 93,
            tagline: "Tonight's programme will not be interrupted.",
            overview: "A late-night radio host receives a call from a listener who describes tomorrow's news, then asks him to stop it.",
            seasons: 1, episodeCount: 6, inSeerr: false,
            studio: DemoDiscoveryStudio(name: "Beacon Drama", country: "gb"),
            translatedTitles: translations("Viimeinen lähetys", "Den sista sändningen", "Die letzte Sendung")
        ),
        DemoDiscoveryTitle(
            kind: .show, trakt: 880_024, slug: "stone-and-sky", tmdb: 981_020,
            imdb: "tt1430024", tvdb: 480_024, title: "Stone & Sky", year: 2019, runtime: 54,
            certification: "TV-14", country: "gb", language: "en", status: "ended", network: "Lumen",
            genres: ["history", "drama"], rating: 8.1, votes: 12_800, commentCount: 207,
            tagline: "An empire is built one stone at a time.",
            overview: "A stonemason's family serves three generations of a collapsing dynasty, and each generation is asked to build something that outlives them.",
            seasons: 3, episodeCount: 8, inSeerr: true,
            studio: DemoDiscoveryStudio(name: "Lumen Drama", country: "gb"),
            translatedTitles: translations("Kivi ja taivas", "Sten och himmel", "Stein und Himmel")
        ),
    ]

    static var seerrTitles: [DemoDiscoveryTitle] { titles.filter(\.inSeerr) }

    static func title(trakt: Int) -> DemoDiscoveryTitle? {
        titles.first { $0.trakt == trakt }
    }

    static func title(slug: String) -> DemoDiscoveryTitle? {
        titles.first { $0.slug == slug }
    }

    static func title(pathID: String, kind: DiscoveryKind) -> DemoDiscoveryTitle? {
        let found = Int(pathID).flatMap(title(trakt:)) ?? title(slug: pathID)
        return found?.kind == kind ? found : nil
    }

    static func title(tmdb: Int, kind: DiscoveryKind) -> DemoDiscoveryTitle? {
        titles.first { $0.tmdb == tmdb && $0.kind == kind }
    }

    static func chart(_ chart: DiscoveryChart, kind: DiscoveryKind) -> [DemoDiscoveryTitle] {
        let pool = titles.filter { $0.kind == kind }
        let sorted: [DemoDiscoveryTitle]
        switch chart {
        case .trending:
            sorted = pool.sorted { $0.trendingScore > $1.trendingScore }
        case .popular:
            sorted = pool.sorted { $0.popularScore > $1.popularScore }
        case .anticipated:
            sorted = pool.sorted { $0.anticipatedScore > $1.anticipatedScore }
        case .hot:
            sorted = pool.sorted { $0.hotScore > $1.hotScore }
        case .boxOffice:
            sorted = pool.sorted { $0.revenue > $1.revenue }
        case .streaming:
            sorted = pool.sorted { $0.streamingScore > $1.streamingScore }
        case .watched:
            sorted = pool.sorted { $0.watchedScore > $1.watchedScore }
        case .played:
            sorted = pool.sorted { $0.playedScore > $1.playedScore }
        case .collected:
            sorted = pool.sorted { $0.collectedScore > $1.collectedScore }
        case .favorited:
            sorted = pool.sorted { $0.favoritedScore > $1.favoritedScore }
        }
        return sorted
    }

    static func recommendations(kind: DiscoveryKind, hidden: Set<Int>, seed: UInt64) -> [DemoDiscoveryTitle] {
        titles
            .filter { $0.kind == kind && !hidden.contains($0.trakt) }
            .sorted { lhs, rhs in
                let left = personalScore(lhs, seed: seed)
                let right = personalScore(rhs, seed: seed)
                if left != right { return left > right }
                return lhs.trakt < rhs.trakt
            }
    }

    private static func personalScore(_ title: DemoDiscoveryTitle, seed: UInt64) -> Int {
        let mixed = (UInt64(title.trakt) &* 6_364_136_223_846_793_005 &+ seed) >> 33
        return Int((title.rating * 100).rounded()) + Int(mixed % 260)
    }

    static func related(to title: DemoDiscoveryTitle) -> [DemoDiscoveryTitle] {
        related(kind: title.kind, genres: title.genres, excluding: title.trakt)
    }

    static func related(kind: DiscoveryKind, genres: [String], excluding: Int?) -> [DemoDiscoveryTitle] {
        let wanted = Set(genres)
        var scored: [(title: DemoDiscoveryTitle, overlap: Int)] = []
        for candidate in titles where candidate.kind == kind && candidate.trakt != excluding {
            let overlap = Set(candidate.genres).intersection(wanted).count
            if overlap > 0 { scored.append((candidate, overlap)) }
        }
        scored.sort { lhs, rhs in
            if lhs.overlap != rhs.overlap { return lhs.overlap > rhs.overlap }
            if lhs.title.rating != rhs.title.rating { return lhs.title.rating > rhs.title.rating }
            return lhs.title.trakt < rhs.title.trakt
        }
        return scored.map { $0.title }
    }

    static func cast(for title: DemoDiscoveryTitle) -> [(person: DemoDiscoveryPerson, character: String)] {
        let start = title.trakt % people.count
        return (0..<10).map { slot in
            let person = people[(start + slot * 3) % people.count]
            let character = characters[(title.trakt + slot * 5) % characters.count]
            return (person, character)
        }
    }

    static func credits(for person: DemoDiscoveryPerson, kind: DiscoveryKind) -> [DemoDiscoveryTitle] {
        titles
            .filter { $0.kind == kind && cast(for: $0).contains { $0.person.id == person.id } }
            .sorted { lhs, rhs in
                if lhs.year != rhs.year { return lhs.year > rhs.year }
                return lhs.trakt < rhs.trakt
            }
    }

    static func person(id: Int) -> DemoDiscoveryPerson? {
        people.first { $0.id == id }
    }

    static func genres(_ kind: DiscoveryKind) -> [DemoJSON] {
        let present = Set(titles.filter { $0.kind == kind }.flatMap(\.genres))
        return present
            .map { ["name": genreName($0), "slug": $0] as DemoJSON }
            .sorted { ($0.string("name") ?? "") < ($1.string("name") ?? "") }
    }

    static func languages(_ kind: DiscoveryKind) -> [DemoJSON] {
        let present = Set(titles.filter { $0.kind == kind }.map(\.language))
        return present
            .map { ["name": languageName($0), "code": $0] as DemoJSON }
            .sorted { ($0.string("name") ?? "") < ($1.string("name") ?? "") }
    }

    static func countries(_ kind: DiscoveryKind) -> [DemoJSON] {
        let present = Set(titles.filter { $0.kind == kind }.map(\.country))
        return present
            .map { ["name": countryName($0), "code": $0] as DemoJSON }
            .sorted { ($0.string("name") ?? "") < ($1.string("name") ?? "") }
    }

    static func networks() -> [DemoJSON] {
        let present = Set(titles.compactMap(\.network))
        return present
            .map { ["name": $0, "ids": ["slug": $0.lowercased()] as DemoJSON] as DemoJSON }
            .sorted { ($0.string("name") ?? "") < ($1.string("name") ?? "") }
    }

    static func genreName(_ slug: String) -> String {
        switch slug {
        case "science-fiction": return "Science Fiction"
        default: return slug.split(separator: "-").map(\.capitalized).joined(separator: " ")
        }
    }

    static func languageName(_ code: String) -> String {
        switch code {
        case "en": return "English"
        case "fr": return "French"
        case "ja": return "Japanese"
        case "no": return "Norwegian"
        case "es": return "Spanish"
        case "sv": return "Swedish"
        case "fi": return "Finnish"
        case "da": return "Danish"
        default: return code.uppercased()
        }
    }

    static func countryName(_ code: String) -> String {
        switch code {
        case "us": return "United States"
        case "gb": return "United Kingdom"
        case "fr": return "France"
        case "jp": return "Japan"
        case "no": return "Norway"
        case "es": return "Spain"
        case "se": return "Sweden"
        case "fi": return "Finland"
        case "ca": return "Canada"
        case "dk": return "Denmark"
        default: return code.uppercased()
        }
    }
}

/// What narrows a Trakt search, read from the query items the app sends.
struct DemoDiscoverySearchFilters {
    let years: ClosedRange<Int>?
    let genres: Set<String>
    let minimumRating: Int?
    let runtime: ClosedRange<Int>?
    let languages: Set<String>
    let countries: Set<String>
    let networks: Set<String>
    let certifications: Set<String>

    init(_ request: DemoRequest) {
        years = Self.range(request.first("years"))
        genres = Self.list(request.first("genres"))
        minimumRating = request.int("ratings")
        runtime = Self.range(request.first("runtime"))
        languages = Self.list(request.first("languages"))
        countries = Self.list(request.first("countries"))
        networks = Self.list(request.first("networks"))
        certifications = Self.list(request.first("certifications"))
    }

    func matches(_ title: DemoDiscoveryTitle) -> Bool {
        if let years, !years.contains(title.year) { return false }
        if !genres.isEmpty, Set(title.genres).isDisjoint(with: genres) { return false }
        if let minimumRating, title.rating * 10 < Double(minimumRating) { return false }
        if let runtime, !runtime.contains(title.runtime) { return false }
        if !languages.isEmpty, !languages.contains(title.language) { return false }
        if !countries.isEmpty, !countries.contains(title.country) { return false }
        if !networks.isEmpty {
            guard let network = title.network?.lowercased(), networks.contains(network) else { return false }
        }
        if !certifications.isEmpty, !certifications.contains(title.certification.lowercased()) { return false }
        return true
    }

    private static func list(_ text: String?) -> Set<String> {
        guard let text else { return [] }
        return Set(text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty })
    }

    private static func range(_ text: String?) -> ClosedRange<Int>? {
        guard let text, !text.isEmpty else { return nil }
        let halves = text.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        if halves.count == 2, let low = Int(halves[0]), let high = Int(halves[1]), low <= high {
            return low...high
        }
        if let single = Int(text) { return single...single }
        return nil
    }
}

extension DemoLibrary {
    /// One page of a Trakt list, with the page and item counts Trakt reports in its headers.
    static func discoveryPage(_ items: [DemoJSON], request: DemoRequest, defaultLimit: Int = 10) -> DemoResponse {
        let page = max(request.int("page") ?? 1, 1)
        let limit = min(max(request.int("limit") ?? defaultLimit, 1), 100)
        let start = (page - 1) * limit
        let slice = start < items.count ? Array(items[start..<min(start + limit, items.count)]) : []
        var response = DemoResponse.json(slice)
        let pageCount = items.isEmpty ? 0 : Int((Double(items.count) / Double(limit)).rounded(.up))
        response.headers["X-Pagination-Page-Count"] = String(pageCount)
        response.headers["X-Pagination-Item-Count"] = String(items.count)
        return response
    }

    static func discoveryDelta(_ index: Int) -> Int {
        [2, -1, 0, 3, -2, 1, 0, -3, 4, -1][index % 10]
    }

    static func discoveryNotFound() -> DemoResponse {
        .json(["error": "not found"] as DemoJSON, status: 404)
    }

    func discoveryChartResponse(
        _ chart: DiscoveryChart,
        kind: DiscoveryKind,
        baseURL: String,
        request: DemoRequest
    ) -> DemoResponse {
        let entries = DemoDiscoveryCatalogue.chart(chart, kind: kind).enumerated().map { index, title in
            title.chartEntry(chart, baseURL: baseURL, rank: index + 1, delta: Self.discoveryDelta(index))
        }
        return Self.discoveryPage(entries, request: request)
    }

    func discoveryRecommendationResponse(kind: DiscoveryKind, baseURL: String, request: DemoRequest) -> DemoResponse {
        let limit = min(max(request.int("limit") ?? 24, 1), 100)
        let titles = DemoDiscoveryCatalogue
            .recommendations(kind: kind, hidden: traktNotInterested, seed: discoverySeed)
            .prefix(limit)
        return .json(titles.map { $0.itemJSON(baseURL: baseURL) })
    }

    func discoveryRelatedResponse(kind: DiscoveryKind, id: String, baseURL: String, request: DemoRequest) -> DemoResponse {
        let limit = min(max(request.int("limit") ?? 24, 1), 100)
        let titles: [DemoDiscoveryTitle]
        if let title = DemoDiscoveryCatalogue.title(pathID: id, kind: kind) {
            titles = DemoDiscoveryCatalogue.related(to: title)
        } else if let item = items[id] {
            let genres = item.genres.map(Self.discoveryGenreSlug)
            titles = DemoDiscoveryCatalogue.related(kind: kind, genres: genres, excluding: nil)
        } else {
            return Self.discoveryNotFound()
        }
        return .json(titles.prefix(limit).map { $0.itemJSON(baseURL: baseURL) })
    }

    static func discoveryGenreSlug(_ name: String) -> String {
        let lowered = name.lowercased()
        if lowered == "sci-fi" || lowered == "science fiction" { return "science-fiction" }
        return lowered.replacingOccurrences(of: " ", with: "-")
    }

    func discoveryTitleResponse(kind: DiscoveryKind, id: String, baseURL: String) -> DemoResponse {
        guard let title = DemoDiscoveryCatalogue.title(pathID: id, kind: kind) else { return Self.discoveryNotFound() }
        return .json(title.itemJSON(baseURL: baseURL))
    }

    func discoveryPeopleResponse(kind: DiscoveryKind, id: String, baseURL: String) -> DemoResponse {
        guard let title = DemoDiscoveryCatalogue.title(pathID: id, kind: kind) else { return Self.discoveryNotFound() }
        let cast = DemoDiscoveryCatalogue.cast(for: title).map { member in
            ["character": member.character, "person": member.person.json(baseURL: baseURL)] as DemoJSON
        }
        return .json(["cast": cast] as DemoJSON)
    }

    func discoveryVideosResponse(kind: DiscoveryKind, id: String) -> DemoResponse {
        guard let title = DemoDiscoveryCatalogue.title(pathID: id, kind: kind) else { return Self.discoveryNotFound() }
        return .json([
            [
                "id": "demo-trailer-\(title.trakt)", "title": "Official Trailer", "url": "https://www.youtube.com/watch?v=aqz-KE-bpKQ",
                "site": "youtube", "type": "trailer", "official": true, "language": "en", "country": "us",
            ] as DemoJSON,
        ])
    }

    func discoveryTranslationsResponse(kind: DiscoveryKind, id: String, language: String) -> DemoResponse {
        guard let title = DemoDiscoveryCatalogue.title(pathID: id, kind: kind) else { return Self.discoveryNotFound() }
        let wanted = language.lowercased()
        if wanted == "all" {
            return .json(title.translatedTitles.sorted { $0.key < $1.key }.map { key, value in
                ["language": key, "title": value] as DemoJSON
            })
        }
        guard let translated = title.translatedTitles[wanted] else { return .json([] as [Any]) }
        return .json([["language": wanted, "title": translated] as DemoJSON])
    }

    func discoveryStudiosResponse(kind: DiscoveryKind, id: String) -> DemoResponse {
        guard let title = DemoDiscoveryCatalogue.title(pathID: id, kind: kind) else { return Self.discoveryNotFound() }
        return .json([["name": title.studio.name, "country": title.studio.country] as DemoJSON])
    }

    func discoveryAliasesResponse(kind: DiscoveryKind, id: String) -> DemoResponse {
        guard let title = DemoDiscoveryCatalogue.title(pathID: id, kind: kind) else { return Self.discoveryNotFound() }
        guard let german = title.translatedTitles["de"] else { return .json([] as [Any]) }
        return .json([["title": german, "country": "de", "language": "de"] as DemoJSON])
    }

    func discoveryRatingsResponse(kind: DiscoveryKind, id: String) -> DemoResponse {
        guard let title = DemoDiscoveryCatalogue.title(pathID: id, kind: kind) else { return Self.discoveryNotFound() }
        var ratings: DemoJSON = [
            "trakt": [
                "rating": title.rating, "votes": title.votes,
                "distribution": Self.traktDistribution(audience: title.rating, votes: title.votes, seed: title.trakt % 97),
            ] as DemoJSON,
            "imdb": ["rating": min(10, title.rating + 0.1), "votes": title.votes * 4 + 1_200] as DemoJSON,
            "tmdb": ["rating": max(1, title.rating - 0.2), "votes": title.votes / 3 + 40] as DemoJSON,
        ]
        if kind == .movie {
            ratings["rotten_tomatoes"] = ["rating": min(99, Int((title.rating * 11).rounded())), "state": "fresh"] as DemoJSON
            ratings["metascore"] = ["rating": min(96, Int((title.rating * 10).rounded()))] as DemoJSON
            ratings["letterboxd"] = ["rating": (title.rating / 2 * 10).rounded() / 10] as DemoJSON
        }
        return .json(ratings)
    }

    func discoveryStatsResponse(kind: DiscoveryKind, id: String) -> DemoResponse {
        guard let title = DemoDiscoveryCatalogue.title(pathID: id, kind: kind) else { return Self.discoveryNotFound() }
        return .json([
            "watchers": title.watchers, "plays": title.playCount, "collectors": title.collectorCount,
            "comments": title.commentCount, "lists": title.listCount, "votes": title.votes,
            "favorited": title.favoriteCount,
        ] as DemoJSON)
    }

    func discoverySearchResponse(
        query: String,
        kinds: [DiscoveryKind],
        exact: Bool,
        baseURL: String,
        request: DemoRequest
    ) -> DemoResponse {
        let filters = DemoDiscoverySearchFilters(request)
        let wanted = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return Self.discoveryPage([], request: request) }
        var scored: [(title: DemoDiscoveryTitle, score: Int)] = []
        for title in DemoDiscoveryCatalogue.titles where kinds.isEmpty || kinds.contains(title.kind) {
            guard filters.matches(title), let score = Self.discoveryScore(title, query: wanted, exact: exact) else { continue }
            scored.append((title, score))
        }
        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.title.rating != rhs.title.rating { return lhs.title.rating > rhs.title.rating }
            return lhs.title.trakt < rhs.title.trakt
        }
        return Self.discoveryPage(scored.map { $0.title.searchHit(baseURL: baseURL, score: $0.score) }, request: request)
    }

    private static func discoveryScore(_ title: DemoDiscoveryTitle, query: String, exact: Bool) -> Int? {
        let name = Self.discoveryNormalized(title.title)
        let needle = Self.discoveryNormalized(query)
        let slug = Self.discoveryNormalized(title.slug)
        if name == needle { return 1_000 }
        if slug == needle { return 950 }
        guard !exact else { return nil }
        if name.hasPrefix(needle) { return 750 }
        if slug.hasPrefix(needle) { return 700 }
        if name.contains(needle) { return 500 }
        if slug.contains(needle) { return 450 }
        return nil
    }

    private static func discoveryNormalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func discoveryTMDBResponse(id: Int, kind: DiscoveryKind, baseURL: String) -> DemoResponse? {
        guard let title = DemoDiscoveryCatalogue.title(tmdb: id, kind: kind) else { return nil }
        return .json([title.searchHit(baseURL: baseURL, score: 1_000)])
    }

    func discoveryPersonResponse(id: Int, baseURL: String) -> DemoResponse {
        guard let person = DemoDiscoveryCatalogue.person(id: id) else { return Self.discoveryNotFound() }
        return .json(person.json(baseURL: baseURL))
    }

    func discoveryPersonCreditsResponse(id: Int, kind: DiscoveryKind, baseURL: String, request: DemoRequest) -> DemoResponse {
        guard let person = DemoDiscoveryCatalogue.person(id: id) else { return Self.discoveryNotFound() }
        let limit = min(max(request.int("limit") ?? 30, 1), 100)
        return .json(DemoDiscoveryCatalogue.credits(for: person, kind: kind).prefix(limit).map { $0.itemJSON(baseURL: baseURL) })
    }

    func discoveryGenresResponse(kind: DiscoveryKind) -> DemoResponse {
        .json(DemoDiscoveryCatalogue.genres(kind))
    }

    func discoveryLanguagesResponse(kind: DiscoveryKind) -> DemoResponse {
        .json(DemoDiscoveryCatalogue.languages(kind))
    }

    func discoveryCountriesResponse(kind: DiscoveryKind) -> DemoResponse {
        .json(DemoDiscoveryCatalogue.countries(kind))
    }

    func discoveryNetworksResponse() -> DemoResponse {
        .json(DemoDiscoveryCatalogue.networks())
    }

    func discoveryWatchlistResponse(kind: DiscoveryKind, baseURL: String, request: DemoRequest) -> DemoResponse {
        let ids = traktWatchlist.filter { DemoDiscoveryCatalogue.title(trakt: $0)?.kind == kind }
        let entries = ids.enumerated().compactMap { index, id -> DemoJSON? in
            guard let title = DemoDiscoveryCatalogue.title(trakt: id) else { return nil }
            var entry: DemoJSON = ["rank": index + 1, "id": title.trakt, "type": title.key]
            entry[title.key] = title.itemJSON(baseURL: baseURL)
            return entry
        }
        return Self.discoveryPage(entries, request: request, defaultLimit: 100)
    }

    func discoveryWatchlistChange(_ body: Data, adding: Bool) -> DemoResponse {
        guard let object = (try? JSONSerialization.jsonObject(with: body)) as? DemoJSON else {
            return .json(["error": "bad request"] as DemoJSON, status: 400)
        }
        let movies = Self.discoveryWatchlistIDs(object["movies"])
        let shows = Self.discoveryWatchlistIDs(object["shows"])
        var changedMovies = 0
        var changedShows = 0
        for (kind, ids) in [(DiscoveryKind.movie, movies), (.show, shows)] {
            for id in ids {
                guard let title = DemoDiscoveryCatalogue.title(trakt: id), title.kind == kind else { continue }
                if adding {
                    if !traktWatchlist.contains(id) {
                        traktWatchlist.insert(id, at: 0)
                        if kind == .movie { changedMovies += 1 } else { changedShows += 1 }
                    }
                } else if let index = traktWatchlist.firstIndex(of: id) {
                    traktWatchlist.remove(at: index)
                    if kind == .movie { changedMovies += 1 } else { changedShows += 1 }
                }
            }
        }
        if adding {
            return .json([
                "added": ["movies": changedMovies, "shows": changedShows] as DemoJSON,
                "updated": ["movies": 0, "shows": 0] as DemoJSON,
                "not_found": ["movies": [] as [Any], "shows": [] as [Any]] as DemoJSON,
            ] as DemoJSON, status: 201)
        }
        return .json([
            "deleted": ["movies": changedMovies, "shows": changedShows] as DemoJSON,
            "not_found": ["movies": [] as [Any], "shows": [] as [Any]] as DemoJSON,
        ] as DemoJSON)
    }

    private static func discoveryWatchlistIDs(_ value: Any?) -> [Int] {
        guard let list = value as? [DemoJSON] else { return [] }
        return list.compactMap { ($0["ids"] as? DemoJSON)?.int("trakt") }
    }

    func discoveryNotInterested(kind: DiscoveryKind, id: String) -> DemoResponse {
        guard let title = DemoDiscoveryCatalogue.title(pathID: id, kind: kind) else { return Self.discoveryNotFound() }
        traktNotInterested.insert(title.trakt)
        return .empty(204)
    }
}
