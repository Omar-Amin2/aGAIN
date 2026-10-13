#!/usr/bin/env python3
"""Draws the app icon: a red 25 kg competition plate loaded on a bar, seen
end on (the plate's face, its steel hub, and the bar's sleeve through it), on
the app's graphite.

    python3 tool/art/app_icon.py
    dart run flutter_launcher_icons

writes assets/icon/*.png (needs `rsvg-convert`, from librsvg); the second
command turns them into the Android mipmaps (legacy, adaptive and themed) and
the iOS AppIcon set, as configured under `flutter_launcher_icons` in
pubspec.yaml.

  app_icon.png             1024 px, opaque: iOS and Android's legacy icon
  app_icon_foreground.png  the plate alone, inside the adaptive icon's 66 dp
                           safe circle (of 108 dp), on transparent
  app_icon_monochrome.png  Android 13 themed icon: a white silhouette
  app_icon_ios_dark.png    iOS 18 dark icon: the plate on transparent (the
                           system draws the background); also the source of
                           the tinted icon, desaturated by the tool

and assets/images/app_mark.png (48 px, with 2.0x/ and 3.0x/ variants), the
full icon small enough to bundle for the About dialog.

Colours are the app's own (lib/theme/app_palette.dart): PlateColors.red,
PlateColors.steel and the Competition palette's base.
"""
import os
import shutil
import subprocess
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = os.path.join(ROOT, 'assets', 'icon')
MARK = os.path.join(ROOT, 'assets', 'images')
MARK_SIZE = 48  # logical pixels in the About dialog
SIZE = 1024
C = SIZE / 2

GRAPHITE = '#1E2124'  # AppPalettes.competition.base
RED = '#E0393E'       # PlateColors.red (25 kg)
RED_DARK = '#B02A2F'  # the plate's raised lip and inner ring
STEEL = '#9AA1A8'     # PlateColors.steel
STEEL_DARK = '#737A81'

# Radii as fractions of the plate's outer radius.
RIM_IN = 0.925   # the raised lip
RING_OUT = 0.50  # the raised ring around the hub
RING_IN = 0.44
HUB_OUT = 0.40   # the steel hub
HUB_BEVEL = 0.365
HOLE = 0.205     # the hub's hole, a little wider than the sleeve
SLEEVE = 0.175   # the bar's 50 mm sleeve, end on
SHAFT = 0.07     # the bar's shaft inside the sleeve


def ring(r_out, r_in):
    """An annulus as one even-odd path, so its middle is truly empty."""
    def circle(r, sweep):
        return (f'M {C - r:.2f},{C:.2f} a {r:.2f},{r:.2f} 0 1,{sweep} {2 * r:.2f},0 '
                f'a {r:.2f},{r:.2f} 0 1,{sweep} {-2 * r:.2f},0 Z')
    d = circle(r_out, 0) + (' ' + circle(r_in, 1) if r_in > 0 else '')
    return d


def plate(radius, shadow):
    """The plate's shapes, with its outer edge at [radius] px."""
    r = lambda f: f * radius  # noqa: E731
    parts = []
    if shadow:
        parts.append(
            f'<circle cx="{C}" cy="{C + r(0.035):.2f}" r="{radius:.2f}" fill="#000" '
            'opacity="0.45" filter="url(#soft)"/>')
    parts += [
        f'<path d="{ring(r(1), r(HOLE))}" fill="{RED_DARK}" fill-rule="evenodd"/>',
        f'<path d="{ring(r(RIM_IN), r(RING_OUT))}" fill="url(#face)" fill-rule="evenodd"/>',
        f'<path d="{ring(r(HUB_OUT), r(HOLE))}" fill="url(#hub)" fill-rule="evenodd"/>',
        f'<path d="{ring(r(HUB_BEVEL), r(HOLE + 0.03))}" fill="none" stroke="{STEEL_DARK}" '
        f'stroke-width="{r(0.012):.2f}" opacity="0.7"/>',
        # The dark gap between hub and sleeve, then the sleeve's end.
        f'<path d="{ring(r(HOLE), r(SLEEVE))}" fill="{GRAPHITE}" fill-rule="evenodd"/>',
        f'<path d="{ring(r(SLEEVE), r(SHAFT))}" fill="url(#sleeve)" fill-rule="evenodd"/>',
        f'<circle cx="{C}" cy="{C}" r="{r(SHAFT):.2f}" fill="{STEEL_DARK}"/>',
        # A soft highlight on the upper left of the face, where light falls.
        f'<path d="{arc(r(0.80), 200, 262)}" fill="none" stroke="#FFFFFF" '
        f'stroke-width="{r(0.07):.2f}" stroke-linecap="round" opacity="0.18"/>',
    ]
    return '\n'.join(parts)


