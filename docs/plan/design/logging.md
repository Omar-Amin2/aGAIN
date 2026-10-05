# Logging flow and table stakes: design for v4

**What this is.** A design only. Nothing in `/Users/omaric/Developer/workout_tracker` or the course folder was changed. I checked every `file:line` below against the code on 6 Oct 2026. The schema is currently **v3** (`DatabaseHelper.schemaVersion = 3`, `lib/db/database_helper.dart:24`).

**Effort scale.** S is up to 1 day, M is 2–4 days, L is 5–10 days. Each estimate includes writing the tests.

**Sources.**
- [syn] synthesis.md
- [uxLog] uxLog.json
- [uxOther] uxOther.json
- [arch] arch.json
- [comp] competitors.json
- [lect] lectures.json
- [web] checked online on 6 Oct 2026; links are in §20
- [weak] means not verified

---

## 1. Ranked plan (impact relative to effort)

| # | Item | Impact | Effort | Needs | Why it ranks here |
|---|---|---|---|---|---|
| 1 | Bug batch B1–B5: text colour, number entry, RPE on the wrong set, double-tap race, Finish dead-end | High | S each, about 2 days total | — | These are correctness and readability defects on the screen people use most. Each fix is small. |
| 2 | Schema v4 foundation: one migration that rebuilds the set and routine-item tables once | Enables the rest | M | — | SQLite can't change a CHECK constraint in place. Rebuilding once avoids three separate rebuilds later. |
| 3 | Previous values on every set, and prefill from last time | Very high | M (data and an inline line), then M (set table) | 2 | This is table stake #1 and it is what keeps progressive overload honest [syn §3.1]. |
| 4 | Library search fixes and synonyms | High | S | — | Search currently fails common queries such as "pull up", "rdl" and "ohp" [uxOther]. The importer's matcher depends on it. |
| 5 | Honest duration and Pause | High | M | 2 | Fixes the 20-hour duration bug [arch]. It is also the pause feature people ask for (Strong, JEFIT and Liftoff lack one). |
| 6 | Set types (warm-up, working, drop, failure) | High | M | 2 | Table stake #2, and a prerequisite for correct PRs, volume and imports. |
| 7 | In-workout PR flag and finish summary screen | High | M | 6 | Hevy users praise its PR banner. We already have the PR logic but only Trends uses it. |
| 8 | CSV export (full format plus a Strong-compatible format) | High (trust) | S | 2 | Users say export must never be paywalled. It is cheap and supports a "your data is yours" message. |
| 9 | Finish flow: update the routine, save as a new routine, or keep it; freeform to routine; Perform again | Medium–High | M | 6 | Fixes Strong's destructive "update template" behaviour [comp]. |
| 10 | Strong and Hevy CSV import | Very high for people switching | L | 4, 6, 2 | History trapped in the old app is the main stated reason people don't switch [syn]. If switching is the immediate goal, do this right after #7. |
| 11 | Local backup and restore file, plus Android Auto Backup rules | High | M | 2 | Today, losing the phone loses everything. |
| 12 | Rename, hide, delete and merge custom exercises | Medium | S (merge is M) | 2 | Table stake #11. Merging is needed to clean up duplicates after an import. |
| 13 | Timed, duration and distance exercises | Medium–High | M | 2 | Table stake #7. Planks and cardio can't be logged today (`actual_reps > 0`). |
| 14 | Supersets and circuits | Medium–High | M/L | 2, 6 | Table stake #3. They also change when rest starts. |
| 15 | Body-measurement history | Medium | M | 2 | Table stake #12. Required for the bodyweight volume rules. |
| 16 | Volume and PR rules for bodyweight exercises (`VolumeRules`) | Medium (beginners) | S once 15 exists | 15 | Bodyweight work currently contributes 0 to volume and never sets a PR [uxOther]. |
| 17 | Weekly hard sets per muscle | Medium–High (intermediates) | M (includes re-running the importer) | 6 | Reportedly Strong's most-requested missing feature [syn §2.7, weak]. |
| 18 | Rep-max table to 20 reps, and an Exercise records screen | Medium | M | 6 | Strong stops at 12 reps. The wishlist asks for 20 [syn]. |

**Cut for the course deadline (about 25 days):** items 1–9 and 12. Items 10, 11 and 13–18 come after.

---

## 2. Foundation: schema v4

### 2.1 Why the migration has to rebuild two tables
- `set_entries.actual_reps CHECK (> 0)` (`database_helper.dart:150`) and `routine_exercises.target_reps CHECK (> 0)` (`:127`) make planks and cardio impossible to store.
- SQLite can't alter a CHECK constraint, so both tables need a rebuild.
- Rebuild **once**, with every column §3–§19 need. The UI features can then ship one at a time.

### 2.2 Constraints the migration must respect
- **Transaction.** sqflite runs `onUpgrade` inside a transaction, so `PRAGMA foreign_keys` can't be switched off. That's safe here: no table references `set_entries` or `routine_exercises`, so `DROP` and `RENAME` don't touch foreign keys.
- **Old SQLite on Android.** `minSdk` is `flutter.minSdkVersion`, which is 21 in Flutter 3.32 (`FlutterExtension.kt:26`). Android 5 ships SQLite 3.8.x. So the migration must not use:
  - `RENAME COLUMN` (needs 3.25),
  - window functions (3.25),
  - `VACUUM INTO` (3.27),
  - JSON1 functions.

  Partial indexes are fine (supported since 3.8.0).
- **NULL passes a CHECK.** A CHECK constraint only fails when its expression is false, and NULL is not false. Multi-column CHECKs must therefore use `COALESCE`.
- **No new upper bounds on copied columns.** An old v1 row that violates a new bound would abort the migration and the app would not open.
- **Coordinate with the per-set rest plan.** If per-set rest ([arch], `set_rest_seconds`) ships in the same release, add that column to `routine_exercises_v4` below. Never ship two different v4 lists.

### 2.3 `migrations[4]`, applied in this order

```sql
-- exercises
ALTER TABLE exercises ADD COLUMN tracking TEXT NOT NULL DEFAULT 'weightReps'
  CHECK (tracking IN ('weightReps','bodyweight','assisted','duration','cardio'));
ALTER TABLE exercises ADD COLUMN bodyweight_factor REAL NOT NULL DEFAULT 0
  CHECK (bodyweight_factor BETWEEN 0 AND 1);
ALTER TABLE exercises ADD COLUMN load_count INTEGER NOT NULL DEFAULT 1 CHECK (load_count IN (1, 2));
ALTER TABLE exercises ADD COLUMN weight_step_kg REAL CHECK (weight_step_kg IS NULL OR weight_step_kg > 0);
ALTER TABLE exercises ADD COLUMN is_custom INTEGER NOT NULL DEFAULT 0 CHECK (is_custom IN (0, 1));
ALTER TABLE exercises ADD COLUMN archived_at INTEGER;
ALTER TABLE exercises ADD COLUMN category TEXT;            -- free-exercise-db category
ALTER TABLE exercises ADD COLUMN primary_muscles TEXT;     -- JSON list, e.g. ["chest"]
ALTER TABLE exercises ADD COLUMN secondary_muscles TEXT;   -- JSON list
UPDATE exercises SET is_custom = 1 WHERE id NOT LIKE 'seed-%' AND id NOT LIKE 'fedb-%';

-- workout_sessions
ALTER TABLE workout_sessions ADD COLUMN name TEXT;
ALTER TABLE workout_sessions ADD COLUMN notes TEXT;
ALTER TABLE workout_sessions ADD COLUMN paused_at INTEGER;
ALTER TABLE workout_sessions ADD COLUMN paused_seconds INTEGER NOT NULL DEFAULT 0 CHECK (paused_seconds >= 0);
ALTER TABLE workout_sessions ADD COLUMN last_active_at INTEGER;
ALTER TABLE workout_sessions ADD COLUMN import_source TEXT
  CHECK (import_source IS NULL OR import_source IN ('strong','hevy','workout_tracker'));
ALTER TABLE workout_sessions ADD COLUMN import_key TEXT;
ALTER TABLE workout_sessions ADD COLUMN import_batch TEXT;
UPDATE workout_sessions SET last_active_at = COALESCE(finished_at, date);
UPDATE workout_sessions SET name =
  (SELECT r.name FROM routines r WHERE r.id = workout_sessions.routine_id)
  WHERE routine_id IS NOT NULL;
CREATE UNIQUE INDEX idx_sessions_import ON workout_sessions(import_source, import_key)
  WHERE import_key IS NOT NULL;
CREATE INDEX idx_sessions_import_batch ON workout_sessions(import_batch)
  WHERE import_batch IS NOT NULL;

-- set_entries rebuild
CREATE TABLE set_entries_v4 (
  id               TEXT PRIMARY KEY,
  session_id       TEXT NOT NULL REFERENCES workout_sessions(id) ON DELETE CASCADE,
  exercise_id      TEXT NOT NULL REFERENCES exercises(id) ON DELETE RESTRICT,
  set_number       INTEGER NOT NULL CHECK (set_number > 0),
  set_type         TEXT NOT NULL DEFAULT 'working'
                   CHECK (set_type IN ('warmup','working','drop','failure')),
  side             TEXT CHECK (side IS NULL OR side IN ('left','right')),
  actual_reps      INTEGER NOT NULL DEFAULT 0 CHECK (actual_reps >= 0),
  actual_weight    REAL    NOT NULL DEFAULT 0 CHECK (actual_weight >= 0),
  duration_seconds INTEGER CHECK (duration_seconds IS NULL OR duration_seconds > 0),
  distance_m       REAL    CHECK (distance_m IS NULL OR distance_m > 0),
  rpe              REAL    CHECK (rpe IS NULL OR (rpe >= 1 AND rpe <= 10)),
  superset_group   INTEGER CHECK (superset_group IS NULL OR superset_group >= 0),
  logged_at        INTEGER,
  CHECK (actual_reps > 0 OR COALESCE(duration_seconds, 0) > 0 OR COALESCE(distance_m, 0) > 0)
);
INSERT INTO set_entries_v4 (id, session_id, exercise_id, set_number, side, actual_reps, actual_weight, rpe)
  SELECT id, session_id, exercise_id, set_number, side, actual_reps, actual_weight,
         CASE WHEN rpe BETWEEN 1 AND 10 THEN rpe END
  FROM set_entries
  WHERE actual_reps > 0 AND actual_weight >= 0 AND set_number > 0
    AND session_id IN (SELECT id FROM workout_sessions)
    AND exercise_id IN (SELECT id FROM exercises)
  ORDER BY rowid;                       -- keeps log order (used in §4.6)
DROP TABLE set_entries;
ALTER TABLE set_entries_v4 RENAME TO set_entries;
CREATE INDEX idx_set_entries_session  ON set_entries(session_id);
CREATE INDEX idx_set_entries_exercise ON set_entries(exercise_id);

-- routine_exercises rebuild
CREATE TABLE routine_exercises_v4 (
  id                      TEXT PRIMARY KEY,
  routine_id              TEXT NOT NULL REFERENCES routines(id) ON DELETE CASCADE,
  exercise_id             TEXT NOT NULL REFERENCES exercises(id) ON DELETE RESTRICT,
  order_in_routine        INTEGER NOT NULL CHECK (order_in_routine >= 0),
  target_sets             INTEGER NOT NULL CHECK (target_sets > 0),
  warmup_sets             INTEGER NOT NULL DEFAULT 0 CHECK (warmup_sets BETWEEN 0 AND 10),
  target_reps             INTEGER NOT NULL DEFAULT 0 CHECK (target_reps >= 0),
  target_weight           REAL    NOT NULL DEFAULT 0 CHECK (target_weight >= 0),
  target_duration_seconds INTEGER CHECK (target_duration_seconds IS NULL OR target_duration_seconds > 0),
  target_distance_m       REAL    CHECK (target_distance_m IS NULL OR target_distance_m > 0),
  rest_seconds            INTEGER NOT NULL DEFAULT 90 CHECK (rest_seconds BETWEEN 0 AND 900),
  superset_group          INTEGER CHECK (superset_group IS NULL OR superset_group >= 0),
  -- set_rest_seconds TEXT,   <- only if the per-set rest design ships in the same release
  CHECK (target_reps > 0 OR COALESCE(target_duration_seconds, 0) > 0 OR COALESCE(target_distance_m, 0) > 0)
);
INSERT INTO routine_exercises_v4 (id, routine_id, exercise_id, order_in_routine, target_sets,
                                  target_reps, target_weight, rest_seconds)
  SELECT id, routine_id, exercise_id, order_in_routine, target_sets, target_reps, target_weight,
         rest_seconds
  FROM routine_exercises
  WHERE target_sets > 0 AND target_reps > 0 AND target_weight >= 0
    AND routine_id IN (SELECT id FROM routines) AND exercise_id IN (SELECT id FROM exercises)
  ORDER BY rowid;
DROP TABLE routine_exercises;
ALTER TABLE routine_exercises_v4 RENAME TO routine_exercises;
CREATE INDEX idx_routine_exercises_routine ON routine_exercises(routine_id);

-- new tables
CREATE TABLE body_measurements (
  id          TEXT PRIMARY KEY,
  measured_at INTEGER NOT NULL,
  kind        TEXT NOT NULL CHECK (kind IN ('weight','bodyFat','waist','chest','hips','arm',
                                            'thigh','calf','neck','shoulders')),
  value       REAL NOT NULL CHECK (value > 0 AND value < 1000),   -- kg, %, or cm
  note        TEXT,
  CHECK (kind <> 'bodyFat' OR value <= 75)
);
CREATE INDEX idx_body_measurements_kind_date ON body_measurements(kind, measured_at);
CREATE TABLE exercise_aliases (
  source        TEXT NOT NULL CHECK (source IN ('strong','hevy','workout_tracker')),
  external_name TEXT NOT NULL COLLATE NOCASE,
  exercise_id   TEXT NOT NULL REFERENCES exercises(id) ON DELETE CASCADE,
  PRIMARY KEY (source, external_name)
);
```

