#!/usr/bin/env python3
"""Makes the app icon files from Omar's artwork (14 Oct 2026, "AGAIN Neon
Fitness App Icon"): the AGAIN wordmark, A in white and GAIN in red with an
arrow in the A, on black with red light streaks. The artwork is a mockup (the
icon as a rounded tile with a glowing frame, on a black canvas); iOS and
Android cut their own shape, so the icon is the tile's inside, edge to edge.

    python3 -m venv /tmp/iconenv && /tmp/iconenv/bin/pip install pillow numpy
    /tmp/iconenv/bin/python tool/art/app_icon_neon.py
    dart run flutter_launcher_icons

writes assets/icon/*.png; the second command turns them into the Android
mipmaps (legacy, adaptive and themed) and the iOS AppIcon set, as configured
under `flutter_launcher_icons` in pubspec.yaml.

  app_icon.png             1024 px, opaque: iOS, Android's legacy icon and
                           the Play listing (512 px copy: play_icon_512.png)
  app_icon_background.png  Android adaptive background: the black and the
                           streaks, the wordmark taken out
  app_icon_foreground.png  Android adaptive foreground: the wordmark alone,
                           inside the 66 dp safe circle (of 108 dp), so a
                           round launcher mask never cuts a letter
  app_icon_monochrome.png  Android 13 themed icon: the wordmark in white
  app_icon_ios_dark.png    iOS 18 dark icon: the wordmark on transparent
                           (also the source of the tinted icon)

and assets/images/app_mark.png (48 px, with 2.0x/ and 3.0x/), for About.
"""
import os

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SOURCE = os.path.join(ROOT, 'assets', 'icon', 'source', 'again_neon.png')
OUT = os.path.join(ROOT, 'assets', 'icon')
MARK = os.path.join(ROOT, 'assets', 'images')
SIZE = 1024

# In the 1254 px artwork: the tile's inside, square, clear of its glowing
# frame (the tile spans x 65–1188, y 67–1167), and the wordmark's box.
CROP = (109, 100, 109 + 1035, 100 + 1035)
WORD = (150, 396, 1097, 790)  # the letters span x 162–1084, y 408–777
BLACK = np.array([6.0, 5.0, 5.5])  # the background around the wordmark

# Android: the safe circle is 66 dp of the 108 dp layer.
SAFE_RADIUS = SIZE * 33 / 108


def load():
    return np.asarray(Image.open(SOURCE).convert('RGB')).astype(np.float64)


def wordmark(art):
    """The wordmark on transparent: its colours un-blended from the black."""
    x0, y0, x1, y1 = WORD
    reg = art[y0:y1, x0:x1]
    alpha = np.clip((reg.max(axis=2) - 18) / (235 - 18), 0, 1)
    safe = np.maximum(alpha, 1e-6)[..., None]
    rgb = np.clip((reg - BLACK * (1 - alpha[..., None])) / safe, 0, 255)
    out = np.dstack([rgb, alpha * 255]).astype(np.uint8)
    return Image.fromarray(out, 'RGBA')


def without_wordmark(art):
    """The artwork with the wordmark's box filled from the rows above and
    below it (the background there is a plain, near-black gradient)."""
    out = art.copy()
    x0, y0, x1, y1 = WORD
    top, bottom = art[y0 - 1, x0:x1], art[y1, x0:x1]
    for i, y in enumerate(range(y0, y1)):
        t = (i + 1) / (y1 - y0 + 1)
        out[y, x0:x1] = top * (1 - t) + bottom * t
    return out


def crop(art):
    return Image.fromarray(art.astype(np.uint8), 'RGB').crop(CROP).resize((SIZE, SIZE), Image.LANCZOS)


def placed(mark, scale, centre=None):
    """[mark] on a transparent 1024 canvas at [scale] × its size in the
    artwork's crop, centred on [centre] (the canvas's middle by default)."""
    k = SIZE / (CROP[2] - CROP[0])
    w, h = mark.size
    size = (round(w * k * scale), round(h * k * scale))
    cx, cy = centre or (SIZE / 2, SIZE / 2)
    canvas = Image.new('RGBA', (SIZE, SIZE), (0, 0, 0, 0))
    canvas.alpha_composite(mark.resize(size, Image.LANCZOS), (round(cx - size[0] / 2), round(cy - size[1] / 2)))
    return canvas


def main():
    art = load()
    k = SIZE / (CROP[2] - CROP[0])
    lw, lh = (1084 - 162) * k, (777 - 408) * k  # the letters, in icon pixels
    mark = wordmark(art)
    # Where the wordmark sits in the artwork, in icon pixels: a little above
    # the middle.
    centre = (((WORD[0] + WORD[2]) / 2 - CROP[0]) * k, ((WORD[1] + WORD[3]) / 2 - CROP[1]) * k)

    # The icon: the streaks, and the wordmark at 82% of the width, as in the
    # artwork's tile (the crop inside its frame leaves less room).
    back = crop(without_wordmark(art)).convert('RGBA')
    ios_scale = 0.82 * SIZE / lw
    icon = Image.alpha_composite(back, placed(mark, ios_scale, centre)).convert('RGB')
    icon.save(os.path.join(OUT, 'app_icon.png'))
    icon.resize((512, 512), Image.LANCZOS).save(os.path.join(OUT, 'play_icon_512.png'))
    placed(mark, ios_scale, centre).save(os.path.join(OUT, 'app_icon_ios_dark.png'))

    # Android's adaptive layers are 108 dp, of which a launcher shows the
    # middle 72 dp: the streaks go in that middle, on black, so they reach
    # the mask's edge as they reach the icon's on iOS.
    shown = round(SIZE * 72 / 108)
    layer = Image.new('RGB', (SIZE, SIZE), tuple(int(c) for c in BLACK))
    layer.paste(back.convert('RGB').resize((shown, shown), Image.LANCZOS), ((SIZE - shown) // 2,) * 2)
    layer.save(os.path.join(OUT, 'app_icon_background.png'))
    # The wordmark well inside the safe circle (66 dp): its corners at 85% of
    # the circle's radius, so a round mask never comes near a letter.
    android_scale = 0.85 * SAFE_RADIUS / (((lw / 2) ** 2 + (lh / 2) ** 2) ** 0.5)
    fg = placed(mark, android_scale)
    fg.save(os.path.join(OUT, 'app_icon_foreground.png'))
    mono = np.asarray(fg).copy()
    mono[..., :3] = 255
    Image.fromarray(mono, 'RGBA').save(os.path.join(OUT, 'app_icon_monochrome.png'))

    for folder, px in (('', 48), ('2.0x', 96), ('3.0x', 144)):
        icon.resize((px, px), Image.LANCZOS).save(os.path.join(MARK, folder, 'app_mark.png'))
    print(f'wrote {OUT}: wordmark at {ios_scale:.2f}× on iOS, {android_scale:.2f}× on Android; and app_mark')


if __name__ == '__main__':
    main()
