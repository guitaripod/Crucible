#!/usr/bin/env python3
"""The mock library's lighthouse brought to life, for films in which its episode plays: the lamp turns, the sea moves, the
picture leans in and back, and one line of dialogue answers the search "map hidden in a lighthouse".

Usage: lighthouse.py BACKDROP.jpg OUT.mp4

One seamless loop of LOOP seconds. The line is said from SAID, which is where 19:02 of an episode made of these loops falls.
"""

import subprocess
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

WIDTH, HEIGHT, RATE, LOOP = 1920, 1080, 30, 24
LAMP = (499, 196)
HORIZON = 715
SAID = (15.2, 19.4)
LINE = "It was behind the lamp the whole time."
FONT = "/usr/share/fonts/noto/NotoSans-Medium.ttf"


def beam(turn):
    """The light of the turning lamp: one arm to each side, as long and as bright as the angle it is seen at allows."""
    y, x = np.mgrid[0:HEIGHT // 4, 0:WIDTH // 4].astype(np.float32) * 4
    light = np.zeros_like(x)
    for side in (0.0, np.pi):
        reach = np.cos(turn + side)
        along = (x - LAMP[0]) * np.sign(reach)
        across = np.abs(y - LAMP[1] - along * 0.02)
        width = 7 + np.clip(along, 0, None) * 0.045
        inside = np.exp(-(across / width) ** 2) * (along > 0)
        light += inside * np.exp(-np.clip(along, 0, None) / (1500 * abs(reach) + 60)) * abs(reach) ** 0.6
        light += 0.8 * np.exp(-(((x - LAMP[0]) ** 2 + (y - LAMP[1]) ** 2) / (30 + 90 * max(0.0, 1 - abs(reach) * 3)) ** 2))
    return np.asarray(Image.fromarray(light).resize((WIDTH, HEIGHT), Image.BICUBIC))


def without_the_painted_beam(picture):
    """The painting with its still beam taken out: the sky beside it is carried over, row by row."""
    out = picture.copy()
    top, bottom = LAMP[1] - 62, LAMP[1] + 74
    left = LAMP[0] + 46
    share = np.linspace(0, 1, bottom - top)[:, None, None]
    sky = picture[top - 1, left:][None] * (1 - share) + picture[bottom, left:][None] * share
    fade = np.clip((np.arange(WIDTH - left) / 50.0), 0, 1)[None, :, None]
    out[top:bottom, left:] = picture[top:bottom, left:] * (1 - fade) + sky * fade
    return out


def sea(picture, phase):
    """The water under the horizon, each row pushed sideways by waves that come nearer and slower towards the viewer."""
    out = picture.copy()
    columns = np.arange(WIDTH)
    for row in range(HORIZON, HEIGHT):
        depth = (row - HORIZON) / (HEIGHT - HORIZON)
        push = (2 + 16 * depth) * np.sin(phase * 5 + 260 * depth ** 0.55) + 5 * depth * np.sin(phase * 8 - 90 * depth)
        out[row] = picture[row, np.clip(columns + int(round(push)), 0, WIDTH - 1)]
    return out


def said():
    """The line of dialogue as a player's own subtitles look."""
    plate = Image.new("L", (WIDTH, HEIGHT), 0)
    font = ImageFont.truetype(FONT, 56)
    ImageDraw.Draw(plate).text((WIDTH / 2, 948), LINE, font=font, fill=255, anchor="mm")
    shade = plate.filter(ImageFilter.GaussianBlur(5)).point(lambda value: min(255, value * 2))
    return np.asarray(plate, np.float32)[..., None] / 255, np.asarray(shade, np.float32)[..., None] / 255


def main():
    source, out = sys.argv[1:3]
    picture = without_the_painted_beam(np.asarray(Image.open(source).convert("RGB").resize((WIDTH, HEIGHT)), np.float32))
    words, shade = said()
    warm = np.array([255, 226, 160], np.float32)
    encoder = subprocess.Popen(
        ["ffmpeg", "-y", "-v", "error", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{WIDTH}x{HEIGHT}", "-r", str(RATE), "-i", "-",
         "-f", "lavfi", "-i", "anullsrc=r=48000:cl=stereo", "-shortest", "-c:v", "libx264", "-preset", "medium", "-crf", "19",
         "-g", str(RATE * 2), "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "64k", out],
        stdin=subprocess.PIPE)
    for frame in range(RATE * LOOP):
        time = frame / RATE
        phase = 2 * np.pi * time / LOOP
        lit = sea(picture, phase) + warm * (beam(phase * 4) * 0.62)[..., None]
        image = Image.fromarray(np.clip(lit, 0, 255).astype(np.uint8))
        lean = 1.045 - 0.045 * np.cos(phase)
        across, down = WIDTH / lean, HEIGHT / lean
        left, top = (WIDTH - across) * 0.3, (HEIGHT - down) * 0.3
        image = image.transform((WIDTH, HEIGHT), Image.AFFINE, (1 / lean, 0, left, 0, 1 / lean, top), Image.BICUBIC)
        loud = min(1.0, max(0.0, min(time - SAID[0], SAID[1] - time) * 6))
        if loud:
            shown = np.asarray(image, np.float32)
            shown = shown * (1 - shade * 0.75 * loud)
            image = Image.fromarray((shown * (1 - words * loud) + 245 * words * loud).astype(np.uint8))
        encoder.stdin.write(image.tobytes())
    encoder.stdin.close()
    sys.exit(encoder.wait())


if __name__ == "__main__":
    main()
