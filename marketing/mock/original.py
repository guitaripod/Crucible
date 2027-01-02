"""One film for the mock server that the system's player cannot open: a Matroska file whose picture is cut to a wide screen, with
DTS, TrueHD and a commentary, and Blu-ray, SRT and ASS subtitles, one of them placed where the disc's black bar was. The running time is
burned into the picture and every subtitle names its second, so a picture of a player shows whether they belong together. Made once, by
ffmpeg and Pillow, into assets/original.mkv (`python3 original.py` makes it now)."""

import os
import struct
import subprocess
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
FILM = os.path.join(HERE, "assets", "original.mkv")
SECONDS = 150
WIDTH, HEIGHT, DISC_HEIGHT = 1920, 800, 1080
SHADES = 16
TITLES = []
TORN = []
TORN_FILE = bytes(range(256)) * 1024
FONTS = ["/usr/share/fonts/TTF/DejaVuSans-Bold.ttf", "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
         "/System/Library/Fonts/Supplemental/Arial Bold.ttf"]

STREAMS = [
    {"streamType": 1, "index": 0, "codec": "h264", "bitDepth": 8, "profile": "high", "frameRate": 23.976, "displayTitle": "1080p (H.264)",
     "selected": True, "default": True},
    {"streamType": 2, "index": 1, "codec": "dca", "language": "English", "languageCode": "eng", "languageTag": "en", "channels": 6,
     "displayTitle": "English (DTS 5.1)", "selected": True, "default": True},
    {"streamType": 2, "index": 2, "codec": "truehd", "language": "Spanish", "languageCode": "spa", "languageTag": "es", "channels": 6,
     "displayTitle": "Spanish (TrueHD 5.1)"},
    {"streamType": 2, "index": 3, "codec": "ac3", "language": "English", "languageCode": "eng", "languageTag": "en", "channels": 2,
     "displayTitle": "English Commentary (AC3 Stereo)", "title": "Commentary"},
    {"streamType": 3, "index": 4, "codec": "pgs", "language": "English", "languageCode": "eng", "languageTag": "en", "displayTitle": "English (PGS)"},
    {"streamType": 3, "index": 5, "codec": "srt", "language": "Finnish", "languageCode": "fin", "languageTag": "fi", "displayTitle": "Finnish (SRT)"},
    {"streamType": 3, "index": 6, "codec": "ass", "language": "Spanish", "languageCode": "spa", "languageTag": "es", "displayTitle": "Spanish (ASS)"},
    {"streamType": 3, "codec": "srt", "format": "srt", "language": "French", "languageCode": "fra", "languageTag": "fr",
     "displayTitle": "French (SRT External)", "key": "/library/streams/{id}"},
]


DISC = {
    1: {"codec": "hevc", "bitDepth": 10, "profile": "main 10", "frameRate": 23.976, "displayTitle": "4K HDR10 (HEVC Main 10)", "DOVIPresent": False,
        "colorPrimaries": "bt2020", "colorTrc": "smpte2084", "colorSpace": "bt2020nc"},
    2: {"codec": "truehd", "channels": 8, "displayTitle": "English (TrueHD 7.1)"},
}


def media_of_a_disc(rating_key, duration_ms):
    """The film described as a 4K disc laid down whole (`MOCK_ORIGINAL_DISC=1`), for a picture of what such a file is in the app. What plays
    is still the small one."""
    made = media(rating_key, duration_ms)
    size = round(duration_ms / 1000 * 61_400_000 / 8)
    made[0].update(bitrate=61400, width=3840, height=2160, aspectRatio=1.78, audioChannels=8, audioCodec="truehd", videoCodec="hevc",
                   videoResolution="4k", videoProfile="main 10")
    part = made[0]["Part"][0]
    part["size"] = size
    for stream in part["Stream"][:2]:
        stream.update(DISC[stream["streamType"]])
    return made


def media(rating_key, duration_ms):
    """The film as the server describes it, in place of the title's own file."""
    number, part_id = int(rating_key), 50000 + int(rating_key)
    streams = []
    for place, stream in enumerate(STREAMS):
        made = {"default": False, **stream, "id": number * 10 + 1 + place}
        if "key" in made:
            made["key"] = made["key"].format(id=made["id"])
        streams.append(made)
    return [{"id": number, "duration": duration_ms, "bitrate": 42000, "width": WIDTH, "height": HEIGHT, "aspectRatio": 2.35, "audioChannels": 6,
             "audioCodec": "dca", "videoCodec": "h264", "videoResolution": "1080", "container": "mkv", "videoFrameRate": "24p", "videoProfile": "high",
             "Part": [{"id": part_id, "key": f"/library/parts/{part_id}/{1700000000 + number}/original.mkv", "duration": duration_ms,
                       "file": f"/media/movies/{number}.mkv", "size": os.path.getsize(FILM) if os.path.exists(FILM) else 0, "container": "mkv",
                       "indexes": "sd", "Stream": streams}]}]


