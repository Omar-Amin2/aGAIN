# Workout Tracker: final plan for approval

**Status:** design only. Nothing in `/Users/omaric/Developer/workout_tracker` or the course folder was changed.

**Checked against the code (6 Oct 2026):**
- Schema is v3 (`lib/db/database_helper.dart:24`).
- 36 tests in `test/`.
- No `.git`.
- The v1 fixture has no `goals`, `user_profile` or `users` tables, and migrations 2 and 3 never create them.
- `RoutineRepository.save` deletes and re-inserts items, and `routine_builder_screen.dart:176` gives every item a new UUID on each save.
- `ActiveSessionScreen` reads the concrete `RestAlertService` (`:43-48`).
- `active_session_test.dart:60-66` asserts the pre-log RPE behaviour, which is the bug.
- `tool/data/fedb.json` holds all 876 free-exercise-db rows with level (525 beginner / 294 intermediate / 57 expert), mechanic and category.

**Effort scale:** S ≤ 1 day, M 2–4 days, L 5+ days. Day counts are **padded ×1.5** for one student and include writing the tests. Working with an AI assistant may compress the coding, but device QA and review don't compress.

---

## 1. Executive summary

1. **Positioning:** the fast, offline gym log that never holds your data or your split hostage. Everything Strong caps or charges for is free: unlimited routines, every chart, export, plate math. You start without an account in about a minute, and the app adapts to Beginner, Intermediate and Advanced without turning into three apps.
2. **Bet 1, logging at Strong's speed with correct numbers:** last time's values on every set row, one set table, effort rated on the set just logged, set types, PRs during the workout, honest duration and Pause.
3. **Bet 2, a rest timer people trust (your explicit ask):** per-set rest plus a separate rest before the next exercise, no timer after the final set, and Android alerts that work (permission asked before the workout, a lock-screen countdown, and detection of late alerts).
4. **Bet 3, a 7-tap guided start:** 3 questions, then a free starter program, then progression that explains itself. All of it is free (Hevy charges for double progression). Advanced users keep a plain logbook.
5. **Bet 4, data you own:** guest-first, CSV export, Recently deleted, then Strong/Hevy import and free backup and sync.
6. **Bet 5, fair pricing priced for Egypt:** one optional Pro tier (periodized blocks, Insights+, cosmetics) at $19.99/yr or EGP 299.99/yr, a lifetime plan honoured forever, no ads, and no paywall in onboarding or logging.
7. **Course:** every lecture concept marked "no" or "partially" lands in P1–P5, each in a place where it fixes an audited problem. Most of them land in P2, straight after the data foundation.
8. **Engineering:** one schema owner and one v4 migration for the whole course scope. Every phase after it adds no migration until post-course work begins.

---

## 2. Phased roadmap

### Rules for every phase
- `flutter analyze` is clean and every test passes. Only three existing tests are changed on purpose: the RPE step in `active_session_test.dart:60-66` (P0, because it asserts the bug), `widget_test.dart` (P1, because forced sign-up is removed), and `migration_test.dart`, which gains v4 assertions.
- An airplane-mode check passes: start, log, finish, view History and Trends.
- `DemoSeeder` (`lib/db/demo_seeder.dart`) is updated for the phase's features, and `test/layout_test.dart:46` stays green.
- `git tag phase-N`.
- **Migrations:** P1 is the only course-scope migration (v3→v4). P7, P8 and P9 each have exactly one (v5, v6, v7).

### Cut lines

| Cut | Phases | Padded days |
|---|---|---|
| **25-day fallback** (items tagged **[min]**) | P0, P1, P2[min], P3[min], P4[min] | ~28 |
| **Course full (recommended)** | P0–P5 | ~54 |
| Course + polish | + P6 | ~59 |
| Public beta | + P7 | +~20 |
| Charging | + P8 (partial), P9 | +~75 |

---

### P0: Baseline and critical fixes (no migration)

**Goal:** put the project under version control with a test harness, then fix every defect that corrupts data, crashes, blocks a flow or fails accessibility.

**Features**

- **Version control**
  - `git init`, a first commit "baseline v3, 36 tests", and the tag `baseline-v3`.
  - `tool/check.sh` runs `flutter analyze && flutter test`.
  - Capture the "before" screenshots from the tag.
- **Test harness** [min]
  - `test/support/harness.dart` provides `pumpApp()` and `pumpSession()` using sqflite ffi in memory, `SharedPreferences.setMockInitialValues`, `FakeRestAlerts` and a fake clock.
  - `main.dart` provides `Provider<RestAlerts>.value(restAlerts)`, and `active_session_screen.dart:43-48` reads `RestAlerts` instead of the concrete service.
- **Frozen schema:** `test/db/fixtures/schema_v3.dart` is a verbatim copy of today's `DatabaseHelper.schema`.
- **`lib/config/rest_limits.dart`** [min]
  - Values: `off = 0, min = 15, max = 900, step = 15, fallback = 90, warmup = 60, presets = [60, 90, 120, 180, 300]`, plus `clamp()`.
  - Replaces the hard-coded values at `routine_exercise.dart:16`, `settings_controller.dart:18`, `rest_timer_controller.dart:15, 20-21, 65`, `common.dart:479` and `active_session_controller.dart:86`.

**Fixes**

| # | Bug (file:line) | Fix |
|---|---|---|
| 1 [min] | Grey text: `bodyMedium` is `textSecondary` (`app_theme.dart:110`) | Set `bodyMedium` to `textPrimary`. The 6 call sites that meant secondary use `context.secondaryText`: `common.dart:60,130`, `active_session_screen.dart:123,495`, `session_tile.dart:129`, `exercise_details_sheet.dart:194`. New tokens in all 3 presets (`app_palette.dart:124-157`): `textSecondary` .76, `textTertiary` .62, new `controlBorder` white .40, new `dangerText` #FF7A7C, CTA `primary` #CC3338 (plates keep #E0393E). |
| 2 [min] | Typing in the weight dialog appends to the old value (55 becomes 5560) (`:529`) | New `lib/widgets/number_entry.dart` with `showNumberEntry(kind, min, max)`: all text selected on open, `TextInputAction.done` submits. Reps becomes tappable too. |
| 3 [min] | RPE is stored on the *next* set (`active_session_controller.dart:212,226`; help text `:751`) | Remove `draftRpe`. Add `rateLastSet(e, rpe)`, which updates the newest entry after awaiting `_pendingSaves[id]` and rolls back on failure. Chips appear after set 1, labelled "RPE for set N". Help copy: "Tap a number right after a set to rate it." |
| 4 [min] | A double tap logs two sets (`:717`) | `logNext(e)` works out the slot inside the controller, with an `_inFlight` guard per exercise and **no time-based debounce**. |
| 5 [min] | Finish becomes a dead end: `finish()` sets `_closed` before writing (`:259`), and `_close` has no try (`:98-110`) | Set `_closed` only after a successful write. `try/catch/finally` resets `_closing`, with the snack "Couldn't save. Your sets are safe, try again." The leave sheet's "Finish & save" skips the second confirm (`:147`). |
| 6 [min] | −15 to 0 doesn't cancel the alert (`rest_timer_controller.dart:66`) | Route it through `skip()`. |
| 7 [min] | Schedule/skip race; permission prompts mid-set; the exact-alarm page opens mid-workout (`rest_alert_service.dart:42-66`) | Use an absolute `endsAt` plus a generation counter, and wrap the call in try/catch with an inexact fallback. `schedule()` never requests permission. `startWorkout` asks for notification permission *before* pushing the session screen, if `rest.permissionAsked` is unset. The exact-alarm page is never opened from the timer (its proper flow is in P4). |
| 8 | The alerts toggle is read once (`:45`) | `alertsEnabled: () => settings.restAlerts`, read at schedule time. |
| 9 [min] | Builder save crashes on a card scrolled off screen (`routine_builder_screen.dart:153, 173-175`) | Validate the `_Draft` controllers with `tryParse`. Show a snackbar naming the exercise, call `Scrollable.ensureVisible`, and build the items inside the `try`. |
| 10 | The builder's rest toggle overwrites per-exercise values (`:282-287`) | The toggle no longer overwrites (it is removed entirely in P4). |
| 11 | A weekly goal of 0.4 saves 0, violating the CHECK (`trends_screen.dart:475`) | Whole number ≥ 1 validator, plus try/catch with a snackbar. |
| 12 | 1RM goal progress counts unfinished workouts (`stats_service.dart:155`) | Count finished sessions only. |
| 13 | PR count is inflated (`stats_service.dart:119`) | At most one PR event per exercise per session. |
| 14 | Creating a custom exercise has no error handling and ignores the typed query (`exercise_library_screen.dart:54, 307`) | try/catch, and prefill the name from the query. |
| 15 | Notes are lost when the sheet is dismissed (`exercise_details_sheet.dart:185`) | Autosave with a 600 ms debounce, plus a save in `dispose`. |
| 16 [min] | TalkBack always selects Home (`glass_nav_bar.dart:130-135`) | Each destination gets `Semantics(button, selected, onTap: () => onChanged(i))`. The lens bar stays. |
| 17 | Small tap targets | Stepper ± becomes 48×56 (`:868`), timer buttons 48 (`:363`), and the rest chip gets padding (`:955`). |

**Files:** `main.dart`, `app_theme.dart`, `app_palette.dart`, `common.dart`, `active_session_screen.dart`, `active_session_controller.dart`, `rest_timer_controller.dart`, `rest_alert_service.dart`, `workout_launcher.dart`, `routine_builder_screen.dart`, `trends_screen.dart`, `stats_service.dart`, `exercise_library_screen.dart`, `exercise_details_sheet.dart`, `glass_nav_bar.dart`, `session_tile.dart`, `exercise_demo.dart`. New: `lib/config/rest_limits.dart`, `lib/widgets/number_entry.dart`, `tool/check.sh`, `test/support/harness.dart`.

**Migration:** none.

**Tests**
- New `test/screens/active_session_smoke_test.dart`.
- `active_session_test.dart`:
  - `rateLastSet`: log 2 sets and rate 8; set 2 has 8, set 1 is null and the next draft is null. A slow (Completer-delayed) insert still persists the rating, and a failed update rolls back.
  - Two `logNext` calls in the same microtask write 1 row.
  - A throwing repository keeps Finish usable.
  - **The `:60-66` RPE step is rewritten** to rate after logging; its "RPE is per set" intent is kept.
- `test/state/rest_timer_controller_test.dart`: −15 to 0 sends `cancel`, and a schedule that completes after `skip` is dropped.
- `test/screens/routine_builder_test.dart`: an invalid field off screen gives a snackbar, not an exception.
- `stats_service_test.dart`: unfinished sets are ignored for 1RM goals, and PRs count once per session (the `:66` expectation of 2 still holds).
- Weight dialog: typing `60` gives 60.
- Navigation: a semantics tap on "Trends" selects index 3.
- `test/theme/contrast_test.dart` (pure Dart WCAG): text tokens ≥ 4.5:1 on base, card and strong fills for all 3 presets, and `controlBorder` ≥ 3:1.

**Lecture concepts:** none new. Viva: DevTools Widget Inspector and performance overlay on the session screen.

**Acceptance**
- The repo is under git with the tag.
- All tests pass (36, plus about 14 new).
- RPE lands on the set it rates.
- No permission prompt appears mid-set.
- The airplane-mode check passes.

**Effort:** M, 5 days.

**Risks**
- The contrast change shifts the look slightly. Accepted; compare before/after screenshots.
- Without the mid-workout exact-alarm prompt, Android 14 alerts are inexact until P4. Accepted and documented.

---

### P1: Foundation: schema v3→v4, guest-first, TrainingProfile core

**Goal:** one migration that carries every column the course scope needs, routine items that keep their ids, and no forced account.

**Features**

- **Schema registry** (`lib/db/schema.dart`) [min]
  - `TableDef` / `ColumnDef(name, sql, since)`.
  - `DatabaseHelper.schema` is generated from it, so each CREATE TABLE lists its columns in registry order.
  - `migrations[4]` = repair statements + generated `ADD COLUMN`s (`since == 4`, in registry order) + v4 extras (new tables, backfills, indexes).
  - v2 and v3 stay as literal SQL because they have already shipped.
  - A parity test (below) guards it.
- **Migration v4** (SQL below) [min].
- **`DatabaseHelper.instance`** (Lecture 3 pattern): `static Future<DatabaseHelper> get instance` opens lazily once and is used by `main.dart`. `open({factory, path, library})` stays for tests. There is no throwing factory.
- **Models** (all gain `copyWith`; `RoutineExercise` and `SetEntry` lack one today)

  | Model | Changes |
  |---|---|
  | `Exercise` | `level`, `mechanic`, `category`, `isCustom`, `archivedAt`, `weightStepKg`. Getters: `isCompound` (= `mechanic == 'compound'`, or Barbell when mechanic is null), `isLowerBody` (Legs, or the name contains "deadlift"), `isBodyweight`. |
  | `Routine` | `position`, `programId`, `programDay` |
  | `RoutineExercise` | `targetRepsMax`, `targetRpe`, `progression` (`ProgressionRule?`), `warmupSets`, `setRestOverrides` (`List<int?>`), `nextRestSeconds`, `RestPlan get rest`, `repsMax`, `targetRepsLabel` |
  | `WorkoutSession` | `name`, `pausedAt`, `pausedSeconds`, `lastActiveAt`, `deletedAt` |
  | `SetEntry` | `setType` (`SetType`, default normal), `effort` (`Effort?`), `loggedAt`, `occurrence`. An assert enforces `effort == null` or `rpe == null`. |
  | New `Program` (`lib/models/program.dart`) | `id`, `templateId`, `name`, `startedAt`, `archivedAt`, `isActive` |
  | New enums | `lib/models/set_type.dart`; `lib/models/experience_level.dart` (`ExperienceLevel`, `EffortScale {off, simple, rpe, rir}`, `Effort {easy, good, hard}`, `ProgressionRule {none, linear, doubleProgression, rpe, topSet}`, `EquipmentAccess`) |

- **Repositories**
  - `RoutineRepository.save` **keeps ids**: in one transaction it updates the name, UPDATEs items by id, INSERTs new ids, and DELETEs ids that were removed.
  - New `reorder(List<String> ids)` and `updateItems(Map<String, RoutineExercise>)`.
  - `getAll` orders by `program_id IS NULL, program_id, program_day, position, created_at`.
  - `SessionRepository.insertSet` writes `logged_at` and updates `last_active_at` in one transaction.
  - New `recentSetsFor(Set<String> exerciseIds, {int maxSessions = 6})`, which covers finished, non-deleted sessions newest first and uses `idx_set_entries_exercise_logged`.
  - New `updateTiming(id, {DateTime? start, int? durationSeconds})`.
- **Builder:** `_Draft` keeps `RoutineExercise? original`, and `_save` builds `original?.copyWith(...) ?? RoutineExercise(id: uuid, ...)`. Hidden columns survive any edit. [min]
- **Library metadata**
  - `LibrarySeed.applyMetadata(Batch)` runs `UPDATE exercises SET level=?, mechanic=?, category=? WHERE id=? AND is_custom=0` for every asset row and seed. It is called in `_onCreate` after `applyTo` and in `_onUpgrade` when `from < 4`.
  - `tool/import_exercises.py` `row()` and the `seeds` comprehension keep `level`, `mechanic` and `category`. Re-run it against `tool/data/fedb.json`.
  - A `library.assetVersion` pref lets future asset refreshes run `applyMetadata` without a schema bump.
- **Guest-first** [min]
  - `AppGate` replaces `AuthGate` (`app.dart:44-57`): `training.isOnboarded ? MainShell : WelcomeScreen`. Welcome's "Start training" calls `training.completeOnboarding()`; P5 swaps that for the questions.
  - `LegacyAuthMigration.run(db, prefs)` copies `display_name` to `profile.displayName` and removes `auth.currentUserId`. An existing install with data is marked onboarded.
  - The Home greeting and a Settings "Your name" field use `profile.displayName`.
  - The sign-in and sign-up UI are no longer routed. `users`, `PasswordHasher` and `UserRepository` stay (so the "password hashing" test stays green) until P9.
