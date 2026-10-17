"""Merges an Arabic font into the app's fonts, for screenshots only: a phone draws Arabic in its
system font, but flutter_tester has none to fall back to, so Arabic draws as boxes otherwise.

    python3 tool/screenshots/merge_arabic_fonts.py . <out dir> \\
        <flutter>/engine/src/flutter/txt/third_party/fonts/NotoNaskhArabic-Regular.ttf

then pass --dart-define=FONTS_DIR=<out dir> to pro_screen_capture_test.dart. Needs fontTools."""
import sys
from fontTools.ttLib import TTFont
from fontTools.ttLib.scaleUpem import scale_upem
from fontTools.merge import Merger

repo, out, arabic = sys.argv[1], sys.argv[2], sys.argv[3]
names = ['Barlow-Regular', 'Barlow-Medium', 'Barlow-SemiBold', 'Barlow-Bold',
         'BigShouldersDisplay-Bold', 'BigShouldersDisplay-ExtraBold']
for n in names:
    latin = TTFont(f'{repo}/assets/fonts/{n}.ttf')
    upem = latin['head'].unitsPerEm
    ar = TTFont(arabic)
    # Its layout only for Arabic script: its features for other scripts would
    # swap the Latin font's digits and stops for its own.
    for tag in ('GSUB', 'GPOS'):
        if tag in ar:
            table = ar[tag].table
            table.ScriptList.ScriptRecord = [r for r in table.ScriptList.ScriptRecord if r.ScriptTag == 'arab']
            table.ScriptList.ScriptCount = len(table.ScriptList.ScriptRecord)
    # And no glyphs of its own for what the Latin font already draws.
    latin_cmap = latin.getBestCmap()
    for sub in ar['cmap'].tables:
        sub.cmap = {c: g for c, g in sub.cmap.items() if c not in latin_cmap}
    if ar['head'].unitsPerEm != upem:
        scale_upem(ar, upem)
    a = f'{out}/_ar_{upem}.ttf'
    ar.save(a)
    l = f'{out}/_latin_{n}.ttf'
    latin.save(l)
    merged = Merger().merge([l, a])
    merged.save(f'{out}/{n}.ttf')
    print(n, upem, 'ok')
