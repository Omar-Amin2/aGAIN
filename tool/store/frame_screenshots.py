#!/usr/bin/env python3
"""Puts the raw screens from tool/store/screenshots_test.dart on the store
images: black like the app, a headline in Big Shoulders with one red word,
and the screen below it, close to the words, its bottom running off the edge.

    flutter test tool/store/screenshots_test.dart
    python3 tool/store/frame_screenshots.py   (needs Pillow)

writes build/store_shots/framed/{iphone,ipad}_N.png at the App Store sizes
(iPhone 6.9"/6.7": 1290 x 2796, iPad 13": 2064 x 2752). Play takes the
iPhone set as its phone screenshots (9:16 or taller is fine up to 2:1).
"""
import os

from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
RAW = os.path.join(ROOT, 'build', 'store_shots')
OUT = os.path.join(RAW, 'framed')
FONTS = os.path.join(ROOT, 'assets', 'fonts')
BLACK = (10, 10, 11)
WHITE = (242, 241, 236)
GREY = (242, 241, 236, 170)
RED = (224, 57, 62)

# Screen, headline (the word in [] is red), line under it.
SHOTS = [
    ('1_workout', 'Log a set in [one] tap', 'The rest timer and lock screen follow along'),
    ('3_trends', 'Watch every lift [go up]', 'Volume, records and strength over time'),
    ('2_home', 'Always know [what\'s next]', 'Your plan picks today\'s workout'),
    ('4_routines', 'Your routines, [your] way', 'Build your own or follow a starter program'),
    ('6_nutrition', 'Calories and protein, [sorted]', 'Daily targets from your measurements'),
]
DEVICES = {
    'iphone': ('phone', (1290, 2796), 0.80, 118, 60),
    'ipad': ('ipad', (2064, 2752), 0.74, 120, 64),
}


def headline(draw, text, font, cx, y):
    parts = text.replace(']', '[').split('[')
    widths = [draw.textlength(p, font=font) for p in parts]
    x = cx - sum(widths) / 2
    for i, (p, w) in enumerate(zip(parts, widths)):
        draw.text((x, y), p, font=font, fill=RED if i % 2 else WHITE)
        x += w


def frame(raw, size, scale, title_px, sub_px, title, sub):
    W, H = size
    canvas = Image.new('RGB', size, BLACK)
    draw = ImageDraw.Draw(canvas, 'RGBA')
    big = ImageFont.truetype(os.path.join(FONTS, 'BigShouldersDisplay-ExtraBold.ttf'), title_px)
    small = ImageFont.truetype(os.path.join(FONTS, 'Barlow-Medium.ttf'), sub_px)
    top = round(H * 0.075)
    headline(draw, title, big, W / 2, top)
    sw = draw.textlength(sub, font=small)
    draw.text(((W - sw) / 2, top + title_px * 1.15), sub, font=small, fill=GREY)

    screen = Image.open(raw).convert('RGB')
    w = round(W * scale)
    h = round(screen.height * w / screen.width)
    screen = screen.resize((w, h), Image.LANCZOS)
    x, y = (W - w) // 2, round(top + title_px * 1.15 + sub_px * 2.4)
    radius = round(w * 0.075)
    mask = Image.new('L', (w, h), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, w - 1, h - 1 + radius), radius, fill=255)
    canvas.paste(screen, (x, y), mask)
    # A thin edge, like the glass panels' border.
    draw.rounded_rectangle((x - 3, y - 3, x + w + 2, y + h + radius), radius + 3, outline=(255, 255, 255, 46), width=3)
    return canvas


def main():
    os.makedirs(OUT, exist_ok=True)
    for name, (prefix, size, scale, tpx, spx) in DEVICES.items():
        for i, (shot, title, sub) in enumerate(SHOTS, 1):
            raw = os.path.join(RAW, f'{prefix}_{shot}.png')
            frame(raw, size, scale, tpx, spx, title, sub).save(os.path.join(OUT, f'{name}_{i}.png'))
    print(f'wrote {OUT}')


if __name__ == '__main__':
    main()
