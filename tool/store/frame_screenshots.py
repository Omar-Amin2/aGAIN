#!/usr/bin/env python3
"""Turns the raw screens from tool/store/screenshots_test.dart into the store
screenshots: the icon's red light streaks running across the whole set as one
panorama, a two-line headline in Big Shoulders with one red word and one
quiet line under it, and the screen in a drawn iPhone or iPad running off
the bottom edge. The first three (all App Store search shows) carry the
reasons to choose aGAIN; the last lists what stays free.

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

# (raw screen, headline lines with the [word] in red, the quiet line under
# it). App Store search shows the first three side by side, so they carry the
# reasons to choose aGAIN, one message each: free and unlimited, your own
# exercises, progress. None = the closing list.
FRAMES = [
    ('1_workout', ['Unlimited routines.', '[Free.]'], 'No ads. No account. No limits.'),
    ('5_library', ['876 exercises.', 'Add your own, [free.]'], 'Custom exercises, as many as you want'),
    ('3_trends', ['Watch every lift', '[go up.]'], 'Records, volume and strength over time'),
    ('7_programs', ['Train with a', '[proven plan.]'], '10 starter programs, or build your own'),
    ('2_home', ['Always know', "[what's next.]"], 'Home picks your next workout'),
    ('6_nutrition', ['Calories and', 'protein, [sorted.]'], 'Daily targets from your measurements'),
    (None, ['The essentials,', '[free forever.]'], 'Everything below stays free'),
]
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
    'iphone': dict(raw='phone', size=(1290, 2796), dev=0.88, title=176, top=0.075, bezel=0.03, radius=0.15),
    'ipad': dict(raw='ipad', size=(2064, 2752), dev=0.84, title=184, top=0.07, bezel=0.02, radius=0.045),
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
    # The list's size, smaller if it would run past the bottom.
    room = H - top_y - s - H * 0.05
    px = round(min(spec['title'] * 0.42, room / (2.2 + 1.9 * len(FREE_LIST))))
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


def frame(index, raw, rows, sub, spec, strip, ipad):
    W, H = spec['size']
    canvas = strip.crop((index * W, 0, (index + 1) * W, H)).convert('RGBA')
    draw = ImageDraw.Draw(canvas, 'RGBA')
    top = round(H * spec['top'])
    # The headline's size, smaller when a line would come within 7% of an
    # edge; every frame of a set then uses the smallest, so they match.
    tp = spec['fit']
    y = lines(draw, rows, font('BigShouldersDisplay-ExtraBold.ttf', tp), W / 2, top, tp * 1.02)
    sp = round(tp * 0.3)
    small = font('Barlow-Medium.ttf', sp)
    draw.text(((W - draw.textlength(sub, font=small)) / 2, y + tp * 0.12), sub, font=small, fill=SOFT)
    y += tp * 0.12 + sp * 2.6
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
        probe = ImageDraw.Draw(Image.new('RGB', (1, 1)))
        big = font('BigShouldersDisplay-ExtraBold.ttf', spec['title'])
        widest = max(probe.textlength(r.replace('[', '').replace(']', ''), font=big) for _, rows, _ in FRAMES for r in rows)
        spec['fit'] = min(spec['title'], int(spec['title'] * spec['size'][0] * 0.86 / widest))
        for i, (shot, rows, sub) in enumerate(FRAMES):
            raw = None if shot is None else os.path.join(RAW, f"{spec['raw']}_{shot}.png")
            frame(i, raw, rows, sub, spec, strip, name == 'ipad').save(os.path.join(OUT, f'{name}_{i + 1}.png'))
    print(f'wrote {OUT}')


if __name__ == '__main__':
    main()
