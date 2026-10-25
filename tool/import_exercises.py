"""Converts free-exercise-db (public domain, github.com/yuhonas/free-exercise-db)
into the compact asset the app seeds its library from.

Usage: python3 tool/import_exercises.py tool/data/fedb.json
Writes assets/data/exercises.json. Re-run to refresh the library, then raise
`LibrarySeed.assetVersion` (lib/db/library_seed.dart) so existing installs
pick up the new rows and metadata. Every id and every field from before
stays as it was: test/db/library_seed_test.dart checks the asset without
the v6 keys against the previous one's SHA-256.

After the dataset's rows come the app's own (tool/data/again_exercises.json,
ids `again-`): lifts the dataset only has with a barbell, done with
dumbbells (owner, 25 Oct), written in the asset's row format.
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
# dataset's instructions, demo frames, level, mechanic and category, and
# (schema v6) its tracking, bodyweight factor, load count and muscles.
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

# How a set of each exercise is logged (`ExerciseTracking`, the CHECK on
# exercises.tracking; docs/plan/design/logging.md §2.5 and §14).
TRACKINGS = {'weightReps', 'bodyweight', 'assisted', 'duration', 'cardio'}
# Holds, logged as a time. logging.md §2.5's list, less Isometric Wipers
# (its instructions count repetitions) and with Side Bridge (a side plank).
DURATION_NAMES = {
    'Plank', 'Side Bridge', 'Isometric Chest Squeezes', 'One Handed Hang',
    'Isometric Neck Exercise - Front And Back', 'Isometric Neck Exercise - Sides',
}
ASSISTED_NAMES = {'Band Assisted Pull-Up'}
# Filed as stretches but done for reps: the Superman's instructions count
# repetitions, and the starter program B3 (lib/data/starter_programs.dart,
# roadmap §4.6) prescribes it 2 × 8–15, so it is bodyweight reps, not a hold.
REPS_STRETCHES = {'Superman'}
# Moves that lift the lifter's own body (logging.md §17.2): a full pull-up,
# chin-up, dip or muscle-up moves all of it, a push-up about 65% (an
# approximation the lifter can change). The dataset writes them "Pull-Up",
# "Pullups", "Pull Ups", "Chin-Up", "Chins" and "Chin" alike.
FULL_BODYWEIGHT = re.compile(r'pull[- ]?ups?\b|\bchin(?:[- ]?ups?|s)?\b|\bdips?\b|muscle.?up', re.I)
PUSH_UP = re.compile(r'push[- ]?ups?\b', re.I)
# Equipment that is the load, not a prop: a "Dip Machine" or the barbell of
# a "Jerk Dip Squat" is logged by weight.
LOADED = {'barbell', 'dumbbell', 'cable', 'machine', 'e-z curl bar'}


def tracking(x):
    """logging.md §2.5's rules, in order. A pull-up, dip or push-up done on
    rings, bars or a ball (equipment `other` or none) is bodyweight too; the
    dataset files many of them there."""
    name, category, equipment = x['name'], x['category'], x.get('equipment')
    if category == 'cardio':
        return 'duration' if name == 'Rope Jumping' else 'cardio'
    if name in REPS_STRETCHES:
        return 'bodyweight'
    if category == 'stretching' or name in DURATION_NAMES:
        return 'duration'
    if name in ASSISTED_NAMES:
        return 'assisted'
    if equipment == 'body only' and category in ('strength', 'plyometrics'):
        return 'bodyweight'
    if (FULL_BODYWEIGHT.search(name) or PUSH_UP.search(name)) and equipment not in LOADED:
        return 'bodyweight'
    return 'weightReps'


def bw_factor(x, kind):
    """The share of body weight a rep moves, for volume (logging.md §17.2).
    It only means something for bodyweight and assisted tracking, so every
    other exercise gets 0 whatever its name."""
    if kind not in ('bodyweight', 'assisted'):
        return 0
    if FULL_BODYWEIGHT.search(x['name']):
        return 1.0
    if PUSH_UP.search(x['name']):
        return 0.65
    return 0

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
    kind = tracking(x)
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
        # Schema v6 (logging.md §2.5, §17).
        'tracking': kind,
        'bwFactor': bw_factor(x, kind),
        # Weight per dumbbell counted twice is the lifter's toggle; the
        # library starts every exercise at 1, so no total changes (§17.3).
        'loadCount': 1,
        'primary': x['primaryMuscles'] or [],
        # Nine rows repeat a primary muscle here; once is enough, so a
        # per-muscle count doesn't take it twice.
        'secondary': [m for m in x['secondaryMuscles'] or [] if m not in (x['primaryMuscles'] or [])],
    }

# What a seed takes from its dataset row: everything but its own name,
# muscle group, equipment and single-side flag.
SEED_KEYS = ('instructions', 'images', 'level', 'mechanic', 'category',
             'tracking', 'bwFactor', 'loadCount', 'primary', 'secondary')
library = [row('fedb-' + x['id'], x) for x in src if x['id'] not in seed_sources]
seeds = {sid: {k: v for k, v in row(sid, by_id[fid]).items() if k in SEED_KEYS}
         for sid, fid in SEEDS.items()}
extras = json.load(open(pathlib.Path(__file__).resolve().parent / 'data' / 'again_exercises.json'))
clash = sorted({r['id'] for r in extras} & {r['id'] for r in library})
if clash or any(not r['id'].startswith('again-') for r in extras):
    sys.exit(f'the app\'s own exercises need their own again- ids: {clash}')
library += extras
bad = sorted({r['tracking'] for r in [*library, *seeds.values()]} - TRACKINGS)
if bad:
    sys.exit(f'tracking the database would reject: {bad}')
out = pathlib.Path(__file__).resolve().parent.parent / 'assets' / 'data' / 'exercises.json'
out.write_text(json.dumps({'source': 'free-exercise-db (The Unlicense)',
                           'seeds': seeds, 'exercises': library},
                          ensure_ascii=False, separators=(',', ':')))
print(f'{len(library)} exercises + {len(seeds)} seed details -> {out} ({out.stat().st_size // 1024} KB)')
