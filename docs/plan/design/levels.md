# Experience levels: verdict and merged design

**Status:** design only. Nothing was written to `/Users/omaric/Developer/workout_tracker` or to the course folder. The only file I wrote was a throwaway SQLite database in the scratchpad, used to test the migration in §4.2.

I checked the claims below against the code: schema v3 (`lib/db/database_helper.dart:24`), and the 866 library exercises plus 10 seed exercises in `assets/data/exercises.json` and `lib/db/seed_data.dart`. Every exercise ID used in this document exists in one of those two files.

---

## 1. Verdict

### 1.1 Scores (1-10)

| Criterion | D1 Progressive disclosure | D2 Guided coach | Deciding evidence |
|---|---|---|---|
| Beginner success (time to first set, confidence) | 8 | 9 | **D2:** adds in-session weight calibration, effort rated after the set, one-line form cues, swaps and a summary screen. **D1:** asks 3 questions (6 taps vs D2's 7), puts machines first and uses plain language. D2 costs one extra question. |
| Advanced speed (no bloat) | 6 | 8 | **D1:** an Advanced user gets nothing new. Drafts keep the static routine target (D1 §9 plumbing), so an advanced user re-dials every set; this misses table stake #1. **D2:** PREV column, keypad with Next, "complete remaining". It does add set-type and block chrome. |
| Code maintainability (one data model, few forks) | 9 | 5 | **D1:** one widget tree behind `FeatureGate`, one defaults resolver, no data migration. **D2:** three exercise-card classes, three Home layouts and three Trends tab sets, plus scheme and cycle machinery before the basics ship. |
| Ease of growing between levels | 9 | 5 | **D1:** overrides survive a level change, a "More options" reveal on each card, `progression IS NULL` inherits the level's rule. **D2:** clears all overrides on a level change, and every level is a different layout to relearn. That contradicts its own "redesigns push users away" evidence. |
| Differentiation vs competitors | 7 | 9 | **D2:** calibration, a top-set e1RM with the formula disclosed, RIR, equipment-aware swaps. **D1:** free programs with explained progression, but little for advanced lifters. |
| Course-concept fit | 8 | 9 | **D2:** each onboarding step is a named route with `arguments`, an FK with `ON DELETE SET NULL`, TabBar, Checkbox, a summary screen with Lab 2 thresholds. **D1:** prefs `getKeys`/`remove`, `List<Map>` questions, readiness bands. |
| **Total** | **47** | **45** | |

**Winner and base: D1.** For a level system, maintainability and moving between levels matter most: a student has to maintain it, and users have to move up without relearning the app.

**Grafted from D2:**
- Effort rated after the set, with Easy/Good/Hard for beginners and RIR for advanced, stored in the existing `rpe` column.
- Prefill from the previous session.
- Rule resolution by equipment: beginners get linear only on barbell lifts.
- Calibration for beginners on an exercise with no history.
- `programs` table.
- `set_type` and `target_rpe` columns.
- Swap groups and short form cues.
- Workout summary screen.
- Level-up prompt only on the summary screen.
- One named route per onboarding step.
- Dumbbell and machine step preferences.
- A TabBar in Trends, with the same tabs at every level.

### 1.2 Defects found while verifying (each corrected in §2 onward)

| Design | Defect | Evidence |
|---|---|---|
| D1 | At Intermediate and Advanced, drafts stay at the static routine target. This keeps the uxLog "high" prefill gap. | `active_session_controller.dart:95-101` |
| D1 | The reference weight is the heaviest set of the last session. One heavier top set makes every session a "miss", and three of them trigger a false deload. | D1 §9 |
| D1 | Beginner machine and dumbbell lifts default to linear progression at a fixed 3×10. Going from a 5 to a 7.5 kg dumbbell is a 50% jump, and stacks move in 5 kg steps, so users loop between misses and deloads. | equipment: `exercises.json` |
| D1 | It says `_lastSets` "counts unfinished sessions". That is wrong: `HistoryStore.sessions` holds finished sessions only. The real problem is that it keeps one set per exercise (the newest session's last set, often a back-off set), not values per set number. | `history_store.dart:39`, `workout_launcher.dart:46-54` |
| D1 | RPE stays on the pre-log draft row, which keeps the bug where the RPE lands on the *next* set. | `active_session_controller.dart:212, 226`; help text `active_session_screen.dart:751-754` |
| D1 | `activeProgramId` lives in prefs but points at database rows, so the two stores have to be reconciled by hand when routines are deleted. | D1 §3.1, §11 |
| D1 | For legacy users who never changed rest, rest for new compound items silently moves from 90 to 120 s (D1 copies the old key only when it exists). | `settings_controller.dart:18` |
| D1 | The level-up card sits on Home with a badge, which is a nag on app open. | sentiment: forced AI, nagging |
| D2 | Prefs are scoped per user while every table is device-wide. A second account sees the first account's routines with a different level. | `database_helper.dart:99`, `auth_controller.dart:23` |
| D2 | Changing level deletes every `override.*` key, which punishes exploring. | D2 §2.2 |
| D2 | It auto-opens the demo sheet in the middle of a workout. | D2 §7.2 |
| Both | The `progression` CHECK lists only part of the planned rule set (D1 has no `top_set`, D2 has no `rpe`). SQLite cannot change a CHECK without rebuilding the table, so every rule we plan must be listed now. | SQLite ALTER limits |
| Both | The schema parity test compares `PRAGMA table_info`, which includes column position (`cid`). New columns must be appended at the end of each `CREATE TABLE`, in the same order as the ALTERs. | §4.2 |

**Library facts that affect the programs:**
- Goblet Squat is tagged **Kettlebell**, so it needs an explicit `increment_kg 2.5`.
- Barbell Deadlift is tagged **Back**, so lower-body detection has to check the name.
- Dumbbell Floor Press is tagged **Arms**.
- Bodyweight Walking Lunge has equipment **Other** and is unilateral.
- Pullups and Chin-Up are tagged **Bodyweight**.
- Dead Bug is **not** unilateral.

---

## 2. Final design: decisions in one screen

1. **A level is a preset, not a mode.** `ExperienceLevel {beginner, intermediate, advanced}` selects a `LevelPreset`: 16 boolean `Feature` flags, plus `LevelDefaults` (rest, new-item sets and reps, default rule, effort scale).
   - The effective value is `override ?? preset[level]`.
   - Overrides survive level changes. `setFeature(f, v)` removes the override key when `v` equals the preset value.
2. **Intermediate is today's UI.** Legacy installs are mapped to Intermediate with today's 90 s rest, so they see no visible change.
3. **Hidden does not mean deleted.** A flag hides an input, never its data. Hidden non-default values show read-only, and a "More options" link on the card reveals them for that card.
4. **Changing level never rewrites the database.** Items whose `progression IS NULL` resolve their rule from the current level.
5. **Where state lives:**
   - Level, flags and defaults: SharedPreferences, device-wide, under `training.*`, all built by one `_k()` key builder.
   - Enrolled programs, rep ranges, rules and set types: SQLite v4.
   - Suggestions and readiness: computed when read and never stored (the `StatsService` pattern).
6. **Prefill policy, the same for every level:**
   - The draft comes from the previous session, matched by set number, and falls back to the routine target.
   - Beginners (`autoApplyProgression`) get the suggestion as the draft instead, with Undo.
   - Everyone else gets a suggestion chip.
7. **Effort is rated after the set, on the set just logged,** using one `rpe` column:
   - Easy/Good/Hard is stored as 6 / 8 / 9.5.
   - RIR is stored as `10 − rir`.
8. **Onboarding:** 3 questions, then a "Your plan" page. Each step is a named route. It ends in a workout or on Home, never at a paywall. Target: 6 taps or fewer to "Log set 1".
9. **Level-up is suggested, never automatic.** A pure `LevelAdvisor` produces a score from 0 to 100. The prompt appears only on the workout summary screen.
10. **All of it is free.** If a Pro tier ever ships, it is gated by a separate `Entitlements` check, never by a `Feature` flag.

---

## 3. Verified code facts this design depends on

| Fact | Where |
|---|---|
| Schema v3. Migrations are a map keyed by target version. The `CREATE TABLE` list is maintained by hand. The library is re-seeded only when upgrading from below v3. | `database_helper.dart:24, 62-97, 99-185` |
| `applyTo` inserts with `ConflictAlgorithm.ignore`, so new metadata needs an `UPDATE` pass. | `library_seed.dart:55-70` |
| The importer drops `level`, `category` and `mechanic`. The `seeds` dict keeps only `instructions` and `images`. | `tool/import_exercises.py:47-60` |
| AuthGate is a two-way switch with `home: AuthGate`, and there are no named routes. | `app.dart:32, 44-57` |
| Prefs keys: `settings.theme/unit/backdrop/defaultRestSeconds/restAlerts` and `auth.currentUserId`. | `settings_controller.dart:21-25`, `auth_controller.dart:23` |
| The 90 s default is repeated in several places. | `routine_exercise.dart:16`, `rest_timer_controller.dart:15`, `active_session_controller.dart:86, 109, 140` |
| Rest limits disagree: 15..600 in the UI, 0..900 in the database. | `rest_timer_controller.dart:20-21`, `common.dart:479`, `database_helper.dart:130` |
| Builder defaults for an added exercise: 3 × 10 at weight `'0'`. The builder parses with `int.parse` (crashes off screen). | `routine_builder_screen.dart:132-137, 173-175` |
| `RoutineRepository.save` updates only `name` on an existing routine, then deletes and re-inserts the items with new UUIDs. | `routine_repository.dart:44-61` |
| Routines are ordered by `created_at DESC`, so PPL shows reversed. | `routine_repository.dart:14` |
| A session can't hold the same exercise twice: `addExercise` returns early, and `resume` attaches sets to the first match. | `active_session_controller.dart:173, 148` |
| Freeform draft reps = 10; the RPE comes from the draft and is cleared after logging. | `active_session_controller.dart:177, 212, 226` |
| `SessionRepository.updateSet` exists (it updates reps, weight and rpe). | `session_repository.dart:43-48` |
| Gated blocks: rest chip, barbell loadout, RPE row. Rest starts at `_log`. | `active_session_screen.dart:630, 646-649, 680-715, 472` |
| Finish ends with a snackbar instead of a summary screen. | `active_session_screen.dart:107-109` |
| Home features the routine done most recently. | `home_screen.dart:194-201` |
| Trends: tiles, weekly chart, muscle-group chart, 1RM chart, PRs, `_GoalsSection`. | `trends_screen.dart:92-120, 128, 162, 181, 227, 255/315` |
| The History edit sheet has its own RPE chips. | `session_tile.dart:297-303` |
| `GoalStore.add({type, targetValue, exerciseId})`. | `goal_store.dart:20-31` |
| Bodyweight sets at 0 kg give 0 volume and 0 e1RM. | `stats_service.dart:12-16` |
| `RestAlertService._ensurePermission` is private and runs on the first rest. | `rest_alert_service.dart:42-57` |
| The v4 SQL in §4.2 runs on sqlite 3.51 with FKs on. A bad range, a bad rule and a dangling `program_id` are all rejected. Deleting a program sets `routines.program_id` to NULL. `set_type` backfills to `'normal'`. | scratchpad test |

---

## 4. Storage

### 4.1 SharedPreferences (owner: `TrainingProfile`; all keys `training.*`, built by `TrainingProfile._k(name)`)

| Key | Type | Meaning / default |
|---|---|---|
| `level` | String | `beginner` \| `intermediate` \| `advanced`. Absent means not chosen. An unknown value is treated as absent. |
| `levelSetAt` | int ms | Used for tenure in `LevelAdvisor` |
| `onboardedAt` | int ms | When present, AuthGate skips onboarding |
| `onboardingStarted` | bool | Set in the first step's `initState` |
| `legacyChecked` | bool | The legacy check has run (§4.5) |
| `legacyIntro` | bool | One-time "Pick your level" card on Home |
| `flag.<Feature.name>` | bool | One key per override. Absent means follow the preset. Unknown keys are ignored. |
| `effortScale` | String | `off` \| `simple` \| `rpe` \| `rir`. Absent means the preset value. |
| `restCompoundSeconds`, `restOtherSeconds` | int | Absent means the preset value. Clamped to `RestLimits`. |
| `daysPerWeek` | int | 2-6 (default 3) |
| `equipment` | String | `gym` \| `dumbbells` \| `none` (default `gym`) |
| `dumbbellStepKg` | double | 2.5 (default) or 2.0. Used only in kg; lb is fixed at 5. |
| `machineStepKg` | double | 5 (default) or 2.5. Used only in kg; lb is fixed at 10. |
| `levelUp.lastShownAt`, `levelUp.snoozedUntil` | int ms | |
| `levelUp.count.<fromLevel>` | int | Maximum 3 prompts per transition |

**Why device-wide.**
- No table has a `user_id` (`database_helper.dart:99`), and theme, units and rest are already device-wide.
- A level kept per user over shared data contradicts itself (D2 defect).
- When the account decision lands (synthesis gap 1), scoping becomes a one-line change in `_k()`.
- No Hive and no SQLite settings table (lectures.json Tension 2).

`SettingsController` keeps theme, unit, backdrop and `restAlerts`. It **loses** `defaultRestSeconds`, which moves to `TrainingProfile`.

### 4.2 SQLite migration v3 → v4 (tested in scratchpad sqlite 3.51)

If per-set rest (`set_rest_seconds`) ships first, it takes v4, these statements move to `migrations[5]`, and nothing else changes.

```dart
4: [
  "ALTER TABLE exercises ADD COLUMN level TEXT "
      "CHECK (level IS NULL OR level IN ('beginner','intermediate','expert'))",
  "ALTER TABLE exercises ADD COLUMN mechanic TEXT "
      "CHECK (mechanic IS NULL OR mechanic IN ('compound','isolation'))",
  'ALTER TABLE exercises ADD COLUMN category TEXT',
  '''CREATE TABLE programs (
       id          TEXT PRIMARY KEY,
       template_id TEXT NOT NULL CHECK (length(template_id) > 0),
       name        TEXT NOT NULL CHECK (length(trim(name)) > 0),
       started_at  INTEGER NOT NULL,
       archived_at INTEGER CHECK (archived_at IS NULL OR archived_at >= started_at),
       week_offset INTEGER NOT NULL DEFAULT 0
     )''',
  'ALTER TABLE routines ADD COLUMN program_id TEXT REFERENCES programs(id) ON DELETE SET NULL',
  'ALTER TABLE routines ADD COLUMN program_day INTEGER CHECK (program_day IS NULL OR program_day >= 0)',
  'CREATE INDEX idx_routines_program ON routines(program_id)',
  'ALTER TABLE routine_exercises ADD COLUMN target_reps_max INTEGER '
      'CHECK (target_reps_max IS NULL OR target_reps_max >= target_reps)',
  'ALTER TABLE routine_exercises ADD COLUMN target_rpe REAL '
      'CHECK (target_rpe IS NULL OR (target_rpe >= 5 AND target_rpe <= 10))',
  "ALTER TABLE routine_exercises ADD COLUMN progression TEXT "
      "CHECK (progression IS NULL OR progression IN ('none','linear','double','rpe','top_set'))",
  'ALTER TABLE routine_exercises ADD COLUMN increment_kg REAL '
      'CHECK (increment_kg IS NULL OR increment_kg > 0)',
  "ALTER TABLE set_entries ADD COLUMN set_type TEXT NOT NULL DEFAULT 'normal' "
      "CHECK (set_type IN ('normal','warmup','drop','failure'))",
],
```

**Rules**
- Set `schemaVersion = 4`.
- Mirror every column in `schema` (`database_helper.dart:99-185`), **appended at the end of each CREATE TABLE in the ALTER order above**. Insert `CREATE TABLE programs` before `routines`, and add the index.
- `top_set` is listed now even though it ships in M5, because a CHECK can't be changed later without rebuilding the table.
- `week_offset` is used only by M5 blocks.
- No JSON functions in any CHECK (older Android SQLite builds).
- **One active program** (`archived_at IS NULL`) is enforced by `ProgramRepository.enroll`, not by an index.
- **Backfill:** none needed. `progression IS NULL` inherits the level's rule, and `set_type` defaults to `'normal'`.
- **Library metadata:** add `LibrarySeed.applyMetadata(Batch)`. It runs `UPDATE exercises SET level=?, mechanic=?, category=? WHERE id=?` for each asset row and seed that has any non-null value. It never touches `notes`, `machine_photo_url`, `is_unilateral` or `weaker_side`. Call it in `_onCreate` after `applyTo`, and in `_onUpgrade` when `from < 4`.
- **Importer:** `row()` adds `'level'`, `'mechanic'` and `'category'` (each `x.get(...)`). The `seeds` comprehension keeps those three keys too. Re-run it against the upstream free-exercise-db `exercises.json`, which is not in the repo and must be downloaded. `LibrarySeed.parse` reads the new keys as `e['level'] as String?`, so today's asset still parses.

### 4.3 Models

| Model | Changes |
|---|---|
| `Exercise` | `String? level, mechanic, category` (fields, `toMap`, `fromMap`, `_copy`). `bool get isCompound => mechanic == 'compound' \|\| (mechanic == null && equipmentType == 'Barbell')`. `bool get isLowerBody => muscleGroup == MuscleGroups.legs \|\| name.toLowerCase().contains('deadlift')`. `bool get isBodyweight => equipmentType == 'Bodyweight'`. |
| `Routine` | `String? programId`, `int? programDay`. `toMap` includes them, used by the insert path. The update path changes only `name`, so the builder can't detach a routine from its program. |
| `RoutineExercise` | `int? targetRepsMax`, `double? targetRpe`, `ProgressionRule? progression`, `double? incrementKg`. `int get repsMax => targetRepsMax ?? targetReps`. `bool get hasRange => targetRepsMax != null && targetRepsMax! > targetReps`. `String get targetRepsLabel` ("10" or "8–12"). Add a `copyWith`, which the model lacks today. |
| `SetEntry` | `SetType setType = SetType.normal`. `bool get isWorking => setType != SetType.warmup`. `copyWith(setType:)`. `updateSet` also writes `set_type`. |
| New `Program` (`lib/models/program.dart`) | `id`, `templateId`, `name`, `startedAt`, `archivedAt`, `weekOffset`, `isActive`. |
| New enums (`lib/models/experience_level.dart`) | `ExperienceLevel` (with `label` and `blurb`), `EffortScale {off, simple, rpe, rir}`, `ProgressionRule {none, linear, doubleProgression, rpe, topSet}` (`dbName` values: `'none'`, `'linear'`, `'double'`, `'rpe'`, `'top_set'`), `SetType {normal, warmup, drop, failure}`, `EquipmentAccess {gym, dumbbells, none}`. |
| `SessionExercise` (`active_session_controller.dart:13`) | Add `List<List<SetEntry>> previous` (last session's working groups), `ProgressionSuggestion? suggestion`, `List<SetPlan> plan` (per-set weight and reps for today), `int? undoReps` and `double? undoWeight`, and `bool calibrating`. |

### 4.4 Repositories and stores

- **`ProgramRepository`** (`lib/db/repositories/program_repository.dart`):
  - `active()`.
  - `getAll()`.
  - `enroll(Program p, List<(Routine, List<RoutineExercise>)> days)`, in one transaction:
    1. `UPDATE programs SET archived_at=? WHERE archived_at IS NULL`.
    2. Insert the program.
    3. Insert the routines with `program_day` 0..n-1 and `created_at = startedAt + day` ms.
    4. Insert the items.
  - `end(id)` archives the program; its routines keep `program_id` and appear under "Ended: <name>".
- **`RoutineRepository`**:
  - `updateTargets(Map<String itemId, ({double weightKg, int reps})>)` runs a plain `UPDATE` per item, so the UUIDs stay the same.
  - `getAll` orders by `program_id IS NULL, program_id, program_day, created_at DESC`.
  - `program_day` is ignored when `program_id` is NULL. A deleted program leaves `program_day` set; that is harmless.
- **`RoutineStore`** takes `ProgramRepository` as well, and adds `activeProgram`, `programs`, `routinesIn(programId)`, `enroll(...)`, `endProgram(id)` and `updateTargets(...)`. This avoids adding another provider.
- **`ExerciseHistory`** (`lib/services/exercise_history.dart`): `ExerciseHistory.from(HistoryStore)` builds `Map<exerciseId, List<SessionSets>>`.
  - It uses finished sessions only (`HistoryStore.sessions`), newest first, at most 6 per exercise, working sets only, grouped by set number.
  - It replaces `_lastSets` (`workout_launcher.dart:46-54`). `lastSet(exerciseId)` keeps the behaviour freeform and added exercises rely on.

### 4.5 Existing installs

In `main.dart`, after `Future.wait([...load()])` (`main.dart:63-68`):

```dart
training.migrateLegacy(
  hasData: routines.routines.isNotEmpty || history.sessions.isNotEmpty || history.inProgress.isNotEmpty,
  legacyRestSeconds: prefs.getInt('settings.defaultRestSeconds'),
);
```

It runs once, guarded by `training.legacyChecked`.

**If `hasData` is true and none of `level`, `onboardedAt` or `onboardingStarted` is set:**
- `level = intermediate`, `levelSetAt = now`, `onboardedAt = now`, `legacyIntro = true`.
- `restCompoundSeconds = restOtherSeconds = legacyRestSeconds ?? 90`. This preserves today's behaviour exactly, which corrects the D1 defect.

**Always:** remove `settings.defaultRestSeconds` once its value has been copied.

**Accounts with no data** (signed in, nothing logged) go through onboarding.

**Demo builds:** when `DemoSeeder.enabled` (`main.dart:51-62`), the demo account is marked onboarded at Intermediate.

---

## 5. Level presets

### 5.1 Files

| File | Contents |
|---|---|
| `lib/models/feature.dart` | `enum Feature(group, title, description)`, `enum FeatureGroup {workout, builder, library, home, trends}` |
| `lib/config/level_presets.dart` | `LevelPreset {Map<Feature,bool> flags; LevelDefaults defaults}` with 3 `static const` instances and `of(level)`. An `assert` checks that every Feature is present. |
| `lib/config/training_limits.dart` | `RestLimits.min 15 / max 600 / fallback 90`; start weights per equipment; step table. Used by `RestStepper` (`common.dart:463-479`), `RestTimerController` (`:20-21`) and validation. |
| `lib/state/training_profile.dart` | `TrainingProfile extends ChangeNotifier` (API below) |
| `lib/state/training_defaults.dart` | Value object built from the profile and unit: `restFor(Exercise?)`, `newItem(Exercise, {SetEntry? last})`, `freeformDraft(Exercise, SetEntry? last)`, `ruleFor(RoutineExercise, Exercise)` |
| `lib/widgets/feature_gate.dart` | `FeatureGate(feature:, child:, fallback:)` and `extension FeatureX on BuildContext { bool feature(Feature f) => select<TrainingProfile,bool>((t) => t.isOn(f)); }` |

```dart
class TrainingProfile extends ChangeNotifier {
  TrainingProfile(this._prefs) { _load(); }
  ExperienceLevel? get level;  ExperienceLevel get effectiveLevel => level ?? ExperienceLevel.intermediate;
  bool get isOnboarded;  LevelPreset get preset;
  bool isOn(Feature f) => _overrides[f] ?? preset.flags[f]!;
  bool isOverridden(Feature f);  int get overrideCount;
  EffortScale get effortScale;  Future<void> setEffortScale(EffortScale s);   // removes key when == preset
  Future<void> setLevel(ExperienceLevel l);      // keeps overrides; writes levelSetAt
  Future<void> setFeature(Feature f, bool on);   // removes key when == preset
  Future<void> resetOverrides();                 // removes training.flag.* and effortScale
  int restSeconds({required bool compound});  Future<void> setRest({int? compound, int? other});
  int get daysPerWeek;  EquipmentAccess get equipment;  double get dumbbellStepKg;  double get machineStepKg;
  Future<void> markOnboardingStarted();
  Future<void> completeOnboarding({required ExperienceLevel level, int? days, EquipmentAccess? equipment});
  void migrateLegacy({required bool hasData, int? legacyRestSeconds});
  // level-up: canPrompt(from, now), recordPrompt(from, now), snooze(now)
}
```

Registered in `main.dart:86-91` as `ChangeNotifierProvider.value(value: training)`.

### 5.2 Flags

16 flags in total; B / I / A = Beginner / Intermediate / Advanced.

| `Feature` | B | I | A | Controls |
|---|---|---|---|---|
| `restPerExerciseChip` | off | on | on | `_RestChip` (`active_session_screen.dart:630`). The rest panel and its ±15 always stay. |
| `plateLoadout` | on | on | on | `BarbellLoadout` (`:646-649`) |
| `progressionHints` | on | on | on | Master switch for suggestions, the "Next time" panel and Home wins |
| `autoApplyProgression` | on | off | off | Draft = suggestion, with Undo. Calibration. Targets update on finish without asking. |
| `formCues` | on | off | off | One-line cue on the card, "First time? See how it's done" banner, "More tips" ExpansionTile |
| `plainLanguage` | on | off | off | Label map: "e1RM" becomes "Estimated max", "Volume" becomes "Total weight lifted", "PR" becomes "New best" |
| `perExerciseRest` | off | on | on | Builder "One for all / Per exercise" control (`routine_builder_screen.dart:272-317`). B gets one stepper. |
| `repRanges` | off | on | on | Builder min–max inputs; "3 × 8–12" target line. B sees today's numbers only (§9.2). |
| `progressionRules` | off | on | on | Builder rule picker, increment, target RPE |
| `perSetRest` | off | off | on | "Vary by set" expander. **Wired only once per-set rest ships.** |
| `beginnerLibraryFilter` | on | off | off | "Beginner-friendly" chip preselected (§9.5) |
| `freeformShortcut` | off | on | on | Freeform button (`home_screen.dart:121-128`). B gets the text link "Train without a plan". |
| `strengthCharts` | off | on | on | Muscle-group chart and e1RM chart |
| `consistencyTiles` | on | off | off | Beginner tiles replace `trends_screen.dart:92-120` |
| `levelUpPrompts` | on | on | off | Summary-screen prompt (§10) |
| `setTypes` | off | off | on | W/D/F tag on set rows and in the History edit sheet. The column ships in M2; the UI ships in M5. |

**Not flags (the same for every level):**
- "Last time" line and prefill from the previous session
- Effort rating (controlled by the `effortScale` setting)
- PR badge, rest panel, notes, single-side logging
- Swap (card menu, only while the card has no sets)
- History, goals, summary screen

### 5.3 `LevelDefaults`

| Default | Beginner | Intermediate | Advanced | Replaces |
|---|---|---|---|---|
| Rest, compound / other | 90 / 90 s | 120 / 90 s | 180 / 120 s | `settings_controller.dart:18`, `routine_builder_screen.dart:87` |
| New builder item | 3 × 10 | compound 3 × 6–10; other 3 × 8–12 | compound 3 × 5–8 @ RPE 8; other 3 × 8–12 | `routine_builder_screen.dart:132-136` |
| New item weight | Last top set, else the equipment start weight | Last top set, else an empty field with hint "0" | Same as I | `:136` (`'0'`) |
| Freeform reps with no history | 10 | 10 | 8 | `active_session_controller.dart:177` |
| `effortScale` | `simple` | `rpe` | `rpe` (RIR selectable) | the pre-log RPE row `:680-715` |
| Rule when `progression IS NULL` | Barbell or EZ bar: `linear`; else `double` | `double` | `none` | — |
| Targets at finish | Updated automatically | Checkbox, checked by default | Checkbox, unchecked by default | — |

**Equipment start weights** (`training_limits.dart`): Barbell 20, EZ bar 10, Dumbbell 5 per hand, Kettlebell 8, Machine and Cable 10, Bodyweight, Band and Other 0.

**lb users:** start weights are rounded **down** to 5 lb (20 kg becomes 45 lb), stored as `toKg`.

---

## 6. Onboarding

### 6.1 Routes (lectures.json Tension 5)

`MaterialApp` drops `home:` for `initialRoute: '/'` with these routes:
- `'/'`: `AuthGate`
- `'/onboarding/question'`: `OnboardingQuestionPage`
- `'/onboarding/plan'`: `PlanPreviewPage`
- `'/settings/training'`: `TrainingSettingsScreen`
- `'/programs'`: `ProgramPickerScreen`
- `'/workout/summary'`: `WorkoutSummaryScreen`

```dart
// app.dart AuthGate
final onboarded = context.select<TrainingProfile, bool>((t) => t.isOnboarded);
child: switch (status) {
  AuthStatus.signedIn when !onboarded =>
      const OnboardingQuestionPage(key: ValueKey('onboarding'), index: 0),
  AuthStatus.signedIn => const MainShell(key: ValueKey('shell')),
  _ => const WelcomeScreen(key: ValueKey('welcome')),
}
```

- Step 0 is the gate's child.
- Steps 1-2 call `Navigator.pushNamed(context, '/onboarding/question', arguments: OnboardingArgs(index: i + 1, answers: a))`. Each page reads its arguments with `ModalRoute.of(context)!.settings.arguments as OnboardingArgs`.
- The last question pushes `'/onboarding/plan'`.
- System back returns to the previous page, which keeps its selection.
- No change to `auth_screen.dart:50-57`: `popUntil(isFirst)` lands on the gate.

### 6.2 Questions as data (Lab 2 pattern; `lib/data/onboarding_questions.dart`)

```dart
const onboardingQuestions = <Map<String, Object>>[
  {'id': 'level', 'title': 'How much have you lifted before?', 'answers': [
    {'label': "I'm new", 'detail': 'Under 6 months, or no fixed plan. Show me what to do.', 'value': 'beginner'},
    {'label': "I've got the basics", 'detail': 'I follow a routine and know the main lifts.', 'value': 'intermediate'},
    {'label': "I'm experienced", 'detail': '2+ years. I run programs and track effort.', 'value': 'advanced'}]},
  {'id': 'days', 'title': 'How many days a week can you train?', 'answers': [/* 2..6, 3 = default */]},
  {'id': 'equipment', 'title': 'Where do you train?', 'answers': [
    {'label': 'Full gym', 'value': 'gym'}, {'label': 'Dumbbells at home', 'value': 'dumbbells'},
    {'label': 'No equipment', 'value': 'none'}]},
];
```

**Rendering**
- Q1 and Q3 are rendered with `...(q['answers'] as List<Map<String, Object>>).map(...)`. Each answer is an option `Card` with an `InkWell`, at least 72 dp tall, with RadioListTile-style semantics (`selected`, `inMutuallyExclusiveGroup`).
- Q2 uses `ChoiceChip`s.
- Q3 lays its cards out with `GridView.count` (3 columns at 600 dp and above, 1 on phones).
- A tap selects the answer, gives a haptic tick, and advances after 250 ms.
- A `LinearProgressIndicator` shows `(index + 1) / 4`.
- The hero height is `MediaQuery.sizeOf(context).height * 0.18`.
- **Skip** appears in the header on every page. It sets Intermediate, no program and onboarded, then runs `popUntil(isFirst)`.
- For beginners, picking 5 or 6 days shows an inline note: "3 days gives the best results in your first 2 months. Extra days just rotate your workouts."

### 6.3 Plan page

| Element | Detail |
|---|---|
| Program card | Name, days, "about 45 min" (Σ sets × 40 s + Σ rest), Workout A list with sets × reps and start weight, one-line "How it progresses", "Free, always" |
| Units | `SegmentedButton<WeightUnit>`. The default comes from the locale: `countryCode` in {US, LR, MM} gives lb, otherwise kg, so Egypt gets kg. Writes `settings.unit`. |
| "Buzz me when rest is over" | `Switch.adaptive`, on by default. When on, Start calls `RestAlertService.requestPermission()`, which is the private `_ensurePermission` made public. This moves the prompt off set 1 (uxLog "high"). Exact-alarm handling stays with the rest-timer work. |
| Primary button | "Start Full Body A now". For **Advanced**, "I run my own program" is preselected and the primary button is "Start empty workout". |
| Secondary actions | "Save plan and look around" · "Other plans" (`/programs`, filtered to the level, "Show all levels") · "Change answers" (Lab 2 restart: `popUntil` to step 0 and clear) |

**On Start**
1. `ProgramInstaller.install(template, unit)`. If an active program already has the same `template_id`, it is reused instead (this covers a kill between install and onboarded).
2. `GoalStore.add(type: weeklySessionCount, targetValue: days)`, only if no weekly goal exists. Advanced skips this step.
3. `restAlerts.requestPermission()` if the switch is on.
4. `nav.popUntil(isFirst)`.
5. `completeOnboarding(...)`.
6. `startWorkout(nav.context, routine: day0)`.

If enrollment throws, the transaction rolls back, a snackbar shows "Couldn't set up your plan. Try again.", and the user stays on the page.

**Never a paywall:** no onboarding route contains pricing text, and a test enforces it (§14).

**Time to first set:** Q1, Q2, Q3, Start, OS Allow, Log set 1 = **6 taps**. Skip is 1 tap to Home.
- Target: a median of 60 s or less from the end of sign-up to set 1. Hevy reviewers report about 90 s.
- Measured by a debug line `TTFS=…s` through `utils/perf_log.dart`, plus a stopwatch on a mid-range Android in `--profile`.

### 6.4 Recommender (`StarterPrograms.recommend(level, days, equipment) → List<ProgramTemplate>`, ranked)

| Level | Gym | Dumbbells | None |
|---|---|---|---|
| Beginner (any days) | B1 Starter Full Body (also offered: B4 Barbell Basics) | B2 Dumbbell Basics | B3 No-Equipment Starter |
| Intermediate | 2 or 4 days: I1 Upper/Lower. 3, 5 or 6 days: I2 PPL. | I3 Dumbbell Upper/Lower | B3 |
| Advanced | Logbook preselected. Offered: 4 days A1 PHUL; otherwise I2 | I3 | B3 |

The number of days only sets how often the plan rotates. Rotation is cyclic, so any day count works with any program.

---

## 7. Starter programs (`lib/data/starter_programs.dart`)

### 7.1 Types and notation

```dart
class ProgramTemplate { final String id, name, blurb; final ExperienceLevel level;
  final EquipmentAccess equipment; final List<RoutineTemplate> days; }
class RoutineTemplate { final String name; final List<ItemTemplate> items; }
class ItemTemplate { final String exerciseId; final int sets, reps; final int? repsMax;
  final double? startKg, rpe, incrementKg; final int restSeconds; final ProgressionRule rule; }
const harderVariant = {'fedb-Incline_Push-Up': 'fedb-Pushups',
  'fedb-Pushups': 'fedb-Push-Ups_With_Feet_Elevated', 'fedb-Butt_Lift_Bridge': 'fedb-Single_Leg_Glute_Bridge'};
```

- Rows are written as `exercise` · sets × reps · start kg · rest (s).
- Rest is 90 s and the rule is the program rule unless a row says otherwise.
- `bw` = bodyweight (reps mode).
- `/side` = unilateral in the library.
- The installer converts start weights to the user's unit, rounding down to the equipment step.

### 7.2 Beginner

**B1 `beg_full_body` Starter Full Body.** Gym; A/B alternating; rule `double`. Machines come first, because 53% of gym-goers who find gyms intimidating don't know how to use the equipment (PureGym).
- **A:** `seed-leg-press` 3×8–12 · 40 · `seed-chest-press-machine` 3×8–12 · 15 · `seed-lat-pulldown` 3×8–12 · 25 · `fedb-Dumbbell_Shoulder_Press` 2×8–12 · 5 · `seed-cable-crunch` 2×10–15 · 10 · 60
- **B:** `fedb-Goblet_Squat` 3×8–12 · 8 · inc 2.5 · `seed-seated-cable-row` 3×8–12 · 20 · `fedb-Dumbbell_Bench_Press` 3×8–12 · 5 · `fedb-Lying_Leg_Curls` 2×10–15 · 10 · 60 · `fedb-Dead_Bug` 2×8–12 · bw · 45

**B2 `beg_dumbbell` Dumbbell Basics.** Dumbbells, no bench needed; A/B; `double`.
- **A:** `fedb-Goblet_Squat` 3×8–12 · 8 · inc 2.5 · `fedb-Dumbbell_Floor_Press` 3×8–12 · 5 · `fedb-One-Arm_Dumbbell_Row` /side 3×8–12 · 8 · `fedb-Dumbbell_Shoulder_Press` 2×8–12 · 5 · `fedb-Dead_Bug` 2×8–12 · bw · 45
- **B:** `fedb-Dumbbell_Lunges` /side 3×8–12 · 4 · `fedb-Pushups` 3×5–15 · bw · 75 · `fedb-Bent_Over_Two-Dumbbell_Row` 3×8–12 · 6 · `fedb-Stiff-Legged_Dumbbell_Deadlift` 3×8–12 · 8 · `seed-bicep-curl` 2×10–15 · 5 · 60

**B3 `beg_bodyweight` No-Equipment Starter.** One routine; reps mode; rest 60.
- `fedb-Bodyweight_Squat` 3×10–20 · `fedb-Incline_Push-Up` 3×6–15 · `fedb-Butt_Lift_Bridge` 3×10–20 · `fedb-Bodyweight_Walking_Lunge` /side 2×8–12 · `fedb-Superman` 2×8–15 · 45 · `fedb-Crunches` 2×10–20 · 45

**B4 `beg_barbell` Barbell Basics 3×5.** Gym, A/B, `linear`. Offered under "Other plans".
- **A:** `seed-back-squat` 3×5 · 20 · 120 · `seed-bench-press` 3×5 · 20 · 120 · `fedb-Bent_Over_Barbell_Row` 3×5 · 30 · 120 · `seed-lat-pulldown` 2×8–12 · 25 · 75 · `double`
- **B:** `seed-back-squat` 3×5 · 20 · 120 · `seed-overhead-press` 3×5 · 20 · 120 · `fedb-Barbell_Deadlift` 1×5 · 40 · 150 · `seed-cable-crunch` 2×10–15 · 10 · 60 · `double`

### 7.3 Intermediate (`double`; no start weight: the prefill comes from history, with the hint "Your working weight")

**I1 `int_upper_lower`** (4 routines):
- **Upper A:** `seed-bench-press` 4×6–10 · 150 · `fedb-Bent_Over_Barbell_Row` 4×6–10 · 150 · `fedb-Dumbbell_Shoulder_Press` 3×8–12 · 120 · `seed-lat-pulldown` 3×8–12 · 120 · `seed-tricep-pushdown` 2×10–15 · `seed-bicep-curl` 2×10–15
- **Lower A:** `seed-back-squat` 4×6–10 · 180 · `fedb-Romanian_Deadlift` 3×8–12 · 150 · `seed-leg-press` 3×10–15 · 120 · `fedb-Lying_Leg_Curls` 3×10–15 · `fedb-Standing_Calf_Raises` 3×10–15
- **Upper B:** `seed-overhead-press` 4×6–10 · 150 · `fedb-Pullups` 3×6–10 · bw · 150 · `fedb-Incline_Dumbbell_Press` 3×8–12 · 120 · `seed-seated-cable-row` 3×8–12 · 120 · `fedb-Side_Lateral_Raise` 3×12–15 · `fedb-Hammer_Curls` 2×10–15
- **Lower B:** `fedb-Barbell_Deadlift` 3×5–8 · 180 · `fedb-Split_Squat_with_Dumbbells` /side 3×8–12 · 120 · `fedb-Barbell_Hip_Thrust` 3×8–12 · 120 · `fedb-Leg_Extensions` 3×10–15 · `fedb-Seated_Calf_Raise` 3×10–15 · `seed-cable-crunch` 3×10–15

**I2 `int_ppl`** (3 routines; run twice a week at 6 days):
- **Push:** `seed-bench-press` 4×6–10 · 150 · `seed-overhead-press` 3×6–10 · 150 · `fedb-Incline_Dumbbell_Press` 3×8–12 · 120 · `fedb-Side_Lateral_Raise` 3×12–15 · `seed-tricep-pushdown` 3×10–15
- **Pull:** `fedb-Bent_Over_Barbell_Row` 4×6–10 · 150 · `seed-lat-pulldown` 3×8–12 · 120 · `seed-seated-cable-row` 3×8–12 · 120 · `fedb-Face_Pull` 3×12–15 · `seed-bicep-curl` 3×10–15
- **Legs:** `seed-back-squat` 4×6–10 · 180 · `fedb-Romanian_Deadlift` 3×8–12 · 150 · `seed-leg-press` 3×10–15 · 120 · `fedb-Lying_Leg_Curls` 3×10–15 · `fedb-Standing_Calf_Raises` 3×10–15

**I3 `int_db_upper_lower`** (2 routines):
- **Upper:** `fedb-Dumbbell_Floor_Press` 4×8–12 · 120 · `fedb-One-Arm_Dumbbell_Row` /side 4×8–12 · `fedb-Seated_Dumbbell_Press` 3×8–12 · 120 · `fedb-Dumbbell_Flyes` 3×10–15 · `fedb-Hammer_Curls` 3×10–15 · 60 · `fedb-Standing_Dumbbell_Triceps_Extension` 3×10–15 · 60
- **Lower:** `fedb-Goblet_Squat` 4×8–12 · 120 · inc 2.5 · `fedb-Stiff-Legged_Dumbbell_Deadlift` 4×8–12 · 120 · `fedb-Split_Squat_with_Dumbbells` /side 3×8–12 · `fedb-Dumbbell_Step_Ups` /side 3×10–12 · `fedb-Standing_Dumbbell_Calf_Raise` 3×12–15 · 60 · `fedb-Dead_Bug` 3×10–15 · 60

### 7.4 Advanced

**A1 `adv_phul`** (4 routines). Barbell compounds use `rpe` with `target_rpe 8`; everything else uses `double`.
- **Power Upper:** `seed-bench-press` 4×3–5 · 180 · `fedb-Bent_Over_Barbell_Row` 4×3–5 · 180 · `seed-overhead-press` 3×5–8 · 150 · `seed-lat-pulldown` 3×6–10 · 120 · `fedb-Close-Grip_Barbell_Bench_Press` 2×6–10 · 120 · `fedb-Barbell_Curl` 2×6–10
- **Power Lower:** `seed-back-squat` 4×3–5 · 240 · `fedb-Barbell_Deadlift` 3×3–5 · 240 · `seed-leg-press` 3×8–12 · 150 · `fedb-Lying_Leg_Curls` 3×6–10 · `fedb-Standing_Calf_Raises` 4×6–10
- **Hypertrophy Upper:** `fedb-Incline_Dumbbell_Press` 3×8–12 · 120 · `fedb-Butterfly` 3×10–15 · `seed-seated-cable-row` 3×8–12 · 120 · `fedb-One-Arm_Dumbbell_Row` /side 3×8–12 · `fedb-Side_Lateral_Raise` 3×12–15 · 60 · `fedb-Triceps_Pushdown_-_Rope_Attachment` 3×10–15 · 60 · `fedb-Incline_Dumbbell_Curl` 3×10–15 · 60
- **Hypertrophy Lower:** `fedb-Front_Barbell_Squat` (`rpe`) 3×8–12 · 150 · `fedb-Romanian_Deadlift` 3×8–12 · 150 · `fedb-Split_Squat_with_Dumbbells` /side 3×10–12 · `fedb-Leg_Extensions` 3×12–15 · 60 · `fedb-Seated_Leg_Curl` 3×12–15 · 60 · `fedb-Seated_Calf_Raise` 4×10–15 · 60

**A2 `adv_strength_wave`** (M5, deferred). D2's Strength Wave 4-Day with the `top_set` rule and the `wave_4w` scheme. It needs the cycle index (`programs.week_offset`). Its exercise IDs are verified but it is not shipped in M1-M4.

### 7.5 Install rules (`lib/services/program_installer.dart`)

- An item whose exercise is missing from the library is skipped and logged with `debugPrint`. A routine left with no items is not created.
- No routine lists the same exercise twice; the session can't hold duplicates (`active_session_controller.dart:173`).
- Rest is clamped to `RestLimits`.
- **Name collisions:** a clash with an existing routine name gets the suffix " (2)".
- **Main lifts first:** within each day, barbell compounds come before isolation work. Tested; this answers Fitbod's isolation-before-compound complaint.

---

## 8. Progression engine (`lib/services/progression_service.dart`, pure)

```dart
enum ProgressionAction { start, increase, addReps, addSet, hold, incomplete, deload, returnFromBreak, harderVariant }
class SetPlan { final double weightKg; final int reps; }
class ProgressionSuggestion { final ProgressionAction action; final List<SetPlan> plan;
  final double deltaKg; final String reason; final String? variantExerciseId; }
static ProgressionSuggestion? suggest({required RoutineExercise item, required Exercise exercise,
  required ProgressionRule rule, required List<SessionSets> recent, required WeightUnit unit,
  required StepPrefs steps, required ExperienceLevel level, required DateTime now});
static ProgressionRule resolveRule(RoutineExercise item, Exercise e, ExperienceLevel level);
static double step(Exercise e, WeightUnit u, StepPrefs p, {double? overrideKg}); // display units
static int missStreak(...);   // reused by LevelAdvisor
```

### 8.1 Definitions

| Term | Definition |
|---|---|
| `rule` | `item.progression`, else the level default (§5.3). `top_set` is treated as `rpe` until M5. |
| S, r, R | `S = targetSets`, `r = targetReps`, `R = targetRepsMax ?? (rule == double ? r + 2 : r)` |
| Working groups | `setType != warmup`, grouped by set number. For unilateral exercises, group reps = `min(left, right)`, so the weaker side decides. |
| Working weight `w` | The weight of the **S-th heaviest** group, i.e. the most weight you managed for all S target sets. Fewer than S groups means `incomplete`. This corrects the D1 heaviest-set defect, and it is less conservative than D2's lowest-of-first-S. |
| `hitAt(n)` | Each of the top-S groups by weight has reps ≥ n |
| `lastRpe` | The RPE of the last working group (null when not rated) |
| Reps mode | `exercise.isBodyweight \|\| (w == 0 && item.targetWeight == 0)` |
| Rounding | Computed in the display unit (1 kg = 2.20462 lb). Increases round to the nearest step. Starts and deloads round down. Deloads are floored at `min(start weight for the equipment, w)` and always end at least one step below `w`. |

### 8.2 Steps (display units; `item.incrementKg` overrides the table)

| Equipment | kg | lb |
|---|---|---|
| Barbell, lower body (`isLowerBody`) | 5 | 10 |
| Barbell, upper body; EZ bar | 2.5 | 5 |
| Dumbbell (per hand) | `dumbbellStepKg` (2.5 or 2.0) | 5 |
| Kettlebell | 4 | 10 |
| Machine, Cable | `machineStepKg` (5 or 2.5) | 10 |
| Bodyweight, Band, Other | reps mode; 2.5 if `w > 0` | reps mode; 5 if `w > 0` |

### 8.3 Evaluation order

1. If `rule == none`, `progressionHints` is off, or the workout is freeform, return null. The "Last time" line still shows.
2. **No history:** `start` at `item.targetWeight`.
   - Beginners calibrate (§8.5).
   - Everyone else sees "Pick a weight you could lift for {R} reps with about 2 left."
3. **Gap since the last session:**
   - Beginner or Intermediate: 21 days or more gives `returnFromBreak` at `w × 0.9`; 42 days or more gives `w × 0.8`. Reason: "It's been 4 weeks. Easing in at 90%."
   - Advanced: the reason line only, and the normal rule still applies.
4. **Fewer than S groups:** `incomplete`, hold `w`. Neutral: it counts as neither a hit nor a miss.
5. **Linear:**
   - `hitAt(r)` and `lastRpe < 9.5`: `increase` to `w + step`.
   - Hit with `lastRpe ≥ 9.5` ("Hard"): `hold`. A second consecutive hard hit at the same `w`: `increase`.
   - Otherwise count `misses`: consecutive newest sessions at weight ≥ `w` that were not hits, skipping incomplete ones. 1-2 misses: `hold`. 3 or more: `deload` to `roundDown(w × 0.9)`.
6. **Double:**
   - `hitAt(R)` and the effort gate passes: `increase` to `w + step`, with reps reset to `r`.
     - Effort gate: beginners need `lastRpe < 9.5`; others need `lastRpe ≤ (targetRpe ?? 9) + 0.5`; a null RPE passes.
   - Else `hitAt(r)`: `addReps`, with `plan[i].reps = min(R, last[i] + 1)` at weight `w`.
   - Else misses are counted as for linear; 3 or more gives `deload` by **one step**.
7. **RPE:** when `lastRpe` is null, fall back to double.
   - `T = targetRpe ?? 8`; `top` = the highest RPE among the top-S groups, and any group below `r` counts as 10.
   - `top ≤ T−1`: +2 steps. `top ≤ T+0.5`: +1 step. `top < 10`: `hold`. `top = 10`: −1 step.
   - **Cap:** an increase is at most `max(step, roundToStep(0.05 × w))`.
8. **Reps mode** (any rule):
   - Cap = `R`, or 20 when `R == r`. While below the cap: `addReps` (lowest group + 1).
   - At the cap:
     - If `harderVariant[id]` exists: `harderVariant` ("Ready for Pushups"). Accepting swaps the routine item through `RoutineStore.save` and resets reps to `r`.
     - Else `addSet`, up to a maximum of 4 sets.
     - Else `hold`, with the tip "Hold a dumbbell to keep progressing".

### 8.4 Guards

- A suggestion changes only the draft, plus the routine target if the user accepts at finish. Logged sets are never modified.
- Linear and double raise the weight by exactly one step. No suggestion exceeds 10 kg / 20 lb.
- Every suggestion carries a reason string with numbers, e.g. "Last time 12, 12, 12 at 8 kg. Top of the range, so next is 10.5 kg × 8."
- The "Why?" sheet shows the last 2 sessions, the rule in plain words, and the cap ("We never add more than one step at a time").

### 8.5 Calibration (Beginner, no history, `effortScale == simple`)

- The card shows the banner "Finding your weight. Start with 8 kg."
- After each set's effort tap:
  - **Easy:** the next draft goes up 1 step.
  - **Good:** it stays.
  - **Hard:** it goes down 1 step, floored.
- This applies only when the user hasn't edited the draft by hand.
- The last set's weight becomes next session's baseline, because it is now history.

### 8.6 Plumbing

- **`SessionPlanner.plan(items, library, history, profile, unit, now) → List<SessionExercise>`** (new pure `lib/services/session_planner.dart`). It fills in `previous`, `suggestion`, `plan`, `restSeconds` (item, or `restFor`) and the draft:
  - With `autoApplyProgression`: `plan[0]`, and `undo*` holds the last-time values.
  - Otherwise: `previous[0]` if present, else the target.
- **`startWorkout`** (`workout_launcher.dart:18`) builds `ExerciseHistory` once, calls the planner, and passes `exercises:` to `ActiveSessionController.start`. The new parameter is optional; the existing parameters stay so the current tests compile. Resume uses the same planner for items without sets.
- **`ActiveSessionController` additions:**
  - `_advanceDraft(e)`: after logging set n, if the logged values equal the prefill for set n, the draft moves to `plan[n]`, else `previous[n]`. Otherwise it carries the logged values forward (today's behaviour, `:161-163`).
  - `rateSet(e, SetEntry s, double rpe)`: optimistic, writes through `SessionRepository.updateSet`, and rolls back on failure.
  - `applySuggestion(e)`, `undoSuggestion(e)`.
  - `swapExercise(e, Exercise x)`: only when `e.sets.isEmpty` and `x` isn't already in the session.
  - `logSet` drops `draftRpe` (§9.2).

---

## 9. Screens

### 9.1 Home (`home_screen.dart`)

**`NextWorkout.resolve(activeProgram, routines, sessions, inProgress)`** (`lib/services/next_workout.dart`, pure) replaces `_featuredRoutine` (`:194-201`):
- With an active program: take its routines ordered by `program_day`, find the newest finished session among them, and `next = days[(index + 1) % n]`. With no session yet, start at day 0.
- Without a program: the routine done least recently (never-done first, then oldest `createdAt`).
- If `next` has an in-progress session, show **Resume** instead of Start.

| | Beginner | Intermediate / Advanced |
|---|---|---|
| Hero | "Next up: Full Body B · 5 exercises · about 45 min" + Start. If a workout was finished in the last 20 h: "Rest day is a good idea. Next up: Full Body B" (Start stays). | "Next up" + **Change** (sheet of all routines with play buttons) |
| Below the hero | Weekly goal bar ("1 of 3 workouts"); "Train without a plan" link | Freeform / All routines (today's layout) |
| Wins line (`progressionHints`) | "Last time you added 2.5 kg to Leg Press" | I: "3 lifts ready to go up" chip. A: hidden. |
| Cards | `legacyIntro` card (one time) | Same |

**Empty state** (`:83`): "Pick a starter plan" (opens `/programs`) above "Create a routine".

### 9.2 Active session (`active_session_screen.dart`)

**One card class.** Gated blocks use `FeatureGate` / `context.feature`.

**All levels**
- The target line uses `targetRepsLabel`, or for beginners with `repRanges` off, today's plan: "Today: 10 · 10 · 9 reps at 8 kg". It is drawn in primary text colour (uxLog hierarchy finding).
- New line: "Last time: 10 · 10 · 9 @ 57.5 kg".
- The ⋯ menu in the card header holds: rest for this exercise, notes, **Swap** (only while there are no sets; sheet from `swap_groups.dart`, filtered by equipment: "This workout only" or "Always"), and "Always show …" for hidden controls. "Always show …" calls `pushNamed('/settings/training', arguments: {'focus': feature.name})`.
- **Effort**: replaces the pre-log RPE row (`:680-715`). The most recent `_LoggedSetRow` shows an inline `EffortPicker` until it is rated or the next set is logged. Each chip is at least 44 dp.
  - simple: Easy / Good / Hard
  - rpe: 6–10 in half steps
  - rir: 4 / 3 / 2 / 1 / 0
  - off: hidden
  - Tapping calls `rateSet`. This fixes the RPE-on-the-next-set bug.
- `RestTimerController(defaultSeconds:)` (`:43-45`) takes `defaults.restFor(null)`.

**Beginner**
- No rest chip.
- The draft is prefilled with the suggestion. The chip reads "↑ 2.5 kg · Why?" with Undo.
- With `formCues`:
  - One cue line from `form_cues.dart`, falling back to `instructions.first`.
  - "More tips" ExpansionTile: all cues plus a demo link.
  - On an exercise with no history: a "First time? See how it's done" banner that opens `showExerciseDetails`. It never opens automatically.
- "Something hurt?" link under the effort chips. It opens a sheet ("Stop this exercise for today. Pain is different from effort. If it continues, check with a professional.") plus the swap list. Nothing is recorded.

**Intermediate**
- Today's card plus the chip "Try 62.5 kg × 8 (+2.5) · Use".

**Advanced**
- Same as Intermediate. A chip appears only for items with an explicit rule.
- RPE reason example: "Top set @7 → +5 kg".
- In M5, with `setTypes`, the set-number badge opens Normal / Warm-up / Drop / Failure.

### 9.3 Workout summary (new `lib/screens/workout_summary_screen.dart`)

`_close` (`:100-110`) replaces the snackbar with `nav.pushReplacementNamed('/workout/summary', arguments: WorkoutSummaryArgs(...))`.

**Completion %** = `Σ min(completedSets, targetSets) / Σ targetSets` over routine items. Freeform workouts show no %.

**Lab 2 bands**

| % | Label |
|---|---|
| 0–49 | "Good start: every session counts" |
| 50–74 | "Solid session" |
| 75–99 | "On target" |
| 100 | "Full session" |

When any increase was earned, append "… and you earned more weight on N lifts".

**"Next time" list:** each item's next suggestion with its reason, computed by the planner against the new history.

**Targets**
- Beginner: updated automatically through `RoutineStore.updateTargets`, with the line "Targets updated: Leg Press 45 kg".
- Intermediate / Advanced: a `CheckboxListTile` per lift, checked by default for I and unchecked for A, plus Save.

**PRs:** at most one per exercise per session. This fixes the inflated count in uxOther; the same fix goes into `StatsService.personalRecords`.

**Level-up card:** §10.

**Buttons:** "Done", which pops to the shell.

### 9.4 Routine builder (`routine_builder_screen.dart`)

| | Beginner | Intermediate | Advanced |
|---|---|---|---|
| Rest | One "Rest between sets" stepper, moved below the list | One-for-all / Per-exercise control | Same, plus "Vary by set" once per-set rest ships |
| Reps | One field | Min–max fields (max optional) | Same, plus target RPE (5–10, half steps) |
| Rule | Hidden. A read-only chip shows a non-default value ("Rule: RPE"). | Dropdown: Auto (level default) / Linear / Rep range / RPE / Off, plus an increment | Same |
| New item defaults | `TrainingDefaults.newItem` (§5.3) | Same | Same |

**Hidden values are never deleted**
- `_Draft` (`:31-56`) gains a `repsMax` controller, `rule`, `incrementKg` and `targetRpe`.
- They are always loaded from the item and always written in `_save` (`:168-178`), even when hidden.
- A card with hidden non-default values shows a "More options" toggle for that card.
- `_save` validates with `tryParse` and a snackbar, which fixes the off-screen `int.parse` crash (`:173-175`), and checks `repsMax >= reps` before the database CHECK.
- "Start from template" appears while the routine is empty (Intermediate and Advanced).

### 9.5 Exercise library (`exercise_library_screen.dart:101-122`)

- A second chip row (`FilterChip`) with result counts:
  - **Beginner-friendly:** preselected when `beginnerLibraryFilter` is on.
  - **My equipment:** shown and preselected when `equipment != gym`.
- **Beginner-friendly definition:** `starterProgramIds ∪ swapGroupIds ∪ seedIds ∪ {e | e.level == 'beginner' && (e.category == null \|\| e.category == 'strength')}`.
  - Until the importer is re-run, this is the curated set of about 60 IDs.
  - Example label: "52 beginner-friendly · Show all 876".
- `LibraryStore.search` (`library_store.dart:32`) gains `{bool beginnerOnly = false, Set<String>? equipment}`.

### 9.6 Trends (`trends_screen.dart`)

`DefaultTabController(length: 3)` with the tabs **Progress · Records · Goals**. These tabs are the same at every level; flags only hide sections.

| Tab | Beginner | Intermediate / Advanced |
|---|---|---|
| Progress | `consistencyTiles`: "This week 1/3", "Streak 4 wk" (weeks meeting the goal), "New bests 3" (30 days). Weekly bars titled "Total weight lifted per week". | Today's tiles and weekly chart. `strengthCharts`: muscle-group chart (`:162`) and e1RM chart (`:181`). |
| Records | "Best sets" (heaviest set; best reps for bodyweight exercises) | PR list (`:227`), one per exercise per session |
| Goals | `_GoalsSection` (`:255`) | Same |

**Advanced extras (M5):** hard sets per muscle per week (working sets with `rpe ≥ 7` or no RPE, against a 10–20 reference band) and a rep-max table from 1 to 20 reps.

`StatsService` leaves out warm-up sets (`setType == warmup`) from volume, PRs and e1RM.

### 9.7 History (`widgets/session_tile.dart`)

- The session tile tag reads e.g. "Starter Full Body · Full Body B".
- `_EditSetForm` (`:197`) uses `EffortPicker` in the user's scale (`:297-303`).
- Set types: a W/D/F badge always shows when present; the picker appears only with `setTypes` on.

### 9.8 Settings

- `settings_screen.dart:155-211`: the "Default rest" row moves out.
- A new **Training** row ("Intermediate · 2 custom") opens `/settings/training`. A `Badge` marks it when readiness is 75 or more.

**`TrainingSettingsScreen`** (`lib/screens/training_settings_screen.dart`)
- **Level:** `SegmentedButton<ExperienceLevel>`. Changing it opens a confirm sheet:
  - A diff computed from the two presets: "You'll see: rep ranges, RPE, rest per exercise, strength charts."
  - "Your 2 custom settings stay. Routines and history don't change."
  - Optional: "Also start Upper/Lower Builder" (enroll; old routines kept).
  - Buttons: [Switch] / [Cancel].
- **Days per week:** `Slider.adaptive(min 2, max 6, divisions 4)`.
- **Equipment:** a picker.
- **Plan:** "Starter Full Body · Change · End".
- **Flags:** one `ExpansionTile` per `FeatureGroup`, holding a `SwitchListTile.adaptive` per flag.
  - The subtitle shows "Beginner default: off", and a dot marks overridden flags.
  - It opens on `arguments['focus']` when given.
- **Effort rating:** Off · Easy/Good/Hard · RPE · RIR.
- **Steps:** dumbbell 2 / 2.5 kg; machine and cable 2.5 / 5 kg (shown only in kg).
- **Rest:** `Slider.adaptive(min 15, max 600, divisions 39)`. Beginner sees one slider that writes both keys; Intermediate and Advanced see "Big lifts" and "Other". Copy: "For new routines and freeform workouts."
- **"Reset to <level> defaults"**.
- **Readiness bar** (§10).

---

## 10. Levelling up (`lib/services/level_advisor.dart`, pure)

`LevelReadiness evaluate({level, levelSetAt, sessions, history, overrides, effortScale, routineItems, weeklyGoal, now})` returns `{to, score 0..100, label, reasons}`.

**Beginner → Intermediate.** Floor: at least 6 weeks at the level and at least 12 finished sessions.

| Component | Points |
|---|---|
| Consistency | `min(1, sessions in the last 8 wk / (weeklyGoal ?? daysPerWeek) / 8) × 40` |
| Tenure | `min(1, weeks at level / 12) × 20` |
| Stall signal | Exercises whose `missStreak ≥ 3` in the last 6 weeks: 1 exercise → 20, 2 or more → 40. Or at least 2 Intermediate-only controls turned on by hand (`repRanges`, `progressionRules`, `perExerciseRest`, `strengthCharts`, `restPerExerciseChip`, `effortScale = rpe`) → 40. |

**Intermediate → Advanced.** Floor: at least 16 weeks at the level and at least 40 sessions.

| Component | Points |
|---|---|
| RPE share | `min(1, share of working sets with RPE in the last 4 wk / 0.5) × 40` |
| Tenure | `min(1, weeks at level / 26) × 30` |
| Advanced tools | 2 or more of {an explicit `rpe` or `top_set` rule, `setTypes` on, `perSetRest` on, `effortScale = rir`} → 30; exactly 1 → 15 |

**Bands (Lab 2):** 0–49 "Keep building", 50–74 "Almost ready", 75–100 "Ready for Intermediate" (or "Ready for Advanced").

**Prompt policy**
- **Where:** a card **only on the workout summary screen**, only at 75 or above. Never during a workout, never on app open, never in the first 7 days after `levelSetAt`.
- **How often:** at least 14 days between prompts. [Not now] snoozes for 28 days. At most 3 prompts per transition; after that, readiness shows only in Settings. No prompt while `levelUpPrompts` is off (the Advanced default).
- **Copy example:** "18 workouts in 9 weeks, and Squat and Bench stalled three times. That's the sign linear gains are done. Intermediate adds rep ranges, RPE and strength charts." [Preview & switch] opens the §9.8 diff sheet.
- **Switching down:** allowed any time, with no prompts for the next 8 weeks.
- **Never automatic.** After a switch, items with `progression NULL` re-resolve (beginner linear or double becomes double over `[r, r+2]`). Explicit rules don't change.

---

## 11. Edge cases

| Case | Behaviour |
|---|---|
| Skip onboarding | Intermediate, no program. Home and Routines empty states offer "Pick a starter plan". |
| App killed mid-onboarding | `onboardingStarted` is set, so the legacy path is blocked and onboarding restarts at Q1. |
| Killed after install, before onboarded | Onboarding shows again. The installer reuses the active program with the same `template_id`, so nothing is duplicated. |
| Legacy install | Intermediate, the rest keys get the old value or 90, a one-time intro card, no visible change. |
| Level changed during a workout | Gates rebuild through `select`. Drafts and rest values already in memory are kept. |
| Beginner opens a routine with ranges or an RPE rule | Read-only chips; values saved unchanged; "More options" reveals them. |
| Beginner installs PHUL | Allowed. The explicit item rules apply; beginner flags stay. |
| History edited or deleted | Suggestions and readiness are recomputed at the next read. Nothing is stored. |
| Exercise in several routines | History is per exercise across routines; targets come from the current item. |
| Program routine deleted | Rotation skips it. When the program has no routines left, it is archived. |
| Program row removed | FK `SET NULL` on `routines.program_id`. `program_day` is ignored when `program_id` is NULL. |
| Fewer sets than target | `incomplete`: the weight holds and the miss streak is unaffected. |
| Deload below the bar | Floored at the equipment start weight, or `w` if that is lower. |
| kg / lb switch | Everything is stored in kg. Steps and rounding use the current unit. |
| Bodyweight analytics | 0 kg sets give 0 volume and no PRs (`stats_service.dart:12`). Fix this before shipping B3: rep PRs for bodyweight exercises, and "Best sets" shows reps. |
| Two accounts on one device | Shared data and shared `training.*` (documented). Becomes per-user through `_k()` when the account decision lands. |
| Notification permission denied | Rest runs in the app; Settings says rest alerts are off. Onboarding never deep-links to the exact-alarm page. |
| Unknown `progression` value read | Treated as `none` (forward compatible). |

---

## 12. Course concepts made visible (CSEN 1114)

| Concept | Where |
|---|---|
| SharedPreferences `getBool` / `getInt` / `setBool` / `remove` / `getKeys` (L5) | `TrainingProfile` overrides and `resetOverrides` |
| SQLite migration, CHECK, FK `ON DELETE SET NULL`, transaction (L3) | v4, `programs`, `ProgramRepository.enroll` |
| Named routes, `initialRoute`, `pushNamed(arguments:)`, `ModalRoute.of(context)!.settings.arguments` (L5) | Onboarding steps, `/settings/training {'focus'}`, `/workout/summary`, `/programs` |
| `List<Map<String,Object>>` with `...map()` (L2, Lab 2) | `onboarding_questions.dart` |
| Weighted score to threshold profile; "Start again" restart (Lab 2) | `LevelAdvisor` bands; summary completion bands; "Change answers" |
| Card + InkWell, RadioListTile semantics, ChoiceChip, FilterChip, SegmentedButton, Badge (L2/L3/L5, M3) | Option cards, days, library filters, level and units, Training row |
| GridView.count (L5) | Equipment step, program picker |
| ExpansionTile, SwitchListTile.adaptive, Slider.adaptive, CheckboxListTile (L2/L4) | Training settings, "More tips", summary targets |
| DefaultTabController / TabBar / TabBarView (L5) | Trends |
| LinearProgressIndicator, `MediaQuery.size × fraction` (L4) | Onboarding |
| Provider "lifted state" plus `select` (Tension 4) | `context.feature()` |

Hive is deliberately not used here (Tension 2).

---

## 13. Files

**New**
- `lib/models/experience_level.dart`, `lib/models/feature.dart`, `lib/models/program.dart`
- `lib/config/level_presets.dart`, `lib/config/training_limits.dart`
- `lib/state/training_profile.dart`, `lib/state/training_defaults.dart`
- `lib/data/onboarding_questions.dart`, `lib/data/starter_programs.dart`, `lib/data/swap_groups.dart` (D2 §5.6 table), `lib/data/form_cues.dart` (D2 §5.7 copy)
- `lib/services/exercise_history.dart`, `lib/services/progression_service.dart`, `lib/services/session_planner.dart`, `lib/services/next_workout.dart`, `lib/services/level_advisor.dart`, `lib/services/program_installer.dart`
- `lib/db/repositories/program_repository.dart`
- `lib/screens/onboarding/{onboarding_question_page,plan_preview_page,onboarding_args}.dart`, `lib/screens/training_settings_screen.dart`, `lib/screens/program_picker_screen.dart`, `lib/screens/workout_summary_screen.dart`
- `lib/widgets/{feature_gate,effort_picker,suggestion_chip,swap_sheet}.dart`

**Changed**
- `app.dart` (routes, AuthGate), `main.dart` (provider, legacy migration)
- `database_helper.dart` (v4), `library_seed.dart` (`applyMetadata`, parse), `tool/import_exercises.py`
- Models: exercise, routine, routine_exercise, set_entry
- `routine_repository.dart`, `session_repository.dart` (`set_type` in `updateSet`)
- `routine_store.dart`, `library_store.dart`, `settings_controller.dart`, `active_session_controller.dart`, `rest_timer_controller.dart`
- `workout_launcher.dart`
- `active_session_screen.dart`, `home_screen.dart`, `routines_screen.dart`, `routine_builder_screen.dart`, `exercise_library_screen.dart`, `trends_screen.dart`, `settings_screen.dart`
- `widgets/session_tile.dart`, `widgets/common.dart` (RestStepper limits)
- `services/stats_service.dart` (warm-ups, one PR per exercise per session), `services/rest_alert_service.dart` (public `requestPermission`)

---

## 14. Tests to add (the existing 36 stay green)

| File | Cases |
|---|---|
| `test/config/level_presets_test.dart` | Every Feature is present in every preset. **The Intermediate preset matches today's UI** (`restPerExerciseChip`, `plateLoadout`, `perExerciseRest`, `strengthCharts` on, `effortScale = rpe`). Beginner hides exactly the documented set. |
| `test/state/training_profile_test.dart` (`SharedPreferences.setMockInitialValues`) | A fresh profile is not onboarded. `setLevel` writes `levelSetAt` and keeps overrides. Setting a flag to its preset value removes the key. `resetOverrides` clears only `flag.*` and `effortScale`. Legacy with data and old rest 120: Intermediate, both rest keys 120, old key removed. Legacy with data and no old rest: both keys 90. Signed in with no data: onboarding still shows. `onboardingStarted` blocks the legacy path. Unknown keys and an unknown level are ignored. |
| `test/db/migration_test.dart` (extend) | v1 fixture to latest, plus a **v3 fixture** to v4: new columns NULL, `set_type = 'normal'`, `rest_seconds` still 90, data kept. **Schema parity:** `PRAGMA table_info`, `foreign_key_list` and `index_list` of a fresh database equal those of the migrated one for every table. CHECKs reject `progression = 'foo'`, `target_reps_max < target_reps` and `target_rpe = 4`. `applyMetadata` fills `level` from a test asset and keeps `notes` and `weaker_side`. |
| `test/db/program_repository_test.dart` | Enroll inserts 1 program and N routines with `program_day` 0..N-1 and items with rules. A second enroll archives the first. Deleting the program sets `program_id` to NULL. An injected failure rolls everything back. `updateTargets` keeps item IDs. `getAll` orders by program day. |
| `test/data/starter_programs_test.dart` | Every `exerciseId` is in `assets/data/exercises.json` (read with `File`) or `seedExercises`. `sets > 0`, `repsMax ≥ reps`, `target_rpe` within 5..10, rest within `RestLimits`. No duplicate exercise in a routine. Main lifts come first. `recommend()` is total over 3 levels × 5 day counts × 3 equipment values. Every `harderVariant` and swap-group ID exists. |
| `test/services/progression_service_test.dart` | **Linear:** start; hit gives +2.5 upper body and +5 lower body (Barbell Deadlift counts as lower body); hit plus Hard holds, then increases on a second hard hit; 1-2 misses hold; 3 misses deload 10% (at least one step, floored at 20 kg). **Double:** top of range gives +step with reps reset; mid-range gives +1 rep per set capped at R; the effort gate blocks the increase; no max means `[r, r+2]`; 3 misses deload one step. **RPE:** ≤7 gives +2 steps capped at 5%; 9 holds; 10 gives −1; a null RPE falls back to double. **Working weight:** [60, 60, 55] gives w = 55; [60, 60, 60, 40] with S = 3 gives w = 60. Incomplete is neutral. Gaps of 21 / 42 days give 90% / 80%; Advanced gets info only. **Bodyweight:** +1 rep, then the ladder, then +1 set (max 4). Unilateral uses min(L, R). Warm-ups and unfinished sessions are ignored. **lb:** a step is 5 lb, starts round down (8 kg becomes 15 lb). The dumbbell step pref 2.0 vs 2.5 works. No suggestion exceeds 10 kg. `none` or `progressionHints` off returns null. |
| `test/services/session_planner_test.dart` | Intermediate draft = previous session per set, with fallback to the target. Beginner draft = suggestion with an undo value. Calibration: Easy gives +step on the next draft; a manual edit disables calibration. `_advanceDraft` moves to the next planned set only when the logged set matched its prefill. |
| `test/services/active_session_test.dart` (extend) | `rateSet` updates the logged entry, not the next draft (regression for the RPE-on-next-set bug). `swapExercise` is refused when the card has sets or the exercise is a duplicate. `restFor` is used for freeform and added exercises. |
| `test/services/next_workout_test.dart` | A → B → A rotation. A deleted day is skipped. No sessions gives day 0. Freeform sessions are ignored. An in-progress session gives Resume. Without a program, the least-recently-done routine. |
| `test/services/level_advisor_test.dart` | Floors block early prompts. 2 stalled exercises reach 75. Two manual Intermediate flags count as the stall signal. I→A driven by RPE share. Bands map to labels. 14-day spacing, 28-day snooze, max 3, and off for Advanced. |
| `test/screens/onboarding_flow_test.dart` | Beginner → 3 days → Full gym → Start creates 2 routines in 1 program, a weekly goal of 3 and the level, then pushes `ActiveSessionScreen` in **6 taps or fewer** (the permission dialog is faked through a `RestAlerts` stub). Skip gives Intermediate with no routines. Back keeps answers. **No text on any onboarding route matches `RegExp(r'pro\b\|premium\|trial\|subscribe\|upgrade', caseSensitive: false)`.** |
| `test/screens/active_session_screen_test.dart` | Write the smoke test first. Beginner: no rest chip, effort faces after logging, a cue visible. Intermediate: suggestion chip, and Use applies the draft. A Beginner with a `restPerExerciseChip` override shows the chip. All levels pass `androidTapTargetGuideline` and `labeledTapTargetGuideline`. |
| `test/screens/routine_builder_test.dart` | A Beginner editing an item with `target_reps_max = 12` and the `rpe` rule saves both unchanged. Intermediate edits the range; `max < min` shows an error, not a crash. An invalid field off screen gives a snackbar, not an exception. |
| `test/screens/training_settings_test.dart` | Switching level shows the diff and keeps overrides. Routine and session counts are unchanged after a switch (the one-data-model guarantee). Reset clears overrides. The Beginner rest slider writes both keys. |
| `test/screens/workout_summary_test.dart` | Completion bands 49 / 50 / 75 / 100. Beginner targets update automatically. The Intermediate checkbox writes through `updateTargets`. The level-up card shows only at 75 or above and outside the snooze. |

---

## 15. Build order

| # | Scope | Done when |
|---|---|---|
| M0 | `git init` and a first commit (no VCS today). Smoke widget test for `ActiveSessionScreen`. `RestLimits`. `ExerciseHistory` with prefill from the previous session and the "Last time" line (table stake #1). `EffortPicker` with `rateSet` (RPE-after-set fix). `NextWorkout` resolver. | Prefill and effort regression tests pass |
| M1 | `Feature`, `LevelPreset`, `TrainingProfile`, `TrainingDefaults`, legacy migration, `FeatureGate` wiring, `TrainingSettingsScreen`, named routes | Intermediate parity test passes; a legacy install sees no change |
| M2 | Schema v4 (or v5), models, repositories, `applyMetadata`, builder range/rule UI, `starter_programs.dart` (B1–B4, I1–I3, A1), installer, Routines grouped by program | Migration, parity and catalog tests pass |
| M3 | Onboarding plus the AuthGate change, `ProgressionService`, `SessionPlanner`, suggestion chip and auto-apply, calibration, `WorkoutSummaryScreen` | Onboarding tap budget met; progression suite green |
| M4 | `LevelAdvisor`, level-up prompt, library filters, form cues, swaps, Trends tabs, bodyweight analytics fix, re-run the importer | All §14 tests green |
| M5 (advanced, optional) | Set-type UI, compact logger with PREV column and keypad (as a `compactLogger` flag inside the same card, not a separate card class), `top_set` rule, A2 Strength Wave with `week_offset`, hard sets per muscle, rep-max table | A full wave cycle simulated in tests |

**Conflicts and dependencies**
- Per-set rest also wants v4; whichever lands second takes v5.
- The rest-timer fixes (idle panel `:327`, permission prompt mid-set) pair with M0 and §6.3.
- The number-entry fix (weight dialog appends to the existing value) is a separate logging task.

---

## 16. Decisions for the student

1. **Account model:** optional account / guest, or single-user. This decides whether `training.*` stays device-wide (recommended now) or `_k()` becomes per-user.
2. **Dumbbell step for Egyptian racks:** default 2.5 kg, with 2.0 selectable in Settings and per item through `increment_kg`.
3. **Schema version order** relative to per-set rest (v4 or v5).
4. **Goal question:** left out to keep 6 taps; Barbell Basics covers strength-minded beginners. Add it later as an optional fourth step only if the tests show a need.
5. **Monetization:** everything here is free (Hevy charges for double progression). If a Pro tier ships, it is gated by `Entitlements`, never by `Feature`. Candidates: M5 periodized blocks, advanced analytics, cloud backup.
6. **free-exercise-db source:** download it to re-run the importer. Its `level`, `mechanic` and `category` values could not be checked locally.