def holds(stream):
    """Whether stream number `stream` is the French subtitle beside a title the film stands in for."""
    return any(int(stream) == int(title) * 10 + len(STREAMS) for title in TITLES)


def is_torn(path):
    """Whether the file at `path` belongs to a title whose file no player can open."""
    return any(f"/parts/{50000 + int(title)}/" in path for title in TORN)


def stand_in(items, titles, torn=""):
    """Puts the film in the place of the own file of each title numbered in `titles` (`1001` or `4013,4014`), until the library is made anew.
    Those in `torn` are described as the same film, and their file holds nothing a player can open."""
    TORN[:] = [title for title in torn.split(",") if title]
    TITLES[:] = [title for title in titles.split(",") if title] + TORN
    if TITLES:
        make()
    for title in TITLES:
        describe = media_of_a_disc if os.environ.get("MOCK_ORIGINAL_DISC") == "1" else media
        items[title]["_media"] = describe(title, items[title]["duration"])


def subtitle():
    """The French subtitle beside the film."""
    return srt(lambda second: f"Seconde {second}")


def clock(seconds, comma=","):
    whole = int(seconds)
    return f"{whole // 3600:02d}:{whole // 60 % 60:02d}:{whole % 60:02d}{comma}{round(seconds % 1 * 1000):03d}"


def srt(words):
    return "\n".join(f"{second // 2 + 1}\n{clock(second)} --> {clock(second + 1.8)}\n{words(second)}\n" for second in range(0, SECONDS, 2))


def ass():
    head = ("[Script Info]\nScriptType: v4.00+\nPlayResX: 1920\nPlayResY: 800\n\n[V4+ Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, "
            "SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, "
            "Shadow, Alignment, MarginL, MarginR, MarginV, Encoding\nStyle: Default,Arial,48,&H00FFFFFF,&H000000FF,&H00000000,&H00000000,0,0,0,0,"
            "100,100,0,0,1,2,0,2,10,10,10,1\n\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n")
    stamp = lambda second: f"0:{int(second) // 60:02d}:{second % 60:05.2f}"
    lines = []
    for second in range(0, SECONDS, 2):
        lines.append(f"Dialogue: 0,{stamp(second)},{stamp(second + 1.8)},Default,,0,0,0,,Segundo {{\\i1}}{second}{{\\i0}}")
        lines.append(f"Dialogue: 0,{stamp(second)},{stamp(second + 1.8)},Default,,0,0,0,,{{\\an8}}{{\\c&H00D7FF&}}Arriba")
    return head + "\n".join(lines) + "\n"


def run_lengths(pixels, width):
    """A picture's lines as PGS packs them: runs of one colour, each line ended by two zeros."""
    out = bytearray()
    for start in range(0, len(pixels), width):
        line, at = pixels[start:start + width], 0
        while at < width:
            colour, end = line[at], at + 1
            while end < width and line[end] == colour and end - at < 16383:
                end += 1
            length = end - at
            if colour and length < 3:
                out += bytes([colour]) * length
            elif colour:
                out += bytes([0, 0x80 | length]) if length < 64 else bytes([0, 0xC0 | length >> 8, length & 0xFF])
                out.append(colour)
            else:
                out += bytes([0, length]) if length < 64 else bytes([0, 0x40 | length >> 8, length & 0xFF])
            at = end
        out += b"\0\0"
    return bytes(out)


