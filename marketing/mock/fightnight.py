"""A fight night for the mock: one event in the Other Videos library and the fight card a Crucible Server would serve for
it, every fighter invented. The app reads the card from here when CRUCIBLE_FIGHT_CARD points at /crucible/card, so a
screenshot or a UI test shows the card with no Crucible Server paired. The fighters' pictures and the arena are in
fightnight/, made once by an image model and kept in the repository since art.py cannot draw them."""
import os

ART = os.path.join(os.path.dirname(os.path.abspath(__file__)), "fightnight")
BACKDROP = os.path.join(ART, "backdrop.jpg")

RATING_KEY = "9100"
EVENT = "Apex 41: Varga vs. Okoro"
SUMMARY = ("Apex Fighting Championship returns to Lisbon with the middleweight title on the line: champion Milan Varga "
           "defends against the unbeaten Tobe Okoro, and a lightweight contender bout sits beside it on a five-fight main card.")

# first, last, nickname, record, rank, country, age, height (in), reach (in), stance, born, fights out of
FIGHTERS = {
    "varga": ("Milan", "Varga", "The Locksmith", "24-3-0", "C", "Hungary", 31, 73, 76, "Orthodox", "Szeged, Hungary", "Budapest, Hungary"),
    "okoro": ("Tobe", "Okoro", "Night Train", "17-0-0", "#1", "Nigeria", 28, 74, 79, "Southpaw", "Enugu, Nigeria", "Manchester, England"),
    "salo": ("Aki", "Salo", "Frostbite", "19-4-0", "#3", "Finland", 30, 70, 71, "Orthodox", "Tampere, Finland", "Helsinki, Finland"),
    "reyes": ("Dario", "Reyes", "El Faro", "21-5-0", "#5", "Mexico", 32, 69, 72, "Switch", "Mazatlán, Mexico", "San Diego, California"),
    "lindqvist": ("Freya", "Lindqvist", None, "12-1-0", "#2", "Sweden", 27, 66, 67, "Orthodox", "Malmö, Sweden", "Stockholm, Sweden"),
    "abara": ("Elin", "Abara", "Kestrel", "14-2-0", "#4", "Ghana", 29, 65, 68, "Southpaw", "Accra, Ghana", "London, England"),
    "marlow": ("Bram", "Marlow", None, "15-6-0", "#9", "Ireland", 33, 72, 74, "Orthodox", "Cork, Ireland", "Dublin, Ireland"),
    "kemp": ("Jonas", "Kemp", "Hammerfall", "13-2-0", "#12", "Germany", 26, 75, 77, "Orthodox", "Leipzig, Germany", "Berlin, Germany"),
    "ibarra": ("Idris", "Ibarra", None, "11-3-0", None, "Spain", 25, 68, 70, "Southpaw", "Bilbao, Spain", "Barcelona, Spain"),
    "voss": ("Emil", "Voss", "Quiet Man", "16-7-1", None, "Denmark", 34, 69, 70, "Orthodox", "Aarhus, Denmark", "Copenhagen, Denmark"),
    "quill": ("Callum", "Quill", None, "9-1-0", None, "Scotland", 24, 71, 73, "Orthodox", "Dundee, Scotland", "Glasgow, Scotland"),
    "brask": ("Dante", "Brask", "Greyhound", "10-2-0", None, "Norway", 27, 70, 72, "Switch", "Bergen, Norway", "Oslo, Norway"),
    "dahl": ("Ana", "Dahl", None, "8-1-0", "#14", "Brazil", 26, 64, 65, "Orthodox", "Recife, Brazil", "São Paulo, Brazil"),
    "ferreira": ("Rosa", "Ferreira", "Tempest", "10-3-0", None, "Portugal", 30, 65, 66, "Orthodox", "Porto, Portugal", "Lisbon, Portugal"),
}

MAIN = [("Middleweight", "Apex Middleweight Title", 5, "varga", "okoro"), ("Lightweight", None, 3, "salo", "reyes"),
        ("Women's Flyweight", None, 3, "lindqvist", "abara"), ("Welterweight", None, 3, "marlow", "kemp")]
PRELIMS = [("Featherweight", None, 3, "ibarra", "voss"), ("Lightweight", None, 3, "quill", "brask"), ("Women's Strawweight", None, 3, "dahl", "ferreira")]


def photo_path(slug):
    return os.path.join(ART, f"{slug}.webp")


def fighter(slug, base):
    first, last, nick, record, rank, country, age, height, reach, stance, born, out_of = FIGHTERS[slug]
    return {
        "name": f"{first} {last}", "firstName": first, "lastName": last, "nickname": nick, "record": record, "rank": rank, "country": country,
        "born": born, "fightingOutOf": out_of, "age": age, "height": height, "reach": reach, "stance": stance,
        "imageUrl": f"{base}/crucible/fighters/{slug}.webp" if os.path.isfile(photo_path(slug)) else None,
    }


def bouts(listing, base):
    return [{"weightClass": weight, "title": title, "rounds": rounds, "red": fighter(red, base), "blue": fighter(blue, base)}
            for weight, title, rounds, red, blue in listing]


def card(base):
    """What `GET /sports/items/{key}/card` answers: the part of the card the file holds, and the card."""
    return {"part": "Main card", "card": {
        "source": "ufc", "event": EVENT, "league": "Apex", "venue": "Arena Atlântico", "city": "Lisbon", "country": "Portugal", "start": "2026-11-21T20:00Z",
        "segments": [
            {"part": "Main card", "start": "2026-11-21T20:00Z", "broadcaster": "Apex Pass", "bouts": bouts(MAIN, base)},
            {"part": "Prelims", "start": "2026-11-21T17:30Z", "broadcaster": "Apex Pass", "bouts": bouts(PRELIMS, base)},
        ]}}
