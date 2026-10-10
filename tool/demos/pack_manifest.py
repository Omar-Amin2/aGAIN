#!/usr/bin/env python3
"""Writes assets/demo_pack/manifest.json for a licensed exercise demo pack.

The app plays a pack's GIF, animated WebP or MP4 for an exercise when the
manifest names a file for its id (DemoPack in lib/services/demo_media.dart;
docs/plan/manual-steps.md, "Adding a licensed demo pack"). Packs name their
files their own way, so this maps them from a CSV:

    exercise,file,thumbnail,kind,aspectRatio,focusX,focusY
    Back Squat,0043-squat.gif,,,,,
    fedb-Barbell_Curl,0031-curl.mp4,0031-curl.png,,1.0,0,-0.2

`exercise` is the app's id (seed-..., fedb-...) or the exercise's name as the
app lists it (any case); every column after `file` is optional. Then:

    python3 tool/demos/pack_manifest.py pack.csv --name "Studio pack" \\
        --credit "Animations (c) Studio, used under licence" --licence-file LICENSE.txt

Without --base-url every file must be in assets/demo_pack/ (bundled with the
app); with it, files that aren't there are downloaded from that https
address the first time they are needed and kept on the phone. It reports
names it can't match, files it can't find, formats an iPhone can't play and
the bundled size. Nothing is downloaded or copied: the pack's files are
the licence holder's to add.
"""
import argparse
import csv
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PACK = os.path.join(ROOT, 'assets', 'demo_pack')
LIBRARY = os.path.join(ROOT, 'assets', 'data', 'exercises.json')
SEEDS = os.path.join(ROOT, 'lib', 'db', 'seed_data.dart')

MEDIA = {'.gif', '.webp', '.apng', '.mp4', '.m4v', '.mov', '.png', '.jpg', '.jpeg'}
# A bundled file this big makes the app noticeably larger.
LARGE = 2 * 1024 * 1024


def normalise(name):
    return re.sub(r'[^a-z0-9]+', ' ', name.lower()).strip()


def exercise_ids():
    """Every exercise id the app ships, and its id by normalised name."""
    with open(LIBRARY, encoding='utf-8') as f:
        data = json.load(f)
    by_name = {normalise(e['name']): e['id'] for e in data['exercises']}
    with open(SEEDS, encoding='utf-8') as f:
        for sid, name in re.findall(r"id: '(seed-[^']+)', name: '([^']+)'", f.read()):
            by_name[normalise(name)] = sid
    return set(by_name.values()), by_name


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    parser.add_argument('csv', help='exercise,file[,thumbnail,kind,aspectRatio,focusX,focusY]')
    parser.add_argument('--base-url', help='https address the files not bundled download from')
    parser.add_argument('--name', help='the pack\'s name (the licence page)')
    parser.add_argument('--credit', help='the line shown under each of its demos')
    parser.add_argument('--licence-file', help='its licence text, for the licence page')
    parser.add_argument('--out', default=os.path.join(PACK, 'manifest.json'),
                        help='where to write it (default: assets/demo_pack/manifest.json)')
    args = parser.parse_args()
    if args.base_url and not args.base_url.startswith('https://'):
        sys.exit('--base-url must be an https address')

    ids, by_name = exercise_ids()
    exercises, problems, bundled = {}, [], set()

    def check(file, line):
        """Whether [file] can be used; says why not."""
        ext = os.path.splitext(file.split('?')[0])[1].lower()
        if ext == '.webm':
            problems.append(f'line {line}: {file}: WebM doesn\'t play on iPhone; use MP4 (H.264)')
            return False
        if ext not in MEDIA:
            problems.append(f'line {line}: {file}: not a demo format ({", ".join(sorted(MEDIA))})')
            return False
        if file.startswith('https://'):
            return True
        if '..' in file.split('/') or file.startswith('/'):
            problems.append(f'line {line}: {file}: must be a file in assets/demo_pack/')
            return False
        if os.path.exists(os.path.join(PACK, file)):
            bundled.add(file)
            return True
        if not args.base_url:
            problems.append(f'line {line}: {file} is not in assets/demo_pack/ and there is no --base-url')
            return False
        return True

    with open(args.csv, newline='', encoding='utf-8') as f:
        for line, row in enumerate(csv.DictReader(f), start=2):
            key = (row.get('exercise') or '').strip()
            file = (row.get('file') or '').strip()
            if not key or not file:
                problems.append(f'line {line}: needs an exercise and a file')
                continue
            eid = key if key in ids else by_name.get(normalise(key))
            if eid is None:
                problems.append(f'line {line}: no exercise called "{key}"')
                continue
            if eid in exercises:
                problems.append(f'line {line}: {key} is listed twice; the first is kept')
                continue
            if not check(file, line):
                continue
            entry = {'file': file}
            if thumb := (row.get('thumbnail') or '').strip():
                if not check(thumb, line):
                    continue
                entry['thumbnail'] = thumb
            if kind := (row.get('kind') or '').strip():
                entry['kind'] = kind
            if ratio := (row.get('aspectRatio') or '').strip():
                entry['aspectRatio'] = float(ratio)
            fx, fy = (row.get('focusX') or '').strip(), (row.get('focusY') or '').strip()
            if fx or fy:
                entry['focus'] = [float(fx or 0), float(fy or 0)]
            exercises[eid] = entry if len(entry) > 1 else file

    licence = None
    if args.licence_file:
        with open(args.licence_file, encoding='utf-8') as f:
            licence = f.read().strip()
    manifest = {
        'format': 1,
        'name': args.name,
        'credit': args.credit,
        'licence': licence,
        'baseUrl': args.base_url,
        'exercises': dict(sorted(exercises.items())),
    }
    with open(args.out, 'w', encoding='utf-8') as f:
        json.dump(manifest, f, indent=2, ensure_ascii=False)
        f.write('\n')

    size = sum(os.path.getsize(os.path.join(PACK, b)) for b in bundled)
    large = [b for b in bundled if os.path.getsize(os.path.join(PACK, b)) > LARGE]
    print(f'{args.out}: {len(exercises)} exercises, '
          f'{len(bundled)} files bundled ({size / 1024 / 1024:.1f} MB)')
    for b in large:
        print(f'large: {b} ({os.path.getsize(os.path.join(PACK, b)) / 1024 / 1024:.1f} MB)')
    for p in problems:
        print(p)
    if problems:
        sys.exit(1)


if __name__ == '__main__':
    main()