- **`TrainingProfile` core** (`lib/state/training_profile.dart`) [min]
  - Fields: `level?`, `onboardedAt`, and rest defaults `training.restCompoundSeconds`, `training.restOtherSeconds`, `training.warmupRestSeconds`, `training.restBeforeNextSeconds`.
  - Methods: `restFor(Exercise?)` and `migrateLegacy({hasData, legacyRestSeconds})`.
  - All readers of `settings.defaultRestSeconds` move over **in the same commit**: `workout_launcher.dart:35,72`, `active_session_screen.dart:44`, the builder's shared rest, and the Settings row. Only then is the old key deleted.
- **DemoSeeder:** no sign-up. Sets `profile.displayName = 'Alex Demo'`, marks the account onboarded at Intermediate, and seeds routines with a position.

**Migration v3 → v4** (SQLite 3.8-safe: no `RENAME COLUMN`, no window functions, no UPSERT, no JSON1)

```dart
4: [
  // 1. Repair v1-origin installs (v1 had no goals/user_profile/users; v2/v3 never created them).
  //    DDL identical to schema, so parity holds.
  'CREATE TABLE IF NOT EXISTS goals (...)', 'CREATE TABLE IF NOT EXISTS user_profile (...)',
  'CREATE TABLE IF NOT EXISTS users (...)',
  // 2. exercises
  "ALTER TABLE exercises ADD COLUMN level TEXT CHECK (level IS NULL OR level IN ('beginner','intermediate','expert'))",
  "ALTER TABLE exercises ADD COLUMN mechanic TEXT CHECK (mechanic IS NULL OR mechanic IN ('compound','isolation'))",
  'ALTER TABLE exercises ADD COLUMN category TEXT',
  'ALTER TABLE exercises ADD COLUMN is_custom INTEGER NOT NULL DEFAULT 0 CHECK (is_custom IN (0, 1))',
  'ALTER TABLE exercises ADD COLUMN archived_at INTEGER',
  'ALTER TABLE exercises ADD COLUMN weight_step_kg REAL CHECK (weight_step_kg IS NULL OR weight_step_kg > 0)',
  "UPDATE exercises SET is_custom = 1 WHERE id NOT LIKE 'seed-%' AND id NOT LIKE 'fedb-%'",
  // 3. programs
  '''CREATE TABLE programs (
       id TEXT PRIMARY KEY,
       template_id TEXT NOT NULL CHECK (length(template_id) > 0),
       name TEXT NOT NULL CHECK (length(trim(name)) > 0),
       started_at INTEGER NOT NULL,
       archived_at INTEGER CHECK (archived_at IS NULL OR archived_at >= started_at))''',
  // 4. routines
  'ALTER TABLE routines ADD COLUMN position INTEGER NOT NULL DEFAULT 0 CHECK (position >= 0)',
  'ALTER TABLE routines ADD COLUMN program_id TEXT REFERENCES programs(id) ON DELETE SET NULL',
  'ALTER TABLE routines ADD COLUMN program_day INTEGER CHECK (program_day IS NULL OR program_day >= 0)',
  'UPDATE routines SET position = (SELECT COUNT(*) FROM routines r2 WHERE r2.created_at < routines.created_at '
      'OR (r2.created_at = routines.created_at AND r2.id < routines.id))',
  'CREATE INDEX idx_routines_program ON routines(program_id)',
  // 5. routine_exercises
  'ALTER TABLE routine_exercises ADD COLUMN target_reps_max INTEGER CHECK (target_reps_max IS NULL OR target_reps_max >= target_reps)',
  'ALTER TABLE routine_exercises ADD COLUMN target_rpe REAL CHECK (target_rpe IS NULL OR (target_rpe >= 5 AND target_rpe <= 10))',
  "ALTER TABLE routine_exercises ADD COLUMN progression TEXT CHECK (progression IS NULL OR progression IN ('none','linear','double','rpe','top_set'))",
  'ALTER TABLE routine_exercises ADD COLUMN warmup_sets INTEGER NOT NULL DEFAULT 0 CHECK (warmup_sets BETWEEN 0 AND 10)',
  'ALTER TABLE routine_exercises ADD COLUMN set_rest_seconds TEXT',
  'ALTER TABLE routine_exercises ADD COLUMN next_rest_seconds INTEGER CHECK (next_rest_seconds IS NULL OR next_rest_seconds BETWEEN 0 AND 900)',
  // 6. workout_sessions
  'ALTER TABLE workout_sessions ADD COLUMN name TEXT',
  'ALTER TABLE workout_sessions ADD COLUMN paused_at INTEGER',
  'ALTER TABLE workout_sessions ADD COLUMN paused_seconds INTEGER NOT NULL DEFAULT 0 CHECK (paused_seconds >= 0)',
  'ALTER TABLE workout_sessions ADD COLUMN last_active_at INTEGER',
  'ALTER TABLE workout_sessions ADD COLUMN deleted_at INTEGER',
  'UPDATE workout_sessions SET last_active_at = COALESCE(finished_at, date)',
  'UPDATE workout_sessions SET name = (SELECT r.name FROM routines r WHERE r.id = workout_sessions.routine_id) WHERE routine_id IS NOT NULL',
  // 7. set_entries
  "ALTER TABLE set_entries ADD COLUMN set_type TEXT NOT NULL DEFAULT 'normal' CHECK (set_type IN ('normal','warmup','drop','failure'))",
  "ALTER TABLE set_entries ADD COLUMN effort TEXT CHECK (effort IS NULL OR effort IN ('easy','good','hard'))",
  'ALTER TABLE set_entries ADD COLUMN logged_at INTEGER',
  'ALTER TABLE set_entries ADD COLUMN occurrence INTEGER NOT NULL DEFAULT 0 CHECK (occurrence >= 0)',
  'UPDATE set_entries SET logged_at = (SELECT w.date FROM workout_sessions w WHERE w.id = set_entries.session_id)',
  'CREATE INDEX idx_set_entries_exercise_logged ON set_entries(exercise_id, logged_at)',
],
```

- **What's left out, and why**
  - `routine_exercises.increment_kg`: replaced by `exercises.weight_step_kg` plus a quirk table (`kStepOverrides` in `lib/config/training_limits.dart`, e.g. `fedb-Goblet_Squat` gets the dumbbell step).
  - Per-item `warmup_rest_seconds`: the Settings value covers it.
  - `programs.week_offset`: belongs to P9 periodization.
  - Sync `updated_at` columns: there are no triggers until P9.
  - Import, superset, tracking and body tables: they belong to v5/v6.
- **`occurrence`** is 0 for the first card of an exercise in a session. v4 always writes 0; P7 uses it for "the same exercise twice".
- **Dart enforces** what the column CHECKs can't: `effort` and `rpe` are mutually exclusive, and `set_rest_seconds` must be valid JSON.

**Files:** `lib/db/schema.dart` (new), `database_helper.dart`, `library_seed.dart`, `tool/import_exercises.py`, `assets/data/exercises.json`, the models above, `routine_repository.dart`, `session_repository.dart`, `routine_builder_screen.dart`, `app.dart`, `main.dart`, `welcome_screen.dart`, `home_screen.dart`, `settings_screen.dart`, `settings_controller.dart`, `workout_launcher.dart`, `demo_seeder.dart`. New: `lib/state/training_profile.dart`, `lib/services/legacy_auth_migration.dart`, `lib/models/program.dart`, `set_type.dart`, `experience_level.dart`.

**Tests**
- `migration_test.dart` (extended):
  - **Parity:** `PRAGMA table_info` (including `cid` order), `foreign_key_list` and `index_list` are equal for a fresh database, v1→v4 and v3→v4.
  - A v3 fixture with a value in **every** v3 column survives.
  - A v1 fixture gains `goals`, `user_profile` and `users`.
  - Backfills: `position` follows `created_at` (ties broken by id); `is_custom` is set only for UUID ids; `logged_at` and `name` are filled.
  - CHECKs reject `set_type 'bogus'`, `effort 'meh'`, `progression 'foo'`, `target_reps_max < target_reps`, `target_rpe 4`, `next_rest_seconds 901`, `warmup_sets 11` and `position -1`.
  - Deleting a program sets `routines.program_id` to NULL.
  - `applyMetadata` fills `level` and leaves `notes` and `weaker_side` alone.
- `database_test.dart`: `save` keeps item ids; `reorder` persists.
- New `test/screens/routine_builder_roundtrip_test.dart`: opening and saving an item with every optional column set leaves the row map unchanged.
- New `test/state/training_profile_test.dart`:
  - Data plus a legacy rest of 120 gives level Intermediate, both rest keys 120, and the old key removed.
  - No legacy key gives 90.
  - No data means not onboarded.
- **`widget_test.dart` rewritten:** Welcome → "Start training" opens MainShell, with no account fields.
- The asset-parse test still passes on the regenerated asset.

**Lecture concepts:** SQLite migration with CHECK, FK `ON DELETE SET NULL` and a transaction (L3); the DatabaseHelper singleton (L3); SharedPreferences `remove`/`getKeys` (L5).

**Acceptance**
- A v3 database from `baseline-v3` upgrades on a device with no data loss. Run the migration on an **API 21 or 23 emulator** (SQLite 3.8/3.9) as well as a current one.
- A fresh install shows no account fields.
- A legacy install shows no visible change.

**Effort:** M, 6 days.

**Risks**
- Bugs in the generator. Mitigated by the parity test.
- Users lose "Sign out". Accepted, because the data was never separated per user.

---

### P2: Course concept pass and navigation (no SQL migration; Hive boxes added)

**Goal:** make the lecture widgets visible where they fix audited UX problems, without changing the brand look or the logging loop.

**Features**

1. **Glass skin on real widgets (theme-level)** [min]
   - Each custom widget is rebuilt on its Material counterpart:

     | Today | Built on |
     |---|---|
     | `GlassPanel` | `Card` (transparent, elevation 0) |
     | `PrimaryButton` | `ElevatedButton`; `ButtonStyle.backgroundBuilder` draws the "lower lip" |
     | `GlassButton` | `OutlinedButton` |
     | `GlassIconButton` | `IconButton` (48 dp) |
     | `GlassSegmented` | `SegmentedButton` |
     | `GlassChip` | `FilterChip`, `ChoiceChip` or `ActionChip` |

   - Component themes go in `buildAppTheme`.
   - Session cards render solid (`blur: false`).
2. **Scaffold and app bars** [min]
   - `GlassScaffold` gains `appBar`, `floatingActionButton` (+ location), `drawer` and `endDrawer` slots; `endDrawerEnableOpenDragGesture: false`.
   - `AppBar` on pushed screens: Library, Routine builder, Settings (Android) and Progress photos.
3. **Named routes** (`lib/app_routes.dart`) [min]

   | Route | Arguments | Returns |
   |---|---|---|
   | `'/'` | — | — |
   | `'/settings'` | — | — |
   | `'/library'` | `{'pickMode': bool, 'alreadyAdded': Set<String>}` | `List<Exercise>` |
   | `'/routine-builder'` | `{'routine': Routine?}` | — |
   | `'/progress-photos'` | — | — |

   - `initialRoute: '/'`; `onUnknownRoute` goes to `'/'`.
   - `openRoutineBuilder()` (`routine_builder_screen.dart:24`) becomes a `pushNamed`.
   - The session screen keeps constructor injection through `adaptiveFullscreenRoute()` (`CupertinoPageRoute` on iOS).
4. **Routines tab** [min]
   - `DefaultTabController(2)` with Routines | Exercises, which fixes the library hidden behind an unlabelled book icon (`routines_screen.dart:35-40`).
   - `FloatingActionButton.extended` "New routine" / "New exercise": `endFloat`, `RoundedRectangleBorder(AppRadii.md)`, hidden while the keyboard is up. It is Android-only (`AppPlatform.isIOS ? null : FAB`); iOS gets a header `IconButton(Icons.add)`.
   - `ReorderableListView` writes `routines.position`. Cards show "Last done Tue". The menu gains Duplicate.
5. **Exercises view** (`lib/screens/exercise_library_view.dart`) [min]
   - `SearchBar` backed by the new `lib/services/exercise_search.dart`: stems, compact substring, synonyms (rdl, ohp, db, bb, kb, ez, bw, pec deck → Butterfly), ranking by past use. Fixes "pull up" (`library_store.dart:32`).
   - With an empty query, a "Browse by muscle" grid: `GridView.count` (2, 4 or 8 columns) of cards with `Image.asset('assets/images/muscles/<g>.webp')`. Icons are used until the art exists.
   - Sort sheet: `RadioListTile.adaptive<LibrarySort>` with Relevance / A–Z / Recently used.
   - Hive favorites: a ★ toggle, wrapped in `ValueListenableBuilder(box.listenable())`.
   - Pick mode: `Checkbox.adaptive`, plus an info button that previews the demo (fixes `:155, :232-244`).
