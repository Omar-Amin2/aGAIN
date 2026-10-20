#!/usr/bin/env python3
"""Draws the Browse-by-muscle art: a pictogram lifter, front and back, with
each muscle group as its own shape.

    python3 tool/art/muscle_art.py

writes assets/images/muscles/{body_front,body_back,<group>}.png at 1x, 2x and
3x (needs `rsvg-convert`, from librsvg). Every file is a white mask on
transparent: the app tints the body and the highlighted group with the
palette (`MuscleArt`), so one set of files works on dark and light themes.
"""
import os
import shutil
import subprocess
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = os.path.join(ROOT, 'assets', 'images', 'muscles')
SIZE = 128  # logical pixels; the browse card shows it at 56-64 dp, the Pro screen up to 128


def mirror(shape):
    """The same shape on the other side of the body (x -> 100 - x)."""
    kind, *args = shape
    if kind == 'line':
        x1, y1, x2, y2, w = args
        return ('line', 100 - x1, y1, 100 - x2, y2, w)
    if kind == 'ellipse':
        cx, cy, rx, ry = args
        return ('ellipse', 100 - cx, cy, rx, ry)
    if kind == 'rect':
        x, y, w, h, r = args
        return ('rect', 100 - x - w, y, w, h, r)
    if kind == 'path':
        (points,) = args
        return ('path', [(100 - x, y) for x, y in points])
    raise ValueError(kind)


def both(*shapes):
    return list(shapes) + [mirror(s) for s in shapes]


# Parts shared by both views.
HEAD = [('ellipse', 50, 10.5, 7, 7)]
DELTS = both(('ellipse', 34.6, 27.2, 6.2, 5.8))
UPPER_ARMS = both(('line', 30.2, 34.5, 27.6, 46.5, 7.4))
FOREARMS = both(('line', 26.9, 51.2, 24.6, 62.8, 6.2))
HANDS = both(('ellipse', 23.9, 67.6, 3.2, 3.2))
THIGHS = both(('line', 44.8, 68.6, 43.6, 80.6, 9.6))
CALVES = both(('line', 43.4, 85.6, 42.9, 94.2, 7))
FEET = both(('ellipse', 41.6, 97.4, 4.2, 1.9))

# Front.
PECS = both(('rect', 38.6, 21.4, 10.7, 12.4, 3.6))
ABS = both(
    ('rect', 40.8, 35.4, 8.5, 6.2, 1.8),
    ('rect', 40.8, 43, 8.5, 6.2, 1.8),
    ('rect', 40.8, 50.6, 8.5, 6.2, 1.8),
)
HIPS = [('path', [(40.6, 58.4), (59.4, 58.4), (57.2, 64.6), (42.8, 64.6)])]

# Back.
TRAPS = [('path', [(44.2, 18.6), (55.8, 18.6), (61.2, 23.8), (50, 33.6), (38.8, 23.8)])]
LATS = both(('path', [(38.6, 27.8), (48.4, 37.8), (48.4, 47), (41.2, 44.2), (38.4, 34.4)]))
LOWER_BACK = [('rect', 42.8, 49.6, 14.4, 7, 2.2)]
GLUTES = both(('rect', 40.6, 58.4, 9, 7.2, 3))

LEGS = THIGHS + CALVES
ARMS = UPPER_ARMS + FOREARMS

FRONT = HEAD + DELTS + PECS + ABS + HIPS + ARMS + HANDS + LEGS + FEET
BACK = HEAD + TRAPS + DELTS + LATS + LOWER_BACK + GLUTES + ARMS + HANDS + LEGS + FEET

MASKS = {
    'body_front': FRONT,
    'body_back': BACK,
    'chest': PECS,
    'back': TRAPS + LATS + LOWER_BACK,
    'shoulders': DELTS,
    'arms': ARMS,
    'core': ABS,
    'legs': HIPS + LEGS,
}


def svg(shapes):
    out = []
    for kind, *a in shapes:
        if kind == 'line':
            x1, y1, x2, y2, w = a
            out.append(f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke-width="{w}" '
                       'stroke="#fff" stroke-linecap="round"/>')
        elif kind == 'ellipse':
            cx, cy, rx, ry = a
            out.append(f'<ellipse cx="{cx}" cy="{cy}" rx="{rx}" ry="{ry}" fill="#fff"/>')
        elif kind == 'rect':
            x, y, w, h, r = a
            out.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="#fff"/>')
        elif kind == 'path':
            (pts,) = a
            d = 'M' + ' L'.join(f'{x} {y}' for x, y in pts) + ' Z'
            # A round join softens the corners, like the other shapes.
            out.append(f'<path d="{d}" fill="#fff" stroke="#fff" stroke-width="1.6" '
                       'stroke-linejoin="round"/>')
    return ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
            + ''.join(out) + '</svg>')


def main():
    if shutil.which('rsvg-convert') is None:
        raise SystemExit('rsvg-convert not found (brew install librsvg)')
    with tempfile.TemporaryDirectory() as tmp:
        for name, shapes in MASKS.items():
            src = os.path.join(tmp, f'{name}.svg')
            with open(src, 'w') as f:
                f.write(svg(shapes))
            for scale, folder in [(1, ''), (2, '2.0x'), (3, '3.0x')]:
                d = os.path.join(OUT, folder)
                os.makedirs(d, exist_ok=True)
                px = SIZE * scale
                subprocess.run(['rsvg-convert', '-w', str(px), '-h', str(px), '-o',
                                os.path.join(d, f'{name}.png'), src], check=True)
    print(f'wrote {len(MASKS) * 3} files to {os.path.relpath(OUT, ROOT)}')


if __name__ == '__main__':
    main()
