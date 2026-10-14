#!/usr/bin/env python3
"""Turns the raw screens from tool/store/screenshots_test.dart into the store
screenshots: the icon's red light streaks running across the whole set as one
panorama, a red eyebrow, a two-line headline in Big Shoulders with one red
word, and the screen in a drawn iPhone or iPad running off the bottom edge.
The first frame sells what the others charge for (unlimited routines and
exercises, free); the last lists what stays free.

    flutter test tool/store/screenshots_test.dart
    python3 tool/store/frame_screenshots.py   (needs Pillow and numpy)

writes build/store_shots/framed/{iphone,ipad}_N.png at the App Store sizes
(iPhone 6.9"/6.7": 1290 x 2796, iPad 13": 2064 x 2752). Play takes the
iPhone set as its phone screenshots.
"""
import os
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(ROOT, 'tool', 'art'))
import app_icon_neon as neon  # noqa: E402

RAW = os.path.join(ROOT, 'build', 'store_shots')
OUT = os.path.join(RAW, 'framed')
FONTS = os.path.join(ROOT, 'assets', 'fonts')
ICON = os.path.join(ROOT, 'assets', 'icon', 'app_icon.png')
BLACK = (10, 10, 11)
WHITE = (242, 241, 236)
SOFT = (242, 241, 236, 175)
RED = (224, 57, 62)

# (raw screen, eyebrow, headline lines; [word] is red). None = the closing list.
FRAMES = [
    ('1_workout', 'FREE  ·  NO LIMITS', ['Unlimited routines.', '[Free.] For real.']),
    ('5_library', 'UNLIMITED CUSTOM EXERCISES', ['876 exercises.', 'Add [your own.]']),
    ('3_trends', 'PROGRESS YOU CAN SEE', ['Watch every', 'lift [go up.]']),
    ('7_programs', '10 STARTER PROGRAMS', ['Train with a', '[proven plan.]']),
    ('2_home', 'YOUR PLAN, TODAY', ['Always know', "[what's next.]"]),
    ('6_nutrition', 'NUTRITION TARGETS', ['Calories and', 'protein, [sorted.]']),
    (None, 'NO ADS  ·  NO ACCOUNT NEEDED', ['The essentials,', '[free forever.]']),
]
PILLS = ['Unlimited routines', 'Unlimited exercises', 'No ads', 'No account']
FREE_LIST = [
    'Unlimited routines and folders',
    'Unlimited custom exercises',
    '876-exercise library',
    '10 starter programs',
    'Rest timer on your lock screen',
    'Records, goals and charts',
    'Nutrition targets',
    'Apple Health',
    'English and Arabic',
    'Works offline, no account',
]

# canvas, device width share, headline px, top margin share, bezel share.
DEVICES = {
    'iphone': dict(raw='phone', size=(1290, 2796), dev=0.80, title=150, top=0.065, bezel=0.034, radius=0.15),
    'ipad': dict(raw='ipad', size=(2064, 2752), dev=0.78, title=168, top=0.06, bezel=0.022, radius=0.045),
}


def font(name, px):
    return ImageFont.truetype(os.path.join(FONTS, name), px)


def panorama(size, count):
    """The icon art's streaks (wordmark taken out), mirrored side by side into
    one strip [count] canvases wide, fading to black lower down."""
    W, H = size
    art = neon.crop(neon.without_wordmark(neon.load()))
    h = round(H * 0.62)
    tile = art.resize((h, h), Image.LANCZOS)
    strip = Image.new('RGB', (W * count, H), BLACK)
    x, flip = -round(h * 0.25), False
    while x < W * count:
        strip.paste(tile.transpose(Image.FLIP_LEFT_RIGHT) if flip else tile, (x, -round(h * 0.18)))
        x, flip = x + h, not flip
    # Fade out under the headline so the device sits on black.
    fade = np.linspace(1, 0, H)[:, None] ** 1.6
    fade[: round(H * 0.3)] = 1
    arr = np.asarray(strip).astype(np.float64) * (0.9 * fade[..., None])
    base = np.array(BLACK, dtype=np.float64)
    arr = np.maximum(arr, base)
    return Image.fromarray(arr.astype(np.uint8), 'RGB')


def glow(canvas, box, strength=110):
    """A red glow behind the device."""
    layer = Image.new('RGBA', canvas.size, (0, 0, 0, 0))
    ImageDraw.Draw(layer).ellipse(box, fill=RED + (strength,))
    layer = layer.filter(ImageFilter.GaussianBlur(canvas.width * 0.09))
    canvas.alpha_composite(layer)