def arc(r, start_deg, end_deg):
    import math
    a0, a1 = math.radians(start_deg), math.radians(end_deg)
    x0, y0 = C + r * math.cos(a0), C + r * math.sin(a0)
    x1, y1 = C + r * math.cos(a1), C + r * math.sin(a1)
    return f'M {x0:.2f},{y0:.2f} A {r:.2f},{r:.2f} 0 0,1 {x1:.2f},{y1:.2f}'


DEFS = f'''<defs>
  <radialGradient id="face" cx="0.38" cy="0.32" r="0.75">
    <stop offset="0" stop-color="#EA4B50"/><stop offset="1" stop-color="#D2343A"/>
  </radialGradient>
  <linearGradient id="hub" x1="0" y1="0" x2="1" y2="1">
    <stop offset="0" stop-color="#C3C9CE"/><stop offset="0.55" stop-color="{STEEL}"/>
    <stop offset="1" stop-color="{STEEL_DARK}"/>
  </linearGradient>
  <linearGradient id="sleeve" x1="0" y1="0" x2="1" y2="1">
    <stop offset="0" stop-color="#E1E5E8"/><stop offset="1" stop-color="{STEEL}"/>
  </linearGradient>
  <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">
    <stop offset="0" stop-color="#272A2E"/><stop offset="1" stop-color="{GRAPHITE}"/>
  </linearGradient>
  <filter id="soft" x="-20%" y="-20%" width="140%" height="140%">
    <feGaussianBlur stdDeviation="{SIZE * 0.022:.1f}"/>
  </filter>
</defs>'''


def svg(body, background=None):
    bg = f'<rect width="{SIZE}" height="{SIZE}" fill="{background}"/>' if background else ''
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{SIZE}" height="{SIZE}" '
            f'viewBox="0 0 {SIZE} {SIZE}">{DEFS}{bg}{body}</svg>')


def monochrome(radius):
    """The loaded plate in white: face, hub and sleeve, split by gaps."""
    r = lambda f: f * radius  # noqa: E731
    return '\n'.join([
        f'<path d="{ring(r(1), r(RING_OUT))}" fill="#FFF" fill-rule="evenodd"/>',
        f'<path d="{ring(r(HUB_OUT + 0.02), r(HOLE + 0.01))}" fill="#FFF" fill-rule="evenodd"/>',
        f'<path d="{ring(r(SLEEVE), r(SHAFT))}" fill="#FFF" fill-rule="evenodd"/>',
    ])


# The full icon's plate leaves a graphite margin the iOS mask can round off;
# the adaptive foreground fits the 66 dp safe circle of a 108 dp canvas.
FULL = SIZE * 0.395
SAFE = SIZE * 33 / 108 * 0.96

ICONS = {
    'app_icon.png': svg(plate(FULL, shadow=True), background='url(#bg)'),
    'app_icon_foreground.png': svg(plate(SAFE, shadow=False)),
    'app_icon_monochrome.png': svg(monochrome(SAFE)),
    'app_icon_ios_dark.png': svg(plate(FULL, shadow=False)),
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
