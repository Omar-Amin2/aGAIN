#!/usr/bin/env python3
"""Draws the app icon: an A whose crossbar is a loaded barbell, a red 25 kg
and a blue 20 kg plate on each side (the outer one shorter, so the bar reads
as a barbell), on the app's graphite with its soft top sheen. Flat, no
shadows: chosen by Omar on 13 Oct 2026 ("4 yes").

    python3 tool/art/app_icon.py
    dart run flutter_launcher_icons

writes assets/icon/*.png (needs `rsvg-convert`, from librsvg); the second
command turns them into the Android mipmaps (legacy, adaptive and themed) and
the iOS AppIcon set, as configured under `flutter_launcher_icons` in
pubspec.yaml.

  app_icon.png             1024 px, opaque: iOS and Android's legacy icon
  app_icon_foreground.png  the mark alone, inside the adaptive icon's 66 dp
                           safe circle (of 108 dp), on transparent
  app_icon_monochrome.png  Android 13 themed icon: a white silhouette
  app_icon_ios_dark.png    iOS 18 dark icon: the mark on transparent (the
                           system draws the background); also the source of
                           the tinted icon, desaturated by the tool

and assets/images/app_mark.png (48 px, with 2.0x/ and 3.0x/ variants), the
full icon small enough to bundle for the About dialog.

Colours are the app's own (lib/theme/app_palette.dart): PlateColors.red,
PlateColors.blue, the Competition palette's base and its text colour.
"""
import math
import os
import shutil
import subprocess
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = os.path.join(ROOT, 'assets', 'icon')
MARK = os.path.join(ROOT, 'assets', 'images')
MARK_SIZE = 48  # logical pixels in the About dialog
SIZE = 1024

GRAPHITE = '#1E2124'  # AppPalettes.competition.base
CHALK = '#F2F1EC'     # the Competition palette's text
RED = '#E0393E'       # PlateColors.red (25 kg)
BLUE = '#2F6FD6'      # PlateColors.blue (20 kg)

# The mark, drawn on a 1024 canvas around (512, 520).
CX, CY = 512, 520
A_PATH = 'M374 784 L482 326 Q512 232 542 326 L650 784'  # legs and a soft peak
A_WIDTH = 90
BAR_Y, BAR_X0, BAR_X1, BAR_WIDTH = 604, 166, 858, 46
INNER = 318  # the red plates start just outside the A's legs
GAP = 8      # between the red and blue plates
PLATES = [   # inner to outer: (width, height, colour); pill-shaped
    (76, 310, RED),
    (50, 230, BLUE),
]


def plates(colour=None):
    """Both sides' plates as rounded rects, mirrored about the centre."""
    parts = []
    left, right = INNER, SIZE - INNER
    for w, h, c in PLATES:
        y = BAR_Y - h / 2
        fill = colour or c
        for x in (left - w, right):
            parts.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{w / 2}" fill="{fill}"/>')
        left -= w + GAP
        right += w + GAP
    return parts


def mark(colour=None):
    """The A and its loaded bar; [colour] paints every part one colour."""
    chalk = colour or CHALK
    return '\n'.join([
        f'<path d="{A_PATH}" fill="none" stroke="{chalk}" stroke-width="{A_WIDTH}" '
        'stroke-linecap="round" stroke-linejoin="round"/>',
        f'<path d="M{BAR_X0} {BAR_Y} L{BAR_X1} {BAR_Y}" stroke="{chalk}" '
        f'stroke-width="{BAR_WIDTH}" stroke-linecap="round"/>',
        *plates(colour),
    ])


def extent():
    """The mark's farthest point from (CX, CY), for fitting the safe circle."""
    far = 0
    for x, y in [(374, 784), (650, 784)]:  # the A's feet, with their round caps
        far = max(far, math.hypot(x - CX, y - CY) + A_WIDTH / 2)
    far = max(far, CY - 232 + A_WIDTH / 2)  # the peak
    for x in (BAR_X0, BAR_X1):  # the bar's round ends
        far = max(far, math.hypot(x - CX, BAR_Y - CY) + BAR_WIDTH / 2)
    left = INNER
    for w, h, _ in PLATES:  # each pill's round ends (the mark is symmetric)
        x = left - w / 2
        for y in (BAR_Y - h / 2 + w / 2, BAR_Y + h / 2 - w / 2):
            far = max(far, math.hypot(x - CX, y - CY) + w / 2)
        left -= w + GAP
    return far


def placed(body, scale):
    """[body] scaled about the mark's centre and centred on the canvas."""
    return (f'<g transform="translate({SIZE / 2} {SIZE / 2}) scale({scale:.4f}) '
            f'translate({-CX} {-CY})">{body}</g>')


DEFS = '''<defs>
  <linearGradient id="sheen" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#FFFFFF" stop-opacity="0.08"/>
    <stop offset="0.5" stop-color="#FFFFFF" stop-opacity="0"/>
  </linearGradient>
</defs>'''


def svg(body, background=False):
    bg = (f'<rect width="{SIZE}" height="{SIZE}" fill="{GRAPHITE}"/>'
          f'<rect width="{SIZE}" height="{SIZE}" fill="url(#sheen)"/>') if background else ''
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{SIZE}" height="{SIZE}" '
            f'viewBox="0 0 {SIZE} {SIZE}">{DEFS}{bg}{body}</svg>')


# The full icon's mark leaves a graphite margin the iOS mask can round off;
# the adaptive foreground fits the 66 dp safe circle of a 108 dp canvas.
FULL = 1.13
SAFE = SIZE * 33 / 108 * 0.97 / extent()

ICONS = {
    'app_icon.png': svg(placed(mark(), FULL), background=True),
    'app_icon_foreground.png': svg(placed(mark(), SAFE)),
    'app_icon_monochrome.png': svg(placed(mark('#FFFFFF'), SAFE)),
    'app_icon_ios_dark.png': svg(placed(mark(), FULL)),
}


def main():
    if shutil.which('rsvg-convert') is None:
        raise SystemExit('rsvg-convert not found (brew install librsvg)')
    os.makedirs(OUT, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        for name, source in ICONS.items():
            path = os.path.join(tmp, name + '.svg')
            with open(path, 'w') as f:
                f.write(source)
            subprocess.run(['rsvg-convert', '-w', str(SIZE), '-h', str(SIZE), path,
                            '-o', os.path.join(OUT, name)], check=True)
            print('wrote', os.path.relpath(os.path.join(OUT, name), ROOT))
        icon = os.path.join(tmp, 'app_icon.png.svg')
        for scale, folder in [(1, ''), (2, '2.0x'), (3, '3.0x')]:
            out = os.path.join(MARK, folder, 'app_mark.png')
            os.makedirs(os.path.dirname(out), exist_ok=True)
            px = str(MARK_SIZE * scale)
            subprocess.run(['rsvg-convert', '-w', px, '-h', px, icon, '-o', out], check=True)
            print('wrote', os.path.relpath(out, ROOT))


if __name__ == '__main__':
    main()