6. **Drawer** (`lib/widgets/main_drawer.dart`): `endDrawer` opened from the Home avatar and the rail's trailing avatar. `CircleAvatar` header, then Progress photos, Exercise library, Settings, RPE guide, and About & licences (credits free-exercise-db).
7. **Navigation**
   - `GlassNavRail` is built on `NavigationRail` from **600 dp** (fixes `layout.dart:29`).
   - `AppIcons` uses `CupertinoIcons` on iOS; back and menu glyphs use `Icons.adaptive.arrow_back` and `Icons.adaptive.more`.
   - A `Badge` marks History while a workout is unfinished. (Removed in UX round 2: the workout-in-progress bar above the tab bar says so on every tab; the lecture's `Badge` is skipped, decisions.md.)
8. **Trends**
   - `TabBar` Overview | Lifts | Goals on compact and medium widths. Expanded widths keep the dashboard, with rows paired through `IntrinsicHeight` (fixes the gap at `layout.dart:80-85`).
   - Goal exercise picker: `DropdownMenu(enableFilter: true)` over exercises that have logged sets (fixes the 866-item list at `:511-519`).
   - Weekly goal: `Slider.adaptive(1..7, divisions: 6)`.
   - Goal cards get a menu with Edit and Delete.
   - Week labels use `DateFormat.MMMd`; the current week is outlined as "so far".
   - On tablets, `OrientationBuilder` shows Lifts in landscape as chart and PR list side by side.
9. **History:** session detail gets "Change date": `showDatePicker(...).then((d) { if (d == null) return; ... })` → `updateTiming`, keeping the time of day and the duration.
10. **Home** [min]
    - `NextWorkout.resolve` (`lib/services/next_workout.dart`, pure) picks the next routine after the last finished one in position order, wrapping round. If the last workout was freeform, routines never done come first. Fixes `home_screen.dart:194-201`.
    - A "Change" sheet; one `OutlinedButton.icon` "Freeform workout"; the "All routines" button is removed.
11. **Settings**
    - Android: `GlassScaffold(appBar: AppBar)`. iOS: `CupertinoPageScaffold` + `CupertinoNavigationBar`, with a nested transparent `Scaffold` so Material widgets and SnackBars work.
    - Theme: `SegmentedButton<ThemeMode>` (System / Light / Dark), with the light "Chalk" palette (UI doc §3 tokens). Default is **dark**. `AnnotatedRegion` moves inside `MaterialApp.builder`.
    - Remove the dead rows: the Language placeholder, any "Phase N" text, and the disabled dark-mode switch.
    - `AdaptiveTextButton` lives in `lib/widgets/adaptive.dart`.
12. **Progress photos** (`lib/screens/progress_photos_screen.dart`, `lib/state/progress_photo_store.dart`)
    - Hive box `progress_photos` holds `{imagePath (relative), takenAt (ms), note}`. **No body weight here.**
    - Capture: `pickImage(source: camera, preferredCameraDevice: CameraDevice.front, imageQuality: 85, maxWidth: 1440)`, or `pickMultiImage(limit: 10)` followed by one `showDatePicker` for the batch.
    - Source chooser: `SimpleDialog` on Android, `CupertinoActionSheet` on iOS.
    - Grid: `GridView.builder`. Delete removes the file and the record. Add with `FloatingActionButton.extended`.
    - Update the copy in `Info.plist:61-64`.
13. **Exercise details**
    - On first view, show `Image.network(DemoService.baseUrl + path)` while the cache downloads (`exercise_demo.dart`).
    - Instructions go in an `ExpansionTile` "How to do it · N steps".
14. **App identity:** app icon via `flutter_launcher_icons` (dev dependency); a white notification icon `res/drawable/ic_stat_rest.xml` (`rest_alert_service.dart:26`); a real `pubspec.yaml` description.

**Dependencies:** `hive ^2.2.3` and `hive_flutter ^1.1.0` (the dry run resolved), `flutter_launcher_icons ^0.14.4` (dev). Boxes open in `main.dart` with `Hive.initFlutter()`. On startup, `favorites.prune(library.byId.keys)`.

**Migration:** none.

**Tests**
- `test/nav/navigation_test.dart`: rail at 600 dp, bar at 599; badge appears with an in-progress session; the drawer opens.
- `test/nav/routes_test.dart`: the builder with arguments shows "Edit routine"; library pick mode returns a list; an unknown route lands on `/`.
- `test/platform/adaptive_test.dart` with `AppPlatform.debugIsIOS`: no FAB and a header `+`; Cupertino Settings, where SnackBars still work; Cupertino icons.
- `test/state/theme_mode_test.dart`.
- `test/state/favorites_store_test.dart` (`Hive.init(tempDir)`).
- `test/state/progress_photo_store_test.dart`: relative path; delete removes the file; a missing file is tolerated.
- `library_search_test.dart` on the real asset: "pull up" → Pullups, "rdl" → Romanian Deadlift, "ohp" → Overhead Press, "pec deck" → Butterfly, "lunges" → Dumbbell Lunges.
- `test/services/next_workout_test.dart`: PPL rotation, freeform last, never-done first, empty-routine CTA.
- Contrast test extended to the light palette.
- `test/a11y/guidelines_test.dart`: `androidTapTargetGuideline`, `iOSTapTargetGuideline` and `labeledTapTargetGuideline` on Home, Routines, Library and Settings (no pixel-contrast checks over blur).

**Lecture concepts:** most of §6.

**Acceptance**
- The demo script (§6 "demo step") runs on an Android phone emulator **and** an iPad simulator.
- The logging loop is unchanged: 1 tap for an unchanged set, 2 taps for ±2.5.
- DevTools shows no frame-time regression on the session screen.

**Effort:** L, 12 days. The [min] part (items 1–5 and 10) is about 6 days.

**Risks**
- The theme migration shifts paddings. Mitigate with before/after screenshots at 360×640.
- The light palette needs tuning, but the default stays dark.
- Hive pin conflicts (the dry run passed).

---

### P3: Logging core (no migration)

**Goal:** Strong-level logging speed with correct numbers.

**Features**

1. **Previous performance and prefill** [min]
   - `lib/services/previous_performance.dart`: scoped to this routine first, with a global fallback. Uses finished, non-deleted sessions only. Slots are (class, ordinal, side), so warm-ups don't shift working-set numbers.
   - `lib/services/prefill_policy.dart` `seedFor()`, rules in order:
     1. A dirty draft is kept.
     2. `prefillFrom = routineTarget` uses the target.
     3. Previous slot + Δ, where Δ is today's change on the previous set.
     4. Today's earlier set of the same type.
     5. Target, or the 40/60/80% warm-up ramp.
     6. The last value logged for this exercise anywhere.
     7. Defaults.
     8. The second side copies the first.
   - `PrefillSource.suggested` is reserved for P5.
   - Replaces `_lastSets` (`workout_launcher.dart:45-54`). Data comes from `SessionRepository.recentSetsFor`, not from scanning HistoryStore.
2. **Set table** (`lib/widgets/session/set_table.dart`; `active_session_screen.dart` is split into `lib/widgets/session/{set_table, draft_panel, effort_row, pr_chip}.dart`) [min]
   - Columns: SET | PREVIOUS | KG | REPS | ✓.
   - Rows are pre-allocated to the target (warm-ups plus working sets). Freeform shows the logged sets plus one.
   - **Ghost rows show values; tapping one makes it current and loads it into the steppers.** Only Log, or ✓ on the current row, logs a set.
   - A logged ✓ is **not** a toggle. Delete by swipe, with an Undo snackbar and `CustomSemanticsAction('Delete set')`.
   - PREVIOUS is the only "last time" display; there is no extra line.
   - The plate loadout collapses to one line ("20 + 2×25 + 2×2.5") and expands on tap; the choice is remembered.
   - The Log button stays in place.
3. **Effort row** (`lib/widgets/effort_picker.dart`) [min, RPE scale only]
   - One persistent, fixed-height row under the table, labelled "Effort · set 2". Before set 1 it shows "Rate after logging", disabled.
   - Scales come from `settings.effortScale` (moved to TrainingProfile in P5):

     | Scale | Chips | Stored as |
     |---|---|---|
     | `rpe` (default, today's) | 6 7 8 9 10, plus a **½** modifier that adds .5 to the next tap | `rpe` |
     | `rir` | 0 1 2 3 4+ | `rpe = 10 − rir` |
     | `simple` | Easy / Good / Hard | the `effort` column |
     | `off` | hidden | — |

   - Chips are at least 44 dp, and the row fits at 320 dp wide.
   - The RPE guide becomes `List<Map<String, Object>>` in `lib/data/rpe_guide.dart`.
   - The History edit sheet uses the same picker (`session_tile.dart:297-303`).
4. **Set types for every level**
   - Tapping the badge on the current row opens a `ChoiceChip` row: Warm-up / Normal / Drop / Failure. Logged rows change type in the edit sheet.
   - `SetType` getters: `countsForVolume` (false for warm-up), `countsForPr` (false for warm-up and drop), `countsTowardTarget` (false for warm-up and drop), `countsAsHardSet` (normal or failure).
   - StatsService, the totals and the target badge use these getters.
   - The builder gets a "Warm-up sets" stepper (0–10). Warm-up ghost rows are prefilled from a free ramp (40/60/80%).
5. **PRs during the workout** (`lib/services/pr_service.dart`, shared with StatsService)
   - Kinds: weight; e1RM (1–12 reps); rep-max for r = 1–20; reps at bodyweight.
   - Tracked per side for single-side exercises. An exercise's first-ever set is a baseline, not a PR. Weights compare with ε = 0.01 kg. Editing or deleting a set recomputes.
   - UI: a trophy chip on the row, `heavyImpact`, and `SemanticsService.announce`. No banner, because of the vertical budget.
6. **Honest duration and Pause** (`lib/services/session_clock.dart`) [min]
   - Active time = now − start − `paused_seconds` − any open pause.
   - A gap of more than 30 minutes since `last_active_at` is excluded automatically on resume, with a passive snack ("Paused while you were away · 1h 12m") and no undo.
   - A Pause button and a paused banner. Logging while paused resumes the workout. `finish()` saves the active seconds (fixes `active_session_controller.dart:265`).
   - Lifecycle: `_ActiveSessionScreenState with WidgetsBindingObserver` calls `touch()` on `paused` and `hidden`. **P4 forwards rest events through this same observer.**
7. **Workout summary** (`lib/screens/workout_summary_screen.dart`, route `'/workout-summary'` with arguments `{'sessionId': id}`) [min]
   - Lab 2 weighted score: `r_i = min(completedWorkingSets_i / targetSets_i, 1)`, `score = round(100 × Σ targetSets_i·r_i / Σ targetSets_i)`.
   - Bands from `lib/data/summary_bands.dart` (`List<Map<String, Object>>`, rendered with `...map`):

     | Score | Label |
     |---|---|
     | 0–49 | "Good start: every session counts" |
     | 50–74 | "Solid session" |
     | 75–99 | "On target" |
     | 100 | "Full session" |

   - No score for freeform workouts.
   - Hero numeral sized `MediaQuery.sizeOf(context).height * 0.12`, clamped to 56–120.
   - Also shows: duration, sets, volume against the last session of the same routine, PRs (one per exercise), the change-set row, and "Save as routine" for freeform.
   - "Done" calls `popUntil(ModalRoute.withName('/'))`, the Lab 2 reset.
   - Replaces the snackbar at `active_session_screen.dart:108`.
   - Everything is recomputed from the stores, so no controller reference is kept.
8. **`RoutineChangeSet`** (`lib/services/routine_change_set.dart`)
   - Computed once. Covers targets (most frequent working weight × reps), set counts, added and skipped exercises, and rest edits (added in P4).
   - Shown once, on the summary, as a collapsed `CheckboxListTile` group: "Update Push Day? 3 changes".
   - Default selection: explicit edits made during the workout are on; derived changes are off.
   - Applied in one transaction through `RoutineRepository.updateItems` / `save`, which keeps ids. **Skipped exercises are always kept.**
   - The finish dialog says "3 planned sets not logged". Leaving with 0 sets discards silently.
9. **HistoryStore** updates incrementally (`applyFinished`, `applyEdit`, `applyDelete`) instead of calling `load()` after every change (`history_store.dart:46-71`).
10. **`NudgeQueue`** (`lib/services/nudge_queue.dart`)
    - Nothing in ActiveSessionScreen.
    - At most 1 non-critical card per screen and 1 nudge per app-day.
    - At most 1 of {level-up, rating} on the summary.
    - The permission card is classed as critical and exempt.
11. **Card rebuilds:** `SessionExercise.revision` is bumped on every mutation, and cards use `Selector<ActiveSessionController, (SessionExercise, int)>`.
12. **Text scale:** the clamp rises from 1.3 to **2.0** (`app.dart:34`).
13. **History:** "Save as routine" and "Repeat workout" in the session detail.

**Migration:** none.

**Tests**
- `previous_performance_test`: a routine-scoped session beats a newer global one; global fallback; in-progress sessions excluded; warm-up ordinals separate; sides; deleted sessions excluded.
- `prefill_test`: straight-set delta; pyramid; extra set; fallback chain; a dirty draft is never overwritten; lb snapping; target mode.
- Set table (widget):
  - `getTopLeft(Log)` is unchanged after 3 sets.
  - A double tap on a logged ✓ deletes nothing.
  - Tapping a ghost row loads its values.
- Effort:
  - A rating lands on the last logged set even during a slow insert.
  - `simple` writes `effort`, not `rpe`.
  - RIR is stored as 10 − rir.
- Set types: warm-ups are excluded from volume, PRs and the target badge; drops from PRs; the type survives `updateSet`.
- `pr_service_test`.
- `session_clock_test`: a pause is excluded; resuming after 14 h excludes the gap; finishing while paused.
- Summary: band edges 49/50/74/75/99/100; freeform shows no score.
- `routine_change_set_test`: skipped exercises kept; ids stable after apply.
- `nudge_queue_test`: caps.
- Layout budget at 360×640: header, current row, Log, the rest-bar slot and the next exercise's name are visible. At `TextScaler.linear(2.0)`, nothing overflows.
- **End-to-end core loop:** start → 3 prefilled sets → rate → finish → summary → apply a change.
- Performance:
  - A 20k-set fixture runs in `flutter test` as a guard.
  - Manual profile on a mid-range Android: `startWorkout` under 300 ms, History edit under 100 ms.

**Lecture concepts:** Lab 2 (`List<Map>`, weighted %, threshold screen, restart); `FilledButton.tonal` (header Finish and summary actions); `CheckboxListTile`; `WidgetsBindingObserver`; `MediaQuery` fraction; `Badge` (PR); callbacks to the stateful parent (`onSelect`/`onLog` on the set table); `pushNamed` with `ModalRoute` arguments.

**Acceptance**
- Tap counts: unchanged set 1; ±1 step 2; rating 1.
- PREVIOUS is filled for any routine done before.
- The 20-hour duration bug is gone.
- The summary shows the % and the band.

**Effort:** L, 11 days. The [min] part (items 1, 2, 3 with RPE only, 6 and 7) is about 6 days.

**Risks**
- The set table is the largest UX change. Try it with 3 gym users before merging.
- The prefill rules are complex. Mitigated with table-driven tests.

---

### P4: Rest timer and per-set rest (no migration)

The full spec is §3. **Features:** resolver, `RestPlan`, builder strip, session sheet, rest bar, timer engine rewrite, desired-state alerts, channels, the Android ongoing countdown (display only), the permission flow with the exact-alarm step, late-alert detection, the Settings "Rest timer" section, lifecycle forwarding, persistence of session rest edits, and rest changes in the `RoutineChangeSet`.

**Dependencies:** `clock: ^1.1.2`; `fake_async: ^1.3.3` (dev).

**Effort:** L, 9 days. The [min] part (resolver, `RestPlan`, builder strip, session chip and sheet, bar states, `endsAt` engine) is about 5 days.

**Risks**
- OEM battery killers. QA on a Xiaomi and a Samsung A-series phone.
- The chronometer past zero needs checking on an API 34 device.
- iOS UIScene may not deliver lifecycle events. Nothing is lost, because the alert stays scheduled.

---

### P5: Experience levels, onboarding, starter programs, progression (no migration)

The full spec is §4. It is split in two:
- **P5a (6 days):** presets and flags, `TrainingSettingsScreen`, onboarding routes, the plan page, `starter_programs.dart` and `ProgramInstaller` (with demo prefetch and bundled frames), Home rotation by program, the library's beginner chip.
- **P5b (5 days):** `ProgressionService`, `SessionPlanner` wrapping `seedFor`, the suggestion chip and auto-apply, calibration, swaps and "Switch exercise", form cues, the "Next time" list on the summary, and the simple `LevelAdvisor`.

**Effort:** L, 11 days.

---

### P6: Data ownership and polish (no migration; the course can ship without it)

**Features**
- **CSV export** in two formats, full and Strong-compatible. Uses `share_plus 12.0.2` (the highest version that resolves on Dart 3.8), `Isolate.run`, UTF-8 with BOM, and CRLF. Lives in Settings › Data.
- **Recently deleted:** History deletes set `deleted_at`. History › Recently deleted offers Restore. A startup purge removes anything older than 30 days.
- **Erase all data on this phone:** SQLite, prefs, both Hive boxes and photo files, behind a typed confirmation.
- **Custom exercises:** rename, hide (`archived_at`) and delete when unused. Merge comes in P7.
- **Week start:** a "Week starts on" setting (Sat / Sun / Mon). The default comes from the locale, with timezone `Africa/Cairo` giving Saturday. `startOfWeek(d, {firstWeekday = DateTime.monday})` keeps the existing test green.
- **Forms:** a 480 dp maximum width on forms and sheets for tablets.

**Tests**
- Export: exact header, quoting, an Arabic name survives, finished sessions only.
- Soft-deleted sessions are hidden from HistoryStore and Stats; restore works; the purge runs at 30 days (fake clock).
- Erase clears everything.
- Hidden exercises leave search but stay in history.
- Deleting a referenced exercise is blocked.
- A Saturday week buckets correctly.

**Effort:** M, 5 days.

---

### Post-course phases (each has exactly one migration)

| Phase | Migration | Contents | Effort |
|---|---|---|---|
| **P7 Switching and launch readiness** | v4→v5: `workout_sessions.import_source/import_key/import_batch/notes`; `routine_exercises.superset_group`; `set_entries.superset_group`; `exercise_aliases` table; unique partial index on `(import_source, import_key)` | <ul><li>Strong/Hevy CSV import, with an onboarding entry ("Coming from Strong or Hevy?"). Creating routines from frequent titles runs `UPDATE workout_sessions SET routine_id=? WHERE import_batch=? AND name=?`. Undo by batch.</li><li>`.wtbackup` JSON backup and restore, including Hive boxes and photos.</li><li>Auto Backup rules; device-local ids kept out of backups.</li><li>Supersets and circuits.</li><li>The same exercise twice in a session (cards keyed by occurrence).</li><li>Exercise merge.</li><li>Lock-screen actions (Complete set / +15 / Skip) using `ActionBroadcastReceiver`, an isolate bridge and a replay queue.</li><li>Alert sound choice.</li><li>Release hygiene: final `applicationId`, upload key, Play App Signing, Flutter upgrade to targetSdk 36.</li><li>Closed test: 12 testers for 14 days, with a feedback form.</li><li>Routine-share file format.</li></ul> | L, ~20 d |
| **P8 Depth and home market** | v5→v6: rebuild `set_entries` and `routine_exercises` (column list generated from the registry, skipped-row counts logged) to relax `reps > 0` and add `duration_seconds` / `distance_m`; on v1-origin installs also rebuild `exercises`, `routines` and `workout_sessions` (or validate in Dart) for the CHECKs v1 never had (`decisions.md`, P1); `exercises.tracking`, `bodyweight_factor`, `load_count`, `primary_muscles`, `secondary_muscles`, `unit_override`; `body_measurements`; `routine_exercises.set_plan TEXT` and `training_max_kg` | <ul><li>Timed and cardio exercises with a hold timer.</li><li>Body measurements and bodyweight volume.</li><li>Hard sets per muscle.</li><li>Rep-max table and an ExerciseRecordsScreen.</li><li>Per-set plans with AMRAP "5+" and a training max; free 5/3/1 and GZCLP fixed templates; `PreviousSource.sameSlotLastCycle`.</li><li>Custom keypad with Next and RPE keys.</li><li>Health Connect and Apple Health export.</li><li>Arabic/RTL.</li><li>Muscle map.</li><li>iOS Live Activity, display only.</li></ul> | L, ~30 d |
| **P9 Accounts, sync, Pro, billing** | v6→v7: sync tables plus `updated_at` columns and triggers, generated from the registry | <ul><li>Firebase Auth and Firestore.</li><li>Outbox sync, including every engineering-critic fix (E7–E10).</li><li>Consent and account deletion.</li><li>Pro features and RevenueCat.</li><li>Delete `users` / `PasswordHasher`.</li><li>Undo after a delete (UX round 1, P3's Remove set): a tracked insert that brings back a row under an id whose tombstone hasn't been pushed (still queued, or no account) drops that tombstone, so the Undo wins; a pushed one stays final; tombstones younger than `kUndoDuration` (5 s) wait to be pushed; `MemorySyncStore` the same, with a test (`decisions.md`, "UX round 1, review fixes").</li></ul> | L, ~45 d |
| **P6F (only if course Phase 4 grades Firebase)** | none locally | <ul><li>Firebase Auth (Google and email).</li><li>One-way snapshot of the `.wtbackup` to `users/{uid}/backups/{ts}`, with restore.</li><li>No two-way sync.</li><li>Pulls the backup format forward from P7.</li></ul> | M, ~6 d |

---

## 3. Per-set rest timer spec (P4)

### 3.1 What the user gets
- **Builder:** each exercise has one collapsed row, "Rest 2:00 after each set · 1 custom". Expanding it shows one strip of boxes: `[after 1] [after 2] … [after n−1] [→ Next]`. Boxes that inherit show a ghost value; edited boxes look solid.
- **Workout:** the card's chip says what comes next ("Rest 3:00 · set 3"). The same strip, in a sheet, edits this workout only. A rest bar at the bottom shows the next rest before it starts.
- **No timer after the final set of the workout.** A separate "before next exercise" rest.
- Warm-up rest and a global off switch.
- An Android lock-screen countdown, and alerts that either arrive on time or the app tells you why they didn't.

### 3.2 Terms
| Term | Meaning |
|---|---|
| Working set k | The k-th set counted by `SetType.countsTowardTarget`, 1-based. Warm-ups and drops don't count. |
| n | The item's `target_sets` |
| Exercise done | Working sets completed ≥ n. Never true for exercises without a target (freeform or added mid-workout). |
| Workout done | Every exercise with a target is done, and the set just logged belongs to one of them |
| Session plan | A copy of the item's `RestPlan` with this workout's edits applied |

### 3.3 Data (v4, already migrated in P1)
| Column | Meaning |
|---|---|
| `routine_exercises.rest_seconds` (exists, NOT NULL, 0..900) | The "after 1" box, which is also the default for every set |
| `set_rest_seconds TEXT` | JSON array of `int\|null`. Index `k−1` is the rest after working set k, for 2 ≤ k ≤ n−1. Index 0 is always null. |
| `next_rest_seconds INTEGER NULL` (0..900) | The "→ Next" box: rest after the last working set and after any extra sets. NULL means the Settings rule. |
| `warmup_sets` | Count of planned warm-ups. Their rest comes from Settings. |
| `set_entries.set_type` | Selects the warm-up and drop rules |

- **Normalized on write** (`RestPlan.encodeOverrides(n)`):
  - index 0 forced to null;
  - indices ≥ n−1 dropped;
  - values passed through `RestLimits.clamp`;
  - trailing nulls trimmed;
  - an all-null list stored as SQL NULL.
- **Decoding is tolerant:** malformed JSON, non-integers or out-of-range values become null. It never throws. There is no `json_valid` CHECK, because JSON1 isn't guaranteed on old Android SQLite.
- **Why a separate `next_rest_seconds` column:** "rest before next" has to survive changes to the set count. Putting it at index n−1 would shift it every time Sets changes.

### 3.4 Settings and ownership
| Key | Owner | Default | Meaning |
|---|---|---|---|
| `training.restCompoundSeconds` / `training.restOtherSeconds` | TrainingProfile | B 90/90, I 120/90, A 180/120 (legacy installs: their old value for both) | New items, plus freeform and added exercises |
| `training.warmupRestSeconds` | TrainingProfile | 60 | Warm-up rest |
| `training.restBeforeNextSeconds` | TrainingProfile | absent = "Same as sets"; 0 = Off | Fallback for → Next |
| `settings.restTimersEnabled` | SettingsController | true | Global off switch |
| `settings.restAlerts` (exists) | SettingsController | true | End-of-rest alert; now read live |
| `settings.restLockScreen` | SettingsController | true | Ongoing countdown |
| `rest.permissionAsked`, `rest.exactAsked`, `rest.lateAlertSeen` | RestAlertService | unset | Permission flow state |
| `rest.active` | RestTimerController | — | Snapshot `{"v":1,"session","phase","endsAt","total","title","next"}` |
| `rest.sessionPlan.<sessionId>` | ActiveSessionController | — | This workout's rest edits as JSON; restored on resume, cleared on finish or discard |

### 3.5 `RestLimits` (`lib/config/rest_limits.dart`, from P0)
`off 0`, `min 15`, `max 900` (matches the database CHECK), `step 15`, `fallback 90`, `warmup 60`, `presets [60, 90, 120, 180, 300]`, `overtimeCap 5 min`, `clamp(s)` (≤ 0 gives Off). `RestStepper` gains `allowOff`, so stepping below 0:15 shows "Off".

### 3.6 Resolution (`lib/services/rest_resolver.dart`, pure)
The first rule that matches wins:

| # | Condition | Seconds | `RestSource` |
|---|---|---|---|
| 1 | First side of a single-side set | none | `firstSide` |
| 2 | `restTimersEnabled == false` | none (the bar offers a manual Start) | `timersOff` |
| 3 | Workout done | none ("All sets done · Finish") | `workoutComplete` |
| 4 | Drop set | the rest that follows the parent working set k (rules 6–7 with that k), **restarted** | `setOverride` / `exerciseDefault` |
| 5 | Warm-up | `min(session warm-up edit ?? training.warmupRestSeconds, plan.defaultSeconds)` | `warmup` |
| 6 | Working set with k ≥ n (target met, including extra sets) | session next ?? `next_rest_seconds` ?? `training.restBeforeNextSeconds` ?? plan default | `beforeNext` |
| 7 | Working set with k < n | session override[k] ?? item override[k] ?? session default ?? `rest_seconds` | `setOverride` / `exerciseDefault` |
| 8 | No target (freeform or added) | session default ?? `TrainingProfile.restFor(exercise)` (compound or other) | `exerciseDefault` |
| 9 | Result is 0 | none ("Off") | `off` |

Failure sets are treated like normal sets. Switching the current draft to **Drop** while a rest is running **skips** that rest, because drop sets are done back to back. Logging the drop set then starts rule 4.

```dart
class RestDecision { final int seconds; final RestSource source; final int? setIndex; bool get startsTimer => seconds > 0; }
class RestSettings { final bool timersEnabled; final int warmupSeconds; final int? beforeNextSeconds; final int Function(Exercise?) restFor; }
RestDecision resolveRest({required RestPlan plan, required RestPlan? routinePlan, required SetType type,
  required int workingIndex, required int? targetSets, required bool workoutDone, required bool firstSideOnly,
  required RestSettings settings, required Exercise exercise});
```

**Worked example.** Push: Bench 4×8 with 2 warm-ups, default 2:00, override after set 3 = 3:00, → Next 2:30. Curls 3×12 at 1:00. Settings: warm-up 60, before-next "Same as sets".

| Logged | Timer | Rule |
|---|---|---|
| Bench W1, W2 | 1:00 | 5 |
| Bench 1, 2 | 2:00 | 7 |
| Bench 3 | 3:00 | 7 (override) |
| Drop set after Bench 3 | 3:00, restarted | 4 |
| Bench 4 | 2:30 "Next: Curls · Set 1" | 6 |
| Bench 5 (extra) | 2:30 | 6 |
| Curls 1, 2 | 1:00 | 7 |
| Curls 3 | none, "All sets done" | 3 |

### 3.7 `RestPlan` (`lib/models/rest_plan.dart`, immutable)
`defaultSeconds`, `overrides` (`List<int?>`), `nextSeconds?`, `overrideFor(k)`, `afterWorkingSet(k)`, `customCount(n)`, `withSet(k, s?)` (k = 1 sets the default and keeps overrides), `withNext(s?)`, `encodeOverrides(n)`, `static decodeOverrides(raw)`, and `==` based on the normalized form.

### 3.8 Builder UI (`routine_builder_screen.dart`; new `lib/widgets/rest_plan_strip.dart`)

**Intermediate and Advanced** (`restControls` on)
- Each card gets an `ExpansionTile` (`tilePadding: EdgeInsets.zero`, `maintainState: true`, `initiallyExpanded: hasCustomRest`).
- Title: "Rest 2:00 after each set", "Rest 2:00 · 2 custom" or "Rest off".
- Body: a `RestPlanStrip` inside `ValueListenableBuilder<TextEditingValue>(valueListenable: draft.sets)`, so the number of boxes follows the Sets field as you type. If the field is empty or invalid, the last valid n is kept.
- Boxes: `max(1, n−1)` between-set boxes plus "→ Next". When n = 1 there is "Every set (default)" plus "→ Next".
- `RestBox` is a 64×48 dp hit area, with semantics like "Rest after set 3, 3 minutes, custom".

  | Style | Look |
  |---|---|
  | default (box 1) | solid border, `textPrimary` |
  | ghost (inherits) | dashed `controlBorder`, `textSecondary` |
  | custom | accent border, a dot, `textPrimary` |

- Tapping a box opens `showRestPicker` (a glass sheet) with:
  - `RestStepper(allowOff)`;
  - `ChoiceChip` presets: Off / 1:00 / 1:30 / 2:00 / 3:00 / 5:00;
  - a reset button: "Same as set 1 (2:00)" for k ≥ 2, or "Use app setting" for → Next.
- Edit semantics:
  - Editing box 1 updates every ghost box immediately.
  - Editing box k writes only that index.
  - An override equal to the default stays custom.
  - `_Draft.setRests` keeps its full length, so going 4 → 2 → 4 sets restores the values. Entries past n are dropped only on save.
- A routine-level panel goes **below** the list (fixes uxOther `:272-317`): "Rest for new exercises 1:30 [stepper] · Apply to all". Apply to all asks "Apply 1:30 to 5 exercises? Custom per-set times are kept." It never clears overrides.
- The "One for all / Per exercise" toggle and its inference (`:101-104, 282-287`) are **removed**.

**Beginner** (`restControls` off)
- Only the routine-level stepper "Rest between sets". It writes `rest_seconds` on every item and never touches overrides.
- If a card has hidden custom values, a read-only line "Custom rest on this exercise · Show" reveals them for that card (hidden doesn't mean deleted).

### 3.9 In the workout

**Card chip** (`restControls`, `ActionChip` with 48 dp padding): shows `previewRest(item)`, e.g. "Rest 3:00 · set 3", "Rest 2:30 · then next" or "Rest off". The chip and the bar call the same resolver, which fixes the 1:30 vs 2:00 mismatch.

**Rest sheet** ("Rest for Bench Press")
- Contents: an "Every set" stepper and presets; the same strip, with sets already done disabled and the next one highlighted; → Next.
- Footnote: "Applies to this workout. You can save it to Push when you finish."
- Edits go to the session plan, which is persisted in `rest.sessionPlan.<id>` and survives the app being killed.

**Rest bar** (`lib/widgets/rest_timer_bar.dart`, in `GlassScaffold.bottom`; **minimum 64 dp, grows with text scale, no `AnimatedSize`**; the list's bottom padding is measured from the bar's real height; buttons are 48 dp)

| State | Content |
|---|---|
| idle | "Next rest **3:00** · after Bench set 3" from `previewRest(focus)`, plus [Start], which starts the focus exercise's rest. No ±15 while idle. |
| running | 44 dp ring, `numeral(32)` countdown, "Next: Bench · Set 3 · 8 × 60 kg", [−15] [+15] [Skip]. After any adjustment, a text button "Keep 1:45" calls `keepAdjusted(d.source)`. |
| overtime | Green "Go · Bench set 3 · +0:12" counting up, [Done]. Clears when the next set is logged, or after 5 minutes. |
| workout done | "All sets done" plus a tonal [Finish] |
| timers off | "Rest timer off" plus [Start 1:30] |

At zero in the foreground: three `heavyImpact` pulses 180 ms apart (through an injectable `RestHaptics`), and `SemanticsService.announce('Rest over. Next: Bench set 3')`.

**"Keep 1:45"** writes the adjusted value into the session-plan field that produced the current rest: `setOverride` → `setSetRest(k)`, `exerciseDefault` → `setRest`, `beforeNext` → `setNextRest`, `warmup` → the session warm-up value. Snack: "Bench rest after set 3 is 1:45 for this workout."

**Saving back:** `ActiveSessionController.restChanges` (session plan ≠ routine plan, routine exercises only) feeds the P3 `RoutineChangeSet`. These are explicit edits, so they are **preselected**. They are applied by `RoutineRepository.updateItems` on stable ids. If 0 rows match (the routine was edited or deleted), the snack is "Routine changed; rest times not saved." Exercises added mid-workout are never written back.

**Controller API** (`ActiveSessionController`): `focus`, `workoutComplete`, `logNext(e) → LogOutcome{entry?, error?, decision, prHits}`, `restAfter`, `previewRest`, `nextUpLabel(unit)`, `setRest`, `setSetRest`, `setNextRest`, `keepAdjusted`, `restChanges`.

**Logging flow:** the optimistic add runs first. Rest then starts timed from the moment of the tap (`startedAt: tappedAt`). A failed write rolls back and calls `rest.skip()`. A slot that is in flight returns null.

### 3.10 Timer engine (`lib/state/rest_timer_controller.dart`, rewritten)
- Phases: `idle`, `running`, `overtime`. Time comes from `clock.now()`. `endsAt = startedAt + seconds` is the only source of truth.
- `start(0)` does nothing, which avoids the plugin's "must be in the future" error.
- The ticker runs every 200 ms but `notifyListeners()` fires **only when the displayed second or the phase changes** (1 Hz instead of today's 4 Hz).
- `adjust(delta)` works only while running; if the new remaining time is ≤ 0 it calls `skip()`.
- One private `_sync()` runs after every change and pushes the desired state:
  - `alerts.setEnd(running && alertsEnabled() ? RestEndAlert(endsAt, label, inApp: _visible) : null)`;
  - `alerts.setOngoing(!_visible && lockScreenEnabled() ? RestOngoing.from(this) : null)`;
  - `store.save(snapshot)`.
- `resync()` is called by a `SettingsController` listener.
- `restore(snapshot)` ignores a snapshot from another session, and a stale one (past `endsAt + 5 min`) is cleared.
- `dispose()` clears the end alert, the ongoing notification and the snapshot when the session ended (not when the process is killed).
- `pause()` / `resume()` are wired to the workout Pause from P3, so pausing the workout pauses rest. Strong users complain that Strong doesn't.

### 3.11 Alerts service (`lib/services/rest_alert_service.dart`, rewritten)

```dart
abstract class RestAlerts { void setEnd(RestEndAlert? a); void setOngoing(RestOngoing? o);
  Future<RestPermissionStatus> refreshPermissions(); Future<bool> requestNotificationPermission();
  Future<bool> requestExactAlarms(); Future<bool> wasLate(DateTime endsAt); }
```

- `NotificationsGateway` wraps `FlutterLocalNotificationsPlugin` so it can be faked.
- `_kick()` applies the latest desired state one operation at a time, looping while dirty: `cancel(1114)`, then `zonedSchedule` at UTC `endsAt` if `endsAt > now + 1 s`.
- A `PlatformException` from an exact schedule retries once with `inexactAllowWhileIdle`.
- Every call has try/catch. No uncaught async errors.

| Id / channel | Importance | Use |
|---|---|---|
| 1114 / `rest_timer` (exists) | high, alarm category | End alert while the app is hidden: heads-up and lock screen |
| 1114 / `rest_timer_inapp` (new) | default, sound on, `enableVibration: false` | End alert while visible (in-app haptics provide the vibration). iOS: `presentAlert:false, presentSound:true`. |
| 1115 / `rest_countdown` (new) | low, silent | Ongoing countdown: `ongoing`, `onlyAlertOnce`, `usesChronometer`, `chronometerCountDown`, `when: endsAt`, `timeoutAfter: remaining + 5 min`, category `stopwatch`, public visibility. Title "Resting · Bench Press", body "Next: Set 3 · 8 × 60 kg". **No action buttons in P4**; tapping opens the app. On API 21–23 the chronometer counts up (known limitation). |

Android 14+ lets users swipe away ongoing notifications. The notification is best-effort: it is re-posted on the next log or adjustment, and state is never derived from it. All channels are created at init, because their importance can't change afterwards.

### 3.12 Permissions and reliability
- **One flow, `RestPermissionFlow.run(context)`, with two entry points, asked at most once (`rest.permissionAsked`):**
  1. The onboarding plan-page switch "Buzz me when rest is over" (P5).
  2. `RestPermissionCard`, shown at the top of the first workout before any set is logged, if alerts are on and the user hasn't been asked: "Hear when rest is over, even with your phone locked. [Allow] [Not now]".
- **Step 2, Android 12+ only:** if `canScheduleExactNotifications() == false`, the same card shows "Exact timing (recommended): alerts can be minutes late without it. [Allow]". That opens the Alarms & reminders page **before the workout, never mid-set**. `rest.exactAsked` is set.
- **Settings › Rest timer** (above Appearance; rows 2–7 are greyed out when the timer is off):
  1. Rest timer switch.
  2. Default rest (`RestStepper` and presets; Beginners get one value, I/A get "Big lifts" and "Other").
  3. Warm-up rest.
  4. "Before next exercise": `SegmentedButton` Same as sets / Off / Custom.
  5. Alert when rest ends, with a status line.
  6. "Exact timing", Android 12+ via `Platform.isAndroid`, with [Allow].
  7. Lock-screen countdown.
  - `_SettingsScreenState with WidgetsBindingObserver` re-checks permissions on `resumed`.
  - Copy: "For new routines and freeform workouts" (fixes `settings_screen.dart:187`).
- **Late-alert detection:** on `resumed`, `wasLate(endsAt)` checks `getPendingNotificationRequests()`. If 1114 is still pending more than 5 s after `endsAt`, the alert was late; set `rest.lateAlertSeen`. After the workout (via NudgeQueue, never mid-set), show one card: "Rest alerts were late on this phone." It offers [Allow exact timing] where that applies, plus battery guidance text for Xiaomi, Oppo/Realme, Transsion and Samsung. A link to dontkillmyapp.com waits until `url_launcher` arrives in P7.
- **Policy:** keep `SCHEDULE_EXACT_ALARM`; **never** declare `USE_EXACT_ALARM`.
- **Deferred:** a foreground service (`shortService`), to be revisited only if the device QA shows failures.

### 3.13 Lifecycle (one observer on `_ActiveSessionScreenState`, shared with P3's `SessionClock`)
| Event | Action |
|---|---|
| `hidden` / `paused` (handled the same way, idempotent) | `SessionClock.touch()`; `RestTimerController.onLifecycle` sets `_visible = false` and syncs, so the alert moves to the heads-up channel, the ongoing notification is posted and the snapshot is saved |
| `resumed` | `_visible = true`, then catch up. If `endsAt` passed while away, go to overtime **without** haptics. Sync (hide the ongoing notification, move to the in-app channel), `refreshPermissions()`, the late check, and `SessionClock` gap exclusion. |
| `inactive`, `detached` | ignored |

**Viva note:** the slide's version is "schedule on paused, cancel on resumed". This design keeps the alert scheduled the whole time and only changes how it is presented, so a missed `paused` callback (iOS UIScene) can never lose an alert. The concept is still visible in the code.

**Cold start** (`main.dart` after `restAlerts.init()`): always `setOngoing(null)`. If the session in `rest.active` is no longer open, also `setEnd(null)` and clear `rest.active` and `rest.sessionPlan.*`.

### 3.14 Behaviour by level
| | Beginner | Intermediate | Advanced |
|---|---|---|---|
| Builder | Routine-level stepper only | Per exercise + per-set strip | Same as Intermediate |
| Card chip and sheet | hidden (the bar's ±15 / Skip stay) | shown | shown |
| Default rest (compound / other) | 90/90 | 120/90 | 180/120 |

### 3.15 Edge cases
| Case | Behaviour |
|---|---|
| Sets reduced below an override's index | Hidden, and dropped on save |
| Sets field empty | The strip keeps the last valid n |
| Default set to Off | Ghost boxes show "Off"; custom boxes still run |
| Exercise added after everything else was done | "Workout done" becomes false again |
| Freeform workout | Never "done"; rule 8 |
| Timers turned off mid-rest | `skip()`, and the alert is cancelled |
| Alerts turned off mid-rest | `resync()` calls `setEnd(null)` |
| Process killed mid-rest | The OS alarm still fires; the ongoing notification times out; on resume the snapshot is restored, or cleared if stale |
| Permission denied | Rest still runs in the app; the Settings status line explains |
| Wall clock changes | `endsAt` is absolute, so the remaining time follows the wall clock (accepted) |
| Single-side exercise | No rest between sides; rest after both |
| More than 6 boxes | The `Wrap` breaks onto a second line |

### 3.16 Bugs closed
| Bug | Location | Closed by |
|---|---|---|
| −15 to 0 doesn't cancel the alert | `rest_timer_controller.dart:66` | P0 #6; kept by P4 |
| Schedule/skip race | `rest_alert_service.dart:60-66` | P0 #7, then `_kick()` |
| Idle panel shows the Settings default; Start ignores the exercise | `active_session_screen.dart:327, 340`; `rest_timer_controller.dart:56-62` | Idle `previewRest(focus)` |
| Rest starts after the final set | `:472` | Rules 3 and 6 |
| Permission and exact-alarm prompts mid-workout | `rest_alert_service.dart:42-57` | §3.12 |
| Alerts toggle read once | `:45` | Live read plus `resync` |
| Two different rest values on screen | `:327` vs `:631` | One resolver |
| Rest range in three places | `common.dart:479`, `rest_timer_controller.dart:20-21`, database | `RestLimits` |
| Builder toggle loses values | `routine_builder_screen.dart:282` | Toggle removed |
| One haptic; 4 Hz rebuilds; layout shift; 36 dp buttons | `:47`, `:75`, `:290`, `:363` | Overtime phase, 1 Hz, fixed bar, 48 dp |
| Misleading copy | `settings_screen.dart:187` | New copy |

### 3.17 Tests
- `test/models/rest_plan_test.dart`: round trip; tolerant decode (`'[1,'`, `'abc'`, `'["x",2000]'`); `withSet(1)` keeps overrides; `clamp(−5) = 0`, `clamp(7) = 15`, `clamp(901) = 900`; `customCount`.
- `test/services/rest_resolver_test.dart` (table-driven, one case per rule): every row of §3.6; the worked example; extra sets; drop restart; warm-up `min()`.
- `test/state/rest_timer_controller_test.dart` (`fakeAsync`, `FakeRestAlerts`, `FakeHaptics`):
  - `start` produces a single `setEnd(endsAt)`.
  - −15 to 0 gives idle and `setEnd(null)`.
  - `start(0)` does nothing.
  - Reaching zero while visible: overtime, haptics once, idle after 5 minutes.
  - At most 11 notifies in 10 s.
  - Toggling `alertsEnabled` and calling `resync` flips `setEnd`.
  - Lifecycle paused/resumed (channel and ongoing); resumed after `endsAt` gives overtime with no haptic; hidden then paused is idempotent.
  - Snapshot restore: correct remaining time; stale snapshot cleared; another session's snapshot ignored.
  - `dispose` clears.
- `test/services/rest_alert_service_test.dart` (`FakeNotificationsGateway` with a Completer-delayed `zonedSchedule`):
  - A past `endsAt` schedules nothing.
  - A cancel during an in-flight schedule ends with nothing scheduled.
  - A `PlatformException` gives one inexact retry (`runZonedGuarded`).
  - `setEnd` never requests a permission.
  - The visible/hidden switch changes the channel.
  - `wasLate` returns true when 1114 is pending after `endsAt + 5 s`.
- `active_session_test.dart` (extended): per-set plan applied; last set of an exercise gives beforeNext; last set of the workout gives none; freeform uses `restFor`; first side gives none; `previewRest == restAfter`; session edits produce `restChanges`; ±15 without Keep changes nothing; the session plan survives resume through prefs.
- `test/widgets/routine_builder_rest_test.dart`:
  - Sets 3 → 5 gives 4 boxes plus Next.
  - Editing set 1 updates the ghosts.
  - Editing set 3 marks only that box custom.
  - 4 → 2 → 4 restores the override; saving at 2 drops it.
  - Saving a 90/120/180 routine unchanged keeps every value.
  - Apply to all keeps overrides.
  - A Beginner sees only the routine stepper and saves hidden overrides unchanged.
- `test/widgets/rest_bar_test.dart`: idle names the focus exercise; timers off; final set shows "All sets done"; tap-target guidelines; `handleAppLifecycleStateChanged(paused/resumed)` toggles the fake ongoing notification; no overflow at text scale 2.0.
- `test/widgets/settings_rest_section_test.dart`: the master switch persists and greys the rows; before-next Off persists 0 and Same removes the key; logging never calls the exact-alarm request; the permission flow asks at most once across the card and onboarding.
- **Manual device checklist:**
  - Android 14 with exact denied: inexact alert plus countdown, and the late card appears.
  - Xiaomi and Samsung A-series, locked, with a 2-minute rest.
  - `adb shell am kill` mid-rest: the alarm fires and the snapshot restores.
  - API 23: the chronometer counts up.
  - iOS: alert while locked.

### 3.18 Effort and deferrals
- **Effort:** P4 is L, 9 days.
- **Deferred:**
  - Lock-screen action buttons (isolate bridge and replay queue): P7.
  - iOS Live Activity, display only: P8, needs the paid Apple account.
  - Interactive Live Activity: unscheduled.
  - Superset rest rules: P7.
  - Alert sound and vibration choice: P7.
  - Per-item warm-up rest: rejected.

---

## 4. Experience levels spec (P5)

### 4.1 Principles
1. **A level is a preset, not a mode.** The effective value is `override ?? preset[level]`. Overrides survive level changes, and setting a flag back to its preset value removes the override key.
2. **Intermediate is today's UI.** No existing control is removed, and legacy installs map to Intermediate.
3. **Hidden doesn't mean deleted.** Hidden non-default values show read-only, with a "Show" link on that card.
4. **Changing level never rewrites the database.** An item with `progression IS NULL` resolves its rule from the current level.
5. **Everything is free.** A future Pro tier is gated by `Entitlements`, never by `Feature`.

### 4.2 Storage (`TrainingProfile`, keys built by `_k(name)` as `training.<name>`, device-wide)
| Key | Meaning |
|---|---|
| `level` | `beginner` / `intermediate` / `advanced`. Absent means not chosen (effective level: Intermediate). |
| `levelSetAt`, `onboardedAt`, `onboardingStarted` | Timestamps and flag |
| `flag.<Feature.name>` | Override per flag |
| `effortScale` | `off` / `simple` / `rpe` / `rir` |
| rest keys | See §3.4 |
| `daysPerWeek` | 2–6 |
| `equipment` | `gym` / `dumbbells` / `none` |
| `dumbbellStepKg` | 2.5 or 2.0 |
| `machineStepKg` | 5 or 2.5 |
| `suggestOwnRoutines` | Asked once (§4.7) |
| `levelUp.lastShownAt`, `levelUp.snoozedUntil`, `levelUp.count.<from>` | Level-up prompt state |

Device-wide, because no table has a `user_id` (`database_helper.dart:99`). Becoming per-user later is a one-line change in `_k()`.

### 4.3 Flags (6), down from 16. `lib/models/feature.dart`, `lib/config/level_presets.dart`
| `Feature` | B | I | A | Controls |
|---|---|---|---|---|
| `restControls` | off | on | on | Session rest chip and sheet; builder per-exercise rest and per-set strip |
| `builderAdvanced` | off | on | on | Rep-range max field, progression rule picker (Auto / Linear / Rep range / RPE / Off), target RPE |
| `setTypePicker` | off | on | on | Badge opens the type chips. Beginners still get warm-up rows when a routine has `warmup_sets > 0`. |
| `strengthCharts` | off | on | on | Muscle and e1RM charts. Beginners see weekly bars titled "Total weight lifted per week", and "Best sets". |
| `formCues` | on | off | off | One-line cue, "More tips" `ExpansionTile`, and a "First time? See how it's done" banner that **never opens automatically** |
| `autoApplyProgression` | on | off | off | The draft is the suggestion, with Undo; calibration; targets auto-applied on the summary with an undo line |

**Derived from the level, not flags:**
- "Beginner-friendly" chip preselected for Beginners, **only while browsing with an empty query**.
- Freeform appears as a text link for Beginners and a button for I/A.
- Summary band hidden for Advanced.
- Effort scale default (below).
- Level-up card for B and I only.

**Helpers:** `context.feature(f)` (a `select`, for build methods) and `context.featureNow(f)` (a `read`, for callbacks).

### 4.4 Defaults (`lib/state/training_defaults.dart`; start weights and steps in `lib/config/training_limits.dart`)
| Default | Beginner | Intermediate | Advanced |
|---|---|---|---|
| Rest, compound / other | 90 / 90 s | 120 / 90 s | 180 / 120 s |
| Warm-up rest / before next | 60 s / Same as sets | same | same |
| New builder item | 3 × 10 | compound 3 × 6–10; other 3 × 8–12 | compound 3 × 5–8 @ RPE 8; other 3 × 8–12 |
| New item weight | Last top set, else the equipment start weight | Last top set, else empty with hint "0" | same as I |
| Freeform reps with no history | 10 | 10 | 8 |
| `effortScale` | `simple` | `rpe` | `rpe` (RIR selectable) |
| Rule when `progression IS NULL` | Barbell / EZ bar → linear; otherwise double | `suggestOwnRoutines ? double : none` | same as I |
| Targets at finish | Weights auto-applied with an undo line | Change-set row; derived changes unselected | same as I |

- **Equipment start weights:** Barbell 20, EZ bar 10, Dumbbell 5 per hand, Kettlebell 8, Machine and Cable 10, Bodyweight / Band / Other 0. In lb they round down to 5 lb (20 kg becomes 45 lb).
- **Steps** (`item` has no column; order: `exercise.weightStepKg ?? kStepOverrides[id] ?? table`):

  | Equipment | kg | lb |
  |---|---|---|
  | Barbell, lower body | 5 | 10 |
  | Barbell, upper body; EZ bar | 2.5 | 5 |
  | Dumbbell (per hand) | `dumbbellStepKg` | 5 |
  | Kettlebell | 4 | 10 |
  | Machine, Cable | `machineStepKg` | 10 |
  | Bodyweight, Band, Other | reps mode | reps mode |

### 4.5 Onboarding (named routes; questions as data)
- **Routes:** `'/onboarding/question'` with arguments `{'index': i, 'answers': Map}`, read through `ModalRoute.of(context)!.settings.arguments as Map`. Also `'/onboarding/plan'`, `'/programs'` and `'/settings/training'` with `{'focus': feature}`.
- **Entry:** `AppGate` shows Welcome. "Start training" pushes question 0 and sets `onboardingStarted`. System back keeps the previous answers.
- **`lib/data/onboarding_questions.dart`** (`List<Map<String, Object>>`, rendered with `...map`):
  - **Q1** "How much have you lifted before?" New / Basics / Experienced. Option cards (Card + InkWell, at least 72 dp, Radio semantics).
  - **Q2** days per week, as `ChoiceChip`s 2–6. For Beginners picking 5–6: an inline note about rotation.
  - **Q3** equipment, as `GridView.count` (1 column on phones, 3 at 600 dp and up).
  - A tap advances after 250 ms with a haptic tick. `LinearProgressIndicator` shows `(i + 1) / 4`. The hero is `MediaQuery.sizeOf(context).height * 0.18`.
  - **Skip** sets Intermediate, no program and onboarded, then goes Home.
- **Experienced** skips Q2 and Q3 and goes straight to the plan page, which offers [Start empty workout] [Build my routine] [Pick a program] (P7 adds [Import]).
- **Plan page**
  - Program card: name, days, about 45 minutes, Workout A with its start weights, "How it progresses", "Free, always".
  - Units `SegmentedButton`, **always visible**. Default is kg, except lb when the locale country is US, LR or MM **and** the timezone isn't `Africa/*` or `Asia/*`.
  - "Buzz me when rest is over" switch, which runs `RestPermissionFlow`.
  - **Equal-weight** [Start Full Body A] and [I'll start at the gym].
  - "Other plans" and "Change answers" (pop back to Q1 and clear).
  - "Downloading how-to pictures (~2 MB)" while `demos.prefetch(programExercises)` runs.
- **On Start, in order:**
  1. `ProgramInstaller.install(template, unit)`. If the active program has the same `template_id`, it is reused.
  2. Add a weekly goal equal to the days answer, unless one exists (skipped for Advanced).
  3. `completeOnboarding`.
  4. `popUntil(isFirst)`.
  5. `startWorkout(day0)`.
  - If the transaction fails, it rolls back and the user stays on the page with a snackbar.
- **Bundled frames:** start and end frames for the ~45 starter-program exercises ship as 480 px WebP in `assets/demos/`, so the whole beginner path works offline. `Image.network` is the fallback for other exercises only.
- **Tap budget from a cold start:** Start training, Q1, Q2, Q3, Start A, OS Allow, Log set 1 = **7 taps, no keyboard**. Advanced: 3 taps to an empty workout. **No pricing text on any onboarding route** (enforced by a test).

### 4.6 Starter programs (`lib/data/starter_programs.dart`; every id is verified against `exercises.json` / `seedExercises`)
Rows are written as `exercise` sets×reps @ start kg.

**B1 Starter Full Body** (gym, A/B alternating, double; machines first)
- A: `seed-leg-press` 3×8–12 @40 · `seed-chest-press-machine` 3×8–12 @15 · `seed-lat-pulldown` 3×8–12 @25 · `fedb-Dumbbell_Shoulder_Press` 2×8–12 @5 · `seed-cable-crunch` 2×10–15 @10, rest 60
- B: `fedb-Goblet_Squat` 3×8–12 @8 · `seed-seated-cable-row` 3×8–12 @20 · `fedb-Dumbbell_Bench_Press` 3×8–12 @5 · `fedb-Lying_Leg_Curls` 2×10–15 @10, rest 60 · `fedb-Dead_Bug` 2×8–12 bodyweight, rest 45

**B2 Dumbbell Basics**
- A: `fedb-Goblet_Squat` 3×8–12 @8 · `fedb-Dumbbell_Floor_Press` 3×8–12 @5 · `fedb-One-Arm_Dumbbell_Row` 3×8–12 @8 · `fedb-Dumbbell_Shoulder_Press` 2×8–12 @5 · `fedb-Dead_Bug` 2×8–12
- B: `fedb-Dumbbell_Lunges` 3×8–12 @4 · `fedb-Pushups` 3×5–15 · `fedb-Bent_Over_Two-Dumbbell_Row` 3×8–12 @6 · `fedb-Stiff-Legged_Dumbbell_Deadlift` 3×8–12 @8 · `seed-bicep-curl` 2×10–15 @5

**B3 No-Equipment Starter** (rest 60): `fedb-Bodyweight_Squat` 3×10–20 · `fedb-Incline_Push-Up` 3×6–15 · `fedb-Butt_Lift_Bridge` 3×10–20 · `fedb-Bodyweight_Walking_Lunge` 2×8–12 · `fedb-Superman` 2×8–15 · `fedb-Crunches` 2×10–20

**B4 Barbell Basics 3×5** (linear; under "Other plans")
- A: `seed-back-squat` 3×5 @20 · `seed-bench-press` 3×5 @20 · `fedb-Bent_Over_Barbell_Row` 3×5 @30 · `seed-lat-pulldown` 2×8–12 @25 (double)
- B: `seed-back-squat` 3×5 · `seed-overhead-press` 3×5 @20 · `fedb-Barbell_Deadlift` 1×5 @40 · `seed-cable-crunch` 2×10–15 (double)

**Intermediate programs** (no start weights: prefill comes from history, with the hint "Your working weight")
- **I1 Upper/Lower:** 4 days, as in the levels doc §7.3.
- **I2 PPL:** 3 days, run twice a week at 6 days.
- **I3 Dumbbell Upper/Lower.**

**A1 PHUL:** 4 days. Barbell compounds use `rpe` with `target_rpe 8`; everything else uses double.

**A2 Strength Wave:** P9 (Pro).

**Recommender:**
| | Gym | Dumbbells | None |
|---|---|---|---|
| Beginner | B1 (B4 also offered) | B2 | B3 |
| Intermediate | 2 or 4 days: I1; 3, 5 or 6 days: I2 | I3 | B3 |
| Advanced | Logbook first; A1 offered | I3 | B3 |

**Install rules**
- Missing exercises are skipped with `debugPrint`; a day left empty isn't created.
- No exercise appears twice in a routine (until P7).
- Main lifts come first within each day (tested).
- Name clashes get " (2)".
- Rest is clamped to `RestLimits`.

### 4.7 Progression (`lib/services/progression_service.dart`, pure; P5b)

**Rule resolution**
1. An explicit item rule wins. An unknown value means none; `top_set` behaves as `rpe` until P9.
2. If NULL, the level default from §4.4 applies.

The installer always writes explicit rules. **Intermediate and Advanced users get no suggestions on their own or imported routines** until they answer "Want weight suggestions on your own routines? [Turn on] [No thanks]", asked once on their first summary. There is no Home chip for Intermediates who haven't opted in.

**Definitions**
- S = target sets, r = target reps, R = `targetRepsMax ?? (double ? r + 2 : r)`.
- Working groups use `countsTowardTarget`. For unilateral exercises a group's reps are `min(L, R)`, so the weaker side decides.
- Working weight **w = the S-th heaviest group**. Fewer than S groups means `incomplete`, which holds and is neutral.
- `hitAt(n)`: each of the top S groups has at least n reps.
- `lastEffort` = `effort` for the simple scale, otherwise `rpe`.

**Evaluation order**
1. Rule none, hints off, or a freeform workout → no suggestion (PREVIOUS still shows).
2. No history → `start`. Beginners calibrate (below). Others see "Pick a weight you could lift for R reps with about 2 left."
3. Gap of 21 days or more (B/I) → ×0.9; 42 days or more → ×0.8. Advanced gets the reason line only.
4. **Linear:** a hit that isn't Hard (rpe < 9.5) → +step. A Hard hit holds **once**; the next hit increases. 1–2 misses hold; 3 or more deload to `roundDown(0.9w)`, at least one step, floored at the equipment start weight.
5. **Double:** `hitAt(R)` → +step and reps reset to r. **Beginner gate is reps only, plus the same one-session Hard hold.** I/A gate: `rpe ≤ (targetRpe ?? 9) + 0.5`, or no RPE. Else `hitAt(r)` → +1 rep per set, capped at R. Else 3 misses → −1 step.
6. **RPE:** with no RPE, fall back to double. T = `targetRpe ?? 8`. top ≤ T−1 → +2 steps; top ≤ T+0.5 → +1 step; top < 10 → hold; top = 10 → −1 step. The cap is `max(step, roundToStep(5% of w))`.
7. **Reps mode** (bodyweight, or w = 0 with a 0 target): +1 rep on the lowest group up to R (or 20), then +1 set up to 4, then the tip "Ready for the harder version: Push-ups" (from the `harderVariant` map; the user swaps manually).

**Guards**
- A suggestion changes only the draft, plus the routine target if accepted on the summary. Logged sets are never modified.
- At most one step for linear and double. Never more than 10 kg / 20 lb.
- Reasons are typed (`ProgressionReason.topOfRange(reps, w, next)` and so on) and formatted in widgets, ready for ARB files.
- A "Why?" sheet shows the last 2 sessions, the rule in plain words and the cap.

**UI**
- `SessionPlanner` wraps `seedFor` as `PrefillSource.suggested`.
- Beginner: the draft is the plan, with the chip "↑ 2.5 kg · Why? · Undo".
- I/A: the chip "Try 62.5 kg × 8 (+2.5) · Use".
- The summary gains a "Next time" list.

### 4.8 Calibration (Beginner, no history, simple scale)
- Banner: "Finding your weight. Start with 8 kg." On machines: "Pick a weight or pin you can do 12 times".
- After each rating, while the draft hasn't been edited by hand: **Easy** → next draft +1 step; **Good** → hold; **Hard** → hold, or −1 step only if reps < r.
- The last set becomes the baseline for the next session.

### 4.9 Screens by level
| Screen | Behaviour |
|---|---|
| Home | Program rotation (`NextWorkout` over `program_day`, cyclic); "Next up · 5 exercises · about 45 min". Beginners see a weekly-goal bar and a "Train without a plan" link; I/A see the Change sheet and the Freeform button. **No "Rest day is a good idea" message.** |
| Session | Per the flags. "Switch exercise" is in the ⋯ menu at any time: before set 1 it swaps in place; after sets, the current card keeps its logged sets and closes, and the replacement is inserted below with the remaining target sets. Choices come from `lib/data/swap_groups.dart`, filtered by equipment. |
| Builder | Per `builderAdvanced` / `restControls`. "Show" reveals hidden values. |
| Library | Beginner-friendly chip while browsing = starter, swap and seed ids ∪ `{level == 'beginner' && category == 'strength'}`, with a count ("52 beginner-friendly · Show all 876"). Typed queries search everything, with beginner-friendly results ranked first. |
| Trends | The same tabs at every level; flags only hide sections. |
| Training settings (`lib/screens/training_settings_screen.dart`) | Level `SegmentedButton`. Switching opens a sheet with a preset diff ("You'll see: rep ranges, RPE, rest per exercise, strength charts. Your 2 custom settings stay; routines and history don't change.") and an optional "Also start <program>". Days: `Slider.adaptive(2–6)`. Equipment, steps, effort scale, the 6 flags as `SwitchListTile.adaptive` (subtitle "Beginner default: off"), Reset to level defaults, and the readiness line. |

### 4.10 Level-up (`lib/services/level_advisor.dart`, a simple rule)
- **B → I** is ready when: at least 6 weeks at the level **and** at least 12 finished sessions **and** (at least 2 lifts with a miss streak of 3+ in the last 6 weeks, **or** at least 2 Intermediate controls turned on by hand).
- **I → A** is ready when: at least 16 weeks **and** at least 40 sessions **and** RPE logged on at least 50% of working sets in the last 4 weeks.
- **Where it shows:** always as a line in Training settings. When ready, one summary card through `NudgeQueue`: at least 7 days after `levelSetAt`, at least 14 days between cards, "Not now" snoozes 28 days, at most 2 per transition.
- Never for Advanced, never during a workout, **never automatic**. After switching down, no prompts for 8 weeks.

### 4.11 Edge cases
| Case | Behaviour |
|---|---|
| App killed mid-onboarding | `onboardingStarted` blocks the legacy path; onboarding restarts at Q1 |
| Killed after install, before onboarded | The same-`template_id` program is reused |
| Beginner opens a routine with ranges or an RPE rule | Read-only; saved unchanged |
| Beginner installs PHUL | Allowed; its explicit rules apply |
| History edited | Suggestions and readiness are recomputed (nothing stored) |
| Program day deleted | Rotation skips it; a program with no routines left is archived |
| Program row deleted | FK SET NULL |
| kg ↔ lb switch | Stored in kg; steps and rounding use the current unit |
| Bodyweight analytics | Rep PRs and "Best sets" by reps until P8's volume rules |
| Notification permission denied | The app still works; a Settings status line explains |
| Unknown `progression` value | Treated as none |

### 4.12 Files
- **New:**
  - `lib/models/feature.dart`
  - `lib/config/level_presets.dart`, `lib/config/training_limits.dart`
  - `lib/state/training_defaults.dart`
  - `lib/data/{onboarding_questions, starter_programs, swap_groups, form_cues}.dart`. The swap and cue tables **must be written before P5b**; the merged levels doc only references D2's tables.
  - `lib/services/{progression_service, session_planner, level_advisor, program_installer}.dart`
  - `lib/db/repositories/program_repository.dart`
  - `lib/screens/onboarding/{onboarding_question_page, plan_preview_page}.dart`, `lib/screens/{training_settings_screen, program_picker_screen}.dart`
  - `lib/widgets/{feature_gate, suggestion_chip, swap_sheet}.dart`
- **Changed:** `app.dart`, `app_routes.dart`, `training_profile.dart`, `routine_store.dart` (gains `ProgramRepository`, `activeProgram`, `enroll`, `endProgram`), `library_store.dart`, `next_workout.dart`, the session, builder, Home, Trends and Library screens, `workout_summary_screen.dart`, `demo_seeder.dart`.

### 4.13 Tests
- `test/config/level_presets_test.dart`: every Feature is present in every preset; **the Intermediate preset hides nothing that exists today**.
- `test/state/training_profile_test.dart` (extended): `setLevel` keeps overrides; setting a flag back to the preset value removes the key; `resetOverrides`; unknown keys ignored.
- `test/db/program_repository_test.dart`: enroll creates N days with `program_day` 0..N−1; a second enroll archives the first; an injected failure rolls everything back; FK SET NULL.
- `test/data/starter_programs_test.dart`: every id exists; ranges valid; no duplicate in a routine; main lifts first; `recommend()` is total over 3 × 5 × 3 inputs; every swap and harder-variant id exists.
- `test/services/progression_service_test.dart`:
  - Linear: +2.5 upper body, +5 lower body (Deadlift counts as lower body); a Hard hit holds once and then increases; 3 misses deload with a floor.
  - Double: range, reset to r; I/A RPE gate; **six sessions rated Hard at the top of the range still increase by session 3 for a Beginner**.
  - RPE: ≤ 7 gives +2 steps within the 5% cap; 10 gives −1; null falls back.
  - w = S-th heaviest: [60, 60, 55] gives 55; [60, 60, 60, 40] with S = 3 gives 60.
  - Gaps of 21 / 42 days; reps mode; unilateral min(L, R); lb; the dumbbell 2.0 preference; cap 10 kg; NULL rule for I gives none until opted in.
- `test/services/session_planner_test.dart`: calibration (Easy +step; Hard holds unless reps < r; a manual edit stops calibration); Beginner auto-apply with undo.
- `test/services/level_advisor_test.dart`: floors; rules; spacing; snooze; max 2; off for Advanced.
- `test/screens/onboarding_flow_test.dart`:
  - From a cold start, **≤ 7 taps and no keyboard** to `ActiveSessionScreen` (the permission dialog is faked).
  - Experienced reaches the plan page in 2 taps.
  - Skip gives Intermediate with no routines.
  - Back keeps answers.
  - `en_US` locale with `Africa/Cairo` timezone gives kg.
  - No onboarding route matches `RegExp(r'pro\b|premium|trial|subscribe|upgrade', caseSensitive: false)`.
  - The installer calls `prefetch`.
- `test/screens/training_settings_test.dart`: switching shows the diff and keeps overrides; routine and session counts are unchanged.
- `test/screens/active_session_level_test.dart`: Beginner has no rest chip but has a cue and the effort faces; Intermediate's Use applies the suggestion; a Beginner with a `restControls` override sees the chip; "Switch exercise" after sets keeps the logged sets.
- `test/screens/library_level_test.dart`: Beginner searching "pec deck" gets Butterfly.

---

## 5. Free vs Pro, and pricing

### 5.1 The free line (published at `/promise`, on the store listing, and in the terms; it never moves once launched)

*Revised by the owner on 12 Oct 2026, before launch (nothing was published yet): advanced programs, extra body measurements, progress photos, multi-device sync and photo backup moved to Pro. See decisions.md, "Free vs Pro, revised before launch".*

*Revised again on 14 Oct 2026, still before launch, after comparing with Hevy and Strong: charts are free over the last 4 months (Hevy's free window is 3; a year and all time join Insights+), and only Competition with the Plate face and Plain backgrounds stays free (Blue plate, Garage and three backgrounds join Pro's looks). Both launch free and move to Pro when sales open, as the early-access features do. See decisions.md, "Chart window and looks".*

| Area | Free forever | Pro (optional, ships in P9) |
|---|---|---|
| Logging | Unlimited sets, set types, effort (RPE/RIR/simple), left/right, previous values, PR flags, pause, notes, machine photos | — |
| Routines and programs | Unlimited routines and custom exercises; the beginner and intermediate starter programs (B1–B4, I1–I3) | **Advanced programs:** A1 PHUL and the fixed-percentage 5/3/1 and GZCLP templates. **Periodized multi-week blocks:** automatic training-max adjustment, mesocycle volume ramps, deload weeks (A2 Strength Wave, `top_set`) |
| Progression | Everything `ProgressionService` does: linear, double and RPE rules, deloads, calibration, return from a break, "Why?" | — |
| Rest timer | Everything in §3 (per-set rest, before-next, lock-screen countdown, later lock-screen actions) | — |
| Analytics | Every chart over the last **4 months** (a year and all time are Insights+), all-time PRs and records, goals, and later hard sets per muscle, the rep-max table to 20 and the **left/right imbalance trend** | **Insights+:** every chart over a year or all time, custom charts (any metric × exercise × range, year over year), RPE-adjusted e1RM, plateau alerts, personal weekly set targets, monthly shareable report |
| Tools | Plate math, warm-up ramp, one gym's equipment steps | Several gym equipment profiles |
| Body | Bodyweight and waist history | Every other body measurement; progress photos and side-by-side compare |
| Data | CSV export, Strong/Hevy import, backup file, Recently deleted, account, **automatic cloud backup of one phone and restore onto a new one**, account deletion | **Live sync between several devices**; progress-photo backup |
| Look | Competition with the Plate face and Plain backgrounds, light and dark | Blue plate, Garage, Green plate and Black iron; Rubber floor, Tread plate and Concrete backgrounds; alternative app icons |
| Later, server-backed | — | An AI chat coach with a monthly allowance (lifetime owners included) |
| Later, on the phone | — | **Form check** (owner, 21 Oct): film a set and get back what the camera can measure, worked out on the phone (see Deferred) |

**When Pro ends:** nothing is deleted or blurred. Blocks and installed advanced programs continue as ordinary routines. Recorded measurements and photos stay visible and exportable; only adding new Pro-only measurements and photos stops. Sync falls back to backing up the one phone the lifter keeps. Insights+ shows a list of what it can do, never a blurred copy of your own data. Charts go back to the last 4 months; records and the history itself still cover everything. The theme and background fall back to the defaults, and the chosen ones are kept.

### 5.2 Prices (proposal; set by hand per country and always display the store's own price string)

| Plan | US / Tier A | Tier B (TR, BR, MX, ZA, MA, JO) | Egypt / Tier C (also IN, PK, NG, BD) | Reference |
|---|---|---|---|---|
| Monthly | **$2.99** | ≈ $1.49 | **EGP 39.99** (~$0.77) | Hevy: $2.99 / EGP 47.99; Strong: $4.99 / EGP 97.99+ |
| Yearly (auto-renew) | **$19.99** | ≈ $11.99 | **EGP 299.99** (~$5.78; 4.3% of the EGP 7,000 minimum wage) | Hevy: $23.99 / EGP 389.99; Strong: $29.99 |
| Yearly prepaid (Google Play only, no auto-renew) | — | — | **EGP 299.99**; shown as a text link under Yearly | Egypt-issued cards may fail on recurring payments; carrier billing via Vodafone and e& |
| Lifetime (non-consumable, honoured forever) | **$49.99** | ≈ $29.99 | **EGP 2,999.99** (owner, 12 Oct; ~$58, still under Hevy's EGP 3,999.99; about 10× yearly, so Egypt is mostly a yearly market) | Hevy: $74.99 / EGP 3,999.99; Strong: $99.99 |
| Trial | 14-day **Pro preview, no card**, started only by the user, once per account or device | same | same | No store trial at launch |

- **Rule:** lifetime is never sold cheaper *in your country* within 12 months.
- **Billing stack:** RevenueCat (`purchases_flutter`) behind our own `Billing` interface, with a local entitlement cache. Lifetime stays Pro offline indefinitely. A network error never downgrades.

### 5.3 What must exist before charging
1. The free line is published, and the test "`ProGate` never wraps a widget in `active_session_screen`, `routine_builder_screen`, onboarding or History" passes.
2. Guest-first, CSV export, Strong/Hevy import, backup file, Recently deleted, and account deletion (in-app and on the web) all work.
3. Sync has run in beta for at least 4 weeks with **zero confirmed set loss**, and the oldest pending outbox entry is under 24 h for 99% of devices.
4. At least two substantial Pro features (periodized blocks and Insights+) are tested, and the preview works.
5. Billing QA with Play license testers and the App Store sandbox: restore, manage, lifetime on a second device, grace period, account hold, prepaid top-up, pending purchase, refund.
6. `UpsellPolicy`, `NudgeQueue` and `ProOffers` caps are tested: no paywall at launch, at workout start, in the session, on the summary, inside onboarding, or (but for the one Home sheet right after onboarding, owner 18 Oct: decisions.md, "Pro offers") in the first 3 launches.
7. Play requirements: final `applicationId`, Play App Signing, targetSdk 36, Billing Library 8, closed test (12 testers × 14 days), Data safety form, privacy policy, deletion URL.
8. A PDPL/GDPR consent screen before the first upload (EU Firestore region), confirmed by a lawyer before commercial launch.
9. A support email with a stated response time.

---

## 6. Lecture concept coverage matrix

Status is from lectures.json. The demo step is what to show in the viva.

| Concept (status) | Where it's used (file) | Phase | Demo step |
|---|---|---|---|
| Scaffold slots (partial) | `GlassScaffold` appBar / floatingActionButton / drawer / endDrawer (`widgets/glass.dart`) | P2 | Routines tab |
| AppBar title and actions (no) | Library, Routine builder, Settings (Android), Progress photos, Training settings | P2, P5 | Open Library |
| ElevatedButton / `styleFrom` (no) | `PrimaryButton` (`widgets/buttons.dart`) | P2 | Start workout |
| FilledButton (no) | Header Finish (tonal), summary actions | P3 | Finish a workout |
| OutlinedButton (no) | Freeform, destructive actions | P2 | Home |
| `List<Map<String,Object>>` (partial) | `data/rpe_guide.dart`, `data/summary_bands.dart`, `data/onboarding_questions.dart` | P3, P5 | Onboarding |
| `.map().toList()` / spread (partial) | Browse grid, filter chips, onboarding answers | P2, P5 | Exercises tab |
| Checkbox (no) | Library pick mode (`Checkbox.adaptive`), summary changes (`CheckboxListTile`) | P2, P3 | Add exercises |
| Radio (no) | Library sort sheet (`RadioListTile.adaptive`) | P2 | Sort |
| Slider (no) | Weekly goal (`Slider.adaptive`), days per week | P2, P5 | Trends › Goals |
| Chips (no) | FilterChip (library), ChoiceChip (effort, set type, rest presets), ActionChip (rest chip) | P2–P4 | Log a set |
| ExpansionTile (no) | Instructions, builder rest row, "More tips" | P2, P4, P5 | Builder |
| SimpleDialog (no) | Photo source chooser (Android) | P2 | Add photo |
| CircleAvatar (no) | Drawer header, Home avatar | P2 | Open drawer |
| SegmentedButton (no) | Units, theme mode, History period, effort scale, before-next, level | P2–P5 | Settings |
| NavigationRail (partial) | `GlassNavRail` on `NavigationRail` at ≥ 600 dp | P2 | Tablet |
| SearchBar (no) | Exercises search | P2 | Search "rdl" |
| Badge (no) | Skipped: History's dot went in UX round 2 (the workout-in-progress bar says it on every tab), the PR one in P3 (H3's medal); decisions.md | P2, P3 | n/a |
| DropdownMenu (no) | Goal exercise picker with `enableFilter` | P2 | Add goal |
| Card (no) / Card + RoundedRectangleBorder + InkWell (partial) | `GlassPanel` | P2 | Any card |
| FAB + location, FAB shape, FAB.extended (no / partial) | Routines "New routine" (endFloat, rounded), Progress photos | P2 | Routines tab |
| AppBar `IconButton(Icons.add)` (partial) | Library "New exercise"; iOS Routines `+` | P2 | iOS simulator |
| showDatePicker + `.then` (no) | History "Change date", photo batch date | P2 | Session detail |
| DatabaseHelper singleton (partial) | `DatabaseHelper.instance` | P1 | Code walk |
| sqflite migration, CHECK, FK, transaction (yes, deepened) | v4 + `ProgramRepository.enroll` | P1, P5 | Code walk |
| SQLite settings table (no) | **Not added**; viva: SharedPreferences for scalars, Hive for documents, SQLite for relations | — | — |
| MediaQuery height fraction (partial) | Summary hero (0.12), onboarding hero (0.18) | P3, P5 | Summary |
| Icons.adaptive (no) | Back arrow, ⋯ menus | P2 | iOS vs Android |
| Platform.isIOS (partial) | `AppPlatform`: FAB vs `+`, Settings scaffold, chooser; Android-only Exact timing row | P2, P4 | Both platforms |
| OrientationBuilder (no) | Trends Lifts on a tablet in landscape | P2 | Rotate iPad |
| CupertinoPageScaffold / NavigationBar (no) | iOS Settings | P2 | iOS Settings |
| Custom adaptive widget (partial) | `AdaptiveTextButton` | P2 | Dialogs |
| CupertinoIcons (no) | `AppIcons` (nav on iOS) | P2 | iOS tab bar |
| CupertinoPageRoute (partial) | `adaptiveFullscreenRoute` for the session | P2 | Start on iOS |
| App lifecycle `WidgetsBindingObserver` (no) | Session screen (rest presentation + `SessionClock`), Settings permission re-check | P3, P4 | Lock the phone mid-rest |
| GridView.count (no) | Browse by muscle, onboarding equipment, photos (`GridView.builder`) | P2, P5 | Exercises tab |
| Named routes, `initialRoute` (no) | `app_routes.dart` | P2 | Code walk |
| pushNamed + arguments + ModalRoute (no) | `/routine-builder {'routine'}`, `/library {'pickMode'}`, `/workout-summary {'sessionId'}`, `/onboarding/question {'index','answers'}`, `/settings/training {'focus'}` | P2, P3, P5 | Edit a routine |
| Image.network (no) | First-view demo fallback | P2 | Fresh install |
| Image.asset (no) | Muscle art, bundled starter frames | P2, P5 | Browse grid |
| TabBar / DefaultTabController (no) | Routines \| Exercises; Trends | P2 | Both tabs |
| Drawer + ListTile (no) | `MainDrawer` | P2 | Avatar |
| Prefs loaded in initState then setState (partial) | `_NotificationStatus` in Settings | P4 | Settings |
| Hive setup, CRUD with Maps and epoch ms (no) | `FavoritesStore`, `ProgressPhotoStore` (`main.dart` opens the boxes) | P2 | Star an exercise |
| ValueListenableBuilder (no) | Favorites (3 views), photo grid, builder rest strip following the Sets field | P2, P4 | Star syncs |
| Image path in Hive; pickMultiImage / front camera (partial / no) | Progress photos | P2 | Add photos |
| Lab 2 weighted score → % → threshold screen → restart (partial / no) | `WorkoutSummaryScreen` | P3 | Finish a workout |
| Dark/light toggle (no) | ThemeMode `SegmentedButton` + Chalk palette | P2 | Settings |
| App icon, app name (no / yes) | `flutter_launcher_icons`, `pubspec` description | P2 | Launcher |
| Callbacks to a stateful parent (partial) | Set table `onSelect`/`onLog`, `RestPlanStrip.onChanged`; viva: stores are lifted state | P3, P4 | Code walk |
| DevTools (partial) | Inspector and performance overlay on the session (solid cards before and after) | P3 | Viva |
| NavigationBar / BottomNavigationBar (no / partial) | **Not adopted:** the lens bar uses the same index + `onChanged` pattern (viva); `NavigationRail` shows the M3 widget | — | — |
| go_router, NavigationDrawer, MenuAnchor, CarouselView | **Not adopted** (named routes, Drawer and PopupMenuButton cover the course; the carousel duplicates the Change sheet) | — | — |

---

## 7. Open decisions for you

1. **Course deadline and what is graded.**
   - *Recommendation:* tell me the submission date and whether Phase 3/4 grading requires Firebase.
   - If more than 8 weeks remain: P0–P5 (+P6).
   - If 25 working days or fewer: the [min] cut, about 28 days: P0, P1, P2[min], P3[min], P4[min].
   - If Firebase is graded: add P6F (Auth + one-way snapshot backup, ~6 days). Not two-way sync.
   - Within the course, the rest timer (P4) comes before levels (P5) because it is your explicit ask and it closes audited bugs. Swap them only if onboarding matters more for grading.
2. **Accounts backend.**
   - *Recommendation:* guest-first now (P1). Later, Firebase Auth (Google; email with reset; Apple only if shipping to the App Store) plus Firestore with the custom outbox sync (P9), in an EU region.
   - Supabase was rejected because free projects pause after a week of inactivity. File-only backup stays as a free baseline.
3. **Glass look vs stock Material widgets.**
   - *Recommendation:* the glass skin on real Material widgets through component themes. You get the course widgets, roles and semantics without losing the brand.
   - Keep the custom lens nav bar (the TalkBack bug is fixed directly) instead of rebuilding it on `NavigationBar`.
4. **Hive scope.**
   - *Recommendation:* exactly two boxes, `favorites` and `progress_photos`. Nothing relational, no settings, no measurements.
   - The alternative is an `exercises.is_favorite` column, which works too but shows less of Lecture 5.
5. **Pricing.**
   - *Recommendation:* approve §5.2 as written, **skip the Founding lifetime offer** (it complicates the "never cheaper" promise), and revisit the regional tiers after 90 days of conversion data.
6. **App name and `applicationId`** (both permanent once on Play).
   - *Recommendation:* decide before the P7 upload. "Plateroom: Gym Workout Log" if the trademark check is clean. Replace `com.csen1114.workout_tracker`.
7. **Flutter upgrade** (targetSdk 36 is required for Play; the extension runs to 1 Nov 2026).
   - *Recommendation:* after the course is submitted, at the start of P7. Never mid-feature, because every package pin moves.
8. **Apple Developer Program ($99/yr).**
   - *Recommendation:* defer until an iOS store launch. Personal teams can't sign App Groups (needed for Live Activity) or Sign in with Apple. iOS gets the notification alert only until then.

---

## 8. Rejected and deferred

### Rejected
| Item | Why |
|---|---|
| Four separate `migrations[4]` and the "whoever lands second" rule | Duplicate `ADD COLUMN` aborts the upgrade and the app won't open. One registry-owned v4 replaces it. |
| Logging's v4 rebuild of `set_entries` / `routine_exercises` | Only needed for timed/cardio. It would drop other columns. Moved to v6 with a generated column list. |
| `set_type` default `'working'` | Hevy's export and two of the three designs use `'normal'`. A CHECK can't be changed later. |
| Easy/Good/Hard stored as RPE 6/8/9.5 | It pollutes hard-set counts, readiness and the Strong CSV. A separate `effort` column replaces it. |
| `routine_exercises.increment_kg`; per-item `warmup_rest_seconds` | Covered by `exercises.weight_step_kg` plus a quirk table, and the Settings warm-up rest |
| Sync `updated_at` columns in v4 | Useless without triggers. They ship with P9. |
| 16 level flags and weighted `LevelAdvisor` scoring | Too much to maintain. 6 flags and a simple rule replace them. |
| Clearing overrides on a level change (D2) | It punishes exploring |
| Per-user prefs and `user_id` columns | No table is per-user. Device-wide now; one owner per database with sync. |
| Forced local sign-up | It protects nothing and costs about 10 taps plus typing |
| UI's `SetupScreen` | Duplicates the levels question pages, which teach named routes and arguments |
| Unticking a set's checkbox to delete it | Accidental data loss and renumbering. Delete is swipe-only with Undo. |
| RPE inside the rest dock; "beginners hide RPE" | The dock is absent after the last set, with timers off, and on the first side. Beginners need ratings for calibration. |
| A 136 dp dock | Vertical budget. A 64 dp minimum bar instead. |
| Schedule-on-paused / cancel-on-resumed lifecycle | A missed `paused` callback loses the alert. The desired-state model replaces it. |
| 600 ms time debounce on logging | It drops legitimate fast taps. An in-flight guard replaces it. |
| The away-gap "Count it" undo | Rarely needed; History editing covers it. Gaps over 30 minutes are excluded automatically. |
| Save-rest switch in the Finish dialog; three separate write-back paths | One `RoutineChangeSet` on the summary replaces them |
| Volume-% summary bands (90–110 "On plan") | They break Lab 2's 0–49 / 50–74 / 75–100 pattern and judge deload weeks |
| "Rest day is a good idea"; beginner streak tile; plain-language label map; auto-opening demo sheet | Unrequested advice, vanity metrics or nagging |
| Rebuilding the lens bar on `NavigationBar` | High risk for a visual-only gain. The TalkBack bug is fixed directly and the rail shows the concept. |
| CarouselView on Home | Duplicates the Change sheet |
| DatabaseHelper throwing factory | Decoration nothing calls. A real lazy `instance` replaces it. |
| SQLite settings table; Hive for settings or measurements; go_router | A third home for settings; measurements are relational; named routes cover the course |
| `USE_EXACT_ALARM`; dropping `SCHEDULE_EXACT_ALARM` | Only the former is Play-restricted. The latter is the only path to exact timing. |
| Logging contrast tokens .72 / .60 | .60 measures 4.48:1, which fails. .76 / .62 are used. |
| Store free trials, ads, paywalled export, charts or sync | Billing anger in the research; Egyptian cards fail recurring payments; the free promise |
| Insights+ owning the left/right imbalance trend; blurring the user's own data when Pro ends | It undercuts our signature free feature and reads as a paywall |
| A rest-timer row under every set (Strong 6.x style) | Disliked by users. One bar plus the builder strip instead. |

### Deferred (target phase)
| Item | Phase | Reason |
|---|---|---|
| Strong/Hevy import, with onboarding entry and session relink | P7 (before any public release) | L effort; main switching blocker, but not course-critical |
| Backup/restore file (Hive and photos included), Auto Backup rules | P7 | Needed before launch |
| Supersets and circuits; the same exercise twice; exercise merge | P7 | Table stake #3; needs `occurrence` (already in v4) |
| Lock-screen Complete set / +15 / Skip (isolate bridge, replay queue) | P7 | 2+ days plus device QA; the display-only countdown ships in P4 |
| Alert sound/vibration choice; dontkillmyapp link | P7 | Needs a channel matrix and `url_launcher` |
| Release hygiene, closed test, opt-in feedback form, routine share format | P7 | Pre-beta |
| Timed/cardio + hold timer; body measurements + bodyweight volume; hard sets per muscle; rep-max table + ExerciseRecordsScreen; muscle map | P8 | Need the v6 rebuild and muscle metadata |
| Per-set plans, AMRAP "5+", training max, free 5/3/1 and GZCLP, `sameSlotLastCycle` | P8 | Needs the `set_plan` model |
| Custom keypad with Next/RPE | P8 | Steppers plus the select-all dialog cover the course |
| Health Connect / Apple Health | P8 | Table stake #10; new native permissions |
| Arabic/RTL (ARB, Arabic font, ~150 Arabic exercise names, search normalization); `unit_override` per exercise | P8 | ~10 days; new copy is ARB-ready from P5 (typed reasons) |
| iOS Live Activity (display only) | P8 | Paid Apple account |
| Interactive Live Activity; Android `shortService` foreground rest | Unscheduled | High risk; revisit after reliability measurements |
| Firebase Auth, Firestore sync (all E7–E10 fixes), privacy consent, Pro features, RevenueCat, referrals, AI chat, photo sync | P9 | After the course; sync is the largest data-loss risk |
| Watch app | After 3 months of production sync with zero set loss | Second live writer; Flutter can't build the watch UI |
| **Form check** (owner, 21 Oct; Pro): prop the phone up, film one set of a supported lift, and see afterwards what the camera measured: reps, depth or range of motion on each rep, bar path, tempo, and left/right differences, with the video's frames to scrub. Starts with squat, deadlift, bench and overhead press. Pose detection runs on the phone (Apple Vision, ML Kit or MediaPipe), so it works offline, costs nothing per use, and the video never leaves the phone unless the lifter saves it. It reports measurements, never a "good form" verdict or an injury promise | After Pro is on sale and the exercise demo videos | Each lift needs its own rules and real gym videos to test against (angles, other people in frame, loose clothes); about L per first four lifts. A cloud vision model would cost per check and send video to a server, so it is only a later option for written feedback |
| "Something hurt?" sheet; progress-photo compare; History heatmap; landscape session panel; tablet two-pane builder; high-contrast "Gym mode" | Unscheduled | Low value for the cost |

---

## Appendix A: Conflict resolutions

| Conflict | Decision |
|---|---|
| v4 claimed four times; v5 re-adds columns | One registry-owned v4 (P1). Later versions only append (v5 P7, v6 P8, v7 P9). |
| `set_type` vocabulary and field name | `'normal','warmup','drop','failure'`, default `'normal'`; field `setType`; one `lib/models/set_type.dart` with policy getters |
| Set types for which levels | Everyone from P3; only the picker is hidden for Beginners |
| Two `RestLimits` (600 vs 900) | One, `lib/config/rest_limits.dart`, 0..900 in 15 s steps |
| Owner of default rest | `TrainingProfile`. SettingsController keeps the timers-enabled, alerts and lock-screen switches. The legacy key is migrated once, after every reader has moved. |
| Per-level rest defaults | B 90/90, I 120/90, A 180/120 (compound/other); warm-up 60 for all |
| Warm-up and drop rest | Warm-up = min(Settings warm-up, default). Drop: switching skips the running rest; logging it restarts the parent set's rest. |
| Lifecycle models | Rest doc's desired-state model; one session observer shared with `SessionClock`; Settings observer for permissions; sync gets its own app-level observer in P9 |
| Onboarding and auth | Guest-first `AppGate` (P1) + the levels question pages with named routes (P5); `SetupScreen` dropped; key `training.onboardedAt` |
| Notification permission asked in 3 places | One `RestPermissionFlow`, with the onboarding switch and the first-workout card as entry points, asked once |
| Two prefill engines | Logging's `PreviousPerformance` + `seedFor`; the levels planner plugs in as `PrefillSource.suggested`; `ExerciseHistory` and `_advanceDraft` dropped |
| Three RPE/effort UIs | One `EffortPicker` row under the set table; RPE with a ½ modifier, RIR or simple |
| Three logging cards | Logging §4.5 set table with ghost rows; no checkbox toggling |
| Rest bar 64 vs 136 dp | Rest doc's bar, 64 dp minimum with intrinsic growth, no RPE inside |
| Two `LogOutcome` / log APIs | One `logNext` → `LogOutcome{entry, error, decision, prHits}`; in-flight guard; rest timed from the tap after the optimistic add |
| Three summary screens and routes | `/workout-summary {'sessionId'}`; sets-weighted Lab 2 score; levels' band copy; no band for freeform or Advanced |
| Four routine write-back paths | One `RoutineChangeSet` on the summary; `RoutineRepository.save` keeps item ids |
| Up next and routine order | `NextWorkout` (program days, then `position`); the Change sheet; `getAll` orders by program, program day, position |
| Trends tabs | Overview \| Lifts \| Goals, the same for every level; expanded widths keep the dashboard |
| Three library-search changes | `exercise_search.dart` engine + a `LibraryQuery` (beginner and equipment chips only while browsing) + a sort sheet |
| `applyMetadata` and importer keys | One method (`level`, `mechanic`, `category` in v4; muscles and tracking in v6) |
| Free vs Pro overlap | All progression, programs, warm-up ramp and steps are free; Pro = blocks, Insights+, extra gym profiles, cosmetics |
| Body weight in Hive vs SQLite | SQLite `body_measurements` (P8); photos carry no weight; the Settings body profile stays until then |
| Contrast tokens | .76 / .62 |
| Session date editing | One `updateTiming(id, {start, durationSeconds})` |
| Exact-alarm policy | Keep `SCHEDULE_EXACT_ALARM`, never `USE_EXACT_ALARM`; synthesis §2.10 and monetization §4.2 corrected |
| Weekly goal created twice | Only the onboarding plan page creates it, and only if none exists |
| "Last time" shown three ways | The PREVIOUS column only |
| Duplicate P0 work (git, RestLimits, copyWith, smoke test) | Done once, in P0/P1 |

---

## Appendix B: Critic issue ledger

### User-persona critique
| # | Issue | Verdict: one line why / where |
|---|---|---|
| U1 | v4 collision | **Adopt**: one registry v4 (P1). Moving sync's change-tracking columns into it is **rejected**: they're dead without triggers (P9). |
| U2 | Pro would take away progression | **Adopt**: the free line in §5.1 covers all of `ProgressionService` and every program |
| U3 | Forced sign-up before onboarding | **Adopt**: guest-first in P1; the cold-start test allows ≤ 7 taps and no keyboard |
| U4 | 5/3/1 can't be represented | **Adapt**: `occurrence` is in v4 now; duplicates (P7); `set_plan`, training max, AMRAP and free templates (P8). Too big for the course. |
| U5 | Import missing at launch | **Adopt for the public beta (P7)**, with the onboarding entry and session relink; not in the course scope (L) |
| U6 | Three write-back paths + id bug | **Adopt**: `RoutineChangeSet` and stable ids |
| U7 | Effort gate stalls; simple ratings pollute RPE | **Adopt**: `effort` column; reps-only beginner gate with a one-session Hard hold; calibration holds on Hard |
| U8 | Locale picks lb in Cairo | **Adopt**: timezone-aware default and a unit control that's always visible |
| U9 | Demos missing offline | **Adopt**: installer prefetch plus bundled WebP frames for starter exercises |
| U10 | Android alerts late | **Adopt**: countdown in P4, exact step before the workout, late detection, OEM QA. `shortService` is deferred until measured. |
| U11 | RPE built three ways | **Adopt** one picker with a ½ modifier. The rest-bar placement is **rejected**: the bar is absent when it's needed most. |
| U12 | Unsolicited coaching | **Adopt**: the NULL rule gives none for I/A until opted in once |
| U13 | Two input models; accidental deletes | **Adopt**: one table; ✓ isn't a toggle |
| U14 | Vertical budget | **Adopt**: layout test, PREVIOUS only, one-line loadout, 64 dp bar, PR chip only |
| U15 | Nags pile up | **Adopt**: `NudgeQueue` (P3) |
| U16 | Beginner filter hides search results | **Adopt**: the filter applies only while browsing |
| U17 | Deleted workouts can't be recovered | **Adopt**: `deleted_at` in v4; Recently deleted in P6, before any sync |
| U18 | Backup holes | **Adopt in P7/P9**: Hive and photos in backups; device id outside backups; sign-out defaults to Keep |
| U19 | Large-history performance | **Adopt**: indexed `recentSetsFor`, incremental HistoryStore, 20k-set budgets |
| U20 | Scope | **Adopt**: the cut lines |
| U21 | Set types scheduled inconsistently | **Adopt**: all levels in P3 |
| U22 | Custom rest silently reverts | **Adopt**: single owner, legacy-120 test |
| U23 | Egyptian week, late-night training | **Adopt** the week-start setting (P6). Sessions already count on their start day. The streak tile is cut. |
| U24 | Ambiguous machine loads | **Adapt**: "weight or pin" copy now; `unit_override` in P8 (a third unit mode touches every display) |
| U25 | "Start now" during onboarding | **Adopt**: equal-weight buttons; leaving with 0 sets discards silently |
| U26 | Swap only before set 1 | **Adopt**: "Switch exercise" after sets (P5) |
| U27 | Advanced answers irrelevant questions | **Adopt**: Experienced goes straight to the plan page |
| U28 | "Rest day" copy | **Adopt**: removed |
| U29 | Levels doc stale | **Adopt**: importer re-run in P1 on `tool/data/fedb.json`; swap and cue tables written before P5b |
| U30 | Rest slider too fine | **Adopt**: stepper and presets; Slider kept for 7-step values |
| U31 | Bands judge deloads | **Adopt**: no band for Advanced or no-plan sessions |
| U32 | Things that feel like a paywall | **Adopt**: imbalance trend free; no blurred data; "never cheaper in your country" |
| U33 | Exact-alarm policy | **Adopt**: a single correct statement in both docs |

### Engineering critique
| # | Issue | Verdict: one line why / where |
|---|---|---|
| E1 | Migrations collide | **Adopt**: registry plus parity tests (P1) |
| E2 | Rebuild drops columns | **Adopt**: deferred to v6 with a generated column list and logged skip counts |
| E3 | `set_type` domain | **Adopt**: `'normal'` domain |
| E4 | v1 installs lack tables | **Adopt**: `CREATE TABLE IF NOT EXISTS` first in v4 |
| E5 | Android alert reliability | **Adopt**: see U10 |
| E6 | Incompatible lifecycle models | **Adopt**: desired-state, one session observer |
| E7 | Sync pull-skip bug | **Adopt in P9**: `lastPulledHeadAt`, plus a test of the exact sequence |
| E8 | Sync schema coverage | **Adopt in P9**: generated triggers and mappers, a `programs` entity, round-trip test, items updated by id |
| E9 | `device_id` cloned by Auto Backup | **Adopt in P7/P9**: id kept in no-backup storage and regenerated on mismatch |
| E10 | Tombstones vs restore/import | **Adopt in P9**: triggers suppressed (`applying_remote`) during restore and import; Blaze with a budget alert before bulk pushes |
| E11 | Onboarding/account model | **Adopt**: guest-first plus the levels pages |
| E12 | Rest defaults ownership | **Adopt**: one `RestLimits`; `TrainingProfile` owns the values |
| E13 | Free vs Pro split | **Adopt**: §5.1 |
| E14 | Estimates unrealistic | **Adopt**: padded estimates and cut lines |
| E15 | Two prefill engines | **Adopt**: Logging's engine |
| E16 | RPE placement | **Adopt**: persistent row; `rateLastSet` awaits the pending save |
| E17 | Finish write-back | **Adopt**: one change set, stable ids |
| E18 | Builder drops new columns | **Adopt**: `original.copyWith` plus a round-trip test |
| E19 | Performance | **Adopt**: see U19 |
| E20 | Concept placement risk | **Adopt**: P2 right after the foundation; demo on an Android phone and an iPad; §6 traceability |
| E21 | Bolted-on singleton | **Adopt**: the real lazy `instance` |
| E22 | Rest bar vs Dynamic Type | **Adopt**: 64 dp minimum, intrinsic growth, measured padding |
| E23 | Selector on a mutable `SessionExercise` | **Adopt**: `revision` counter |
| E24 | Debounce and two `LogOutcome`s | **Adopt**: in-flight guard and one API |
| E25 | Paid Apple account needed | **Adopt**: precondition for Live Activity, Apple sign-in and IAP (decision 8) |
| E26 | Package versions on Dart 3.8 | **Adopt**: `share_plus 12.0.2`, `file_picker 11.0.3`, `live_activities 2.4.2`, `minSdk 23` with Firebase; no Flutter upgrade mid-course |
| E27 | Monetization's exact-alarm claim | **Adopt**: corrected |
| E28 | English strings inside services | **Adopt**: typed reasons formatted in widgets |
| E29 | Body weight and Hive handling | **Adopt**: SQLite measurements; Hive included in backup and erase |
| E30 | Test infrastructure gaps | **Adopt**: P0 harness with `RestAlerts` provided; pure-Dart contrast tests |
| E31 | `select` called in callbacks | **Adopt**: `featureNow` |
| E32 | Summary arguments hold a disposed controller | **Adopt**: Map with `sessionId`; recomputed from the stores |
| E33 | Effort-scale storage | **Adopt**: `effort` column; hard sets = RPE ≥ 7 or null; Strong CSV leaves RPE blank for simple ratings |
| E34 | Ongoing-notification assumptions | **Adopt**: best-effort, re-posted, stopwatch category, past-zero display checked on API 34 |

**Critic cuts I did not take:**
- Per-item `next_rest_seconds` is **kept**. It is one nullable column that gives the "→ Next" box a home that doesn't move when the set count changes, and it is part of your per-set rest ask.
- The "Keep 1:45" button is **kept**. It is one text button, and without it a ±15 adjustment has to be redone on every set.
- Beginner calibration is **kept**. It is small, and it is the core of the beginner promise.