def device(screen, width, spec, ipad):
    """[screen] in a drawn device [width] px wide: a dark body with a lit
    edge, the screen inset by the bezel, and (iPhone) the Dynamic Island."""
    bezel = round(width * spec['bezel'])
    sw = width - 2 * bezel
    shot = screen.resize((sw, round(screen.height * sw / screen.width)), Image.LANCZOS)
    height = shot.height + 2 * bezel
    r = round(width * spec['radius'])
    body = Image.new('RGBA', (width, height), (0, 0, 0, 0))
    d = ImageDraw.Draw(body)
    d.rounded_rectangle((0, 0, width - 1, height - 1), r, fill=(28, 28, 31, 255))
    d.rounded_rectangle((3, 3, width - 4, height - 4), r - 3, outline=(120, 120, 128, 255), width=3)
    d.rounded_rectangle((9, 9, width - 10, height - 10), r - 9, fill=(6, 6, 7, 255))
    mask = Image.new('L', shot.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, sw - 1, shot.height - 1), r - bezel, fill=255)
    body.paste(shot, (bezel, bezel), mask)
    if not ipad:
        iw, ih = round(sw * 0.29), round(sw * 0.085)
        top = bezel + round(sw * 0.03)
        d.rounded_rectangle(((width - iw) // 2, top, (width + iw) // 2, top + ih), ih // 2, fill=(0, 0, 0, 255))
    return body


def lines(draw, rows, fnt, cx, y, gap):
    for row in rows:
        parts = row.replace(']', '[').split('[')
        widths = [draw.textlength(p, font=fnt) for p in parts]
        x = cx - sum(widths) / 2
        for i, (p, w) in enumerate(zip(parts, widths)):
            draw.text((x, y), p, font=fnt, fill=RED if i % 2 else WHITE)
            x += w
        y += gap
    return y


def eyebrow(draw, text, cx, y, px):
    f = font('Barlow-SemiBold.ttf', px)
    spaced = ' '.join(text)  # letter-spacing
    w = draw.textlength(spaced, font=f)
    draw.text((cx - w / 2, y), spaced, font=f, fill=RED)


def pills(canvas, labels, cx, y, px):
    draw = ImageDraw.Draw(canvas, 'RGBA')
    f = font('Barlow-SemiBold.ttf', px)
    pad, gap, h = px * 0.8, px * 0.45, px * 2.0
    rows = [labels]
    for row in rows:
        widths = [draw.textlength(t, font=f) + 2 * pad for t in row]
        x = cx - (sum(widths) + gap * (len(row) - 1)) / 2
        for t, w in zip(row, widths):
            draw.rounded_rectangle((x, y, x + w, y + h), h / 2, fill=(14, 14, 15, 235), outline=RED + (255,), width=3)
            draw.text((x + pad, y + (h - px * 1.2) / 2), t, font=f, fill=WHITE)
            x += w + gap
        y += h + gap


def closing(canvas, spec, top_y):
    W, H = canvas.size
    draw = ImageDraw.Draw(canvas, 'RGBA')
    icon = Image.open(ICON).convert('RGBA')
    s = round(W * (0.34 if W < 1500 else 0.22))
    icon = icon.resize((s, s), Image.LANCZOS)
    m = Image.new('L', (s, s), 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, s - 1, s - 1), round(s * 0.225), fill=255)
    glow(canvas, ((W - s * 1.6) / 2, top_y - s * 0.3, (W + s * 1.6) / 2, top_y + s * 1.3), 90)
    canvas.paste(icon, ((W - s) // 2, round(top_y)), m)
    px = round(spec['title'] * 0.42)
    f = font('Barlow-Medium.ttf', px)
    y = top_y + s + px * 2.2
    col = max(draw.textlength(t, font=f) for t in FREE_LIST) + px * 1.8
    x = (W - col) / 2
    for t in FREE_LIST:
        r = px * 0.42
        cy = y + px * 0.62
        draw.ellipse((x, cy - r, x + 2 * r, cy + r), fill=RED + (255,))
        draw.line((x + r * 0.5, cy, x + r * 0.9, cy + r * 0.4, x + r * 1.5, cy - r * 0.45), fill=WHITE, width=max(3, px // 9))
        draw.text((x + px * 1.4, y), t, font=f, fill=WHITE)
        y += px * 1.9


def frame(index, raw, eyebrow_text, rows, spec, strip, ipad):
    W, H = spec['size']
    canvas = strip.crop((index * W, 0, (index + 1) * W, H)).convert('RGBA')
    draw = ImageDraw.Draw(canvas, 'RGBA')
    top = round(H * spec['top'])
    tp = spec['title']
    eyebrow(draw, eyebrow_text, W / 2, top, round(tp * 0.24))
    y = lines(draw, rows, font('BigShouldersDisplay-ExtraBold.ttf', tp), W / 2, top + tp * 0.5, tp * 1.02)
    y += tp * 0.45
    if index == 0:
        px = round(tp * (0.22 if ipad else 0.2))
        pills(canvas, PILLS, W / 2, y - tp * 0.1, px)
        y += px * 2.6
    if raw is None:
        closing(canvas, spec, y + tp * 0.2)
        return canvas.convert('RGB')
    screen = Image.open(raw).convert('RGB')
    width = round(W * spec['dev'])
    body = device(screen, width, spec, ipad)
    x = (W - width) // 2
    glow(canvas, (x + width * 0.1, y + width * 0.15, x + width * 0.9, y + width * 1.1))
    canvas.alpha_composite(body, (x, round(y)))
    return canvas.convert('RGB')


def main():
    os.makedirs(OUT, exist_ok=True)
    for name, spec in DEVICES.items():
        strip = panorama(spec['size'], len(FRAMES))
        for i, (shot, brow, rows) in enumerate(FRAMES):
            raw = None if shot is None else os.path.join(RAW, f"{spec['raw']}_{shot}.png")
            frame(i, raw, brow, rows, spec, strip, name == 'ipad').save(os.path.join(OUT, f'{name}_{i + 1}.png'))
    print(f'wrote {OUT}')


if __name__ == '__main__':
    main()
