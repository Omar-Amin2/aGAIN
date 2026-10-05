# Rest timer overhaul: design doc

**Scope:** `/Users/omaric/Developer/workout_tracker`. Flutter 3.32.8 / Dart 3.8.1, schema v3 → v4.
**Status:** design only. Nothing in the project or course folders was changed.

---

## 0. Decisions at a glance

| # | Decision |
|---|---|
| D1 | A single pure function, `resolveRest()` in `lib/services/rest_resolver.dart`, decides what timer starts after every logged set. The routine builder preview, the idle bar, the card chip and the lock-screen notification all call it, so the screen can no longer show two different rest values. |
| D2 | **Per-set rest** lives in the existing `routine_exercises.rest_seconds`, which stays NOT NULL and doubles as the set-1 / default value, plus a new nullable JSON column `set_rest_seconds` for the sets after it. NULL means "inherit". Old rows behave exactly as they do today. |
| D3 | **Rest before the next exercise** is a separate nullable column, `next_rest_seconds`. When it is NULL the Settings rule applies, whose default is "Same as sets". **No timer after the last set of the workout** (a bug fix). |
| D4 | **Warm-up vs working rest** needs set types. The minimum is `set_entries.set_type`, a `warmup_rest_seconds` column, and a `warmup_sets` count that the set-types design owns. All of them go into the same v4 migration so there is only one version bump. |
| D5 | **Builder UI:** each exercise gets one collapsed row, "Rest 2:00 after each set". It expands (ExpansionTile) into a single strip of small boxes: `[1][2][3][→ Next]`. Boxes that inherit show a ghost value; edited boxes look solid. This replaces the "One for all / Per exercise" toggle, which destroyed data. It is not a timer row under every set. |
| D6 | **Mid-workout edits** affect only this workout. At Finish, a switch (on by default and listing the changes) saves them back to the routine. Using ±15 on a running timer is temporary unless the user taps "Keep 1:45". |
| D7 | **Timer engine:** absolute `endsAt` timestamps. `RestAlerts` becomes a desired-state API (`setEnd`, `setOngoing`). The service applies the latest desired state one operation at a time, which removes the schedule/skip race. Permissions are never requested from the timer path. |
| D8 | **Lifecycle (Lecture 4):** `_ActiveSessionScreenState with WidgetsBindingObserver`. Going to the background shows the lock-screen countdown and switches the alert to its heads-up channel. Coming back hides the countdown, catches up on elapsed time, re-checks permissions and replays queued lock-screen actions. The alert stays scheduled the whole time, so the design doesn't depend on getting the `paused` callback. |
| D9 | **Android (84% of the home market):** an ongoing notification from `flutter_local_notifications` 20.1.0 (already a dependency) with a system-drawn countdown (`usesChronometer` + `chronometerCountDown`) and three actions: Complete set / +15s / Skip. **iOS:** "Complete set" on the rest-over notification now; a Live Activity countdown with `live_activities` **2.4.2, pinned** (newer releases need Dart ≥ 3.10) in phase 4; interactive Live Activity buttons are deferred. |
| D10 | A single constants class, `RestLimits`: 0 = Off, 15–900 s in 15 s steps. This matches the existing DB CHECK (0..900), so the CHECK doesn't change. |

---

## 1. Current state (checked against the code)

| Fact | Where |
|---|---|
| `schemaVersion = 3`; migrations are a map keyed by target version; the library is reseeded only when upgrading from below v3 | `lib/db/database_helper.dart:24, 62-97` |
| `routine_exercises.rest_seconds INTEGER NOT NULL DEFAULT 90 CHECK (0..900)` | `database_helper.dart:69-70, 130` |
| **A routine item has no per-set rows.** It stores only `target_sets` (a count), one `target_reps` and one `target_weight`. So per-set rest has to be indexed by working-set number k. | `database_helper.dart:126-129`, `lib/models/routine_exercise.dart:21-27` |
| `RoutineExercise` has no `copyWith`; `fromMap` falls back to 90 | `routine_exercise.dart:16, 48` |
| Every save deletes the items and re-inserts them with new UUIDs | `routine_builder_screen.dart:170`, `routine_repository.dart:54-59` |
| Builder: "One for all / Per exercise" is guessed from the values (101-104). Switching to Per exercise overwrites every draft (282-287). The per-exercise row is at 493-504. | `lib/screens/routine_builder_screen.dart` |
| Session: `SessionExercise.restSeconds` comes from the routine item (`_fromItem` :100) or the Settings default (:156, :179). `setRest` changes memory only (:184-187). | `lib/state/active_session_controller.dart` |
| `_log` starts the rest **before** awaiting `logSet` and calls `skip()` on failure. The first side of a single-side exercise doesn't start a timer. | `lib/screens/active_session_screen.dart:465-478` |
| `RestTimerController`: `defaultSeconds` can be changed while idle (58-62); min/max are hard-coded to 15/600 (20-21); it notifies every 250 ms (47); one haptic at zero (75) | `lib/state/rest_timer_controller.dart` |
| `RestAlertService.schedule` awaits permission, then `cancel`, then `zonedSchedule(now + after)`; it opens the exact-alarm settings page (52-55) | `lib/services/rest_alert_service.dart:42-91` |
| The alerts setting is read once, when the screen's timer is created | `active_session_screen.dart:43-48` |
| The idle panel shows the Settings default (327); manual Start ignores the exercise (340); buttons are 36 dp (363); AnimatedSize causes a layout shift (290) | `active_session_screen.dart` |
| `RestStepper` range is 15..600 | `lib/widgets/common.dart:479` |
| `SCHEDULE_EXACT_ALARM` is declared; only `ScheduledNotificationReceiver` is registered (no `ActionBroadcastReceiver`) | `android/app/src/main/AndroidManifest.xml:5, 38-40` |
| iOS deployment target 15.0; no `.entitlements` file, so `InterruptionLevel.timeSensitive` currently does nothing | `ios/Runner.xcodeproj` / `ios/Runner/` |
| `flutter_local_notifications` 20.1.0 has `ongoing`, `usesChronometer`, `chronometerCountDown`, `when`, `timeoutAfter`, `AndroidNotificationAction(showsUserInterface, cancelNotification)`, `DarwinNotificationCategory`, and `onDidReceiveBackgroundNotificationResponse` | pub cache `flutter_local_notifications-20.1.0/lib/src/platform_specifics/android/notification_details.dart:131-148` |
| **On Android, background action callbacks always run in a separate isolate.** `ActionBroadcastReceiver` creates its own `FlutterEngine`, even when the app is alive. | `.../android/.../ActionBroadcastReceiver.java:startEngine` |
| sqflite: database access "should be done in the main isolate" | `sqflite-2.4.2/doc/usage_recommendations.md:14-21` |
| Android `minSdk = 21` (Flutter default). `chronometerCountDown` needs API 24; on API 21-23 it falls back to counting up. | `flutter/packages/flutter_tools/gradle/src/main/kotlin/FlutterExtension.kt:26` |

**One correction to `synthesis.md` §10:** Google Play restricts **`USE_EXACT_ALARM`** to alarm, timer and calendar apps. `SCHEDULE_EXACT_ALARM` is allowed, but on Android 14+ it is *denied by default* for new installs and the user can revoke it. Keep `SCHEDULE_EXACT_ALARM`; don't declare `USE_EXACT_ALARM`.

---

## 2. Rest resolution model

### 2.1 Terms
- **Working set k:** the k-th set that is not a warm-up (1-based). Per-set rest is indexed by k. Warm-ups don't count.
- **Exercise done:** after this set, the working sets completed are ≥ `target_sets`. Never true for freeform or added exercises (no target).
- **Workout done:** every exercise in the session that has a target is done, and the set just logged belongs to one of them.
- **Session plan:** a copy of the routine item's `RestPlan` with this workout's edits applied (§6.4).