def disc_subtitles():
    """Blu-ray subtitles (.sup): the second in white with a black edge, low in the disc's 16:9 picture, where the film's own is already black."""
    from PIL import Image, ImageDraw, ImageFont
    font = next((ImageFont.truetype(path, 54) for path in FONTS if os.path.exists(path)), None) or ImageFont.load_default(54)
    out = bytearray()

    def segment(seconds, kind, body):
        out.extend(b"PG" + struct.pack(">IIBH", round(seconds * 90000), 0, kind, len(body)) + body)

    palette = b"\0\0" + b"".join(bytes([shade, 16 + shade * 219 // (SHADES - 1), 128, 128, 255]) for shade in range(1, SHADES))
    for number, second in enumerate(range(0, SECONDS, 2)):
        words = f"Disc subtitle, second {second}"
        box = ImageDraw.Draw(Image.new("L", (8, 8))).textbbox((0, 0), words, font=font, stroke_width=4)
        width, height = box[2] - box[0] + 8, box[3] - box[1] + 8
        edge, ink = Image.new("L", (width, height)), Image.new("L", (width, height))
        place = (4 - box[0], 4 - box[1])
        ImageDraw.Draw(edge).text(place, words, font=font, fill=255, stroke_width=4, stroke_fill=255)
        ImageDraw.Draw(ink).text(place, words, font=font, fill=255)
        pixels = bytes(0 if outside < 128 else 1 + shade * (SHADES - 2) // 255 for outside, shade in zip(edge.tobytes(), ink.tobytes()))
        x, y = (WIDTH - width) // 2, DISC_HEIGHT - 60 - height
        window = b"\1\0" + struct.pack(">HHHH", x, y, width, height)
        screen = lambda state, objects: struct.pack(">HHBHBBBB", WIDTH, DISC_HEIGHT, 0x10, number * 2 + (not objects), state, 0, 0, len(objects)) + b"".join(objects)
        packed = run_lengths(pixels, width)
        segment(second, 0x16, screen(0x80, [struct.pack(">HBBHH", 0, 0, 0, x, y)]))
        segment(second, 0x17, window)
        segment(second, 0x14, palette)
        segment(second, 0x15, struct.pack(">HBB", 0, 0, 0xC0) + (len(packed) + 4).to_bytes(3, "big") + struct.pack(">HH", width, height) + packed)
        segment(second, 0x80, b"")
        segment(second + 1.8, 0x16, screen(0, []))
        segment(second + 1.8, 0x17, window)
        segment(second + 1.8, 0x80, b"")
    return bytes(out)


def make():
    """Makes the film unless it is there."""
    if os.path.exists(FILM):
        return FILM
    font = next((path for path in FONTS if os.path.exists(path)), None)
    with tempfile.TemporaryDirectory() as folder:
        beside = lambda name: os.path.join(folder, name)
        with open(beside("disc.sup"), "wb") as file:
            file.write(disc_subtitles())
        with open(beside("fin.srt"), "w") as file:
            file.write(srt(lambda second: f"Sekunti <i>{second}</i>"))
        with open(beside("spa.ass"), "w") as file:
            file.write(ass())
        picture = (f"gradients=s={WIDTH}x{HEIGHT}:r=24000/1001:c0=0x0b2e4a:c1=0x7a2f5d:speed=0.01:d={SECONDS},drawtext="
                   + (f"fontfile={font}:" if font else "") + "text='%{pts\\:hms}':fontsize=96:fontcolor=white:x=(w-tw)/2:y=(h-th)/2,format=yuv420p")
        tone = lambda hertz, layout: ["-f", "lavfi", "-i", f"sine=frequency={hertz}:sample_rate=48000:duration={SECONDS},volume=0.2,aformat=channel_layouts={layout}"]
        making = beside("original.mkv")
        subprocess.run(
            ["ffmpeg", "-y", "-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i", picture,
             *tone(220, "5.1(side)"), *tone(440, "5.1(side)"), *tone(880, "stereo"),
             "-i", beside("disc.sup"), "-i", beside("fin.srt"), "-i", beside("spa.ass"),
             *sum((["-map", str(number)] for number in range(7)), []),
             "-c:v", "libx264", "-preset", "veryfast", "-crf", "26", "-profile:v", "high", "-g", "48", "-keyint_min", "48",
             "-c:a:0", "dca", "-b:a:0", "1509k", "-c:a:1", "truehd", "-c:a:2", "ac3", "-strict", "-2",
             "-c:s:0", "copy", "-c:s:1", "srt", "-c:s:2", "ass",
             *sum((["-metadata:s:" + stream, "language=" + code] for stream, code in
                   [("a:0", "eng"), ("a:1", "spa"), ("a:2", "eng"), ("s:0", "eng"), ("s:1", "fin"), ("s:2", "spa")]), []),
             "-metadata:s:a:2", "title=Commentary", making], check=True)
        os.replace(making, FILM) if os.stat(folder).st_dev == os.stat(os.path.dirname(FILM)).st_dev else subprocess.run(["cp", making, FILM], check=True)
    return FILM


if __name__ == "__main__":
    print(make())
