#!/usr/bin/env python3
"""Draws what newer Plex servers know about a title besides its poster and backdrop: its logo on a transparent ground
(assets/logo_<key>.png) and the colours of its backdrop's corners (title-light.json), for every film and show.

    python3 titleart.py            needs Pillow, the fonts of art.py (MOCK_FONTS names another folder) and assets/
"""
import colorsys
import json
import os

from PIL import Image, ImageDraw

import art
import library

LIGHT = os.path.join(art.HERE, "title-light.json")
WIDTH = 900


def logo(item):
    """The title in its poster's lettering, over two lines where that makes it bigger, cut to its ink."""
    kind = item["_style"][2]
    size, lines = art.split_title(item["title"].upper(), kind, WIDTH * 0.96, 200, WIDTH)
    face = art.font(kind, size)
    tracking = size * art.FONT_FILES[kind][1]
    glow = art.PALETTES[item["_style"][0]]["glow"]
    ink = tuple(int((0.82 + 0.18 * float(v)) * 255) for v in glow) + (255,)
    sheet = Image.new("RGBA", (WIDTH + 100, int(size * 1.3 * len(lines)) + 80), ink[:3] + (0,))
    draw = ImageDraw.Draw(sheet)
    for index, line in enumerate(lines):
        art.draw_tracked(draw, sheet.width / 2, size * (1 + index * 1.08) + 20, line, face, tracking, ink)
    return sheet.crop(sheet.getchannel("A").getbbox())


def light(key):
    """Each corner's average colour, a little richer than it is, as Plex's UltraBlur has it."""
    with Image.open(os.path.join(art.OUT, f"backdrop_{key}.jpg")) as picture:
        small = picture.convert("RGB").resize((2, 2), Image.BOX)
    corners = {}
    for name, spot in (("topLeft", (0, 0)), ("topRight", (1, 0)), ("bottomRight", (1, 1)), ("bottomLeft", (0, 1))):
        hue, lightness, saturation = colorsys.rgb_to_hls(*(v / 255 for v in small.getpixel(spot)))
        rgb = colorsys.hls_to_rgb(hue, min(max(lightness, 0.1), 0.4), min(saturation * 1.25, 1))
        corners[name] = "".join(f"{round(v * 255):02x}" for v in rgb)
    return corners


def main():
    if os.environ.get("MOCK_FONTS"):
        art.FONT_DIRS.insert(0, os.environ["MOCK_FONTS"])
    os.environ["MOCK_PLAIN_ART"] = "1"
    lib = library.Library()
    colours = {}
    for item in lib.movies + lib.shows:
        key = item["ratingKey"]
        colours[key] = light(key)
        if library.has_logo(key):
            logo(item).save(os.path.join(art.OUT, f"logo_{key}.png"), optimize=True)
    with open(LIGHT, "w") as handle:
        json.dump(colours, handle, indent=1, sort_keys=True)
    print(f"{len(colours)} titles")


if __name__ == "__main__":
    main()