### 2.2 Resolution order: what timer starts after logging a set

Checked in order; the first rule that matches wins.

| # | Condition | Seconds |
|---|---|---|
| 1 | The first side of a single-side set (the other side isn't logged yet) | none (unchanged) |
| 2 | Settings → Rest timer is **Off** | none |
| 3 | **Workout done** | none. The bar shows "All sets done · Finish" |
| 4 | `set_type == warmup` | session warm-up rest → routine `warmup_rest_seconds` → Settings **Warm-up rest** (60 s) |
| 5 | **Exercise done** (the last working set, or an extra set after the target) | session "before next" → routine `next_rest_seconds` → Settings **Rest before next exercise** (default "Same as sets", which falls through to rule 6 with k = n) |
| 6 | Between working sets, after set k | session per-set edit[k] → routine `set_rest_seconds[k-1]` → session exercise rest (if edited) → routine `rest_seconds` (the set-1 box) → **Settings default rest** (only for exercises with no routine item: freeform, added mid-workout, resumed extras) |
| 7 | Result is 0 | none (the exercise or set is set to "Off") |

`drop` sets: the caller passes the working-set index of the set the drop belongs to, so the rest that followed that set **restarts**. Drop sets don't add to the completed count; the set-types design owns that rule. `failure` sets are treated like `normal`.

Because the session plan is a copy with edits applied, rules 4-6 reduce to a lookup in that plan.

### 2.3 Worked example

Routine *Push*: Bench 4×8 with 2 warm-ups, default 2:00, set-3 override 3:00, `next_rest_seconds` 2:30. Then Curls 3×12 at 1:00 (last exercise). Settings: warm-up 1:00, before-next "Same as sets".

| Logged | Timer | Rule |
|---|---|---|
| Bench W1, W2 | 1:00 each | 4 (Settings warm-up) |
| Bench 1, 2 | 2:00 | 6 (default) |
| Bench 3 | 3:00 | 6 (override k = 3) |
| Bench 4 (target met) | 2:30, "Next: Curls · Set 1" | 5 (routine next) |
| Bench 5 (extra) | 2:30 | 5 |
| Curls 1, 2 | 1:00 | 6 |
| Curls 3 (everything met) | none, "All sets done · Finish" | 3 |
| *Variant:* Curls finished before Bench | Curls 3 → 1:00 | 5 → "Same as sets" → 6 |
| *Variant:* drop set right after Bench 3 | restarts 3:00 | drop → parent k = 3 |

### 2.4 `RestLimits` (new file `lib/models/rest_limits.dart`)

```dart
abstract final class RestLimits {
  static const off = 0, step = 15, min = 15, max = 900;   // max matches DB CHECK 0..900
  static const defaultRest = 90, defaultWarmup = 60;
  static const presets = [60, 90, 120, 180, 300];
  static const overtimeCap = Duration(minutes: 5);
  static int clamp(int s) => s <= 0 ? off : s.clamp(min, max);
}
```

Replace the hard-coded values in these places:
- `RoutineExercise.defaultRestSeconds` (:16)
- `SettingsController` (:18)
- `RestTimerController` (:15, 20-21, 65)
- `RestStepper` (`common.dart:479`)
- `ActiveSessionController._defaultRest` (:86)

`RestStepper` gets `allowOff` (going below 0:15 shows "Off") and `max: 900`.

---

## 3. Schema v4 and migration

### 3.1 SQL (`lib/db/database_helper.dart`)

```dart
static const schemaVersion = 4;

4: [
  'ALTER TABLE routine_exercises ADD COLUMN set_rest_seconds TEXT',
  'ALTER TABLE routine_exercises ADD COLUMN next_rest_seconds INTEGER '
      'CHECK (next_rest_seconds IS NULL OR next_rest_seconds BETWEEN 0 AND 900)',
  'ALTER TABLE routine_exercises ADD COLUMN warmup_rest_seconds INTEGER '
      'CHECK (warmup_rest_seconds IS NULL OR warmup_rest_seconds BETWEEN 0 AND 900)',
  // Coordinated with the set-types design (it owns the semantics and UI):
  'ALTER TABLE routine_exercises ADD COLUMN warmup_sets INTEGER NOT NULL DEFAULT 0 '
      'CHECK (warmup_sets BETWEEN 0 AND 10)',
  "ALTER TABLE set_entries ADD COLUMN set_type TEXT NOT NULL DEFAULT 'normal' "
      "CHECK (set_type IN ('normal', 'warmup', 'drop', 'failure'))",
],
```

Append the same five column definitions, in the same order, to the end of the `CREATE TABLE routine_exercises` and `CREATE TABLE set_entries` statements in `schema` (:120-131, :144-155). Fresh and migrated databases then have identical `PRAGMA table_info` output, which the new parity test checks (§13).

- **No UPDATE is needed.** Every new column is NULL or has a neutral default, so existing routines resolve exactly as they do today.
- The only behaviour change is rule 3 (no timer after the workout's last set), and it doesn't touch data.
- The `if (from < 3)` library reseed doesn't run for 3→4.
- `ADD COLUMN ... NOT NULL DEFAULT ... CHECK` already works on the target devices: v2 does exactly this (:65-70).

### 3.2 `set_rest_seconds` format
- A JSON array of `int|null`. Index `k-1` is the rest after working set k. Example: `[null,null,180]` means set 3 rests 3:00.
- **Normalized on write** (`RestPlan.encodeOverrides(targetSets)`):
  - index 0 is always null (set 1 is `rest_seconds`);
  - entries at index ≥ `targetSets-1` are dropped (the rest after the last set is the "→ Next" box);
  - values are clamped with `RestLimits.clamp`;
  - trailing nulls are trimmed;
  - an empty or all-null list is stored as SQL `NULL`.
- **Tolerant on read:** malformed JSON, non-int entries or out-of-range values become null. It never throws, because a crash here would block the Routines tab.
- No `json_valid` CHECK. JSON1 isn't guaranteed on older Android SQLite builds, so validation lives in Dart, the only writer.
- Why a column rather than a child table `routine_set_targets`:
  - `RoutineRepository.save` rewrites every item anyway;
  - the repository rule is one table per query with no JOIN;
  - the list maps one-to-one onto an embedded Firestore array later.

  If per-set reps/weight targets (pyramids) come later, a `set_plan` JSON or a child table can replace this in v5 with a mechanical migration.

### 3.3 Migration test fixture
**Before editing** `database_helper.dart`, copy today's `DatabaseHelper.schema` list into `test/db/fixtures/schema_v3.dart` as `const schemaV3 = [...]`. It is then frozen as "v3 exactly as shipped". Tests: §13.1.

---

## 4. Models

### 4.1 `lib/models/rest_plan.dart` (new, pure Dart, immutable)

```dart
@immutable
class RestPlan {
  const RestPlan({required this.defaultSeconds, this.overrides = const [],
                  this.nextSeconds, this.warmupSeconds});
  final int defaultSeconds;      // rest_seconds == the "set 1" box
  final List<int?> overrides;    // [k-1] = after working set k; [0] always null
  final int? nextSeconds;        // next_rest_seconds; null = Settings rule
  final int? warmupSeconds;      // warmup_rest_seconds; null = Settings warm-up

  int? overrideFor(int k) => (k >= 2 && k <= overrides.length) ? overrides[k - 1] : null;
  int afterWorkingSet(int k) => overrideFor(k) ?? defaultSeconds;
  int customCount(int targetSets);                // for "· 2 custom"
  RestPlan withSet(int k, int? seconds);          // k == 1 sets the default (non-null)
  RestPlan withNext(int? s); RestPlan withWarmup(int? s);
  String? encodeOverrides(int targetSets);        // normalization (see 3.2)
  static List<int?> decodeOverrides(String? raw); // tolerant
  // ==/hashCode use listEquals on normalized overrides
}
```

### 4.2 `RoutineExercise` (`lib/models/routine_exercise.dart`)
- Add the fields `List<int?> setRestOverrides`, `int? nextRestSeconds`, `int? warmupRestSeconds` and `int warmupSets` (default 0).
- Add `RestPlan get rest` and a `copyWith` (it has none today).
- `toMap` writes `set_rest_seconds: rest.encodeOverrides(targetSets)`, so the invariant holds whatever the caller passes.
- `fromMap` reads the new columns with `?? null` / `?? 0`, so it still works on any older row.

### 4.3 `SetEntry` (`lib/models/set_entry.dart`)
- `enum SetType { normal, warmup, drop, failure }` with `fromName` falling back to `normal`.
- `final SetType type` (default `normal`), included in `toMap`, `fromMap` and `copyWith`.
- `SessionRepository.updateSet` (:43-48) adds `set_type` only if the set-types design allows editing it.

### 4.4 `SessionExercise` (`lib/state/active_session_controller.dart:13-71`)

```dart
RestPlan rest;                        // session plan (copy + edits)
final RestPlan? routineRest;          // from the routine item; null for freeform/added
int get restSeconds => rest.defaultSeconds;    // kept: existing test & UI use it
SetType draftType = SetType.normal;   // reset after each log (like draftRpe)
int get completedWorkingSets;         // groups excluding warmup/drop  (coordinate)
bool get targetMet => target != null && completedWorkingSets >= target!.targetSets;
int workingIndexOf(int setNumber);    // drop → parent's index
bool _logging = false;                // double-tap guard (audit: active_session_screen.dart:717)
```

`_fromItem` (:95-101) sets `rest: item.rest, routineRest: item.rest`. Freeform, added and resumed extras (:126/:156/:179) use `RestPlan(defaultSeconds: settingsDefault)` with `routineRest: null`. If `target.warmupSets > 0`, `draftType` starts as `warmup` until that many warm-ups are logged.

---

## 5. Routine builder UI (`lib/screens/routine_builder_screen.dart`)

### 5.1 Layout (per exercise card, below Sets/Reps/Weight)

```
⏳ Rest 2:00 after each set · 1 custom                    ⌄     ← ExpansionTile title, 48 dp, collapsed
───────────────────────────────────────────────────────────────
   after 1   after 2   after 3   → Next
  [ 2:00 ]  [ 2:00 ]  [ 3:00•]  [ 2:30 ]                         ← RestPlanStrip (Wrap, one line ≤ 6 boxes)
   default   ghost     custom    custom / ghost
  [W 1:00]  (only when warm-up sets > 0)
  Set 1 sets the rest for every set. Tap another set to change only that one.
```

- **Widget:** `ExpansionTile` with `tilePadding: EdgeInsets.zero`, `shape`/`collapsedShape: const Border()`, `maintainState: true` and `initiallyExpanded: draft.hasCustomRest`. ExpansionTile is listed as unused in lectures.json (Lecture 2 catalog).
- **Number of boxes:** `max(1, n-1)` between-set boxes plus one `→ Next` box, where n = Sets. Box *k* means "rest after set k".
  - For n = 1 the only between-set box is the default (used for extra sets).
  - The strip is wrapped in `ValueListenableBuilder<TextEditingValue>(valueListenable: draft.sets, …)`, so it follows the Sets field as the user types (Lecture 5's `ValueListenableBuilder`). If the text is empty or invalid, the last valid n is kept.
- **New widgets (`lib/widgets/rest_plan_strip.dart`):**
  - `RestBox`: 64×48 dp hit area, with a label on top ("after 2", "→ Next", "W").
  - Styles:
    - **default** (box 1): solid border, `textPrimary`;
    - **ghost** (inheriting): dashed `glassBorder`, value in `textSecondary`, at least 4.5:1 contrast (per the uxLog contrast finding);
    - **custom**: accent border, value in `textPrimary`, 6 dp accent dot;
    - **disabled** (session only, already done): 50% opacity.
  - Semantics: `button: true`, label "Rest after set 3, 3 minutes, custom".
- **Tapping a box** opens `showRestPicker(context, title, value, inherited, allowOff: true, resetLabel)`, a bottom sheet (`showGlassSheet`) with:
  - `RestStepper(allowOff)`;
  - preset `GlassChip`s Off / 1:00 / 1:30 / 2:00 / 3:00 / 5:00;
  - for k ≥ 2 a reset button "Same as set 1 (2:00)"; for `→ Next` the reset is "Use app setting (Same as sets)".

  It returns `({bool reset, int? seconds})`.
- **Behaviour:**
  - Editing box 1 changes `draft.restSeconds`; every ghost box (and a ghost `→ Next` that falls back to it) updates immediately.
  - Editing box k ≥ 2 writes only `draft.setRests[k-1]`.
  - An override equal to the default stays custom: the user chose it explicitly, and JSON keeps that distinction.
- **Collapsed title text:**
  - "Rest 2:00 after each set";
  - "Rest 2:00 · 2 custom";
  - "Rest off" when the default is 0.

### 5.2 Routine-level rest (replaces the segmented toggle at :272-317)
- Remove `_restForAll` and the inference (:101-104) and the overwrite (:282-287). This fixes the audit's toggle data-loss bug.
- Under the exercise list (moved there per the uxOther routine-builder finding), add one panel: "Rest for new exercises **1:30** [stepper]" with an **Apply to all** text button.
  - Apply to all sets every draft's default and asks to confirm: "Apply 1:30 to 5 exercises? Custom per-set times are kept."
  - It never clears overrides.
- The panel's starting value:
  - new routine: `settings.defaultRestSeconds`;
  - edit: the most common `rest_seconds` among the items (on a tie, the Settings default if it is among them, otherwise the first item's value).

  It is not saved; it only feeds new exercises and Apply to all.

### 5.3 `_Draft` state (:31-55)

```dart
int restSeconds;            // box 1
List<int?> setRests;        // full-length working list; kept when Sets shrinks, so 4→3→4 restores it
int? nextRestSeconds;       // → Next
int? warmupRestSeconds;     // W
int warmupSets;             // owned by set-types UI; 0 if not built yet
bool get hasCustomRest;
RoutineExercise toItem({required String id, required String routineId, required int order,
                        required int sets, required int reps, required double weightKg});
```

- New drafts (:132-138) get `restSeconds: _routineDefault`.
- `_save` (:167-179) uses `toItem`; normalization happens in `toMap`.
- **Fix while here:** move the `int.parse` / `parseDouble(...)!` calls (:173-175) inside the `try`. Validate drafts by reading their controllers directly, not through the Form, because cards scrolled off screen aren't built (arch audit, :153).

### 5.4 Edge cases
- Sets is reduced below an override's index: the override is hidden and dropped on save, but kept in the draft until then.
- Sets = 1: strip is `[after 1 (default)] [→ Next]`.
- The default is set to Off: ghost boxes show "Off"; custom boxes still run.
- More than 6 boxes: the Wrap breaks onto a second line. 10+ sets is rare and still usable.

---

## 6. Active session behaviour

### 6.1 Logging flow (replaces `_log`, `active_session_screen.dart:465-478`)

```dart
Future<void> _log(BuildContext context) async {
  final c = context.read<ActiveSessionController>();
  final rest = context.read<RestTimerController>();
  final s = context.read<SettingsController>().restSettings;
  final tappedAt = clock.now();
  HapticFeedback.lightImpact();
  final out = await c.logNext(item, unilateral: ex.isUnilateral, weakerSide: ex.weakerSide);
  if (out.error != null) { if (context.mounted) showSnack(context, out.error!); return; }
  if (out.entry == null) return;                       // busy guard swallowed a double tap
  final d = c.restAfter(item, out.entry!, s);
  if (d.startsTimer) {
    rest.start(d.seconds, label: c.nextUpLabel(unit), startedAt: tappedAt, decision: d);
  } else {
    rest.skip();                                       // clear any rest still running/overtime
  }
}
```

- The timer starts **after** the optimistic `logSet` resolves (a few ms) but is timed from `tappedAt`. A failed write therefore never schedules and then cancels an alert, which removes one source of the race.
- `logNext` works out the slot inside the controller and sets `_logging`, which fixes the double-tap duplicate (`:717`).

### 6.2 New controller API (`ActiveSessionController`)

```dart
SessionExercise? get focus;   // last-logged exercise if not done (or freeform); else first
                              // exercise in order whose target isn't met; else null
bool get workoutComplete;
Future<LogOutcome> logNext(SessionExercise e, {required bool unilateral, Side? weakerSide});
RestDecision restAfter(SessionExercise e, SetEntry logged, RestSettings s);
RestDecision previewRest(SessionExercise e, RestSettings s, {required bool unilateral});
RestLabel nextUpLabel(WeightUnit unit);   // "Next: Squat · Set 1 · 5 × 100 kg"
void setRest(SessionExercise e, int seconds);           // exists; = box 1
void setSetRest(SessionExercise e, int k, int? seconds); // null = reset
void setNextRest(SessionExercise e, int? seconds);
void setWarmupRest(SessionExercise e, int? seconds);
void keepAdjusted(SessionExercise e, RestDecision d, int seconds); // writes to d.source's field
List<RestChange> get restChanges;  // e.rest != e.routineRest, routine exercises only
Future<int> applyPendingCompletes(List<PendingRestAction> a);     // §11.1 replay
```

`lib/services/rest_resolver.dart`:

```dart
enum RestSource { firstSide, timersOff, workoutComplete, warmup, beforeNext, setOverride, exerciseDefault, off }
class RestDecision { final int seconds; final RestSource source; final int? setIndex;
                     bool get startsTimer => seconds > 0; }
class RestSettings { final bool timersEnabled; final int defaultSeconds, warmupSeconds;
                     final int? beforeNextSeconds; }   // null = "Same as sets"

RestDecision resolveRest({required RestPlan plan, required SetType type, required int workingIndex,
    required bool exerciseDone, required bool workoutDone, required bool firstSideOnly,
    required RestSettings settings}) {
  if (firstSideOnly) return const RestDecision(0, RestSource.firstSide);
  if (!settings.timersEnabled) return const RestDecision(0, RestSource.timersOff);
  if (workoutDone) return const RestDecision(0, RestSource.workoutComplete);
  late RestDecision d;
  final next = plan.nextSeconds ?? settings.beforeNextSeconds;
  if (type == SetType.warmup) {
    d = RestDecision(plan.warmupSeconds ?? settings.warmupSeconds, RestSource.warmup);
  } else if (exerciseDone && next != null) {
    d = RestDecision(next, RestSource.beforeNext);
  } else {
    final o = plan.overrideFor(workingIndex);
    d = o != null ? RestDecision(o, RestSource.setOverride, setIndex: workingIndex)
                  : RestDecision(plan.defaultSeconds, RestSource.exerciseDefault);
  }
  return d.seconds <= 0 ? const RestDecision(0, RestSource.off) : d;
}
```

### 6.3 Rest bar (replaces `_RestTimerPanel`, :281-346; new `lib/widgets/rest_timer_bar.dart`)

The bar docks in `GlassScaffold.bottom` (the parameter already exists, `glass.dart:121`) at a **fixed 64 dp in every state**. Remove `AnimatedSize` (:290) so the list never jumps. All buttons are at least 48×48 dp. If the logging-flow redesign docks the Log button, this bar sits directly above it.

| State | Content |
|---|---|
| idle | "Next rest **3:00** · after Bench set 3" from `previewRest(focus)`, plus a [Start] button that manually starts `focus.rest.defaultSeconds`. No ±15 while idle; the unsaved `defaultSeconds` is removed (fixes :327, :340, 58-62). |
| running | 44 dp ring, `numeral(32)` countdown, "Next: Bench · Set 3 · 8 × 60 kg", [−15] [+15] [Skip]. After any adjustment, a text button "Keep 1:45" calls `keepAdjusted`. |
| overtime | Green "Go · Bench set 3 · +0:12" counting up, [+15] (a fresh 15 s rest), [Done]. Clears when the next set is logged or after 5 min. |
| workout done | "All sets done" plus a tonal [Finish] button |
| timers off | "Rest timer off" plus [Start 1:30] (manual) |

At zero in the foreground: three `HapticFeedback.heavyImpact()` pulses 180 ms apart (through an injectable `RestHaptics`), and `SemanticsService.announce('Rest over. Next: Bench set 3', TextDirection.ltr)`.

The card's `_RestChip` (:628-634, :940-975) shows `previewRest(item)`: "Rest 3:00 · set 3", "Rest 2:30 · then next", or "Rest off". The chip and the bar now come from the same resolver, which fixes the 1:30 vs 2:00 mismatch (uxLog finding).

### 6.4 Editing rest mid-workout

The rest sheet replaces `_editRest` (:480-525). Title: "Rest for Bench Press". Contents:
- **Every set** stepper (box 1) and the presets (`RestLimits.presets`);
- the same `RestPlanStrip`, with sets already done disabled and the next set highlighted;
- the "→ Next" and "W" boxes;
- a footnote: "Applies to this workout. You can save it to *Push* when you finish."

Precedence follows the builder: an edited default leaves per-set edits in place.

Running-timer ±15 changes only the current rest. "Keep 1:45" writes to the field that produced the current rest (`d.source`):
- `setOverride` → `setSetRest(k)`;
- `exerciseDefault` → `setRest`;
- `beforeNext` → `setNextRest`;
- `warmup` → `setWarmupRest`.

It then shows the snack "Bench rest after set 3 is 1:45 for this workout."

**Known limitation:** session rest edits live in memory only. A workout resumed after the process is killed reloads the routine values. The set data itself is safe, because each set is written as it is logged.

### 6.5 Saving back to the routine

- `_finish` (:74-96) replaces `confirmDialog` with `_confirmFinish()`, an AlertDialog with a `StatefulBuilder`. It shows the existing summary plus, **only if `restChanges` is not empty**:
  - `SwitchListTile.adaptive("Save rest changes to Push", subtitle: "Bench 2:00→2:15 · Squat set 3: 3:00")`, **on by default**.
  - The reasoning: forgetting custom durations is a cited Boostcamp and Fitbod complaint, and the switch keeps it from being silent.
- On confirm, after `finish()`: `RoutineStore.applyRestChanges(routineId, changes)` → `RoutineRepository.updateRestPlans(changes)` in one transaction:

  ```sql
  UPDATE routine_exercises SET rest_seconds=?, set_rest_seconds=?, next_rest_seconds=?, warmup_rest_seconds=?
  WHERE id=? AND routine_id=?
  ```

  If 0 rows are updated (the routine was edited or deleted), skip and show the snack "Routine changed; rest times not saved." Then `load()`.
- The "Finish & save" path in the leave sheet (:148) uses the same dialog.
- Exercises added mid-workout are never written back.
- **Coordination:** this is the first piece of the planned end-of-workout choice of "update routine / save as new / keep" (synthesis §2.9). `RestChange` should become part of that diff object.

---

## 7. Settings (`lib/state/settings_controller.dart`, `lib/screens/settings_screen.dart:174-213`)

New SharedPreferences keys, following the existing getter / setter / `notifyListeners` pattern:

| Key | Type / default | Meaning |
|---|---|---|
| `settings.restTimersEnabled` | bool / true | **Global timers-off switch** |
| `settings.defaultRestSeconds` | int / 90 (exists) | Copy fix: "For new exercises and freeform workouts". The current text "Used unless a routine sets its own" is wrong (uxOther settings-copy finding). |
| `settings.warmupRestSeconds` | int / 60 | Warm-up fallback |
| `settings.restBeforeNextSeconds` | int; **key absent = Same as sets**, 0 = Off | Transition fallback |
| `settings.restAlerts` | bool / true (exists) | Now read live (§8) |
| `settings.restLockScreen` | bool / true | Ongoing notification / Live Activity |

`RestSettings get restSettings` builds the resolver input.

UI: a new **Rest timer** section above Appearance, ordered as uxOther suggests:
1. `SwitchListTile.adaptive` "Rest timer", subtitle "Starts after each set you log". Rows 2-7 are greyed out when it's off.
2. Default rest `RestStepper`.
3. Warm-up rest `RestStepper(allowOff)`.
4. "Before next exercise": a Material 3 `SegmentedButton<_NextMode>` {Same as sets, Off, Custom} (unused per lectures.json), plus a stepper when Custom.
5. "Alert when rest ends" switch. Turning it on calls `requestNotificationPermission()`. A status line under it: "Notifications are blocked for Workout Tracker. Turn them on in system Settings."
6. **Android 12+ only** (`Platform.isAndroid`, Lecture 4): "Exact timing". Status is "On", or "Off: alerts can be late" with an [Allow] button that calls `requestExactAlarmsPermission()`. **This is the only place that opens the system Alarms page.**
7. "Lock-screen controls" switch.

`_SettingsScreenState with WidgetsBindingObserver` re-checks permission status on `resumed`, after the user comes back from system settings. This is a second visible Lecture 4 use.

**Coordination with experience levels:** the level design picks `defaultRestSeconds` / `warmupRestSeconds` at onboarding (suggested: beginner 90/60, intermediate 120/60, advanced 180/90). Nothing else changes.

---

## 8. Timer engine (`lib/state/rest_timer_controller.dart`, rewrite)

```dart
enum RestPhase { idle, running, overtime }

class RestTimerController extends ChangeNotifier {
  RestTimerController({required RestAlerts alerts, required bool Function() alertsEnabled,
      required bool Function() lockScreenEnabled, required RestLabel? Function() nextUp,
      required String sessionId, RestSnapshotStore? store, RestHaptics haptics = const SystemRestHaptics()});
  RestPhase get phase; DateTime? get endsAt; int get totalSeconds;
  int get remainingSeconds; int get overtimeSeconds; double get progress; RestLabel? get label;
  RestDecision? get decision; bool get adjusted;
  void start(int seconds, {required RestLabel label, DateTime? startedAt, RestDecision? decision});
  void adjust(int delta);   // running only; newRemaining <= 0 → skip()
  void skip();              // running/overtime → idle, clears alerts
  void onLifecycle(AppLifecycleState s);
  void resync();            // settings or labels changed
  void restore(RestSnapshot s);
}
```

Rules:
- Time comes from `clock.now()` (`package:clock`), so `fake_async` controls it in tests.
- `endsAt = (startedAt ?? now) + seconds` is the only source of truth.
- `start(seconds <= 0)` is a no-op. This prevents the plugin's "date must be in the future" ArgumentError.
- The ticker runs every 200 ms but `notifyListeners()` fires **only when the displayed second or the phase changes**. That is 1 Hz instead of 4 Hz (uxLog glass-cost finding).
- Remaining time reaches 0:
  - in the foreground → `overtime`, `haptics.restOver()`, announce;
  - hidden → `overtime` silently (the OS alert already played).
- Overtime ends at `RestLimits.overtimeCap`, then the phase goes back to `idle`.
- **One private `_sync()`** runs after every change. It computes the desired external state and pushes it:
  - `alerts.setEnd(running && alertsEnabled() ? RestEndAlert(endsAt, label, payload, inApp: _appVisible) : null)`;
  - `alerts.setOngoing(!_appVisible && lockScreenEnabled() ? RestOngoing.from(this, nextUp()) : null)`;
  - `store?.save(snapshotOrNull)`.

  `alertsEnabled` is read on every `_sync()`, and the screen calls `resync()` from a `SettingsController` listener. That fixes the "alerts toggle read once" bug (:45).
- Snapshot in SharedPreferences `rest.active`:

  ```json
  {"v":1,"session":"…","phase":"running","endsAt":1730…,"total":120,"title":"…","next":"…"}
  ```

  `restore` ignores another session's snapshot. A snapshot past `endsAt + overtimeCap` is cleared and the timer starts idle.
- `dispose()`: `setEnd(null)`, `setOngoing(null)`, `store.clear()` (only when the session was finished or discarded, not when the app is killed).
- `pause()` / `resumeRest()` are reserved for the planned workout Pause, so pausing a workout also pauses rest. Strong users complain that it doesn't.

---

## 9. Alerts service and permissions (`lib/services/rest_alert_service.dart`, rewrite)

### 9.1 Interface (in `rest_timer_controller.dart`, replacing :9-12)

```dart
abstract class RestAlerts {
  void setEnd(RestEndAlert? alert);      // desired state; null = none scheduled
  void setOngoing(RestOngoing? ongoing); // null = hidden
  Stream<RestAction> get actions;        // complete / plus15 / skip from notifications
}
```

### 9.2 Applying the latest desired state (fixes the schedule/skip race at :60-91)
- Plugin calls go through a thin `NotificationsGateway` interface (`PluginNotificationsGateway` wraps `FlutterLocalNotificationsPlugin`), so the service can be faked.
- `setEnd` / `setOngoing` store the desired value and call `_kick()`. That method processes one change at a time and loops while `_dirty`:
  - `cancel(1114)`;
  - if the desired value is not null and `endsAt > now + 1 s`, call `zonedSchedule(id: 1114, scheduledDate: TZDateTime.from(endsAt.toUtc(), tz.UTC), …)`.

  A skip that arrives during an in-flight schedule marks the state dirty, and the next loop cancels it. The final OS state always matches the last request.
- Every gateway call is wrapped in try/catch with `debugPrint`. A `PlatformException` from `exactAllowWhileIdle` (exact permission revoked) retries once with `inexactAllowWhileIdle` and sets `_exact = false`. No uncaught async errors.

### 9.3 Channels and ids

| Id / channel | Use |
|---|---|
| 1114 / `rest_timer` (exists, `Importance.high`, alarm category) | End alert while hidden: heads-up and lock screen |
| 1114 / `rest_timer_inapp` (new, `Importance.defaultImportance`) | End alert while visible: sound and vibration, no heads-up over the app. iOS keeps `presentAlert:false, presentSound:true` (:80-84). |
| 1115 / `rest_countdown` (new, `Importance.low`, silent, no badge) | Ongoing countdown (§11.1) |

`onLifecycle` triggers `_sync()`, which re-schedules 1114 on the channel for the current visibility. It is cheap and idempotent.

### 9.4 Permissions (fixes the mid-workout prompts at :42-57 and :62)
- `schedule` and `start` **never** request anything. `_ensurePermission` is deleted.
- `Future<RestPermissionStatus> refreshPermissions()`:
  - Android `areNotificationsEnabled()` and `canScheduleExactNotifications()`;
  - iOS `checkPermissions()`.

  It is called at `init`, on every `resumed`, and when Settings opens. It updates the cached `_exact` (today `_exact` is computed once and never refreshed).
- `requestNotificationPermission()` is called from:
  - the Settings alerts switch;
  - **`RestPermissionCard`**, an inline dismissible card at the top of the exercise list on the first workout, shown before any set is logged, when alerts are on and `rest.permissionAsked` isn't set: "🔔 Hear when rest is over, even with your phone locked. [Allow] [Not now]". Both buttons set `rest.permissionAsked`.
- `requestExactAlarms()` is only called from the Settings row (§7). Without exact permission, Android uses `inexactAllowWhileIdle`. On Android 12+, inexact alarms are only guaranteed within an hour and Doze can defer them further. The lock-screen chronometer stays exact on screen, so the Settings row states this honestly.
- iOS: add the **Time Sensitive Notifications** capability (this creates `Runner.entitlements`); otherwise `timeSensitive` is ignored. Whether a free personal team can sign it needs checking.

---

## 10. App lifecycle (Lecture 4: `WidgetsBindingObserver`)

```dart
class _ActiveSessionScreenState extends State<ActiveSessionScreen> with WidgetsBindingObserver {
  @override void initState() { super.initState();
    WidgetsBinding.instance.addObserver(this);
    _settings.addListener(_rest.resync);
    _actionsSub = context.read<RestAlertService>().actions.listen(_onRestAction);
    final snap = _store.load(); if (snap?.sessionId == _c.session.id) _rest.restore(snap!);
  }
  @override void didChangeAppLifecycleState(AppLifecycleState s) {
    _rest.onLifecycle(s);
    if (s == AppLifecycleState.resumed) {
      context.read<RestAlertService>().refreshPermissions();
      _replayPendingCompletes();                         // §11.1 fallback queue
    }
  }
  @override void dispose() { WidgetsBinding.instance.removeObserver(this); _actionsSub.cancel();
    _settings.removeListener(_rest.resync); _rest.dispose(); _c.dispose(); super.dispose(); }
}
```

`RestTimerController.onLifecycle`:
- `hidden` / `paused`: `_appVisible = false`, then `_sync()`. The alert moves to the heads-up channel; the ongoing notification or Live Activity is posted; the snapshot is saved.
  - Both states are handled the same way and idempotently, because the binding delivers the intermediate transitions (resumed → inactive → hidden → paused) to observers.
- `resumed`: `_appVisible = true`, then catch up. If `endsAt` passed while away, go to `overtime` **without** the haptic burst. Then `_sync()`: hide the ongoing notification and move the alert to the in-app channel.
- `inactive`: ignored (iOS app switcher, incoming call, notification shade). This avoids flicker.
- `detached`: ignored (not delivered reliably).

The lecture's version was "schedule on paused, cancel on resumed". This design differs on purpose: the alert stays scheduled throughout and lifecycle only changes **how it is presented**. A missed or late `paused` callback, or iOS suspending the app within seconds, can therefore never lose an alert. The concept is still visible in the code. `AppLifecycleListener` (Flutter 3.13+) would also work, but the observer is what the lecture teaches.

---

## 11. Lock screen and live countdown

### 11.1 Android ongoing notification (Phase 3)

```dart
AndroidNotificationDetails('rest_countdown', 'Rest countdown',
  importance: Importance.low, priority: Priority.low, ongoing: true, autoCancel: false,
  onlyAlertOnce: true, silent: true, visibility: NotificationVisibility.public,
  category: AndroidNotificationCategory.stopwatch,
  showWhen: true, when: endsAt.millisecondsSinceEpoch,
  usesChronometer: true, chronometerCountDown: true,          // drawn by SystemUI; keeps going if the process dies
  timeoutAfter: remainingMs + 5 * 60 * 1000,                  // a stale notification clears itself
  actions: [
    AndroidNotificationAction('complete', 'Complete set', cancelNotification: false),
    AndroidNotificationAction('plus15', '+15s', cancelNotification: false),
    AndroidNotificationAction('skip', 'Skip'),
  ]);
// title "Resting · Bench Press", body "Next: Set 3 · 8 × 60 kg"
// payload {"s":sessionId,"e":exerciseId,"n":setNumber,"side":…,"reps":8,"kg":60,"g":generation}
```

- **Not resting** (idle or overtime) while hidden: title "Bench Press · Set 3 of 4", body "8 × 60 kg"; chronometer counts up from the session start; one action, [Complete set].
- **Workout done:** "All sets done · Open to finish", no actions.
- After zero, the Android chronometer shows negative time, which is effectively free overtime display. This needs checking on a device. The 1114 alert fires separately.
- Manifest: add `<receiver android:exported="false" android:name="com.dexterous.flutterlocalnotifications.ActionBroadcastReceiver" />` (plugin README:380).
- **Isolate bridge** (`lib/services/rest_action_bridge.dart`):

  ```dart
  const kRestActionPort = 'wt.rest.actions';
  @pragma('vm:entry-point')
  void restNotificationBackgroundHandler(NotificationResponse r) async {
    final port = IsolateNameServer.lookupPortByName(kRestActionPort);
    final msg = {'a': r.actionId, 'p': r.payload};
    if (port != null) { port.send(msg); return; }            // UI isolate alive: normal case
    if (r.actionId == 'complete') {                          // UI isolate dead: queue for replay
      WidgetsFlutterBinding.ensureInitialized(); DartPluginRegistrant.ensureInitialized();
      await PendingRestActions(await SharedPreferences.getInstance()).append(msg);
    }
  }
  ```

  - `RestAlertService.init()` registers a `ReceivePort` under `kRestActionPort` (remove any existing mapping first) and passes `onDidReceiveNotificationResponse` and `onDidReceiveBackgroundNotificationResponse: restNotificationBackgroundHandler` to `initialize`. Both feed `actions`.
  - **No SQLite writes in the background isolate** (sqflite guidance; locked-device open failures).
- **In the main isolate, `_onRestAction`:**
  - ignore actions for other sessions;
  - `plus15` → `adjust(15)`; `skip` → `skip()`;
  - `complete` → **check for a duplicate**: if `(e, n, side)` in the payload ≠ `focus` and its next slot, ignore it (the set was already logged in the app). Otherwise run `logNext(focus)` with the *current* draft values, then the §6.1 rest logic.
- **Replay:** on `resumed`, and in `resumeWorkout` (`workout_launcher.dart:57-76`):
  1. `prefs.reload()`;
  2. `applyPendingCompletes` inserts each payload whose session matches and whose `(exercise, setNumber, side)` slot is still free;
  3. clear the queue;
  4. snack "Logged 1 set from the lock screen."
- **Cold start** (`main.dart:38-39`): after `restAlerts.init()`:
  - always `setOngoing(null)`;
  - if the `rest.active` session is no longer unfinished (pruned at :48, finished or discarded), also `setEnd(null)` and clear the snapshot and the queue.

### 11.2 iOS notification actions (Phase 4a, about 0.5 day)
- `DarwinInitializationSettings(notificationCategories: [DarwinNotificationCategory('rest_end', actions: [DarwinNotificationAction.plain('complete', 'Complete set')])])`. The end alert sets `categoryIdentifier: 'rest_end'`.
- `+15s` is left out: the alert only fires at zero.
- `AppDelegate.swift`: add `FlutterLocalNotificationsPlugin.setPluginRegistrantCallback { registry in GeneratedPluginRegistrant.register(with: registry) }` so the plugin's headless engine can use shared_preferences. Same bridge and replay as Android.
- iOS notifications can't show a live countdown; that needs §11.3.

### 11.3 iOS Live Activity (Phase 4b)

| Item | Detail |
|---|---|
| Package | `live_activities: 2.4.2`, **pinned**. pub.dev lists 2.4.3+ with min Dart 3.10 and 2.5+ with 3.12; the project is on Dart 3.8.1. Confirm with `flutter pub get`. Call it only behind `Platform.isIOS` (Android stays on §11.1). |
| Native work | Xcode Widget Extension `RestTimerLive` (deployment 16.1; Runner stays 15.0), SwiftUI `ActivityConfiguration(for: LiveActivitiesAppAttributes.self)`. Lock screen: exercise, "Next: Set 3 · 8 × 60 kg", and `Text(timerInterval: now...endsAt, countsDown: true)`, which counts down with no app updates. Dynamic Island compact: the timer. `staleDate = endsAt`, so the view shows "Rest over" when `context.isStale`. `widgetURL(workouttracker://session)` opens the app. |
| Capabilities | App Group `group.com.csen1114.workout_tracker` on Runner and the extension, `NSSupportsLiveActivities = YES` in both Info.plists, and a URL scheme in Runner. The package README lists Push Notifications for Runner, which is only needed for push updates (not used). App Groups / Push may need a paid Apple developer account (to check). |
| Dart | `LiveActivityService` (`lib/services/live_activity_service.dart`) implements the iOS half of `setOngoing`: create, update on ±15 / label changes, and `endActivity` on skip / finish / dispose; `endAllActivities()` on cold start. |
| Limits | The app is suspended in the background, so the activity can't change itself at zero (hence `staleDate`). Buttons need iOS 17 `Button(intent:)` with a `LiveActivityIntent` that writes to App Group UserDefaults plus Swift→Dart bridging; the package doesn't provide this (it supports URL links only). |
| Effort | Display-only: about 2 days, including Xcode setup and device testing. Interactive buttons: +2-3 days of native Swift, high risk. **Defer.** |

---

## 12. Bug fixes

| # | Bug | File:line | Fix | Test (§13) |
|---|---|---|---|---|
| B1 | −15 to 0 stops the timer without cancelling the alert | `rest_timer_controller.dart:66` | `if (newRemaining <= 0) return skip();` (skip runs `_sync` → `setEnd(null)`) | T-timer-2 |
| B2 | Schedule/skip race; fire time drifts by the dialog time; uncaught async errors | `rest_alert_service.dart:60-66`; `rest_timer_controller.dart:44, 68`; `active_session_screen.dart:472-475` | Absolute `endsAt`; desired-state application loop (§9.2); try/catch with inexact fallback; start the rest only after `logSet` succeeds (§6.1) | T-svc-1..3, T-timer-1 |
| B3 | Idle panel shows the Settings default; idle ±15 changes an unsaved value; Start ignores the exercise | `active_session_screen.dart:327, 334-340`; `rest_timer_controller.dart:56-62` | Idle shows `previewRest(focus)`; idle ±15 and `defaultSeconds` removed; Start uses the focus's rest | T-ses-6, W-bar-1 |
| B4 | Rest starts after the final set | `active_session_screen.dart:472` | Resolver rules 3 and 5 (workout done → none; exercise done → before-next) | T-res-5/6, W-bar-3 |
| B5 | Exact-alarm Settings page and notification prompt open mid-workout | `rest_alert_service.dart:42-57, 62` | No permission calls from the timer path; pre-workout `RestPermissionCard`; exact only from Settings; `_exact` refreshed on resume | T-svc-4, W-set-3 |
| B6 | Alerts toggle read once | `active_session_screen.dart:45` | `alertsEnabled` callback read on every `_sync()` plus a `SettingsController` listener → `resync()` | T-timer-6 |
| B7 | Two different rest values on screen | `:327` vs `:631` | Chip and bar both use the resolver | W-bar-1 |
| B8 | Rest range defined in 3 places that disagree | `common.dart:479`, `rest_timer_controller.dart:20-21`, DB 0..900 | `RestLimits` | T-plan-4 |
| B9 | Builder toggle overwrites per-exercise rests; mode is guessed | `routine_builder_screen.dart:101-104, 282-287` | Toggle removed (§5.2) | W-bld-5 |
| B10 | One haptic, no rest-over state; 4 Hz rebuilds; layout shift; 36 dp buttons | `rest_timer_controller.dart:47, 75`; `active_session_screen.dart:290, 363` | Overtime phase, 3 pulses, announce, 1 Hz notify, fixed 64 dp bar, 48 dp targets | T-timer-4/5, W-bar-4 |
| B11 | Double tap logs a duplicate set and starts two timers | `active_session_screen.dart:717` | `logNext` computes the slot inside the controller, with a `_logging` guard | T-ses-8 |
| B12 | Misleading "Default rest" copy | `settings_screen.dart:187-189` | New copy (§7) | — |

---

## 13. Tests to add

`pubspec.yaml`: add `clock: ^1.1.2` to dependencies and `fake_async: ^1.3.3` to dev_dependencies (both are already in the pub cache as transitive dependencies).

### 13.1 `test/db/migration_test.dart` (extend)
- **M1** "v3 database upgrades to v4 and keeps its data".
  - Build from `schemaV3` at version 3 with an exercise, a routine, an item with `rest_seconds 150`, a finished session and a set.
  - Open with `DatabaseHelper.open` and expect version 4.
  - Item: `restSeconds 150`, `setRestOverrides` empty, `nextRestSeconds` null, `warmupRestSeconds` null, `warmupSets 0`.
  - Set: `type == SetType.normal`.
- **M2** "v4 CHECKs reject bad rest and set_type values":
  - `set_type 'bogus'` → `DatabaseException`;
  - `next_rest_seconds 901` → exception;
  - `warmup_sets 11` → exception.
- **M3** "malformed set_rest_seconds never throws": raw UPDATE to `'[1,'`, then `'abc'`, then `'["x",2000]'` → `getItems` returns empty or null overrides.
- **M4** "fresh and migrated schemas match column-for-column": `PRAGMA table_info` for `routine_exercises` and `set_entries`, comparing name, type, notnull and default in order, for v1→4, v3→4 and a fresh database.
- Extend the existing v1 test: `item.rest.overrides` is empty and `nextRestSeconds` is null.

### 13.2 `test/db/database_test.dart` (extend)
- **R1** A per-set rest plan survives a save and reload (`[null,null,180]`, next 150, warm-up 45).
- **R2** `toMap` normalizes: index 0 is dropped, entries at or past `targetSets-1` are trimmed, all-null is stored as NULL.
- **R3** `updateRestPlans` updates only matching ids and skips a missing id without throwing.

### 13.3 `test/models/rest_plan_test.dart` (new)
- T-plan-1 encode/decode round trip;
- T-plan-2 tolerant decode;
- T-plan-3 `withSet(1, …)` changes the default and keeps overrides;
- T-plan-4 `RestLimits.clamp` (−5 → 0, 7 → 15, 901 → 900);
- T-plan-5 equality and `customCount`.

### 13.4 `test/services/rest_resolver_test.dart` (new, table-driven)
- T-res-1 default only.
- T-res-2 override for set k.
- T-res-3 editing set 1 propagates to the others but not to custom sets.
- T-res-4 timers off → `timersOff`.
- T-res-5 workout done → none.
- T-res-6 exercise done: routine next, then Settings next, then Settings unset falls back to sets.
- T-res-7 warm-up: routine value, then Settings value.
- T-res-8 drop set restarts the rest of the set it belongs to.
- T-res-9 0 → `off`.
- T-res-10 first side → none.
- T-res-11 an extra set past the target is a transition.

### 13.5 `test/state/rest_timer_controller_test.dart` (new; `fakeAsync`, `FakeRestAlerts` records the last `setEnd`/`setOngoing`, `FakeHaptics`, in-memory snapshot store)
- T-timer-1 `start` sets `endsAt = startedAt + s` with a single `setEnd`.
- T-timer-2 −15 to zero → idle and `setEnd(null)`.
- T-timer-3 `start(0)` → idle with no alert.
- T-timer-4 reaching zero while visible → overtime, `restOver()` once, overtime counts up, idle after 5 min.
- T-timer-5 at most 11 notifications over 10 s.
- T-timer-6 `alertsEnabled` flips false then true, with `resync()` → `setEnd(null)` then `setEnd(endsAt)`.
- T-timer-7 lifecycle:
  - paused → `inApp:false` and ongoing shown;
  - resumed → ongoing null and `inApp:true`;
  - resumed after `endsAt` → overtime with no haptic;
  - hidden then paused is idempotent.
- T-timer-8 snapshot: saved on start/adjust/skip; restored with a future `endsAt` → correct remaining; a stale snapshot is cleared; another session's snapshot is ignored.
- T-timer-9 `dispose` clears both.

### 13.6 `test/services/rest_alert_service_test.dart` (new; `FakeNotificationsGateway` with `Completer`-delayed `zonedSchedule`)
- T-svc-1 an end time in the past or within 1 s → no `zonedSchedule`.
- T-svc-2 cancel during an in-flight schedule → the last operation is `cancel` and nothing is scheduled.
- T-svc-3 a `PlatformException` from an exact schedule → one inexact retry and no uncaught error (`runZonedGuarded`).
- T-svc-4 `setEnd` never calls any request-permission method.
- T-svc-5 `refreshPermissions` updates the schedule mode.
- T-svc-6 the visible/hidden switch changes the channel id (`rest_timer_inapp` ↔ `rest_timer`).
- T-svc-7 a port message → `actions` emits a parsed `RestAction`.

### 13.7 `test/services/active_session_test.dart` (extend)
- T-ses-1 a routine plan applies per set.
- T-ses-2 the last set of an exercise → `beforeNext`.
- T-ses-3 the last set of the workout → `workoutComplete`.
- T-ses-4 freeform and added exercises use the Settings default.
- T-ses-5 a single-side first side → none; the second side → rest.
- T-ses-6 `focus` moves to the next incomplete exercise, and `previewRest` matches what `restAfter` returns after logging.
- T-ses-7 session per-set edit, edited default keeping overrides, `restChanges` contents, and "±15 not kept" → no change.
- T-ses-8 a concurrent `logNext` logs only one set.
- T-ses-9 `applyPendingCompletes`: inserts into a free slot, skips a taken slot, skips another session.
- T-ses-10 warm-ups don't count toward `targetMet`.

### 13.8 Widget tests (new; `test/widgets/`)
- **W-bld (`routine_builder_rest_test.dart`):**
  1. expanding shows n−1 boxes plus Next, and changing Sets from 3 to 5 gives 4 boxes plus Next;
  2. editing set 1 updates the ghost boxes;
  3. editing set 3 marks only it as custom;
  4. 4 → 2 → 4 sets restores the override, and saving at 2 drops it;
  5. editing a routine with 90/120/180 rests and saving without changes keeps every value (B9 regression);
  6. Apply to all keeps overrides.
- **W-bar (`active_session_rest_bar_test.dart`):**
  1. the idle bar names the focus exercise and its rest, not the Settings default;
  2. timers off → logging starts no timer and the bar shows "Rest timer off";
  3. the final set → "All sets done";
  4. `meetsGuideline(androidTapTargetGuideline)` and `iOSTapTargetGuideline`;
  5. `tester.binding.handleAppLifecycleStateChanged(paused / resumed)` → `FakeRestAlerts` ongoing shown / hidden.
- **W-set (`settings_rest_section_test.dart`):**
  1. the master switch persists `settings.restTimersEnabled` and greys out the other rows;
  2. Before-next Off persists 0 and Same removes the key;
  3. opening a workout and logging never calls the exact-alarm request (B5).

### 13.9 Manual device checklist (can't be automated)
- Android 14 with exact denied → inexact plus the countdown.
- Lock-screen Complete / +15 / Skip.
- `adb shell am kill` mid-rest → the action is queued and replayed on resume.
- API 23 emulator: the chronometer counts up.
- iOS: notification action, Live Activity, stale state.

---

## 14. Phases and effort (one student developer)

| Phase | Contents | Effort |
|---|---|---|
| **P1 Engine and bugs** (no schema change) | `RestLimits`, the resolver with a flat `RestPlan`, timer and service rewrites, permission card and Settings rows, timers-off, before-next (Settings only), final-set rule, lifecycle observer, bar redesign; B1-B8, B10-B12 | 3 d + 1 d tests |
| **P2 Per-set data and UI** | v4 migration, `RestPlan` codec, model and `copyWith`, builder strip and §5.2, session sheet, Keep, save-back, warm-up rest (with set-types) | 3.5 d + 1 d tests |
| **P3 Android lock screen** | Ongoing notification, actions, isolate bridge, pending replay, cold-start cleanup | 2 d |
| **P4 iOS** | (a) notification action 0.5 d; (b) display-only Live Activity 2 d; (c) interactive buttons +2-3 d, optional | 2.5 d (+3) |
| **Total** | | about 14 d (17 with P4c) |

P1 goes first because it fixes every audited bug without touching the schema. P3 comes before P4 because about 84% of the home market is on Android.

---

## 15. Coordination and open questions

- **Set-types design:** owns `set_type` semantics, PR and volume exclusion, the `warmup_sets` UI (a builder stepper or per-set tags), a "W" draft toggle, and how warm-up rows display. Rest needs only `SetType` at log time and `completedWorkingSets`. Whichever feature ships first adds **all five v4 columns** (§3.1) so there is only one version bump.
- **Supersets** (table stake #3): the resolver will take a `supersetNext` flag (rest 0 between members, rest after the last one). Not in v4.
- **Logging-flow redesign** (set table, docked Log button): the rest bar sits above it. RPE-during-rest fits well inside the running bar.
- **Experience levels:** only the default values change (§7). Beginners see the same strip, collapsed.
- **Lecture concepts made visible:**
  - Lecture 4: `WidgetsBindingObserver` (session and Settings), `Platform.isAndroid/isIOS`, `Switch.adaptive`;
  - Lecture 2: `ExpansionTile`, `SegmentedButton`;
  - Lecture 5: `ValueListenableBuilder`, SharedPreferences;
  - Lecture 3: SQLite `ALTER TABLE` migration with CHECKs.
- **Open questions for the student:**
  1. Should "Save rest changes" at Finish default to on? (Recommended: on.)
  2. Should the bar move to the bottom now or wait for the logging redesign?
  3. Should drop sets restart rest or have no rest?
  4. Is the Apple developer account paid (needed for the App Group / Live Activity)?
  5. Should the Android countdown also show when not resting (the workout-in-progress variant)?

---

**Sources:** [Android: Schedule exact alarms are denied by default (Android 14)](https://developer.android.com/about/versions/14/changes/schedule-exact-alarms) · [Android: Schedule alarms (inexact delivery windows)](https://developer.android.com/develop/background-work/services/alarms) · [Esper: Android 13 exact alarm restrictions / USE_EXACT_ALARM policy](https://www.esper.io/blog/android-13-exact-alarm-api-restrictions) · [flutter_local_notifications issue #2814 (inexact window)](https://github.com/MaikuB/flutter_local_notifications/issues/2814) · [pub.dev: live_activities](https://pub.dev/packages/live_activities) · [pub.dev: live_activities versions](https://pub.dev/packages/live_activities/versions)