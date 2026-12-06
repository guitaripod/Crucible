#!/usr/bin/env python3
"""The still plate a framed demo video is laid over: the store panels' backdrop, the caption and the device's shadow.

Usage: plate.py FIRST_FRAME.png OUT.png HEADLINE SUBHEAD

FIRST_FRAME is one frame of `frames video --alpha`: the device in Apple's bezel on a transparent canvas. The caption is
typeset the way marketing/store/compose.py typesets a store panel's, on the same ember gradient, and the device's shadow is
drawn where the video will sit. Prints `x y width height`: where ffmpeg overlays the framed video, scaled to that size.
"""

import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [HERE, os.path.join(HERE, "..", "store")]

import compose
from PIL import Image, ImageDraw, ImageFilter

SIZE = (1800, 3200)
DEVICE_WIDTH = 1130
HEADLINE = (146, 108, 172)
SUBHEAD = (70, 54, 88)
TEXT_MARGIN = 110
HEADLINE_TOP = 200
GAP = 44
DEVICE_GAP = 120
FOOT = 110


def even(value):
    """The nearest even whole number, which is what H.264 needs of every size and what keeps an overlay on whole pixels."""
    return int(round(value / 2)) * 2


def main():
    first, out, headline_text, subhead_text = sys.argv[1:5]
    width, height = SIZE
    frame = Image.open(first).convert("RGBA")
    bounds = frame.getchannel("A").getbbox()
    if bounds is None:
        sys.exit(f"{first}: nothing in the frame, so no device to place")
    left, top, right, bottom = bounds
    text_width = width - 2 * TEXT_MARGIN
    headline = compose.fit(headline_text, "Bold", HEADLINE, text_width, 2)
    subhead = compose.fit(subhead_text, "Medium", SUBHEAD, text_width, 2)
    caption_bottom = HEADLINE_TOP + headline[2] * len(headline[1]) + GAP + subhead[2] * len(subhead[1])
    device_top = caption_bottom + DEVICE_GAP
    scale = min(DEVICE_WIDTH / (right - left), (height - FOOT - device_top) / (bottom - top))
    video = (even(frame.width * scale), even(frame.height * scale))
    scale = video[0] / frame.width
    device = (round((right - left) * scale), round((bottom - top) * scale))
    room = height - FOOT - device_top - device[1]
    x = even((width - device[0]) / 2 - left * scale)
    y = even(device_top + room / 2 - top * scale)

    canvas = compose.background(SIZE)
    draw = ImageDraw.Draw(canvas)
    line = compose.draw_lines(draw, headline[1], headline[0], headline[2], HEADLINE_TOP + room // 4, width, compose.HEADLINE_COLOR)
    compose.draw_lines(draw, subhead[1], subhead[0], subhead[2], line + GAP, width, compose.SUBHEAD_COLOR)
    alpha = frame.resize(video, Image.LANCZOS).getchannel("A")
    shadow = Image.new("RGBA", SIZE, (0, 0, 0, 0))
    shadow.paste((0, 0, 0, 170), (x, y + round(device[0] * 0.016)), alpha)
    canvas.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(round(device[0] * 0.03))))
    canvas.convert("RGB").save(out)
    print(x, y, video[0], video[1])


if __name__ == "__main__":
    main()