### 2.4 Data step after the v4 SQL
Add `static final dataSteps = <int, Future<void> Function(Database, LibrarySeed)>{4: _v4Data}` and run it inside `_onUpgrade` right after `migrations[v]`, before the existing `from < 3` library apply (`database_helper.dart:92-96`). The data step does two things:

1. **Library metadata.** `library.applyMetadata(batch)` runs `UPDATE exercises SET tracking=?, bodyweight_factor=?, category=?, primary_muscles=?, secondary_muscles=? WHERE id=? AND is_custom=0` for every library and seed row. This is a no-op for `LibrarySeed.empty` and for the old asset format.
   - This becomes the general "library refresh" path. Today's `applyTo` uses `ConflictAlgorithm.ignore` (`library_seed.dart:57`), so it can never update an existing row [arch].
2. **Profile weight.** If `user_profile.weight_kg` is not null, insert one `body_measurements` row with `kind='weight'`, `measured_at = now` and a `Uuid().v4()` id.

`_onCreate` uses the final `schema` list (§2.3's final CREATE statements). `Exercise.toMap()` gains the new columns, so seeds and the library insert complete rows.

### 2.5 Importer change (`tool/import_exercises.py`)
Today `row()` (`:47-56`) drops several source fields. Keep and output:

- `category`
- `primary`: free-exercise-db `primaryMuscles`
- `secondary`: `secondaryMuscles`
- `tracking`
- `bwFactor`
- `level` and `mechanic`, which ride along for the onboarding and library-filter design

The source has 876 exercises: strength 584, stretching 123, plyometrics 61, powerlifting 38, olympic 35, strongman 21, cardio 14. Tracking rules:

| Source data | `tracking` |
|---|---|
| `category == 'cardio'` (14) | `cardio`, except Rope Jumping, which is `duration` |
| `category == 'stretching'` (123) | `duration` |
| Name in a `DURATION_NAMES` set: Plank, Isometric Chest Squeezes, the two Isometric Neck Exercises, One Handed Hang, Isometric Wipers | `duration` |
| `Band Assisted Pull-Up` | `assisted` |
| `equipment == 'body only'` and category strength or plyometrics (88) | `bodyweight` |
| Everything else | `weightReps` |

`bwFactor`:
- 1.0 for names matching `pull-?up|chin-?up|\bdips?\b|muscle.?up`
- 0.65 for push-up variants (an approximation [weak]; the user sees it and can edit it)
- 0 otherwise

Seed rows get the same metadata through the existing `SEEDS` mapping.

### 2.6 Model changes

| File | Add |
|---|---|
| `lib/models/set_type.dart` (new) | `enum SetType {warmup, working, drop, failure}`, with the policy getters from §7 |
| `lib/models/exercise_tracking.dart` (new) | `enum ExerciseTracking {weightReps, bodyweight, assisted, duration, cardio}` with `usesReps`, `usesWeight`, `weightLabel` ("Weight" / "Added" / "Assistance"), `usesDuration`, `usesDistance` |
| `set_entry.dart` | `setType`, `durationSeconds`, `distanceM`, `supersetGroup`, `loggedAt`. `copyWith` gains all of them. `volume` is marked `@Deprecated` in favour of `VolumeRules` (§17). |
| `workout_session.dart` | `name`, `notes`, `pausedAt`, `pausedSeconds`, `lastActiveAt`, `importSource`, `importKey`, `importBatch`, and `isPaused` |
| `routine_exercise.dart` | `warmupSets`, `targetDurationSeconds`, `targetDistanceM`, `supersetGroup`, and a `copyWith` (it has none today [arch]) |
| `exercise.dart` | `tracking`, `bodyweightFactor`, `loadCount`, `weightStepKg`, `isCustom`, `archivedAt`, `category`, `primaryMuscles`, `secondaryMuscles` |
| `lib/models/body_measurement.dart` (new) | `BodyMeasurement`, plus `enum MeasurementKind` with storage units |

`sessionTitle()` (`session_tile.dart:22-25`) becomes `s.name ?? routine?.name ?? 'Freeform workout'`. A session then keeps its title after its routine is deleted; today it falls back to "Workout".

### 2.7 Tests (`test/db/migration_test.dart`, `database_test.dart`)
- **v3 fixture to v4.** Seed a v3 file with sets (including side and RPE) and two routines. Then assert:
  - row counts are equal,
  - order is preserved (`SELECT id FROM set_entries ORDER BY rowid`),
  - `set_type = 'working'`, `tracking = 'weightReps'`,
  - `last_active_at` is backfilled,
  - `name` is backfilled from the routine,
  - `is_custom` is 1 only for UUID ids.
- The existing **v1 to latest** test still passes and gains the v4 assertions.
- **Orphaned and invalid legacy rows** are skipped and don't abort the migration.
- **Metric CHECK:**
  - `actual_reps = 0` with no duration or distance is rejected,
  - `actual_reps = 0` with `duration_seconds = 60` is accepted,
  - an unknown `set_type` is rejected.
- **Imports:** a duplicate `(import_source, import_key)` is rejected, and NULL keys are allowed many times.
- **Aliases** cascade when their exercise is deleted. `body_measurements` rejects `bodyFat = 80`.

**Effort: M.**

---

## 3. Bug batch (all from [uxLog])

### B1. Text colour and contrast (S)
**Cause.** Material's default text style is `textTheme.bodyMedium` ([uxLog], verified against the Flutter source). `app_theme.dart:110` sets it to `textSecondary` (62% alpha). As a result, the exercise names (`active_session_screen.dart:593-596`), logged set values (`:825`) and session titles (`session_tile.dart:72`) all render grey.

**Fixes:**
- `app_theme.dart:110`: change `bodyMedium` to `p.textPrimary`.
- The six places that *meant* secondary text become explicit `t.bodyMedium!.copyWith(color: p.textSecondary)`:
  - `active_session_screen.dart:123`, `:495`
  - `exercise_details_sheet.dart:194`
  - `session_tile.dart:129`
  - `common.dart:60` (ScreenHeader subtitle)
  - `common.dart:130` (EmptyState message)
- In all three presets (`app_palette.dart:124-125`, `140-141`, `156-157`), raise `textSecondary` to 0.72 and `textTertiary` to 0.60. That gives about 4.6:1 contrast [uxLog].
- Add a new `textDisabled` token (0.38 alpha) to `AppPalette`, including its `lerp`. Use it for disabled icons, which currently borrow tertiary: stepper ± (`active_session_screen.dart:869`) and RestStepper (`common.dart:478`).
- The stepper label (`:882`) goes from 11 px tertiary to 13 px secondary. "Set N" (`:809`) becomes secondary.

**Tests:**
- A widget test pumps `ActiveSessionScreen` and asserts that the `RichText` for "Back Squat" has `style.color == palette.textPrimary`.
- A unit test asserts tertiary has WCAG contrast of at least 4.5 over `alphaBlend(glassFill, base)`.

### B2. Number entry (S; an optional custom keypad later is M)
New file `lib/widgets/number_entry.dart`:

```dart
enum NumberKind { integer, decimal, duration }   // duration accepts "90", "1:30", "1:02:03"
Future<num?> showNumberEntry(BuildContext context, {required String title, required num initial,
  required NumberKind kind, required num min, required num max, String? suffix});
```

How it works:
- The controller starts with the whole value selected, so typing replaces it: `TextEditingController(text: t)..selection = TextSelection(baseOffset: 0, extentOffset: t.length)`. This fixes 55 becoming "5560".
- `textInputAction: TextInputAction.done` and `onFieldSubmitted` submit the value.
- **iOS Done bar.** `KeyboardDismiss` exposes a `ValueNotifier<VoidCallback?> doneAction`. A focused NumberEntry registers its submit callback there. `_DoneBar` (`keyboard_dismiss.dart:62-82`) then shows **Set** and calls it, instead of only closing the keyboard.

Changes on the logging card:
- The weight value uses `showNumberEntry`. The reps value becomes tappable; it has no `onTapValue` today (`:654-661`).
- `_Stepper` value area: `GestureDetector(behavior: HitTestBehavior.opaque)` around a 56 dp `SizedBox`, plus `Semantics(label: 'Weight, 55 kilograms', hint: 'Double tap to type', onIncrease:, onDecrease:)`.
- ± buttons go from 40×40 (`:868`) to 48×56, with a stepper row at least 64 dp tall.
- New `_RepeatPressButton`: a tap is one step. Holding for 350 ms repeats every 100 ms with `HapticFeedback.selectionClick()` on each step, and stops on pointer up, cancel or disable.
- **Equipment-aware step.** `WeightSteps.forExercise(e, unit)` returns `e.weightStepKg` if set. Otherwise the defaults are 2.5 kg / 5 lb, except Machine, which is 5 kg / 10 lb (a judgment call). The details sheet gets step chips: 0.5 / 1 / 1.25 / 2 / 2.5 / 5 kg, or 1 / 2.5 / 5 / 10 lb.
- **Snap to the displayed unit:** `next = ((fromKg(w) / step).round() + 1) * step`. This stops lb values drifting because storage is in kg.

**Edge cases:**
- Empty submit keeps the old value.
- A comma decimal parses (`Validators.parseDouble`).
- Values above the maximum show "Too large" and the dialog stays open.

**Tests:**
- Selection covers the full text when the dialog opens.
- `tester.testTextInput.receiveAction(TextInputAction.done)` returns the value.
- The reps dialog works.
- A 1 s hold produces more than 5 steps.
- `meetsGuideline(androidTapTargetGuideline)` and `iOSTapTargetGuideline` pass on the card.

### B3. RPE attaches to the wrong set (S)
**Cause.** RPE is read from the draft when Log is pressed (`active_session_controller.dart:212`) and cleared afterwards (`:226`). The help text tells users to "tap a number after a set" (`active_session_screen.dart:751-754`), so following the instruction rates the *next* set.

**Model change: RPE belongs to the last logged entry.**
- Remove `draftRpe` and its handling (`:36`, `:195-204`, `:212`, `:226`).
- Add `Future<String?> rateLastSet(SessionExercise e, double? rpe)`. It updates the newest entry in `e.sets` optimistically, calls `_repo.updateSet`, and rolls back on failure.
- If that entry's insert is still in flight, wait for its save first: keep `_pendingSaves[entryId]` and run `await _pendingSaves[id]` before the update. Otherwise the update hits 0 rows.

**UI:**
- `_RpeRow` appears only after the first set is logged.
- Label: "RPE for set 2" or "RPE for set 2, left side". The chips show that entry's RPE; tapping the selected chip clears it.
- Logged rows show "@8".
- New help copy: "Optional. Tap a number right after a set to rate it."
- Half points go in the edit-set sheet: `Slider.adaptive(min: 1, max: 10, divisions: 18)` plus a "No RPE" switch. Slider is a course concept that isn't used yet [lect].

**Tests:**
- Log 2 sets and rate 8: set 2 has 8, set 1 is null, and the next set starts with null.
- Rating during a slow (delayed fake) insert still persists.
- A failed update rolls back.

### B4. Double-tap race (S)
**Cause.** The slot is captured when the card builds (`:571`, `:717-724`). Two taps in one frame log two entries with the same set number or side. There is no busy guard.

**Fix.** The controller decides the slot at tap time:

```dart
class LogOutcome { final SetEntry entry; final int? restSeconds; final SessionExercise? focusNext;
  final List<PrHit> prHits; final Future<String?> saved; }
LogOutcome? beginLog(SessionExercise e, {int? plannedRow});  // synchronous part, then write
```

- Return null if `e` is in `_inFlight`, or if `clock() - _lastLogAt[e] < 600 ms`.
- The controller takes a `DateTime Function() clock` parameter for tests.
- `_log` in the UI starts rest using `outcome.restSeconds`. Rest still starts before the await, as today (`:472`), then the UI awaits `outcome.saved`.

**Tests:**
- Two calls in the same microtask: the second returns null and the DB has 1 row.
- With a fake clock moved 600 ms forward, the second call is allowed.
- For a single-side exercise, a fast double tap never logs the same side twice.

### B5. Finish dead-end and the extra confirm (S)
**Cause.** If the write fails, `_close` (`:98-110`) leaves `_closing = true`, and the Finish button stops responding (`:75`).

**Fix:**
- `try/catch/finally` around the close.
- The controller sets `_closed` only after a successful save.
- On failure, show the snack "Couldn't save. Your sets are safe, try again."
- `PrimaryButton(loading: _closing)`.
- The leave sheet's "Finish & save" passes `skipConfirm: true` (`:147-149`).

**Test.** With a throwing repository fake, the screen stays open and Finish works again.

---

## 4. Previous values on every set, and prefill

### 4.1 Today
- Routine exercises are prefilled from the static target (`active_session_controller.dart:95-101`).
- Only exercises added mid-workout use history (`:172-180`). That history comes from `_lastSets` (`workout_launcher.dart:45-54`), where the last write wins, so it is often the drop set or the right side.
- No previous values are shown anywhere.

### 4.2 Data: `lib/services/previous_performance.dart`

```dart
enum SetClass { warmup, work, drop }            // failure counts as work
enum PreviousSource { routineFirst, anyWorkout } // prefs 'settings.previousSource', default routineFirst
class PreviousSession {
  final String sessionId; final DateTime date; final String? routineId;
  final List<SetEntry> sets;                     // this exercise only, set_number order
  SetEntry? slot(SetClass c, int ordinal, Side? side); // ordinal is 1-based within the class;
                                                 // falls back to side-agnostic if sides don't match
}
class PreviousPerformance {
  static PreviousPerformance build({required List<WorkoutSession> finishedNewestFirst,
    required Map<String, List<SetEntry>> setsBySession, required Set<String> exerciseIds,
    String? routineId, PreviousSource source = PreviousSource.routineFirst, String? excludeSessionId});
  PreviousSession? forExercise(String exerciseId);
}
```

- **Source.** Uses only `history.sessions`, which holds finished sessions, newest first. It never includes the current or resumed session.
- **Algorithm.** One pass from newest to oldest. Fill the routine-scoped map, where `session.routineId == routineId`, and the global map at the same time. Stop when every requested exercise has both. Cost is O(sets scanned).
- **routineFirst** uses the routine-scoped session when one exists, otherwise the global one. This fixes Strong's "heavy day vs light day shows the wrong last-time numbers" [comp].
- Imported sessions count, so Strong numbers appear in our app on day one.
- `workout_launcher.dart` replaces `_lastSets` with this. `start`/`resume` take `PreviousPerformance`. `addExercise` asks a `PreviousLookup` callback that the launcher passes in.

### 4.3 Prefill policy: `lib/services/prefill_policy.dart`

```dart
enum PrefillSource { userEdit, previous, previousPlusDelta, today, target, lastAnywhere, defaults }
class DraftSeed { final int reps; final double weightKg; final int? durationSeconds;
  final double? distanceM; final PrefillSource source; }
DraftSeed seedFor({required SlotRef slot, required SessionExercise e, required double stepKg,
  required PrefillFrom prefillFrom});   // prefs 'settings.prefillFrom': lastTime (default) | routineTarget
```

Rules, in order. Slot = (class, ordinal, side).

1. **The user edited the draft** (`e.draftDirty`): keep it. The flag clears after each log.
2. **`prefillFrom == routineTarget`** and the routine has a target: use the target.
3. **`prev = previous.slot(slot)` exists:**
   - weight = `prev.weight + Δ`, where Δ = today's weight for (class, ordinal − 1, side) minus previous (class, ordinal − 1, side). Δ is 0 if either is missing. Clamp at 0 or more and snap to the step.
   - reps, duration and distance come from `prev`.

   **Why the delta:**
   - Straight sets 100/100/100: if today's set 1 is 102.5, the set 2 draft becomes 102.5. This keeps Strong's "roll-down of edited weight", whose removal users complained about [comp].
   - Pyramid 100/110/120: if today's set 1 is 100, set 2 is 110.
4. **Today has an earlier set of the same class and side:** copy it. This covers doing more sets than last time.
5. **A routine target exists:** use it. Warm-ups use a ramp: 40% × 10, 60% × 5, 80% × 3 of the first working draft, snapped to the step.
6. **Last value for this exercise anywhere:** use it.
7. **Defaults:** reps 10 at 0 kg; duration 30 s; cardio empty.
8. **Second side of a single-side set:** `prev(…, side2)`, otherwise copy today's first side.

The progression design can later wrap `seedFor` (a `PrefillSource.suggested` value) without touching the UI.

### 4.4 UI, phase 4a (S): line under the steppers
- Show "Last time · Sep 28: 100 × 5 @8" and "Best: 105 × 5" (best from §8's baseline).
- Tapping the line copies those values into the draft.
- The card subtitle keeps "Target 4 × 8 at 100 kg"; tapping it copies the target.
- Format by tracking:
  - bodyweight: "BW + 10 × 8"
  - assisted: "−20 × 8"
  - duration: "0:45"
  - cardio: "5.0 km · 25:30"

### 4.5 UI, phase 4b (M): set table with ghost rows
Split the 975-line `active_session_screen.dart` into `lib/widgets/session/` (`set_table.dart`, `draft_panel.dart`, `rpe_row.dart`, `pr_banner.dart`, `superset_frame.dart`).

`_SetTable` columns: **SET | PREVIOUS | KG | REPS | ✓**. Duration and cardio swap the KG and REPS columns. Widths are 36, flex 3, flex 2, flex 2, 48. Values use tabular figures.

**Row states:**

| State | Shows | Tap |
|---|---|---|
| Logged | Type badge (W / 1 / 2 / D / F), previous, values, green ✓, PR chip (§8) | Opens the edit sheet (`_EditSetForm` moved to `lib/widgets/set_edit_sheet.dart`). Swipe deletes, with an **Undo** snackbar. |
| Current | Outlined; values follow the draft panel below | — |
| Planned (ghost) | Previous or target values in `textSecondary` | Makes this row current. Its ✓ logs it directly with the ghost values (one tap). |

**Planned rows:**
- With a routine target: `warmupSets` warm-ups, then `targetSets` working sets.
- Freeform with history: the previous session's structure.
- Otherwise: 1 row.
- "+ Add set" adds a row that copies the last values. Swiping a planned row removes it for this session only.

Effects:
- Rows exist from the start, so logging doesn't change the card's height. This fixes the Log button moving about 28 dp per set [uxLog].
- The draft panel (steppers, set-type chip, Log button) stays below the table.
- At text scale above 1.5, or width under 320 after scaling, PREVIOUS moves to a second line (`LayoutBuilder`).

### 4.6 History detail order fix
`SessionRepository.getAllSets` (`session_repository.dart:19`) orders by `session_id, set_number`. Exercises that share set 1 come back in no guaranteed order [arch].
- Order by `session_id, rowid` instead. The v4 copy preserves rowid order.
- `groups` and `personalRecords` still sort by `set_number`, so they are unaffected.

### 4.7 Edge cases
- **Unit switched between sessions:** values are stored in kg, so the display converts and snaps.
- **Single-side setting changed:** the side-agnostic fallback kicks in.
- **Exercise merged (§13):** previous values follow, because history is re-pointed.
- **Previous session deleted mid-workout:** the in-session snapshot stays, and the next workout recomputes.
- **Previous had drop sets but today's plan doesn't:** drops only map when the user adds one.
- **Resumed session:** `excludeSessionId` keeps it from becoming its own "previous".

### 4.8 Tests
`test/services/previous_performance_test.dart`:
- A routine-scoped session beats a newer global one.
- Global fallback works.
- In-progress and current sessions are excluded.
- Warm-up ordinals don't shift working ordinals.
- Sides map correctly.
- Imported sessions count.

`test/services/prefill_test.dart`:
- Straight-set delta.
- Pyramid follows the previous session.
- Extra sets copy today's last set.
- No history falls back to the target, then the last value anywhere, then defaults.
- A dirty draft is never overwritten.
- lb snapping.
- `routineTarget` mode.

`active_session_test.dart`: the existing "logs pre-filled sets" test (`:52`) now expects prefill from history when history exists.

**Effort: M for data plus 4a, then M for 4b.**

---

## 5. Honest duration and Pause

### 5.1 `lib/services/session_clock.dart` (pure)

```dart
class SessionClock {
  static const idleGap = Duration(minutes: 30);
  static int activeSeconds({required DateTime start, required int pausedSeconds,
      DateTime? pausedAt, required DateTime now}) =>
      max(0, now.difference(start).inSeconds - pausedSeconds
             - (pausedAt == null ? 0 : max(0, now.difference(pausedAt).inSeconds)));
  static Duration awayGap(DateTime lastActive, DateTime now) =>
      now.difference(lastActive) > idleGap ? now.difference(lastActive) : Duration.zero;
}
```

### 5.2 Controller and repository
- `finish()` saves `activeSeconds(now)`, replacing `now.difference(session.date)` (`active_session_controller.dart:266`).
- `pause()`: sets `paused_at = now` and persists it immediately.
- `resumeFromPause()`: `paused_seconds += now − paused_at`, then `paused_at = NULL`.
- Logging while paused resumes the workout first and shows the snack "Workout resumed".
- `touch()`: writes `last_active_at`.
- `SessionRepository.insertSet(entry)` runs a transaction that inserts the set and updates `last_active_at`. `deleteSets` and `updateSet` touch it too. New sets get `logged_at`.
- `applyAwayGap(Duration gap)` adds the gap to `paused_seconds`. `undoAwayGap()` reverses it.

### 5.3 App lifecycle (course concept "app lifecycle", not used yet [lect])
`_ActiveSessionScreenState with WidgetsBindingObserver`:
- **paused or hidden:** `_c.touch()`.
- **resumed:** if `awayGap > 0` and the workout isn't paused, call `applyAwayGap` and show the snack "1h 12m away isn't counted", with a **Count it** action.
- Use one observer and share it with the rest-timer design's notification scheduling.

### 5.4 Resuming an interrupted workout (from Home)
- `resumeWorkout` applies the same gap rule from `last_active_at` and shows the same snack.
- The Home banner (`home_screen.dart:290-320`):
  - if the gap is over 6 h, add **Save as finished**. It sets `finished_at = max(last_active_at, max(logged_at))` and saves the active time up to that moment.
  - The banner text says how long ago the last set was.

### 5.5 Pause UI
- **Header:** a Pause icon button beside Finish.
- **While paused:** a full-width banner "Paused · 4:12" with **Resume**. The elapsed clock (`_ElapsedText`, `:221`, now fed by `c.activeSeconds`) freezes. The rest timer and any hold timer pause.
- **Rest timer API:** `RestTimerController.pause()` and `resume()` keep the remaining time and cancel or reschedule the alert. If the rest-timer design already defines these, use it.
  - This fixes a Strong complaint: "pausing a workout does not pause timers" [comp].

### 5.6 Editing timing in History
The session detail sheet gets **Edit date & time**:
- `showDatePicker` and `showTimePicker`; `showDatePicker` is a course concept not used yet [lect].
- A duration entry (§B2, duration kind) capped at 24 h.
- `SessionRepository.updateTiming(id, date, durationSeconds)` sets `finished_at = date + duration`.

### 5.7 Edge cases
- **Clock moved backwards:** results clamp at 0 or more.
- **Paused, then app killed:** the workout is still paused when reopened; Resume adds the time.
- **Finish while paused:** resume first, so the paused time stays excluded.
- **Legacy open sessions:** they have `last_active_at = date`, so the entire gap is excluded on resume. Accepted; it's a one-time case.
- **Paused with 0 sets and the app killed:** `pruneEmptySessions` deletes the session at startup (`main.dart:48`). Accepted, since nothing was logged.

### 5.8 Tests
- `test/services/session_clock_test.dart`.
- Controller tests with a fake clock:
  - pause excludes time,
  - a resume 14 h later excludes the gap and "Count it" restores it,
  - "Save as finished" duration,
  - logging while paused resumes.
- A widget test that the header clock freezes while paused.

**Effort: M.**

---

## 6. Library search

New `lib/services/exercise_search.dart`. `LibraryStore.search` (`library_store.dart:32-40`) delegates to it and gains `{Map<String,int> usage = const {}, bool includeArchived = false}`.

### 6.1 Index
Built in `_set()` for each exercise:
- name words: lowercased, split on non-alphanumeric
- `compact`: the name with non-alphanumerics removed

### 6.2 Matching
An exercise matches if any one of these holds:
- **(A)** every query term, or its stem (strip a trailing `s` or `es` when longer than 3 characters), is a prefix of a word in name, muscle or equipment. This is today's rule plus stems.
- **(B)** the compact query (at least 5 characters) or its stem is a substring of the compact name. This handles "pull up" → "Pullups" and "lat pull down" → "Lat Pulldown".
- **(C)** (A) or (B) holds after synonym expansion.

### 6.3 Synonyms
`kSynonyms`, a `Map<String, String>`, applied at word boundaries:

| Typed | Means |
|---|---|
| rdl | romanian deadlift |
| sldl | stiff legged deadlift |
| ohp | overhead press |
| db | dumbbell |
| bb | barbell |
| kb | kettlebell |
| ez | ez bar |
| bw | bodyweight |
| pec deck, pecdeck, pec fly | butterfly |

The map is keyed so an Arabic map can be added later for the localization work.

### 6.4 Ranking
- +100 × (used before), from `usage`, which the screen builds from HistoryStore and RoutineStore.
- +50 seed exercise
- +40 compact name starts with the compact query
- +30 stem-equal to the query
- +20 all terms appear in the name (not only in muscle or equipment)
- −5 per word in the name
- −30 for category stretching or strongman, once imported
- Ties sort alphabetically.

### 6.5 Simulated on the bundled 876 exercises (scratch script, no project change)

| Query | Top results |
|---|---|
| "pull up" | Pullups, Scapular Pull-Up, Weighted Pull Ups |
| "push up" | Pushups, Push-Up Wide |
| "lat pull down" | Lat Pulldown, One Arm Lat Pulldown |
| "rdl" | Romanian Deadlift |
| "ohp" | Overhead Press |
| "db curl" | Dumbbell Bicep Curl |
| "pec deck" | Butterfly |
| "curls" | Dumbbell Bicep Curl, Barbell Curl |

### 6.6 Related fixes and edge cases
- `_createCustom` passes `initialName: _search.text.trim()` (`exercise_library_screen.dart:54`).
- `_NewExerciseForm._save` gets try/catch [uxOther, arch].
- Archived exercises are excluded unless the "Hidden" chip is on.
- Custom exercises are indexed on create and rename.
- An empty query orders by usage, then alphabetically.
- Cost: 876 exercises × precomputed index, on each keystroke, is under 2 ms.

### 6.7 Tests
`library_search_test.dart` loads the real asset (`LibrarySeed.parse(File('assets/data/exercises.json').readAsStringSync())`) and asserts every row of the table in §6.5. It also asserts that stems work ("lunges" → Dumbbell Lunges) and that a used exercise outranks a seed.

**Effort: S.**

---

## 7. Set types

### 7.1 Policy (`lib/models/set_type.dart`)

| Type | Badge | Volume | PRs and e1RM | Hard set | Counts toward target | Superset rotation |
|---|---|---|---|---|---|---|
| warmup | W (accent) | no | no | no | no | no |
| working | 1, 2, 3… | yes | yes | yes | yes | yes |
| drop | D | yes | no (avoids false rep PRs) | no (continues the set before it) | no | no |
| failure | F | yes | yes (reps logged are completed reps) | yes | yes | yes |

Strong excludes warm-ups from records [comp]. Hevy makes warm-up counting a setting; we keep the rule fixed and simple.

### 7.2 Display and storage
- `set_number` stays the physical order 1..n.
- Display labels are computed: W, then working ordinals 1, 2, 3, then D or F.
- `completedSets` (`active_session_controller.dart:49-51`) counts only types that count toward the target, so the "done/target" badge ignores warm-ups.

### 7.3 UI
- Tap the badge on the current row, or the "Working ▾" chip in the draft panel, to open a `ChoiceChip` row: Warm-up / Working / Drop / Failure. ChoiceChip is a course concept not used yet [lect].
- Logged rows change type in the edit sheet.
- For single-side sets, the type applies to both sides.

### 7.4 Rest interplay (coordinate with the rest-timer design)
- After a warm-up: rest is `min(settings.warmupRestSeconds (60), exercise rest)`.
- Switching the current row to **Drop** while rest is running skips the rest, because drops are done back to back.
- After a failure set: normal rest.

### 7.5 Data paths
- `SessionRepository.updateSet` writes `set_type`, `duration_seconds` and `distance_m`, in addition to reps, weight and RPE (`session_repository.dart:43-48`).
- Import mapping is in §11.

### 7.6 Edge cases
- Changing a logged set's type renumbers labels and recomputes PR flags (§8).
- Sets imported or created before v4 are all working sets, which matches the default.

### 7.7 Tests
- Policy getters.
- Warm-ups excluded from volume and PRs in `StatsService`.
- The target badge ignores warm-ups.
- Drop skips rest.
- Type survives the `updateSet` round-trip.

**Effort: M.**

---

## 8. In-workout PRs and the finish summary

### 8.1 `lib/services/pr_service.dart` (pure; StatsService's PR code uses it too)

```dart
enum PrKind { e1rm, weight, repMax, reps, leastAssistance, duration, distance, pace }
class PrHit { final PrKind kind; final double value; final double? previous; final int? reps; }
class PrBaseline { static Map<PrKey, PrBaseline> fromHistory(...); }  // PrKey = (exerciseId, side)
List<PrHit> evaluate(SetEntry s, Exercise e, PrBaseline b, {double? bodyweightKg});
```

- Uses only types that count for PRs (working, failure).
- Keyed per side for single-side exercises, so the weaker side can set its own PRs. This is our differentiator [syn §2.5].
- Compare in kg with ε = 0.01, because a 225 lb entry doesn't convert to a round number of kg.
- An exercise's first-ever set is a baseline, not a PR.

**PR kinds by tracking:**

| Tracking | PR kinds |
|---|---|
| weightReps | `weight`: heaviest, any reps. `e1rm`: Epley, only for 1–12 reps. `repMax(r)`: heavier than ever for at least r reps, r from 1 to 20. |
| bodyweight | `reps`: at the same or heavier added weight. `weight` and `e1rm` on the effective load only when the bodyweight factor is above 0 and bodyweight is known (§17). |
| assisted | `leastAssistance`: for at least r reps. |
| duration | longest `duration` |
| cardio | longest `distance`; fastest `pace` when distance is at least 400 m |

**Priority** for the at most 2 chips shown per set: e1rm, weight, repMax (highest r), reps, leastAssistance, duration, distance, pace.

### 8.2 Controller
- Baselines are built at start, in the same pass as §4.2.
- `beginLog` evaluates the new set against the baseline plus today's earlier sets and returns `prHits`.
- Editing or deleting a set recomputes that exercise's hits from the frozen baseline and today's sets. Deleting a wrong PR set removes the flag, which answers the "undo a wrong PR" wish [syn].

### 8.3 UI on a PR
- `HapticFeedback.heavyImpact()`, then `mediumImpact()` 120 ms later.
- A trophy chip on the logged row, e.g. `Badge(label: Text('PR'))` with "e1RM 112.5 kg (+2.5)". M3 Badge is not used yet [lect].
- `PrBanner` at the top of the card for 3 s, without a scale animation when `MediaQuery.disableAnimationsOf` is set.
- `SemanticsService.announce('Personal record: estimated max 112.5 kilograms', TextDirection.ltr)`.

### 8.4 Trends fixes in `StatsService`
- `prEvents` counts at most one per exercise per session. The current code counts every set that beats the running best, which yields 36 PRs in 24 demo sessions (`stats_service.dart:119`) [uxOther].
- Store `heaviestOn` separately from `achievedOn` (`:126`, used at `trends_screen.dart:293`).
- 1RM goal progress uses finished sessions only (`stats_service.dart:155`) [arch].
- Update the existing test `stats_service_test.dart:66`. Its fixture's PRs are in separate sessions, so the count of 2 should still hold.

### 8.5 `WorkoutSummaryScreen` (new, `lib/screens/workout_summary_screen.dart`)
Pushed with `pushReplacement` after a successful finish. It replaces the "Workout saved" snackbar (`active_session_screen.dart:108`). It shows:
- **Duration**, sets, and volume compared with the last session of the same routine ("+4%").
- **PR list.**
- **"% of plan":** done work-class volume divided by planned volume (Σ targetSets × targetReps × targetWeight). Labelled by threshold:
  - under 50%: "Short session"
  - 50–89%: "Solid session"
  - 90–110%: "On plan"
  - over 110%: "Above plan"

  This is the Lab 2 "score → percentage → threshold result screen" pattern [lect]. It is hidden when planned volume is 0.
- **Routine changes** (§10).
- **Copy summary**, which puts a text summary on the clipboard (a Strong wishlist item [comp]).
- **Done.**

If named routes land (lecture plan), use `/summary` with arguments `{'sessionId': id}`.

### 8.6 Tests
`test/services/pr_service_test.dart`:
- Each PR kind for each tracking type.
- Warm-up and drop sets never PR.
- A first-ever set doesn't PR.
- Per-side baselines.
- The lb ε case.
- Edit and delete recompute.
- One event per exercise per session in Trends.

A widget test that the PR chip appears after logging a heavier set.

**Effort: M.**

---

## 9. CSV export

`lib/services/export/csv_exporter.dart` and `lib/utils/csv.dart`. The CSV codec is our own RFC 4180 implementation: quoting, `""` escapes, CRLF, BOM handling and delimiter sniffing. The importer reuses it.

### 9.1 Full format (re-importable by us; one row per set entry)

```
workout_id,workout_name,start_time,end_time,active_seconds,routine_name,workout_notes,exercise_id,exercise_name,muscle_group,equipment,tracking,superset_group,set_number,set_type,side,reps,weight_kg,weight_lb,duration_seconds,distance_m,rpe,logged_at
```

- Times: ISO 8601 local time with offset, e.g. `2026-10-06T18:02:11+03:00`. Build the offset from `timeZoneOffset`, because `toIso8601String` omits it for local times.
- Decimals use `.`; null is an empty field.
- UTF-8 **with BOM** and CRLF line endings, so Excel opens Arabic names correctly.
- Only finished sessions; rows ordered by `start_time`, then rowid.

### 9.2 Strong-compatible format (for Hevy and other apps that import Strong)
- Header: `Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,Workout Notes,RPE` [web].
- `Date`: `yyyy-MM-dd HH:mm:ss`.
- `Duration`: `1h 5m` or `45m`.
- `Set Order`: the working ordinal, or `W`, `D`, `F`.
- `Weight`: in the user's unit.
- `Distance`: km or mi to match the unit [weak].
- Single-side sets become two rows with the same Set Order and Notes "Left side" or "Right side".

### 9.3 Delivery
- Build the file off the UI thread with `Isolate.run` over plain maps; a heavy Strong user can have about 20k rows [web].
- Write to `getTemporaryDirectory()/workout_tracker_2026-10-06.csv`.
- Share with **share_plus** (new dependency; `SharePlus.instance.share(ShareParams(files: [XFile(path)], sharePositionOrigin: rect))` in v11+, [verify] after `flutter pub add`). On iPad, pass `sharePositionOrigin`.
- Entry point: Settings > **Data** > "Export workouts (CSV)", with a format choice. Never paywalled [syn §4].

### 9.4 Tests
- Codec: commas, quotes, newlines in a field, BOM, semicolons, decimal comma.
- Round trip: export, then import into an empty database, gives the same sets.
- The Strong-compatible header matches exactly.
- An Arabic exercise name survives.

**Effort: S.**

---

## 10. Finish flow: update routine, save as new, keep; freeform to routine

### 10.1 Sequence
1. **Tap Finish.** If planned working sets weren't logged, show a sheet: "3 planned sets not logged" with **Finish anyway** or **Keep going**. Unlogged sets are never auto-completed; Strong does that by default and users dislike it [comp].
2. **`finish()` saves** (with §B5 handling), then the summary screen opens.
3. **Routine changes** appear on the summary when the session has a `routineId` and the diff isn't empty.

### 10.2 `lib/services/routine_diff.dart`

```dart
class RoutineDiff { final List<SessionExercise> added; final List<RoutineExercise> skipped;
  final Map<String,(int from,int to)> setCount; final Map<String,(RoutineExercise target, TargetValues today)> values;
  final Map<String,(int from,int to)> rest; final Map<String,(int? from,int? to)> superset;
  bool get isEmpty; }
enum RoutineUpdateMode { keep, valuesOnly, updateRoutine, saveAsNew }
```

**Today's targets:** take the most frequent (weight, reps) among working and failure sets; on a tie, the heavier one. `targetSets` = the working-class count (a single-side pair counts once). `warmupSets` = the warm-up count.

**Modes** (`RadioListTile`; Radio is a course concept not used yet [lect]). Default is **Keep routine as is**, because prefill comes from last time (§4), so values don't need syncing for progression.

| Mode | What it changes |
|---|---|
| keep | Nothing |
| valuesOnly | Weight, reps, rest and warm-up count for exercises already in the routine |
| updateRoutine | valuesOnly, plus added exercises appended in session order, set counts and supersets. **Skipped exercises are kept.** A `Checkbox` "Remove skipped exercises" defaults to off. This fixes Strong deleting skipped exercises [comp]. |
| saveAsNew | A name field, prefilled "Push Day (2)", creates a new routine from the session |

`RoutineStore.applyUpdate(routineId, RoutineUpdate)` builds the new item list and calls `RoutineRepository.save`, which already re-inserts items atomically (`routine_repository.dart:44-61`).

### 10.3 Freeform to routine
- The summary shows a "Save as routine" card with a name field (default "Workout Oct 6").
- `RoutineFromSession.build(session, sets)` keeps exercise order (by rowid), sets, reps, weight, superset groups and tracking targets.
- The freeform session's `routine_id` is set to the new routine, so "last done" and routine-scoped prefill work.

### 10.4 History additions
The `_SessionDetail` sheet (`session_tile.dart:104-193`) gets:
- **Save as routine**
- **Perform again**: `startWorkout(context, fromSession: s)`. It starts a session whose exercise list comes from that session and fills planned rows from it.

### 10.5 Edge cases
- An exercise with only warm-ups logged counts as skipped for set count; `targetSets` must stay above 0.
- The routine was deleted while the session was interrupted: the freeform path applies.
- The routine was edited in the builder between interruption and resume: diff against the current items.
- `saveAsNew` names must be unique: if a routine with the same name exists, append " (2)", " (3)" and so on.

### 10.6 Tests
`test/services/routine_diff_test.dart`:
- Each diff type.
- updateRoutine keeps skipped exercises by default.
- Target derivation for straight and mixed sets.
- saveAsNew keeps supersets.
- freeform-to-routine links the session.

**Effort: M.**

---

## 11. Strong and Hevy CSV import

### 11.1 Formats (header-driven mapping; never by column position)

| Source | Delimiter | Header (verbatim) | Confidence |
|---|---|---|---|
| Strong, classic | `,` | `Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,Workout Notes,RPE` | [web], two sources |
| Strong 6.2.4+ | `;`, quoted | `"Workout #";"Date";"Workout Name";"Duration (sec)";"Exercise Name";"Set Order";"Weight (kg)";"Reps";"RPE";"Distance (meters)";"Seconds";"Notes";"Workout Notes"` | [web], openGym #302 and #394 |
| Strong, legacy with unit columns | `;` | `Date;Workout Name;Exercise Name;Set Order;Weight;Weight Unit;Reps;RPE;Distance;Distance Unit;Seconds;Notes;Workout Notes;Workout Duration` | [weak], one parser's test fixture |
| Hevy, metric | `,`, quoted | `"title","start_time","end_time","description","exercise_title","superset_id","exercise_notes","set_index","set_type","weight_kg","reps","distance_km","duration_seconds","rpe"` | [web], a sample file |
| Hevy, imperial | `,` | Same, with `weight_lbs` and `distance_miles` | [web] |

**Strong details:**
- Dates look like `2024-01-15 07:05:12` in local time.
- Duration appears as `1h 5m` or `45m` (classic), seconds (6.x), or `50m` (legacy).
- **Set Order:** a digit means working; `W`, `D` and `F` mean warm-up, drop and failure. `Rest Timer` and `Note` rows are not sets. [web, from a third-party parser; weak for 6.x]

**Hevy details:**
- Dates look like `"22 Dec 2025, 08:00"`.
- `set_type` is one of `normal`, `warmup`, `dropset`, `failure`.
- `superset_id` is a number shared within a workout, empty otherwise.
- Both apps write `0` for "not tracked".
- Hevy's `set_index` numbering isn't reliable in the sample, so set numbers come from file order.

### 11.2 Parse (`lib/services/import/workout_csv_parser.dart`, run in `Isolate.run`)
1. Read the bytes as UTF-8 (`allowMalformed`) and strip the BOM.
2. **Delimiter:** count `;` and `,` outside quotes on the header line.
3. **Normalize the header:** lowercase, trim, and extract a unit hint from parentheses. The regex `\((kg|kgs|lb|lbs|meters|m|km|mi|miles)\)` turns `weight (kg)` into key `weight` with unit kg.
   - Keys must match **exactly**. The openGym importer matched `Workout #` as the workout name and produced titles 1, 2, 3 [web].
4. **Detect the format:**
   - Hevy has `exercise_title` and `start_time`.
   - Strong has `exercise name`, `date` and `set order`.
   - Our own full format has `workout_id` and `exercise_id`.
   - Anything else gets the error "This doesn't look like a Strong or Hevy export."
5. **Numbers:** a decimal comma becomes a dot when there's no dot ("102,5"). 0 or empty means null.
6. **Dates** are parsed as local time. Hevy months are English abbreviations, with optional AM/PM. The first unparseable value is reported.
7. **Grouping:**
   - Strong groups by `Workout #` when present, otherwise by date and name.
   - Hevy groups by start time and title.
   - Within a workout, exercises group by name in file order.
8. Output a neutral `ImportedWorkout` / `ImportedExercise` / `ImportedSet` model.

### 11.3 Units
| File | Weight unit | Distance unit |
|---|---|---|
| Strong 6.x | `Weight (kg)` → kg | `Distance (meters)` → m |
| Strong legacy | per-row `Weight Unit` column | per-row `Distance Unit` column |
| Strong classic | Ask: "Were these weights in kg or lb?", defaulting to the app's unit and showing one sample row (e.g. "Bench Press (Barbell): 225 × 5") | Same answer: kg means km, lb means mi [weak] |
| Hevy | from the column name | from the column name |

### 11.4 Exercise matching (`lib/services/import/exercise_matcher.dart`)
For each unique external name:

1. **A saved alias** (`exercise_aliases`) is accepted.
2. **An exact name match** (case-insensitive) is accepted.
3. **Split `Name (Equipment)`** with `^(.*?)\s*\(([^)]+)\)\s*$`.
   - The hint maps to Barbell, Dumbbell, Machine, Cable, Bodyweight, Band, Kettlebell, EZ bar, Smith (→ Machine plus the word "smith"), Weighted (→ bodyweight tracking), Assisted (→ assisted tracking only) or Cardio.
   - Then run §6 search on the base name plus the equipment word, with +25 when the equipment matches.
4. **Built-in `kKnownAliases`** for about 40 common Strong/Hevy names, all verified to exist in the asset:

   | External name | Our exercise |
   |---|---|
   | Bench Press (Barbell) | seed-bench-press |
   | Squat (Barbell) | seed-back-squat |
   | Deadlift (Barbell) | fedb-Barbell_Deadlift |
   | Pull Up | fedb-Pullups |
   | Chin Up | fedb-Chin-Up |
   | Plank | fedb-Plank |
   | Running | fedb-Running_Treadmill |
   | Romanian Deadlift (Barbell) | fedb-Romanian_Deadlift |
   | Lat Pulldown (Cable) | seed-lat-pulldown |
   | Overhead Press (Barbell) | seed-overhead-press |

5. **Status:**
   - **Matched:** all base terms are in the name, the equipment matches, and the top candidate leads the second by at least 15 points.
   - **Check:** the top candidate is pre-selected and shown in amber.
   - **New custom:** muscle group guessed from keywords (press/fly → Chest, row/pull/lat → Back, squat/lunge/leg/calf/deadlift → Legs, lateral/overhead/shoulder → Shoulders, curl/tricep/extension → Arms, crunch/plank/ab → Core). Tracking is inferred from the data:
     - all reps 0 with seconds above 0 → duration
     - distance above 0 → cardio
     - all weights 0 with reps → bodyweight
     - otherwise weightReps
6. **Assisted guard.** A "(Assisted)" name only matches assisted-tracking exercises. Otherwise the assistance weight would be read as *added* weight, flipping the sign.

`ImportMappingScreen` lists each row as "external name (n sets) → our exercise", with a status chip and a "Needs check (7)" filter. Tapping a row opens `ExerciseLibraryScreen` in pick mode for a single choice. Confirmed choices are saved as aliases.

### 11.5 Write (`lib/services/import/import_service.dart`)
- Chunks of 100 workouts, each in a `db.transaction` using `batch`, with a `LinearProgressIndicator`. Cancel stops after the current chunk.
- `import_batch` = a UUID per run.
- `import_key = '<source>:<startLocalIso>|<title>'`. Sessions insert with `ConflictAlgorithm.ignore`; if a session is ignored (already imported), its sets are skipped.
- **Session fields:**
  - `name` = the workout title
  - `notes` = the workout notes, plus per-exercise notes as "Bench: …"
  - `finished_at` = end time, or start plus duration
  - `duration_seconds` = the parsed duration, or 0. History shows "—" for 0.
  - `routine_id` = NULL
- **Set fields:**
  - `set_number` follows file order per exercise
  - `set_type` is mapped
  - weight converted to kg
  - `superset_group` from Hevy's `superset_id`
  - `side` and `logged_at` are NULL
- **Rows skipped and reported:**
  - reps above 999
  - weight above 2000 kg
  - no metric at all
  - Rest Timer and Note rows
- RPE outside 1–10 becomes NULL.

### 11.6 After import
- A report: "Imported 655 workouts, 20,102 sets · skipped 305 rows · 12 exercises created". Large Strong histories look like this one (655 workouts, 20,407 rows) [web].
- **Undo import** runs `DELETE FROM workout_sessions WHERE import_batch = ?`; sets cascade.
- **Create routines from frequent workouts:** for titles seen 3 or more times, build a routine from the latest session with that title (`RoutineFromSession`). Neither app exports templates [syn].
- Reload `HistoryStore` and `LibraryStore`.

### 11.7 Edge cases
- Re-importing the same file adds 0 workouts.
- Two workouts with the same minute and title merge. Accepted.
- Huge files: parsing in the isolate keeps the UI responsive; database writes stay async on the main isolate.
- Non-English Hevy months: error message plus a help link.
- A file picked as .txt: sniff the content, don't rely on the extension. Use `FileType.any`, because filtering by custom extension on Android is unreliable.
- **file_picker** is a new dependency. On Android it uses the Storage Access Framework, so no storage permission is needed.
- Everything goes into the device database, which has no `user_id` [arch].

### 11.8 Tests
Fixtures in `test/fixtures/import/`: `strong_classic.csv`, `strong_6x_semicolon.csv`, `strong_legacy_units.csv`, `hevy_kg.csv`, `hevy_lbs.csv`. They are built from the headers above.
- **Parser:** every variant; W, D and F mapping; Rest Timer rows skipped; all three duration formats; dates; `Workout #` never used as the name; units from parentheses; decimal comma.
- **Matcher:** the `kKnownAliases` hits; Assisted guard; muscle guess.
- **Service, end to end** on an in-memory database: dedupe on re-import, alias reuse, undo, skipped-row counts.
- **Acceptance before release:** one real export from each app (the student's own or a volunteer's, anonymized) must import cleanly. The Strong 6.x Set Order values and classic Distance units are the least certain.

**Effort: L.**

---

## 12. Backup and restore (local file)

### 12.1 Why not copy the database file
- `VACUUM INTO` doesn't exist on Android API below 30, which runs older system SQLite.
- Copying an open WAL database file is unsafe.

### 12.2 Format
`lib/services/backup_service.dart` writes gzip JSON with `dart:io`'s `GZipCodec` as `workout_tracker_2026-10-06.wtbackup`:

```json
{"format":"workout_tracker_backup","version":1,"schema_version":4,"created_at":"…","app_version":"1.0.0+1",
 "prefs":{"settings.unit":"kg", "...":"..."},
 "data":{"exercises_custom":[…],"exercise_overrides":[{"id":…,"notes":…,"is_unilateral":…,"weaker_side":…,
   "archived_at":…,"weight_step_kg":…,"tracking":…,"bodyweight_factor":…,"load_count":…,"machine_photo_url":…}],
   "routines":[…],"routine_exercises":[…],"workout_sessions":[…],"set_entries":[…],"goals":[…],
   "user_profile":[…],"body_measurements":[…],"exercise_aliases":[…]}}
```

- Rows are the raw `toMap()` output.
- Excluded:
  - the `users` table (password hashes),
  - the `auth.*` prefs,
  - the demo image cache,
  - machine photos in v1. Their paths stay, and `PhotoService.resolve` already falls back to an icon when the file is missing.

### 12.3 Restore
- `schema_version` above ours: refuse with "Update the app first". Older versions run Dart row upgraders.
- **Replace** (default):
  - First write a safety backup to `documents/backups/pre-restore-<ts>.wtbackup`.
  - In one transaction: delete `set_entries`, `workout_sessions`, `routine_exercises`, `routines`, `goals`, `body_measurements`, `exercise_aliases` and custom exercises; reset the override fields on library rows.
  - Insert in this order: custom exercises, overrides, routines, routine items, sessions, sets, goals, profile, measurements, aliases.
  - Any constraint failure rolls everything back, with a message naming the table and row.
- **Merge:** `ConflictAlgorithm.ignore` by UUID. This works across devices because ids are UUIDs. Overrides apply only where the local value is NULL.
- Afterwards, reload every store.
- If an interrupted workout exists, warn that it will be replaced.

### 12.4 Settings > Data
- Back up to file (shared like §9.3)
- Restore from file
- Last backup: <date>
- **Auto local copy:** weekly, keeping the last 4 in `documents/backups/`. This protects against corruption, not against losing the phone.
- **Home nudge:** if there are at least 10 workouts and no backup for 30 days, show a dismissible nudge, once per 30 days. Never nag [syn §4].

### 12.5 Android Auto Backup (S, a free safety net)
`allowBackup` isn't set in the manifest, so it defaults to true. Add:
- `android:dataExtractionRules="@xml/data_extraction_rules"` (API 31+)
- `android:fullBackupContent="@xml/backup_rules"` (API 30 and below)

Include the `database` and `sharedpref` domains and `file/app_flutter/machine_photos`. Exclude `file/app_flutter/demos`. Verify on a device; Auto Backup timing isn't guaranteed. Don't market it as a feature.

### 12.6 Tests
- Back up, wipe, restore: row counts and a per-table checksum match.
- Newer schema is refused.
- Merge ignores duplicates.
- The safety file is created.
- A corrupt file leaves the data unchanged.

**Effort: M.**

---

## 13. Custom exercises: rename, hide, delete, merge

### 13.1 `LibraryStore` methods
- `updateCustom(id, {name, muscleGroup, equipmentType, tracking, primaryMuscles})`: custom exercises only. Name is non-empty and at most 80 characters. A duplicate of another custom name is blocked; a duplicate of a library name gets a warning.
- `setArchived(id, bool)`: any exercise, library or custom. Hidden exercises leave search and pickers but stay in history and Trends. The library gets a "Hidden" chip to restore them.
- `deleteCustom(id)`: only when no `set_entries`, `routine_exercises` or `goals` reference it. FK RESTRICT enforces this anyway; check first for a friendly message. Also deletes the machine photo file.
- `mergeCustom(fromId, intoId)`, in one transaction:
  - re-point `set_entries`; in sessions that contain both exercises, add `max(set_number of into)` to the moved sets so numbers don't collide;
  - re-point `routine_exercises`; if a routine contains both, delete the `from` item;
  - re-point goals and aliases;
  - delete `from`.

### 13.2 UI
- The details sheet header gets a ⋮ menu: Rename… (custom), Merge into… (custom; opens the library picker), Hide from library, Delete (custom and unused).
- Destructive items are hidden when the sheet is opened from an active session, because a deleted exercise there would make logging fail on the foreign key.
- The new and edit form gains Tracking (`SegmentedButton`, a course concept not used yet [lect]) and an optional Main muscle (§19).

### 13.3 Tests
- Rename is reflected in history names.
- Deleting a referenced exercise is blocked.
- Merge renumbers within a shared session and de-duplicates routine items.
- Archived exercises are excluded from search.

**Effort: S, with merge M.**

---

## 14. Timed, duration and distance exercises

### 14.1 Tracking and storage
Tracking comes from `exercises.tracking` (§2.5). Storage uses `duration_seconds`, `distance_m` and reps 0 (§2.3).

### 14.2 Draft panel by tracking
| Tracking | Draft panel |
|---|---|
| bodyweight | Reps stepper, plus "+ Add weight" (collapsed; stored as added weight) |
| assisted | Reps, plus Assistance (kg; shown as "−20") |
| duration | Time stepper (±5 s; tap to type mm:ss), plus an optional collapsed weight |
| cardio | Distance (±0.1 km or mi; tap to type), plus Time (h:mm:ss); shows pace "5:06 /km" |

**Hold timer for duration exercises** (`lib/state/hold_timer.dart`):
- The primary button reads "Start 0:45 hold". While running, the row shows a count-up "0:23 / 0:45" and the button becomes **Done**, which logs the elapsed time.
- `heavyImpact` fires when the target is reached; the user can keep going past it.
- A secondary text button, "Log without timer", logs the stepper value.
- The timer uses the wall clock and pauses with the workout.

### 14.3 Routine builder
Target fields change by tracking: Sets plus Time, or Distance plus Time. At least one is required, matching the row CHECK.

### 14.4 Validation in `beginLog`
- Reps-based tracking: reps 1–999 and weight 0–2000.
- Duration: 1–10,800 s.
- Cardio: distance above 0 or duration above 0; distance at most 1,000 km.

### 14.5 Display, stats and export
- Formats as in §4.4.
- Volume counts only weight-based tracking (§17).
- Duration sets count as hard sets; cardio doesn't (§19).
- CSV columns are `duration_seconds` and `distance_m`.
- **Distance unit:** km when weight is kg, mi when weight is lb. Add a separate setting later only if users ask.

### 14.6 Edge cases
- Changing a custom exercise's tracking after history exists: old sets render from whichever columns are non-null.
- Starting a hold, then logging another exercise: the hold keeps running on its own card.

### 14.7 Tests
- The controller rejects invalid timed sets and accepts valid ones.
- The hold timer logs elapsed seconds (fake clock).
- PR duration kind.
- Export columns.

**Effort: M.**

---

## 15. Supersets and circuits

### 15.1 Data
- `routine_exercises.superset_group`: members are contiguous in `order_in_routine`.
- `set_entries.superset_group`: so freeform groups can be restored when a workout is resumed, and so they can be exported.

### 15.2 Routine builder
- A chain-link toggle sits between adjacent cards and stores `_Draft.linkedToNext`.
- On save, contiguous linked runs of 2 or more get ids 0, 1, 2…
- Dragging a card out of a run unlinks it.
- A run shows one "Rest after round" stepper. Save writes that value to every member, so `rest_seconds` is identical across the group.
- Labels: A1, A2… A group of 3 or more is called a "Circuit".

### 15.3 During the session
- Card ⋮ has "Superset with…", which picks another session exercise and moves it next to this one, and "Remove from superset".
- Grouped cards get a coloured left rail and a header: "Superset A · rest 2:00 after each round".

### 15.4 Rotation and rest (computed in `beginLog`)
```
r = M.completedSets            // after the new set; warm-up and drop sets never rotate
next = first member after M (cyclic) with !targetMet && completedSets < r
if next != null: restSeconds = null; focusNext = next          // no rest between members
else:            restSeconds = groupRest; focusNext = first member with !targetMet   // end of round
```
- `Scrollable.ensureVisible(nextKey.currentContext!, alignment: 0.1)`, with no animation when reduced motion is on.
- A single-side member only counts after both sides; the existing "no rest after the first side" rule still applies.
- Members with unequal targets: once B has met its target, A's remaining sets get normal rest after each set.
- Freeform groups have no targets, so rounds continue indefinitely.
- Logging out of order is allowed; rotation is recomputed after every log.
- This avoids Strong's Android bug where the first exercise's timer stops when the second is checked, and its awkward rest-after-the-whole-superset setup [comp].

### 15.5 Edge cases
- Removing an empty member dissolves a 2-member group.
- Resume rebuilds groups from routine items, then from the sets' `superset_group`.
- History detail draws a bracket.
- CSV `superset_group` maps to Hevy's `superset_id`.

### 15.6 Tests
In `test/services/active_session_test.dart`:
- A then B, then rest.
- Unequal targets.
- A unilateral member.
- Warm-ups don't rotate.
- A freeform group survives resume.
- The builder assigns contiguous ids after reordering.

**Effort: M/L.**

---

## 16. Body-measurement history

### 16.1 Data
- Table: §2.3.
- `lib/db/repositories/body_repository.dart` with `list(kind)`, `insert`, `update` and `delete`.
- `lib/state/body_store.dart`, a `ChangeNotifier` added in `main.dart`, exposing:
  - `latest(kind)`
  - `BodyweightTimeline weightTimeline` with `at(DateTime)`: the latest measurement on or before the date; otherwise the earliest after it; otherwise `user_profile.weight_kg`; otherwise null.

### 16.2 `BodyScreen` (`/body`)
- Reached from Trends > Body and from Settings.
- Weight card: latest value, change over 30 days, and a sparkline (`charts.dart` SparkLine).
- Other kinds sit under an `ExpansionTile` "More measurements", which is a course concept not used yet [lect].
- History list with swipe-to-delete and Undo, and tap to edit.
- **Add sheet:**
  - kind as `ChoiceChip`s,
  - value via §B2 number entry,
  - date via `showDatePicker` (default today, `lastDate: now`),
  - note.
- `FloatingActionButton.extended('Log measurement')`. This needs the `GlassScaffold.floatingActionButton` slot from the lectures plan; otherwise use a header button.

### 16.3 Settings
The Body profile weight field (`settings_screen.dart:380-470`) becomes "Body weight 82.4 kg · Oct 1 · Log". Height stays in `user_profile`.

### 16.4 Units and storage choices
- **Units:** lb weight and inches when the unit is lb. Storage is always kg and cm.
- **Why SQLite and not Hive:** measurements join with sets by date for bodyweight volume (§17), so they are relational and belong in SQLite. Progress photos, if built, go in the Hive box planned in [lect] (tension 1).
- **Free tier:** every measurement kind is free. Hevy's free tier allows only bodyweight and waist [syn].

### 16.5 Tests
- CRUD.
- The CHECKs.
- `weightTimeline.at` for before, between and after measurements.
- Migration copies the profile weight.

**Effort: M.**

---

## 17. Volume and PR rules, including bodyweight exercises (`lib/services/stats/volume_rules.dart`)

```dart
class VolumeRules {
  static double? effectiveLoadKg(SetEntry s, Exercise e, double? bwKg) => switch (e.tracking) {
    ExerciseTracking.weightReps => s.actualWeight,
    ExerciseTracking.bodyweight => (bwKg != null && e.bodyweightFactor > 0 ? bwKg * e.bodyweightFactor : 0) + s.actualWeight,
    ExerciseTracking.assisted   => (bwKg == null || e.bodyweightFactor == 0) ? null
                                   : max(0, bwKg * e.bodyweightFactor - s.actualWeight),
    _ => null,                                   // duration, cardio: no load volume
  };
  static double volumeKg(SetEntry s, Exercise e, double? bwKg) => !s.setType.countsForVolume ? 0
      : (effectiveLoadKg(s, e, bwKg) ?? 0) * s.actualReps * e.loadCount;
}
```

### 17.1 Inputs
- `bwKg` = `BodyStore.weightTimeline.at(session.date)`.
- Setting `settings.bodyweightInVolume` (default true). When off, the bodyweight factor is treated as 0.

### 17.2 `bodyweight_factor` defaults (§2.5)
| Exercises | Factor |
|---|---|
| Pull-up, chin-up, dip | 1.0 |
| Push-ups | 0.65 [weak] |
| Everything else (crunches, hyperextensions…) | 0, so they never get "bodyweight added", Strong's quirk [comp] |

The details sheet shows the rule ("Counts 65% of your body weight plus added weight") with chips 0 / 50 / 65 / 100% to edit it.

### 17.3 `load_count`
A toggle on dumbbell exercises: "Weight is per dumbbell (count ×2 in volume)". It addresses Hevy's per-hand vs total complaint [comp].
- Default 1, so existing totals don't change.
- It affects volume only. PRs and e1RM stay per dumbbell, which is what's written on the dumbbell.

### 17.4 Consumers
- `ActiveSessionController.totalVolume` (`:92-93`)
- `StatsService.totalVolume`, `weeklyVolume`, `volumeByMuscleGroup`
- Home's this-week tile
- The session tile

All switch from `SetEntry.volume` to `VolumeRules`. Volume is recomputed when read, so editing a bodyweight entry updates history automatically.

### 17.5 PRs and Trends
- PRs (§8) use the effective load for e1RM and weight PRs only when it is non-null and above 0. Otherwise the reps-based PR kinds apply.
- Trends' 1RM chip row hides exercises with no e1RM data and shows "No data for this exercise yet" instead of an empty chart (`charts.dart:170`) [uxOther].

### 17.6 Tests
- Pull-ups with a body weight logged.
- Without a body weight.
- Assisted.
- `load_count = 2`.
- Warm-ups give 0.
- The bodyweight timeline at a date.
- The setting switched off.

**Effort: S once §16 exists.**

---

## 18. Rep-max table to 20 reps, and the Exercise records screen

### 18.1 Stats function

```dart
static List<RepMax?> repMaxTable({required String exerciseId, required List<WorkoutSession> sessions,
  required Map<String, List<SetEntry>> setsBySession, required Exercise exercise,
  BodyweightTimeline? bw, int maxReps = 20});
class RepMax { final int reps; final double loadKg; final int fromReps; final DateTime date; }
```

- `rm[r]` = the heaviest load in any PR-eligible set with **at least r reps**, so the table never decreases.
- Show "(from 6 reps)" when `fromReps > r`.
- Empty rows show a grey estimate: `e1RM / (1 + r/30)` (inverse Epley).

### 18.2 `ExerciseRecordsScreen` (`/exercise-records`, argument `exerciseId`)
Uses `DefaultTabController(length: 3)` and `TabBar`, a course concept not used yet [lect]. Tabs:
- **History:** this exercise's sets from past sessions, newest first. Answers "when did I last squat?" [uxOther].
- **Records:** the rep-max table, plus the PR list (heaviest, best e1RM, most reps, longest hold), each with its own date.
- **Chart:** the e1RM sparkline moved here from Trends.

Entry points:
- tapping a PR row in Trends (it does nothing today [uxOther]),
- "History & records" in the details sheet,
- the session card ⋮ menu.

### 18.3 Tests
- Monotonic "at least r reps" semantics.
- Rows 13–20 are filled from high-rep sets.
- Estimates only fill empty rows.
- Warm-ups and drops are excluded.

**Effort: M.**

---

## 19. Weekly hard sets per muscle

### 19.1 Rules

```dart
static Map<MuscleBucket, double> weeklyHardSets({required List<WorkoutSession> sessions,
  required Map<String, List<SetEntry>> setsBySession, required Map<String, Exercise> exercises,
  required DateTime weekStart});
```

- **Hard set:** `setType.countsAsHardSet`, and `rpe == null || rpe >= 6`, and tracking is not cardio.
- A single-side pair counts once (group by set number, as `StatsService.setCount` already does at `:19-20`).
- Each primary muscle gets +1.0; each secondary muscle gets +0.5 (a common convention; judgment call).

### 19.2 Buckets
- Built from free-exercise-db's 17 muscles: Chest, Back (lats and middle back), Lower back, Traps and neck, Shoulders, Biceps, Triceps, Forearms, Quads, Hamstrings, Glutes, Hips (adductors and abductors), Calves, Abs.
- Exercises without fine-grained muscle data (old custom exercises) fall back to their coarse group: Chest, Back, Shoulders, Abs, "Legs (unspecified)" or "Arms (unspecified)".
- The new custom form's optional Main muscle (§13) fills `primary_muscles`.

### 19.3 UI
A Trends card, "Hard sets per muscle":
- Uses `HorizontalBars` (`charts.dart`).
- A `SegmentedButton`: This week so far / Last week / 4-week average.
- A shaded band at 10–20 sets. That range is commonly cited general guidance, not sourced in our research [weak]. The levels design may change the band by level.
- Text per bar: "Below range", "In range" or "Above range".

Make this the default metric over the raw kg-by-muscle chart, which always favours legs [uxOther]. Keep kg as a toggle.

### 19.4 Tests
- Secondary muscles count 0.5.
- Warm-ups, drops and RPE below 6 are excluded.
- A unilateral pair counts once.
- Coarse fallback buckets.
- A partial current week.

**Effort: M, including the importer re-run in §2.5.**

---

## 20. Cross-cutting

### 20.1 New files
**Services:**
- `lib/services/previous_performance.dart`, `prefill_policy.dart`, `session_clock.dart`, `exercise_search.dart`
- `pr_service.dart`, `routine_diff.dart`, `backup_service.dart`
- `stats/volume_rules.dart`
- `export/csv_exporter.dart`
- `import/workout_csv_parser.dart`, `import/exercise_matcher.dart`, `import/import_service.dart`
- `lib/utils/csv.dart`

**Models:**
- `lib/models/set_type.dart`, `exercise_tracking.dart`, `body_measurement.dart`

**Data and state:**
- `lib/db/repositories/body_repository.dart`, `alias_repository.dart`
- `lib/state/body_store.dart`, `hold_timer.dart`

**Widgets:**
- `lib/widgets/number_entry.dart`, `set_edit_sheet.dart`
- `lib/widgets/session/` (`set_table.dart`, `draft_panel.dart`, `rpe_row.dart`, `pr_banner.dart`, `superset_frame.dart`)

**Screens:**
- `lib/screens/workout_summary_screen.dart`, `body_screen.dart`, `exercise_records_screen.dart`
- `lib/screens/import/` (`import_screen.dart`, `import_mapping_screen.dart`, `import_result_screen.dart`)

### 20.2 New dependencies
- `share_plus` and `file_picker`. Add both with `flutter pub add` and confirm they resolve on Flutter 3.32 / Dart 3.8.
- Everything else uses the SDK: `dart:io` GZip, `Isolate.run`.

### 20.3 New SharedPreferences keys
| Key | Values | Default |
|---|---|---|
| `settings.prefillFrom` | `lastTime` / `routineTarget` | `lastTime` |
| `settings.previousSource` | `routineFirst` / `anyWorkout` | `routineFirst` |
| `settings.warmupRestSeconds` | seconds | 60 |
| `settings.bodyweightInVolume` | bool | true |
| `data.lastBackupAt` | epoch ms | — |
| `data.backupNudgeDismissedAt` | epoch ms | — |

### 20.4 Course concepts made visible ([lect] marks these as not used today)
| Concept | Where |
|---|---|
| App lifecycle (`WidgetsBindingObserver`) | Pause and away-time handling (§5.3) |
| `showDatePicker` and `showTimePicker` | Edit session timing (§5.6), measurement date (§16) |
| `DefaultTabController` / `TabBar` | Exercise records screen (§18) |
| Radio and Checkbox | Finish-flow modes, "Remove skipped" (§10) |
| `Slider.adaptive` | RPE half points in the edit sheet (§B3) |
| `ChoiceChip`, `SegmentedButton`, `Badge`, `ExpansionTile` | §7, §13 and §19, §8, §16 |
| `FloatingActionButton.extended` | Body screen (§16) |
| Named routes with arguments | `/summary`, `/body`, `/exercise-records`, `/import` (if the routes migration lands) |
| Lab 2 "score → % → threshold result screen" | Summary screen (§8.5) |
| sqflite transactions, CHECKs, partial index, table rebuild migration | §2, §11, §12 |
| SharedPreferences | §20.3 |

### 20.5 Coordination with the other design docs
- **Rest-timer design:**
  - Share the one v4 migration.
  - Its timer needs `pause()` / `resume()`.
  - It owns warm-up rest and the drop-set skip (§7.4) and round-end rest for supersets (§15.4).
  - Share one lifecycle observer.
- **Onboarding and levels design:**
  - The importer re-run adds `level` and `mechanic`.
  - The level decides whether the RPE row is shown.
  - Progression plugs into `seedFor` (§4.3).
  - Hard-set bands can vary by level.
- **Lectures plan:**
  - `GlassScaffold` needs a FAB slot.
  - Named routes.
  - Hive only for favourites and progress photos, never for measurements.
- **Multi-user scoping** [arch]: backup, restore and import act on the shared device database. Decide on single-user vs `user_id` scoping before shipping "Replace all data".

### 20.6 Not verified yet
1. Strong 6.x Set Order values (W/D/F and Rest Timer) and the classic Distance unit. This needs a real 2026 export from both iOS and Android.
2. Whether Hevy's Strong importer accepts our Strong-compatible file. Test it by hand before marketing it.
3. The 0.65 push-up factor, the 0.5 weight for secondary muscles, the 10–20 set band and the 5 kg default machine step are judgment calls. Each is shown to the user and editable.
4. The share_plus and file_picker API versions.
5. Android Auto Backup behaviour on a real device.

**Sources [web]:**
- [Taper: export Strong data](https://thetaperapp.com/articles/how-to-export-strong-data/)
- [Taper: export Hevy data](https://thetaperapp.com/articles/how-to-export-hevy-data/)
- [openGym #394 (Strong 6.2.4+ header)](https://github.com/DuarteSantos8/openGym/issues/394)
- [openGym #302](https://github.com/DuarteSantos8/openGym/issues/302)
- [Hevy export sample](https://github.com/matanabudy/workout-data-sync/blob/main/examples/hevy_export_sample.csv)
- [jim PR #293 (Strong/Hevy parser and fixtures)](https://github.com/traxon99/jim/pull/293)
- [free-exercise-db dataset](https://github.com/yuhonas/free-exercise-db)

Scratch work (the search simulation script, a copy of the free-exercise-db JSON and the reference parser source) is in `/private/tmp/claude-501/-Users-omaric-Desktop-Semester-9-Mobile-Application-Development/c59669f9-7283-4aa1-91af-2ce165b1047b/scratchpad/sim/` and `.../scratchpad/csvref/`. Nothing in the project changed.