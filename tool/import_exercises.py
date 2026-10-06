"""Converts free-exercise-db (public domain, github.com/yuhonas/free-exercise-db)
into the compact asset the app seeds its library from.

Usage: python3 tool/import_exercises.py tool/data/fedb.json
Writes assets/data/exercises.json. Re-run to refresh the library, then raise
`LibrarySeed.assetVersion` (lib/db/library_seed.dart) so existing installs
pick up the new rows and metadata.
"""
import json, re, sys, pathlib

MUSCLE = {
    'chest': 'Chest',
    'lats': 'Back', 'middle back': 'Back', 'lower back': 'Back', 'traps': 'Back',
    'quadriceps': 'Legs', 'hamstrings': 'Legs', 'glutes': 'Legs', 'calves': 'Legs',
    'adductors': 'Legs', 'abductors': 'Legs',
    'shoulders': 'Shoulders', 'neck': 'Shoulders',
    'biceps': 'Arms', 'triceps': 'Arms', 'forearms': 'Arms',
    'abdominals': 'Core',
}
EQUIPMENT = {
    'barbell': 'Barbell', 'e-z curl bar': 'EZ bar', 'dumbbell': 'Dumbbell',
    'cable': 'Cable', 'machine': 'Machine', 'body only': 'Bodyweight',
    'kettlebells': 'Kettlebell', 'bands': 'Band', 'medicine ball': 'Medicine ball',
    'exercise ball': 'Exercise ball', 'foam roll': 'Foam roller', 'other': 'Other', None: 'Other',
}
# Our original seeds keep their IDs (routines reference them) and gain the
# dataset's instructions, demo frames, level, mechanic and category.
SEEDS = {
    'seed-bench-press': 'Barbell_Bench_Press_-_Medium_Grip',
    'seed-chest-press-machine': 'Leverage_Chest_Press',
    'seed-lat-pulldown': 'Wide-Grip_Lat_Pulldown',
    'seed-seated-cable-row': 'Seated_Cable_Rows',
    'seed-back-squat': 'Barbell_Squat',
    'seed-leg-press': 'Leg_Press',
    'seed-overhead-press': 'Standing_Military_Press',
    'seed-bicep-curl': 'Dumbbell_Bicep_Curl',
    'seed-tricep-pushdown': 'Triceps_Pushdown',
    'seed-cable-crunch': 'Cable_Crunch',
}
# The dataset's vocabularies, as the exercises table's CHECKs accept them. A
# new value would make every install's library update fail, so it stops the
# import instead.
LEVELS = {'beginner', 'intermediate', 'expert', None}
MECHANICS = {'compound', 'isolation', None}
UNILATERAL = re.compile(r"\b(one|single)[- ](arm|leg|legged|handed)\b|split squat|\blunge|step[- ]?up", re.I)

src = json.load(open(sys.argv[1]))
by_id = {x['id']: x for x in src}
missing = [v for v in SEEDS.values() if v not in by_id]
if missing:
    sys.exit(f'seed mapping not found in dataset: {missing}')
seed_sources = set(SEEDS.values())
unknown = sorted({f"level {x.get('level')!r}" for x in src if x.get('level') not in LEVELS} |
                 {f"mechanic {x.get('mechanic')!r}" for x in src if x.get('mechanic') not in MECHANICS})
if unknown:
    sys.exit(f'values the database would reject: {unknown}')

def row(ex_id, x):
    return {
        'id': ex_id,
        'name': x['name'],
        'muscle': MUSCLE.get((x['primaryMuscles'] or [None])[0], 'Core'),
        'equipment': EQUIPMENT.get(x['equipment'], 'Other'),
        'unilateral': bool(UNILATERAL.search(x['name'])),
        'instructions': [s.strip() for s in x['instructions'] if s.strip()],
        'images': x['images'],
        'level': x.get('level'),
        'mechanic': x.get('mechanic'),
        'category': x.get('category'),
    }

# What a seed takes from its dataset row: everything but its own name,
# muscle group, equipment and single-side flag.
SEED_KEYS = ('instructions', 'images', 'level', 'mechanic', 'category')
library = [row('fedb-' + x['id'], x) for x in src if x['id'] not in seed_sources]
seeds = {sid: {k: v for k, v in row(sid, by_id[fid]).items() if k in SEED_KEYS}
         for sid, fid in SEEDS.items()}
out = pathlib.Path(__file__).resolve().parent.parent / 'assets' / 'data' / 'exercises.json'
out.write_text(json.dumps({'source': 'free-exercise-db (The Unlicense)',
                           'seeds': seeds, 'exercises': library},
                          ensure_ascii=False, separators=(',', ':')))
print(f'{len(library)} exercises + {len(seeds)} seed details -> {out} ({out.stat().st_size // 1024} KB)')
