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
(iPhone 6.9"/6.7": 1290 x 2796, iPad 13": 2064 x 2752) and play_N.png for
Google Play's phone screenshots (9:16, as Play allows no more than 2:1).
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
# The lock-screen card (Live Activity) as iOS drew it: an iPhone 17 Pro
# simulator, Push Day's bench press resting after set 2 (15 Oct). The lock
# screen around it is drawn here, on the icon's art.
CARD = os.path.join(ROOT, 'tool', 'store', 'source', 'live_activity_card.png')
SYSTEM_FONTS = '/System/Library/Fonts'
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
    ('lock', ['Rest timer on your', '[lock screen.]'], 'Complete a set without unlocking'),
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
    # Play: no taller than 2:1, so the iPhone set at 9:16.
    'play': dict(raw='phone', size=(1290, 2293), dev=0.80, title=170, top=0.07, bezel=0.03, radius=0.15),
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


def lock_screen(size, card_at=0.5):
    """An iPhone lock screen at [size]: the icon's streaks as the wallpaper,
    the date and clock, and the real Live Activity card."""
    W, H = size
    # Red light streaks on black, as in the icon: soft diagonal bands with a
    # brighter core, lower right to upper left.
    wall = Image.new('RGB', size, BLACK)
    glow_layer = Image.new('RGB', size, (0, 0, 0))
    g = ImageDraw.Draw(glow_layer)
    for x0, width, bright in ((0.55, 0.20, 150), (0.95, 0.12, 200), (1.35, 0.26, 120), (0.15, 0.08, 90)):
        a, b = W * x0, W * (x0 + width)
        g.polygon([(a, 0), (b, 0), (b - H * 0.55, H), (a - H * 0.55, H)], fill=(bright, 18, 22))
    glow_layer = glow_layer.filter(ImageFilter.GaussianBlur(W * 0.05))
    core = Image.new('RGB', size, (0, 0, 0))
    c = ImageDraw.Draw(core)
    for x0 in (0.62, 1.0):
        a = W * x0
        c.line([(a, 0), (a - H * 0.55, H)], fill=(255, 70, 70), width=round(W * 0.006))
    core = core.filter(ImageFilter.GaussianBlur(W * 0.006))
    arr = np.asarray(wall).astype(np.float64) + np.asarray(glow_layer) * 0.8 + np.asarray(core) * 0.7
    # Darker at the top behind the clock and at the bottom behind the card.
    shade = 0.35 + 0.65 * np.sin(np.linspace(0, np.pi, H)) ** 1.5
    arr = np.clip(arr * shade[:, None, None], 0, 255)
    wall = Image.fromarray(arr.astype(np.uint8), 'RGB').convert('RGBA')
    d = ImageDraw.Draw(wall, 'RGBA')
    date_font = ImageFont.truetype(os.path.join(SYSTEM_FONTS, 'SFNS.ttf'), round(W * 0.042))
    try:
        date_font.set_variation_by_name('Semibold')
    except Exception:
        pass
    clock_font = ImageFont.truetype(os.path.join(SYSTEM_FONTS, 'SFNSRounded.ttf'), round(W * 0.27))
    try:
        clock_font.set_variation_by_name('Semibold')
    except Exception:
        pass
    date = 'Thursday, October 15'
    d.text(((W - d.textlength(date, font=date_font)) / 2, H * 0.075), date, font=date_font, fill=(255, 255, 255, 225))
    clock = '9:41'
    d.text(((W - d.textlength(clock, font=clock_font)) / 2, H * 0.085), clock, font=clock_font, fill=(255, 255, 255, 235))
    card = Image.open(CARD).convert('RGB')
    card = card.crop((4, 4, card.width - 4, card.height - 4))  # clear of the capture's edge
    # The card's glass let the simulator's blue and green wallpaper through;
    # its dark pixels go neutral so it sits on this wallpaper instead.
    px = np.asarray(card).astype(np.float64)
    dark = (px.max(axis=2) < 90)[..., None]
    grey = px.mean(axis=2, keepdims=True).repeat(3, axis=2) * 0.85
    card = Image.fromarray(np.where(dark, grey, px).astype(np.uint8), 'RGB')
    cw = round(W * 0.925)
    card = card.resize((cw, round(card.height * cw / card.width)), Image.LANCZOS)
    m = Image.new('L', card.size, 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, card.width - 1, card.height - 1), round(cw * 0.058), fill=255)
    wall.paste(card, ((W - cw) // 2, round(H * card_at)), m)
    bw = round(W * 0.36)
    d.rounded_rectangle(((W - bw) / 2, H * 0.985, (W + bw) / 2, H * 0.985 + W * 0.012), W * 0.006, fill=(255, 255, 255, 230))
    return wall.convert('RGB')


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
    screen = lock_screen((1290, 2796)) if raw.endswith('_lock.png') else Image.open(raw).convert('RGB')
    width = round(W * spec['dev'])
    body = device(screen, width, spec, ipad)
    x = (W - width) // 2
    glow(canvas, (x + width * 0.1, y + width * 0.15, x + width * 0.9, y + width * 1.1))
    canvas.alpha_composite(body, (x, round(y)))
    return canvas.convert('RGB')


def feature_graphic():
    """Play's 1024 x 500 banner in the same style: the streaks, the wordmark
    and the hook on the left, the lock-screen card's phone on the right."""
    W, H = 1024, 500
    canvas = panorama((W, H * 2), 1).crop((0, 0, W, H)).convert('RGBA')
    mark = neon.wordmark(neon.load())
    mw = 400
    mark = mark.resize((mw, round(mark.height * mw / mark.width)), Image.LANCZOS)
    canvas.alpha_composite(mark, (60, 70))
    d = ImageDraw.Draw(canvas, 'RGBA')
    y = lines_left(d, ['Unlimited routines.', '[Free.]'], font('BigShouldersDisplay-ExtraBold.ttf', 64), 64, 70 + mark.height + 26, 66)
    d.text((64, y + 8), 'No ads. No account. No limits.', font=font('Barlow-Medium.ttf', 26), fill=SOFT)
    spec = DEVICES['iphone']
    body = device(lock_screen((1290, 2796)), 330, spec, False)
    glow(canvas, (560, 40, 1000, 520), 120)
    canvas.alpha_composite(body, (630, 46))
    return canvas.convert('RGB')


def creative(size):
    """The App Store's creative assets (iOS 27): the product page header
    (21:9) and the search results image (3:2). No words (the App Store lays
    the name and icon over the header's lower part, and pricing isn't
    allowed): three phones, the lock screen in front, on the streaks."""
    W, H = size
    canvas = panorama((W, round(H * 1.6)), 1).crop((0, 0, W, H)).convert('RGBA')
    spec = DEVICES['iphone']
    # Shown at phone width, a whole phone is too small to read, so the phones
    # are large and run off the bottom: the top half of each screen shows,
    # inside the middle 21:9 band (what the header keeps of a 16:9 image).
    band = min(H, W * 9 / 21)
    band_top = (H - band) / 2
    front_w = round(W * (0.27 if W / H < 2 else 0.2))
    side_w = round(front_w * 0.88)
    phones = [
        (Image.open(os.path.join(RAW, 'phone_1_workout.png')).convert('RGB'), side_w, -1),
        (Image.open(os.path.join(RAW, 'phone_3_trends.png')).convert('RGB'), side_w, 1),
        (lock_screen((1290, 2796), card_at=0.3), front_w, 0),
    ]
    top = round(band_top + band * 0.05)
    glow(canvas, (W / 2 - front_w * 1.4, top, W / 2 + front_w * 1.4, H), 130)
    for screen, w, side in phones:
        body = device(screen, w, spec, False)
        x = round(W / 2 - w / 2 + side * front_w * 0.98)
        y = top + (round(front_w * 0.12) if side else 0)
        canvas.alpha_composite(body, (x, y))
    # Fade the lower part to black for the name and icon the App Store adds.
    fade = Image.new('L', (W, H), 0)
    fd = ImageDraw.Draw(fade)
    start = round(H * 0.62)
    for yy in range(start, H):
        fd.line([(0, yy), (W, yy)], fill=round(235 * ((yy - start) / (H - start)) ** 1.3))
    shade = Image.new('RGBA', (W, H), BLACK + (0,))
    shade.putalpha(fade)
    canvas.alpha_composite(shade)
    return canvas.convert('RGB')


def lines_left(draw, rows, fnt, x0, y, gap):
    for row in rows:
        x = x0
        for i, part in enumerate(row.replace(']', '[').split('[')):
            draw.text((x, y), part, font=fnt, fill=RED if i % 2 else WHITE)
            x += draw.textlength(part, font=fnt)
        y += gap
    return y


def main():
    os.makedirs(OUT, exist_ok=True)
    for name, spec in DEVICES.items():
        # iPads get no lock-screen card frame (the capture is an iPhone's).
        frames = [f for f in FRAMES if not (name == 'ipad' and f[0] == 'lock')]
        strip = panorama(spec['size'], len(frames))
        probe = ImageDraw.Draw(Image.new('RGB', (1, 1)))
        big = font('BigShouldersDisplay-ExtraBold.ttf', spec['title'])
        widest = max(probe.textlength(r.replace('[', '').replace(']', ''), font=big) for _, rows, _ in frames for r in rows)
        spec['fit'] = min(spec['title'], int(spec['title'] * spec['size'][0] * 0.86 / widest))
        for i, (shot, rows, sub) in enumerate(frames):
            raw = None if shot is None else os.path.join(RAW, f"{spec['raw']}_{shot}.png")
            frame(i, raw, rows, sub, spec, strip, name == 'ipad').save(os.path.join(OUT, f'{name}_{i + 1}.png'))
    feature_graphic().save(os.path.join(OUT, 'feature_graphic.png'))
    creative((3840, 1646)).save(os.path.join(OUT, 'appstore_header_3840x1646.png'))
    creative((3840, 2560)).save(os.path.join(OUT, 'appstore_search_3840x2560.png'))
    creative((5244, 2950)).save(os.path.join(OUT, 'appstore_universal_5244x2950.png'))
    print(f'wrote {OUT}')


if __name__ == '__main__':
    main()
