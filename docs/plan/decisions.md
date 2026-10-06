# Decisions log

Judgement calls made while implementing the roadmap, newest last. Each entry
names the phase, what was decided and why.

## P0: Baseline and critical fixes

- **"Before" and "after" screenshots are rendered, not taken on devices.** The
  older `docs/devices/*.png` predate the last baseline edits and miss most screens
  P0 changes, so they are not the "before" set. `tool/screenshots/capture_test.dart`
  (`flutter test tool/screenshots/capture_test.dart`; plain `flutter test` never
  runs it) renders 12 states on the harness with the demo data, the bundled fonts
  and Material icons, as an Android phone at 390 × 844 dp, 2x: home, the session
  idle, with two logged sets and a rating while resting, the weight dialog after
  typing 60 over 100, the finish dialog, the leave sheet, the routine builder,
  History, Trends, Settings, and the Garage session and dialog (green accent as
  text). `docs/devices/after/` is the working tree. `docs/devices/before/` is the
  same script adapted to the old API (providers built as that `main.dart` did, the
  rating tapped on the draft chips), run on a `git archive` of `flutter-3.47`.
  That tag is `baseline-v3` plus only the Flutter 3.47 compile fixes
  (`initialValue`, `onReorderItem`, `?trailing`, one import); `baseline-v3` itself
  doesn't build on the upgraded SDK. The before set shows the bugs: "RPE 8" on set 2,
  "10060" in the weight dialog. Its weight dialog and Settings raised framework
  errors in that run, which the script swallows. The adapted script isn't kept: it
  only compiles against the old code.
- **`clock` moved from P4 to P0** (`clock: ^1.1.2`, new direct dependency). The
  harness needs a fake clock, and that only works if the code under test reads time
  through `clock.now()`. The session controller, the rest timer and the session's
  elapsed-time text now do. The package was already in `pubspec.lock` as a
  transitive dependency of `flutter_test`, so nothing new is downloaded, and P4's
  timer engine was always going to use it.
- **`fake_async` is not added yet.** `testWidgets` already runs on fake time, and
  `FakeClock` follows it there. Add it with the first plain unit test that needs
  `fakeAsync`.
- **`appProviders()` in `main.dart`.** The provider list moved into one function
  that `main` and `test/support/harness.dart` both call, so widget tests run against
  the app's real dependency graph. A new provider is a new required parameter, so
  the harness can't silently drift from the app. `SettingsController` is now built
  before `runApp` instead of inside the list.
- **Widget tests use `databaseFactoryFfiNoIsolate`.** The isolate-backed ffi factory
  never completes inside `testWidgets`' fake async zone. DB-only tests keep using
  `databaseFactoryFfi`.
- **The rest maximum is now 15:00** (`RestLimits.max = 900`, was 600 in the stepper
  and the timer). This matches the database CHECK (0..900), so the three places
  that disagreed now agree.
- **`RestLimits` also replaces values the roadmap didn't list:** the rest presets
  and the ±15 buttons in `active_session_screen.dart`. They are the same constants;
  leaving them hard-coded would recreate the drift `RestLimits` exists to remove.
- **`RestLimits.overtimeCap` is left for P4**, where the overtime phase first uses
  it.
- **`RoutineExercise.defaultRestSeconds` stays** as an alias of
  `RestLimits.fallback`, because the model's constructor default and `fromMap`
  read it.
- **Text tokens follow the roadmap, not `logging.md`:** `textSecondary` .76 and
  `textTertiary` .62. The logging design's .72 / .60 leaves tertiary at 4.48:1 on
  strong glass. `bodyMedium` is now `textPrimary`; the six places that meant
  secondary use the new `context.secondaryText`.
- **`dangerText` is `#FF8A8C`, not the roadmap's `#FF7A7C`.** `#FF7A7C` is only
  4.08–4.29:1 on the strong fill, which is the dialog background where Delete and
  Discard sit, so it fails the contrast test the roadmap asks for. `#FF8A8C` is the
  nearest red that passes in all three presets (lowest: 4.54:1, Garage). It is used
  for destructive text and icons and for field error text and outlines. `danger`
  (the plate red) stays for fills such as the swipe-to-delete background.
- **`controlBorder` is plain white .40 in every preset, Garage included.** Garage's
  warm white at .40 is 2.99:1 on strong glass. It outlines fields, the stepper,
  the timer buttons, the rest chip, RPE chips and unselected `GlassChip`s.
  `glassBorder` stays the faint, decorative panel edge.
- **The contrast test checks a fourth surface:** glass on glass ("control on
  card"), where steppers and fields sit. It also checks that `onPrimary` on
  `primary` is at least 4.5:1, because that pair is the CTA label. Only Competition's
  CTA needed `#CC3338`. Blue plate (white on `#2F6FD6`, 4.81:1) and Garage (dark
  on yellow, 9.66:1) already passed.
- **New `textDisabled` token (.38)**, taken from `logging.md` B1 but not listed in
  the roadmap. With tertiary raised to .62, a disabled − icon in tertiary would look
  enabled. Disabled controls are exempt from contrast rules.
- **The selected nav label is now `textPrimary`; the icon keeps the preset colour.**
  On the resting pill the red label was 1.94:1, and the darker CTA red would have
  made it 1.65:1. The label is now 7.46:1. This pulls one half of P1's "selected
  contrast" item forward. The `navSelected` icon
  token stays in P1.
- **`accentText` and `successText` now exist for the dark presets** (review fix;
  `ux.md` §3 only defined them for the light palette). Garage's accent green
  `#2EA35C` was 3.19:1 as text on dialogs, and the plate green on its own 20% tint
  (the met-target "3/3" badge) was 3.07–3.22:1 in all presets. Both use
  `#5BC98A` (lowest 4.80:1, the badge in Garage; 4.98:1 on strong glass);
  Competition and Blue plate keep yellow for `accentText` (6.21:1 or more). They
  are used for every accent or success colour that is small text: the
  `TextButton` theme (number-entry Set/Cancel), `confirmDialog`'s non-destructive
  action, the iOS keyboard bar's Done/Set, "See all", "+ Add goal", the routine's
  exercise count and the target badge. Large numerals (rest countdown, RPE
  explainer, demo steps) and icons keep `accent`, which needs 3:1 there and has
  it. The contrast test checks both tokens on every surface and `successText` on
  the badge tint. P1's light palette fills in its own values.
- **`showNumberEntry` has integer and decimal kinds only.** `NumberKind.duration`
  lands with P3, which has the first duration field. Typing over the selected value
  replaces it; Done submits via `onEditingComplete`, not `onSubmitted`, so a
  rejected value keeps the keyboard up and is reselected for retyping. Submitting
  the untouched text returns the exact initial value, so 100 kg shown as 220.5 lb
  doesn't drift to 100.02 kg. The limits (999 reps, 2000 in the display unit) moved
  to `Validators.maxCount` / `maxWeight`, shared with the forms.
- **The iOS bar above the number pad submits the dialog** (`logging.md` B2). A
  focused number dialog registers `KeyboardDismissScope.doneAction`; the bar then
  says "Set" and runs it. Otherwise it still says "Done" and closes the keyboard.
- **Each stepper's value is one adjustable semantics node**, label "Weight", value
  "55 kilograms": swipe up or down steps it, and a double tap opens the dialog
  (`logging.md` B2). It also sets `increasedValue` / `decreasedValue` (left out
  when that step is disabled), which TalkBack and VoiceOver read after a swipe; with
  the number only in the label, the new value wasn't announced (review fix). The ±
  buttons keep their own labels.
- **Tap targets (#17):** ± are 48×56, the timer buttons 48×48 (each with a spoken
  label, such as "15 seconds less rest"), and the rest chip keeps its compact pill
  inside a 48 dp hit area (taps on the padding count). The 8 dp gap above the chip
  was removed so the card barely grows. The RPE chips came with fix #3. After
  review, the rest of the session card meets the working rule too: the exercise
  thumbnail is 48 dp (its default size) and a button labelled "Details for Back
  Squat", and `GlassIconButton` keeps its 44 dp circle inside a 48 dp target (taps
  in the margin count; one semantics node, named by the tooltip). That widget is
  shared, so every header button and the routine card's play button grow 2 dp on
  each side. `GlassChip` and the segmented control in `ux.md` §6 are still P1's
  standard-widget migration: neither is on the session card.
- **Layout tests load the bundled fonts** (`test/support/fonts.dart`). Widget tests
  otherwise draw every glyph as a 1 em square, which made the session card
  "overflow" at 360 dp and text scale 1.3 when it fits on a device.
- **Harness note:** `pumpApp` can run only once per test. The in-memory database is
  shared by path, so a second call finds the first test account. Use one test per
  app configuration.
- **RPE rates the set just logged (#3).** `draftRpe` is gone. `rateLastSet(e, rpe)`
  rates the newest entry of `e`. It shows the rating at once, waits for that set's
  insert if it is still running (`_pendingSaves`), and rolls back if the update
  fails. A rollback only applies if no newer rating has replaced it in the
  meantime. The chips appear once set 1 is logged, under the label "RPE for set N"
  (or "RPE for set N, left side"). Tapping the selected chip clears the rating, and
  logged rows show "@8", as in `logging.md` B3. The row stays where it was, between
  the steppers and Log, so it is right under the thumb after a log, and the label
  says which set it rates. It is now two lines: the label, then 48 dp chips and a
  48 dp ⓘ button. A single line didn't fit "RPE for set 12, right side" at 360 dp
  and text scale 1.3.
- **`logNext(e)` works out the slot when the tap happens (#4).** It returns a
  `LogOutcome` (entry, `restSeconds`, `saved`), or null while a set of `e` is still
  being written (`_inFlight`). As the roadmap says, there is no 600 ms debounce
  (`logging.md` B4 had one). Once the write lands, the next tap logs. It takes the
  live `Exercise`, because single-side and weaker-side settings can change
  mid-workout. `logSet(setNumber:, side:)` is removed: callers can no longer pass
  a stale slot. Rest still starts on the tap, as before. P4 moves rest to after
  the write.
- **`finish()` waits for sets that are still saving** before it decides whether
  there is anything to save. An insert that later fails would otherwise leave a
  finished session with no sets. `finish()` and `discard()` set `_closed` only
  after their write succeeds, and they throw on failure (#5).
- **The `_closing` reset is in the `catch`, not a `finally`.** On success the
  screen pops. Resetting it during the exit animation would let a second Finish
  pop the screen underneath. A failed discard gets its own message ("Couldn't
  discard the workout"), because "Your sets are safe" would be wrong there. If
  `history.load()` fails after a successful save, the screen still closes. The
  workout is saved; History catches up on its next load.
- **`RestAlerts.schedule` takes an absolute `endsAt` (#7)**, and the interface
  gains `requestPermission()`. The service now talks to the plugin through a thin
  `NotificationsGateway`, taken from `rest.md` §9.2 (only the calls P0 needs), so
  the race can be tested without the platform. Each `schedule`/`cancel` takes a
  generation number. A schedule that finds a newer one after an await stops. If
  it had already posted its alert and no newer schedule has replaced it, it takes
  the alert down. A `PlatformException` from an exact schedule retries once as
  inexact and stays inexact afterwards. Every other failure is reported with
  `debugPrint` and never thrown, because the timer doesn't await these calls. End
  times less than 1 s away are not scheduled (the plugin rejects past dates). The
  rest of `rest.md`'s desired-state service (`setEnd`/`setOngoing`, channels,
  refresh on resume) is still P4.
- **The notification prompt comes before the workout, once.** `startWorkout` asks
  before it creates the session, so time spent on the prompt isn't counted as
  workout time. It asks only if alerts are on and `rest.permissionAsked` isn't
  set. The flag is set before the prompt is shown, so there is one prompt whatever
  the answer. `resumeWorkout` makes the same check, because a workout started on
  an older build never went through it. Exact alarms are no longer requested
  anywhere: the timer only reads `canScheduleExactNotifications()`. Until P4's
  Settings row exists, Android 14 alerts are inexact, as the roadmap accepts.
- **The alerts switch is read whenever an alert would be set (#8).** The timer
  takes `alertsEnabled: () => settings.restAlerts`. If the switch is off at
  schedule time, an alert left from an earlier rest is cancelled. The timer only
  cancels an alert it set, so with alerts off it makes no calls at all.
- **−15 down to 0 (or below) is `skip()` (#6).** `adjust` now moves `endsAt` by
  the delta, not to `now + whole seconds`, so the alert and the countdown stay in
  step to the millisecond. It still caps at `RestLimits.max`. `start(0)` means no
  rest and sets no alert.
- **Harness additions:** `FakeRestAlerts` records `endsAt` and counts permission
  prompts outside `calls`, so existing alert assertions still read the same; it
  has a `permissionGate`. `FlakySessionRepository` makes inserts slow (a gate) or
  makes inserts, updates and finishes fail. `pumpApp`/`pumpSession` take a
  `sessionRepository` to use it. `test/support/fake_notifications.dart` is the
  fake gateway for the service tests.
- **Builder save checks the drafts, not the form (#9).** The list builds cards
  lazily, so a card scrolled far away has no fields in the `Form` and
  `validate()` passed it; `int.parse` then threw outside the `try`. `_Draft`
  now checks its own controllers with the fields' validators (`tryParse`
  underneath), top to bottom, after the name. The snackbar names the target and
  the exercise ("Check the sets for Cable Crunch."); the builder then jumps a
  screen at a time until that card is built, calls `Scrollable.ensureVisible`
  (no animation with reduced motion) and validates again, so the field shows
  its own message too. The items are built inside the `try`. An empty name off
  screen gets the same treatment ("Give the routine a name."). The snackbar
  floats over the Save button, so the first edit takes it away; otherwise a
  quick fix-and-save tapped the snackbar instead of Save.
- **The builder's rest toggle only switches modes (#10).** Each draft records
  whether its rest is its own (set on its card, or loaded from a routine whose
  exercises rest differently). Exercises without their own time follow the
  "every exercise" stepper as it changes, so "Per exercise" starts from the
  shared time without the toggle writing anything. Switching back and forth no
  longer resets per-exercise times. Saving in "One for all" still applies the
  shared time to every exercise, which is what that mode says on screen. P4
  removes the toggle.
- **Errors inside sheets are shown in the sheet, not as snackbars (#11, #14,
  #15).** A snackbar from inside a modal sheet renders in the page's
  `Scaffold`, under the sheet and its barrier (checked with a hit test), so the
  roadmap's "snackbar" for #11 would never be seen. The new `InlineError`
  (`common.dart`, a live region) shows "Couldn't save the goal. Try again." /
  "Couldn't create the exercise. Try again." above the button, keeps the sheet
  open with the input, and Save works again once the write succeeds. Both
  forms also ignore a second tap while saving.
- **Weekly goals: `Validators.wholeNumber(min: 1, max: 14)` (#11).** "0.4" is
  refused ("Enter a whole number") instead of rounding to 0 and hitting the
  CHECK. No digits-only input filter: it would turn a pasted "0.4" into "04"
  without saying so.
- **1RM goal progress reads only the sessions it is given (#12).** It used to
  loop over `setsBySession`, which `HistoryStore` also fills with interrupted
  workouts (resume needs them). It now reads the sets of `sessions`, the
  finished list, like every other `StatsService` function. It doesn't also
  check `isFinished`, because the existing stats fixture builds its sessions
  without `finishedAt`.
- **PR events: once per exercise per session (#13),** still evaluated set by set
  against the best so far, so the first session can count one PR if a later set
  beats its first (as `logging.md` §8.1's in-workout rule does). The demo data
  shows 34 PRs before and after: its sessions add weight each time rather than
  ramping within a session, so it was never inflated by this bug.
- **Custom exercise name from the search (#14).** Both the "Create ..." button
  and the + button prefill the name from the query, with each word's first
  letter capitalised and the rest kept ("cable fly" becomes "Cable Fly", "DB
  row" becomes "DB Row").
- **Notes autosave (#15).** 600 ms after the last keystroke (a cursor move
  doesn't restart it), and on `dispose` for whatever is still pending. The
  "Save notes" button is gone; the field's helper says "Saves automatically".
  Notes and single-side writes go through one queue, and each reads the stored
  exercise when its turn comes, so a quick switch-then-close can't write stale
  notes or a stale side. A failed autosave shows on the field with a retry
  button; a failure after the sheet has closed (on close, or a save still
  running) shows as a snackbar on the page, where it can be seen. The photo
  errors in the same sheet moved to an inline message for the same reason, and
  removing a photo is now caught too.
- **`SwitchListTile` in the details sheet is wrapped in a transparent
  `Material`.** Since the Flutter upgrade, a `ListTile` under a coloured
  `DecoratedBox` (the glass panel) reports a debug-mode error, which failed the
  first tests to open this sheet. After review, Settings' three tiles (Dark mode,
  Alert when rest ends, which fix #8 reads, and Language) are wrapped the same way,
  and `test/screens/settings_screen_test.dart` opens Settings and flips the alerts
  switch.
- **Harness:** `pumpApp` takes `exerciseRepository` and `goalRepository`
  overrides, with `FlakyExerciseRepository` (failing inserts or updates, and an
  `updateGate`) and `FlakyGoalRepository`.
- **P0 acceptance:** `test/screens/offline_flow_test.dart` runs the airplane-mode
  check (start, log, finish, then History and Trends) on the harness, which has
  no network.
- **Review fixes to the session screen's close (#5).** `_close` ended with a bare
  `nav.pop()`, so a sheet or dialog opened while the save ran was popped instead of
  the session, which then stayed up with `_closing` set and nothing working. It now
  pops up to and including its own route. While closing, the body ignores input
  (`AbsorbPointer`, which also blocks screen-reader actions), the header's leave
  button is disabled, and `_onBack` returns at once, so nothing new can open.
- **A finished countdown no longer forgets its alert.** `_tick` cleared
  `_alertPending` at 0 on the grounds that the OS alert had fired. With inexact
  alarms (Android 14 until P4) it may not have, and leaving the workout then sent
  no `cancel`, so "Rest over" could arrive after Finish. The flag now stays set
  until a cancel. Leaving cancels (which also clears a delivered alert from the
  shade, as the workout is over), and so does the next rest with alerts off. The
  tick itself never cancels: in the background it can run before a late alert and
  would silence it.
- **A failed rating rolls back to the stored RPE, not to what was on screen.**
  Two quick ratings that both failed left the first, unsaved one showing. The
  controller keeps the last stored RPE per rated entry (the value on screen at the
  first rating, then each successful write). A rating that a newer one replaced
  now reports nothing: the newer one's result decides what shows and whether an
  error appears.
- **Two more lines of the baseline `active_session_test.dart` changed** besides
  the sanctioned RPE step. Its `logNext` helper called `logSet(e, setNumber:,
  side:)` with `nextSlot`'s answer, and the invalid-draft step called
  `logSet(squat, setNumber: 4)`. Fix #4 removes `logSet`, because an API that
  takes the slot from the caller is how a stale slot gets logged. Keeping it only
  for the old test would keep that API alive. The helper now calls
  `logNext(e, exercise: ...)` with the same unilateral/weaker-side settings, and the
  invalid-draft step checks the same thing (an error, nothing logged, still 3
  sets). Every assertion of the baseline test is unchanged. `setUp` builds a
  `FlakySessionRepository` (it is a `SessionRepository` over the same database, and
  fails nothing unless told to), so the new tests in the file can use it.
- **Harness:** `FlakySessionRepository` gains `failDelete`, `finishGate` and
  `updateGate`. `failUpdate` is read when each update starts, so one of two
  overlapping updates can fail.

## P1: Foundation (schema v4, guest-first, TrainingProfile)

- **The registry (`lib/db/schema.dart`) generates the fresh schema and the
  generated part of v4.** `migrations[4]` runs, in order: repairs, new tables
  (`programs`), every `since: 4` `ADD COLUMN` in registry order, the roadmap's
  five backfills (literal SQL), then the new indexes. These are the roadmap's
  statements, grouped. The indexes come after the backfills, so
  `idx_set_entries_exercise_logged` is built once, over filled-in `logged_at`
  values. v2 and v3 stay literal. A test checks that each migration's ALTERs
  are exactly the registry's columns for that version, so a wrong `since` tag
  fails a test. That alone can't catch an edit to a `since: 4` column once v4
  has shipped (both sides come from the registry), so
  `test/db/fixtures/schema_v4.dart` freezes v4 as `schemaV3` freezes v3: the
  fresh-install statements (compared as stored SQL and `describeSchema`) and
  `migrations[4]` statement by statement.
- **"SQLite 3.8-safe" is a test, not a promise.** Every statement a phone
  runs (`Schema.create()` and every migration) is checked for what Android's
  old SQLite lacks: `RENAME`/`DROP COLUMN`, window functions, UPSERT,
  `RETURNING`, JSON1 functions and `->`, `VACUUM INTO`, `iif`, generated
  columns, `STRICT`, `NULLS FIRST/LAST`, aggregate `FILTER` and
  `UPDATE ... FROM`. The desktop SQLite the tests run on (3.5x) accepts all
  of them, so without this a later edit could slip one in. The check runs
  on known-bad statements first, so a broken pattern fails too.
- **The repair covers every pre-v4 table and index, not only the three
  tables.** It runs `CREATE TABLE/INDEX IF NOT EXISTS` for each, at its v3
  shape. The v1 fixture also has none of the four v1–v3 indexes
  (`idx_routine_exercises_routine`, `idx_workout_sessions_date`,
  `idx_set_entries_session`, `idx_set_entries_exercise`), so the roadmap's
  `index_list` parity for v1→v4 needs them too. On complete installs these
  statements do nothing.
- **v1→v4 parity has one known exception: two foreign keys.** v1 declared
  `routine_exercises.exercise_id` and `set_entries.exercise_id` without
  `ON DELETE RESTRICT`, so `foreign_key_list` reports `NO ACTION` there.
  SQLite can't change a foreign key without rebuilding the table, and the
  roadmap moves table rebuilds to v6. With immediate (not deferred)
  constraints, both actions refuse to delete an exercise that is in use. The
  parity test swaps exactly those two entries and requires everything else to
  match. The same reason leaves v1-origin tables without their v1-era
  CHECKs. Every v4 column's CHECK is present on every install: a test runs
  all the rejections on fresh, v1→v4 and v3→v4 databases. Another test lists
  exactly the CHECKs a v1→v4 database lacks, so the gap is written down and
  can't grow: the non-empty `name` of `exercises` and `routines`,
  `workout_sessions.duration_seconds >= 0`, four on `routine_exercises` and
  four on `set_entries`. v6 (P8) rebuilds `routine_exercises` and
  `set_entries` from the registry, which fixes those two tables and the two
  foreign keys. `exercises`, `routines` and `workout_sessions` are not on
  that list, so the P8 row of the roadmap now says v6 must rebuild them on
  v1-origin installs too, or validate those three rules in Dart. Until then
  the repositories are the only guard there (the app never writes an empty
  name or a negative duration). This is an exception to the roadmap's
  parity rule, flagged for the owner's sign-off.
- **Parity is stricter than the three PRAGMAs.** For v3→v4, the `CREATE`
  SQL that SQLite stores (whitespace normalized) also matches a fresh
  install, which covers every CHECK, DEFAULT and REFERENCES clause. The
  registry at version 3 matches the frozen `schemaV3` in the same way. Index
  comparisons include each index's columns, uniqueness and origin, not just
  its name. `test/db/schema_snapshot.dart` holds these helpers, and
  `schema_v3_test.dart` uses them too.
- **Routines stay newest first, as before v4.** The roadmap's backfill SQL
  numbers routines oldest first, but its acceptance line says a legacy
  install shows no visible change, and before v4 the list was
  `created_at DESC` (and Home's fallback featured the newest routine). The
  acceptance line wins: the backfill counts the *newer* routines (ties by
  id), and `save` puts a new routine at position 0 and moves the others
  down one, in the same transaction, so a routine just made is at the top
  as it always was. For an existing routine `save` updates only the name,
  so an edit can't move the routine or detach it from its program.
  `reorder(ids)` renumbers every routine: the listed ones first, then the
  rest in their current order. Unknown or repeated ids are ignored. The
  order is the roadmap's, except that `program_day` counts only while the
  routine has a program: deleting a program clears `program_id` but not
  `program_day`, and the former days must reorder like any of the lifter's
  own routines (`Routine.programDay` says "ignored without a program").
  A widget test upgrades a v3 install with three routines and checks Home
  and the Routines tab show them as before.
- **`save` refuses an item id that belongs to another routine.** The insert
  hits the primary key and the whole transaction rolls back. The alternative
  was moving the item between routines without telling anyone.
  `updateItems` never changes an item's `routine_id`, skips ids that are
  gone, and returns how many items it updated.
- **`last_active_at` is kept by the repository.** `insertSession` defaults
  it to the start, `insertSet` and `finishSession` only move it forward
  (`MAX`), and a rejected set leaves it alone (same transaction). This
  matches the backfill `COALESCE(finished_at, date)`. `ActiveSessionController`
  now stamps `loggedAt` at the tap and saves the routine's name on the
  session. Custom exercises are created with `isCustom: true`.
  `DemoSeeder` logs its sets two minutes apart and names its sessions. It
  makes no new random calls, so the demo numbers are unchanged.
- **`updateTiming` moves the whole workout.** A new start shifts the sets'
  `logged_at` and the session's `last_active_at` by the same amount.
  `finished_at = start + duration` is set only for finished workouts. A
  negative duration throws.
- **`recentSetsFor` returns `Map<exerciseId, List<SetEntry>>`.** Each list
  runs newest workout first (by session date), with each workout's sets in
  the order they were logged. Exercises with no history are absent. Each
  exercise costs two bounded queries. A test runs `EXPLAIN QUERY PLAN` on
  both: the set read must use `idx_set_entries_exercise_logged`, and the
  session lookup an index on `exercise_id` rather than a scan of every set.
  The SQL is two `@visibleForTesting` constants, so the test explains the
  statements the app runs.
- **`updateSet` also writes `set_type` and `effort`.** "Correct a logged set"
  now covers every field a set can be edited in. Otherwise P3's type change
  would silently not persist.
- **`RestPlan` is the full §3.7 model, not a placeholder.** Encoding clamps
  values. Decoding is stricter: anything that isn't a whole number from 0 to
  900 becomes null (`180.5`, `"90"`, `-5`, `901`), and malformed JSON gives
  an empty list. `==` compares the normalized overrides without the set
  count, so `[60, 90, null]` equals `[null, 90]`. `RoutineExercise.toMap`
  always writes `rest.encodeOverrides(targetSets)`, so the stored JSON is
  normalized whatever the caller passed.
- **`SetEntry` asserts that `effort` and `rpe` aren't both set.** `fromMap`
  of a hand-edited row that has both keeps the RPE instead of failing the
  assert, because a crash there would block History.
- **`Exercise.level` stays a `String`.** The library's vocabulary
  (`beginner/intermediate/expert`) is not `ExperienceLevel`
  (`…/advanced`). `Program` has no `weekOffset`, because the roadmap leaves
  `programs.week_offset` to P9. `SetType` gains `label` and `badge` next to
  its policy getters. Every enum reads unknown stored values as null, or as
  `normal` for `SetType`.
- **`DatabaseHelper.instance` caches the open future, not just the result.**
  Two callers that arrive during the first open share it. A failed open is
  forgotten, so the next call retries, and `close()` on the instance clears
  it. `open({factory, path, library})` is unchanged for tests. The singleton
  test has its own file, because it points sqflite's global factory at ffi
  and uses the real default path (deleted afterwards).
- **The builder saves from the item it opened (`_Draft.original`).** Kept
  items are `original.copyWith(sets, reps, weight, rest, order)`, so the
  rep range, target RPE, rule, warm-ups, per-set rest and "→ Next" survive
  any edit, and the item keeps its id. The routine is
  `widget.routine.copyWith(name:)`. Two edits the builder can make would
  otherwise break things it can't show. **A weight field left as it was
  shown keeps the stored kilograms**: the field shows one decimal, so
  41.25 kg came back as 41.3 and 100 kg in pounds as 100.02 (the same rule
  as P0's number entry). **Reps typed past the top of a range clear the
  range**, so 8–12 with reps set to 15 saves as a fixed 15 instead of
  failing the `target_reps_max >= target_reps` CHECK; the builder has no
  range field until P5. `routine_builder_roundtrip_test.dart` checks the
  stored rows, and that the save really wrote (`total_changes()`).
- **`applyMetadata` skips rows the asset has no metadata for.** An asset
  in the pre-v4 format (or a row with all three keys null) changes nothing,
  so an older asset can't erase what a newer one wrote. Otherwise it writes
  all three columns, `WHERE id = ? AND is_custom = 0`, as the roadmap says.
  `LibrarySeed.parse` reads an unknown `level` or `mechanic` as null: one
  value the CHECK refuses would fail the whole batch, and with it the
  database's creation. The importer also stops on such a value, so it
  can't reach the asset in the first place. `Exercise.levels` and
  `Exercise.mechanics` hold the two vocabularies; a test inserts every
  combination.
- **Upgrades from before v4 apply the whole library**, `applyTo` and then
  `applyMetadata` (before, `applyTo` ran only from v1 and v2). `applyTo`
  only adds missing rows and fills empty how-to details, so a v3 install
  loses nothing. "Opening applied the library" is then one fact, which the
  asset-version check below relies on.
- **`library.assetVersion`: the version is `LibrarySeed.assetVersion` (1)
  in Dart, not a key in the asset.** The regenerated asset differs from
  the old one only by the three metadata keys (checked by stripping them:
  byte-identical). `DatabaseHelper.instance` calls `LibrarySeed.refresh`
  after opening: when the pref is missing or older, it runs `applyTo` and
  `applyMetadata` in one transaction and records the version. If opening
  had just created or upgraded the database, it only records the version,
  so a first launch doesn't apply the library twice. A failed refresh is
  logged and retried on the next launch; the database works without it.
  The importer's docstring says to raise the constant after a re-run.
  The asset grew from 752 to 808 KB.
- **`kStepOverrides` maps an exercise id to an equipment type, not to a
  step in kg.** The roadmap says `fedb-Goblet_Squat` "gets the dumbbell
  step", and the dumbbell step is the lifter's own setting (2.5 or 2.0 kg,
  5 lb). A fixed 2.5 would ignore it and give 5.5 lb in pounds.
  `Exercise.stepEquipment` is `kStepOverrides[id] ?? equipmentType`; P5's
  step lookup is `weightStepKg`, else the step of `stepEquipment`. The
  table has only Goblet Squat. The library's other equipment mix-ups
  (EZ bar curls filed under Barbell and the reverse) are upper-body lifts,
  where both bars move in 2.5 kg steps. A test checks that every key is a
  bundled exercise and every value is a known equipment type that differs
  from the exercise's own. The getters (`isCompound`, `isLowerBody`,
  `isBodyweight`) are tested against real library rows too.
- **Guest-first: AppGate on `TrainingProfile.isOnboarded`.** Welcome's "Start
  training" calls `completeOnboarding()` with no level, so the level stays
  unchosen (Intermediate applies) until P5 asks. Welcome asks for nothing and
  no longer offers "I already have an account". `AuthController` and
  `AuthScreen` are deleted, not just unrouted: the roadmap keeps `users`,
  `PasswordHasher` and `UserRepository` (and the hashing test) until P9, and
  nothing else used them. Settings loses "Log out", as the roadmap accepts;
  the optional cloud account (branch `cloud-groundwork`) adds its own UI.
- **`profile.displayName` belongs to `SettingsController`.** It is one
  string, so it doesn't get a provider of its own. Settings' "Your name"
  field saves as it is typed (a pref, so nothing can fail mid-word) and an
  empty name removes the key. Every screen that needs only the unit now
  `select`s it (History, Trends and its cards, `SessionTile`, the session
  screen), and `WorkoutTrackerApp` `select`s the palette and backdrop, so a
  keystroke rebuilds only what shows the name. This matters because the
  tabs stay built under Settings (an `IndexedStack`), and Trends recomputes
  its stats over the whole history on every build. A test counts the
  rebuilds (`debugOnRebuildDirtyWidget`). Settings' body-profile card still
  `watch`es in `didChangeDependencies`, where `select` isn't allowed; it
  refills only when the unit changes. With no name, the avatar shows a
  person icon instead of "?".
- **`LegacyAuthMigration.run(db, prefs)` does the whole legacy upgrade in
  one place**, before `SettingsController` is built (it caches the name):
  1. On the first run only (`training.legacyChecked`), it copies the
     signed-in account's name, or the only account's when no one was
     signed in. With several accounts and no session it copies none rather
     than guess. A name the lifter already has is never replaced, and one
     cleared later isn't copied back.
  2. It removes every key under `auth.` (`getKeys`, L5). Only
     `auth.currentUserId` ever existed (checked across the history), but
     the prefix belonged to the local accounts and is retired with them;
     the optional cloud account on `cloud-groundwork` uses `account.`.
  3. It calls `TrainingProfile.migrateLegacy`, with `hasData` read from the
     database (any routine or workout, after `pruneEmptySessions`). That
     needs no stores loaded, and the harness runs the same call.
  It builds a short-lived `TrainingProfile` for step 3. That works because
  `TrainingProfile` reads prefs on every get instead of caching, so the
  app's own instance, built afterwards, sees the result.
- **`migrateLegacy` writes both rest keys explicitly** for an install that
  has data and was never onboarded: the legacy value, or the old 90 s
  default. Leaving them to the Intermediate preset would quietly move a
  legacy lifter's compound rest from 1:30 to 2:00. A legacy value is also
  copied when there is no data or the install is already onboarded (it was
  an explicit choice); the old key is removed in every case. It sets
  `training.legacyIntro` for P5's one-time card.
- **Rest presets live in `TrainingProfile` until P5** (B 90/90, I 120/90,
  A 180/120). A fresh install now rests 2:00 after big lifts.
  **A big lift is `Exercise.isBigLift`, not `isCompound`:** compound, a
  strength, powerlifting, Olympic or strongman category (or none, for
  custom exercises), and not Core. The dataset tags 45 core exercises, 11
  stretches and 58 plyometrics as compound, so `restFor` by `isCompound`
  gave a crunch or a stretch 2:00 (3:00 at Advanced), against Settings'
  "Squats, presses, rows and other compound lifts". `isCompound` stays as
  the roadmap defines it for P5's progression. `setRest`
  stores a value even when it equals the preset: the roadmap's "remove the
  key at the preset value" rule is for flags and the effort scale, and P5's
  "Reset to defaults" clears these keys. `restFor(null)` is the "other" rest;
  the session's rest panel uses it for its own Start, which has no exercise
  to go by.
- **Every reader of `settings.defaultRestSeconds` moved, and the key is
  gone.** `ActiveSessionController` takes `restFor` (a function, so the
  controller doesn't depend on the profile) for freeform, added and
  resumed-only exercises. The Settings row became two steppers, "Big lifts"
  and "Other exercises". `RestStepper` gained `subject`, so a screen reader
  hears "Longer rest for big lifts" rather than two identical buttons.
- **The builder's shared rest:** a new routine opens on "One for all" only
  when the two defaults are equal, which is every legacy install, so it
  looks as before. Otherwise it opens on "Per exercise", and each exercise
  added in that mode gets `restFor(exercise)`, so a squat gets 2:00 and a
  curl 1:30. In "One for all" an added exercise takes the shared time, as
  before.
- **Harness:** `pumpApp(onboarded: true)` replaces `signedIn`. It completes
  onboarding before the legacy migration runs, so seeded data counts as a
  current lifter's, and it names the lifter `testLifterName` through prefs.
  `onboarded: false` starts the way a phone would: a fresh install, or a
  legacy one when the prefs and seed say so. `v3Seed` fills a v3 database
  file that the app then upgrades. Opening a file waits on real I/O, which
  fake time never finishes, so that open runs in `tester.runAsync`.
- **Existing tests changed beyond the roadmap's three.** The rule allows
  only `active_session_test` (P0), `widget_test` and `migration_test` (P1).
  `test/support/harness_test.dart`'s two P0 widget tests were rewritten:
  they asserted on `app.auth`, `signedIn`, "Get started" and
  `settings.defaultRestSeconds`, all removed by this phase. The new ones
  check the same harness guarantees (starts on the tabs with stored
  preferences and the library; the other mode starts on Welcome) plus that
  seeded data isn't taken for a legacy install. `schema_v3_test.dart` lost
  its private `describeSchema` for the shared, stricter one in
  `schema_snapshot.dart` (it also compares `cid`, every foreign key field
  and index columns); its assertions are unchanged. Every other existing
  test file only gained tests.
- **`DemoSeeder.seedIfEmpty` names and onboards the lifter** when given
  `settings` and `training` ('Alex Demo', Intermediate), so `main` makes one
  call and the DB-only call in `layout_test` still works. Its routines carry
  positions 0–2 in the order the demo trains them, the same order the
  repository gives them.
- **Settings' backdrop strip is 4 dp taller (136).** The label overflowed by
  1 dp at text scale 1.3, which the new 360 dp layout test found. It
  predates P1.
- **The old-SQLite device run is on API 24, not 21 or 23.** Since the Flutter
  upgrade the build's `minSdk` is 24 (`flutter.minSdkVersion`), so API 21 and
  23 can't install it; v3 installs on those phones can't receive P1 at all.
  The oldest SQLite an upgrade meets is API 24's 3.9.2, and the statement
  check above covers what 3.8 lacks anyway. The current-emulator half was
  run (API 37, `manual-steps.md` has the result); the API 24 half needs an
  image that isn't installed here, so it stays a manual step.

---

## P9 groundwork, chunk cloud-a-firebase: wiring the real Firebase project

Built on branch `cloud-groundwork` (worktree `workout_tracker-cloud`), in parallel with
P0-P1 on `main`. Shared files were touched as little as possible: `main.dart` (an import,
three lines and one provider), `pubspec.yaml` (four dependencies) and `.gitignore`.

**Packages** (each one is needed for P9 accounts and sync; versions are the latest that
resolve on Flutter 3.47.6 / Dart 3.13.5, and `flutter pub outdated` shows every direct
dependency up to date):

| Package | Version | Why |
|---|---|---|
| `firebase_core` | ^4.15.0 | Required by every Firebase plugin |
| `firebase_auth` | ^6.7.0 | Optional account: Google and email/password (money.md §3.3) |
| `cloud_firestore` | ^6.10.0 | The cloud copy that the outbox sync pushes to and pulls from (§3.5-3.6) |
| `google_sign_in` | ^7.2.0 | Google is the main sign-in provider (most users in Egypt are on Android) |

`sign_in_with_apple`, `connectivity_plus` and `url_launcher` (also in §3.3) were not added
yet. Each one comes with the chunk that first uses it, and Apple sign-in needs an Apple
Developer account (see manual-steps.md).

**Generated config.** `flutterfire configure` (CLI 1.4.1) for project
`workout-tracker-csen1114` created `lib/firebase_options.dart`,
`android/app/google-services.json`, `ios/Runner/GoogleService-Info.plist` and the
`flutter` section of `firebase.json`. It also added the plist to the Runner target in
`project.pbxproj` and the `com.google.gms.google-services` 4.4.4 Gradle plugin in
`android/settings.gradle.kts` and `android/app/build.gradle.kts`. Nothing else in Gradle
had to change: Flutter's default minSdk is 24 (Firebase needs 23), and the iOS target is
already 15.0. iOS plugins come in through Swift Package Manager, so the Podfile is
unchanged.

**Google sign-in on Android.** The debug keystore's SHA-1 and SHA-256 are registered on
the Android app (`1:564199385688:android:8f873870b6c14ad58af82d`). The
`google-services.json` downloaded afterwards has the Android OAuth client
(`client_type 1`), and the Gradle plugin generates `default_web_client_id`, which
`google_sign_in` 7 passes to Credential Manager. `GoogleService-Info.plist` was downloaded
again too (it gained `ANDROID_CLIENT_ID`). Release keys are a manual step.

**Google sign-in on iOS.** `Info.plist` has `GIDClientID` (the iOS `CLIENT_ID`) and a
`CFBundleURLTypes` entry with `REVERSED_CLIENT_ID`. With `GIDClientID` in the plist,
`GoogleSignIn.instance.initialize()` works without a client id in Dart.

**Starting Firebase without blocking launch** (`lib/cloud/cloud_bootstrap.dart`).
- `CloudBootstrap.start()` runs at the top of `main()` and is not awaited, so it overlaps
  with opening SQLite and costs launch nothing.
- It never throws. A missing platform config, a broken plist or a missing native plugin
  sets `status = unavailable` and keeps the error for diagnostics. The app then runs as
  it does today, with no cloud.
- A 10 s timeout reports unavailable. If the start finishes later, the status flips to
  ready, so later callers still get the cloud.
- Code that uses Firebase (the account and sync chunks) reads `CloudBootstrap` through
  Provider and awaits `cloud.ready` before its first call.
- Firestore's own offline cache is switched off (`persistenceEnabled: false`) right after
  `initializeApp`, because it must be set before the first Firestore call. SQLite is the
  source of truth and the outbox already makes writes durable (money.md §3.5), so the
  cache would only hold a second copy of the user's data.

**Security rules (`firestore.rules`, deployed).** They follow the money.md §3.5 sketch,
with these changes:
- **Deny by default.** Only `users/{uid}` and `users/{uid}/{collection}/{docId}` match.
  Every `allow` starts with `request.auth.uid == userId`.
- **Owned paths are one level deep, with a fixed list of collections:** `routines`,
  `sessions`, `sets`, `exercises`, `goals`, `programs` and `meta`. The task brief called
  for `users/{userId}/{document=**}`; this is stricter on purpose, and deeper paths are
  denied.
  - `programs` is added because of critic issue E8.
  - A new collection has to be added to `syncedCollection()` and redeployed.
- **Hard deletes are allowed** anywhere under the user's tree, for account deletion
  (§3.3). Sync itself writes tombstones.
- **Every entity write is stamped:**
  - `updatedAt` is an int ≥ 0 and at most one day ahead of the server clock. That is the
    same clamp the pull applies (§3.6 step 7). Without it, a phone with its clock set to
    2030 would win every last-writer-wins comparison for good.
  - `serverUpdatedAt == request.time`.
  - `deviceId` is a string of 1-64 characters, and `deleted` is a bool.
  - The id is at most 128 characters, and a document has at most 64 fields.
- **Updates must be newer or equal** (`notStale`); an equal value keeps retries
  idempotent. **Tombstones are final**, and a tombstone may carry only the four
  bookkeeping fields, so deleted workout data doesn't stay in the cloud.
- **The head document `users/{uid}` is type-checked:**
  - `displayName` ≤ 100 characters; `createdAt` is an int;
  - `consent` has only `cloudAt`, `bodyDataAt` and `version`;
  - `proPreviewStartedAt` is an int that can be set once;
  - `lastWriteDevice` ≤ 64 characters;
  - `lastWriteAt` must equal the server time whenever it changes. E7's pull-skip check
    compares it with the locally stored `lastPulledHeadAt`, so it can't be a client value.
- **Contract for the sync chunk:**
  - Write entity documents with `set()` and no merge.
  - Times from the client are epoch-ms ints; server times use
    `FieldValue.serverTimestamp()`.
  - A clock more than a day ahead gets `permission-denied`, which has to be shown, not
    dropped silently.

**Indexes.** None are needed. The pull's cursor query
(`where serverUpdatedAt > c orderBy serverUpdatedAt`) uses a single field, and Firestore
indexes single fields automatically. `firestore.indexes.json` is deployed empty, which
matches the live project (it had no indexes, so the deploy removed nothing).

**Rules tests** (`tool/firestore_rules_test/`, 17 tests). They use `node:test`,
`@firebase/rules-unit-testing` 5.0.2 and `firebase` 12.19.0, all dev-only and never
shipped, against the Firestore emulator on a `demo-` project. Run them with
`npm --prefix tool/firestore_rules_test run test:emulator`, which needs Java 21 or later.
They sit outside `flutter test` because they are JavaScript (money.md §3.12). Flutter-side
guards:
- `test/cloud/firebase_config_test.dart` fails if the options, `google-services.json`,
  the plists, the bundle and application ids, or `firebase.json` drift apart, or if any
  rule loses its owner check.
- `test/cloud/cloud_bootstrap_test.dart` covers the never-blocking start.

**Other choices**
- `.firebaserc` makes `workout-tracker-csen1114` the default project. The CLI is also
  signed in to other projects, and this keeps a bare `firebase deploy` from going to one
  of them.
- The Firebase API keys in the generated files are project identifiers, not secrets.
  Access is controlled by the rules. Restricting the keys is a manual console step.
- The iOS build resolved `firebase-ios-sdk` 12.19.0 through Swift Package Manager. Xcode
  wrote matching `Package.resolved` files under `ios/Runner.xcworkspace/xcshareddata/swiftpm/`
  and `ios/Runner.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/`. Commit them, so
  every build uses the same native SDK versions.
- `firebase_core` and `firebase_auth` still apply the Kotlin Gradle Plugin. Flutter warns
  that a future version will refuse this. The debug APK builds today; upgrade the plugins
  when FlutterFire moves to built-in Kotlin.
- `docs/plan/hevy-reference.md` has uncommitted changes that this chunk did not make. The
  same edit is in the `main` worktree, so it came from outside this chunk. It was left
  alone.

---

## P9 groundwork, chunk cloud-b-auth: the optional account

Built on `cloud-groundwork`. No shared file was touched: `main.dart`, `app.dart`,
`pubspec.yaml` and `settings_screen.dart` are unchanged, and no package was added.
Everything is in new files:

| File | What it holds |
|---|---|
| `lib/services/cloud/auth_service.dart` | `AuthService` interface, `AccountUser`, `AuthErrorCode`, `AuthFailure` |
| `lib/services/cloud/firebase_auth_service.dart` | `FirebaseAuthService` (Firebase Auth + `google_sign_in` 7) |
| `lib/services/cloud/fake_auth_service.dart` | `FakeAuthService`, `FakeCloudDataEraser` (tests, builds without Firebase) |
| `lib/services/cloud/cloud_data_eraser.dart` | `CloudDataEraser`, `FirestoreDataEraser` (deletion erases the cloud copy) |
| `lib/services/cloud/cloud_consent.dart` | `CloudConsent` and its prefs store |
| `lib/state/account_controller.dart` | `AccountController` (ChangeNotifier): status, busy task, friendly errors, consent, deletion |
| `lib/screens/account_screen.dart` | `/account`: sign in, create account, forgot password, Google, signed-in view, delete |
| `lib/widgets/cloud_consent_panel.dart`, `lib/widgets/google_mark.dart` | Consent text and the Google "G", reusable by the later consent screen |

**Paths.** The brief named `lib/services/cloud/` for the service, so the account code lives
there even though chunk A put `CloudBootstrap` in `lib/cloud/`. Moving either is a rename
only; nothing else depends on the folder.

**One error type.** Every `AuthService` method throws only `AuthFailure` with an
`AuthErrorCode`. `FirebaseAuthService` maps Firebase codes (kebab-case and the REST
layer's `INVALID_LOGIN_CREDENTIALS` form), `GoogleSignInException` codes and
`PlatformException`s onto it. `AccountController.messageFor` turns each code into one
sentence with no provider jargon; a test checks every code has text. Closing the Google
sheet is `cancelled` and shows nothing.

**Email enumeration protection is assumed on** (Firebase's default for new projects):
wrong password and unknown email give the same message, and "Forgot password?" always
says "If {email} has an account, a reset link is on its way." The fake behaves the same
way, so tests can't depend on revealing accounts.

**Passwords.** New accounts need 8 characters (money.md §3.3); sign-in accepts any
non-empty password, because Firebase's own minimum is 6 and older accounts may be
shorter. There is no "confirm password" field: the show/hide toggle covers typos and
"Forgot password?" covers the rest. The name on sign-up is optional (data minimisation).
Password fields now use autofill hints (`password` / `newPassword`), since the account
is real; the old local-only screen avoided them.

**Verification** is sent on sign-up and never blocks backup. The signed-in view offers
"Resend email" and "I've verified" (a reload), as money.md asks.

**Google linking** (money.md §3.3). A Google sign-in for an email that already has a
password account fails with `account-exists-with-different-credential`. The service
keeps the Google credential; the screen switches to "Sign in" with the email filled in
and says Google will be linked; after the password sign-in the credential is linked with
`linkWithCredential`. A failed link is logged and does not fail the sign-in.

**Consent before any sign-in** (PDPL/GDPR basics, money.md §3.9). An account exists only
to back up, so every way in (Google, create account, sign in) needs the tick first:
- the text says what is stored, that Google Firebase keeps it on servers in the EU, that
  it is never sold or used for ads, and how to erase it;
- an explicit checkbox for workout data, worded as possibly health data;
- a separate body-data switch (height, weight), off by default and disabled until the
  main box is ticked.
The panel does not say where Firebase Authentication itself processes data, because that
was not verified; the privacy policy (manual step) has to.

It is stored on the device as `consent.version`, `consent.cloudAt` and
`consent.bodyDataAt` (epoch ms), with `CloudConsent.currentVersion = 1`; bumping the
version asks everyone again. `toFirestore()` returns exactly the
`{cloudAt, bodyDataAt, version}` map that `firestore.rules` accepts (tested against the
rules file). **This chunk writes nothing to Firestore**: the sync chunk mirrors the
consent into `users/{uid}.consent` before its first upload and must upload nothing
without it. Sign-out keeps the consent on the phone; account deletion withdraws it.

**Account deletion** (Play and App Store rules, money.md §3.3):
1. Typed confirmation: a sheet explains what happens (account and cloud copy erased,
   phone data kept, a store subscription is not cancelled) and the button is enabled only
   once "DELETE" is typed (case-insensitive, so it's quick on a phone keyboard).
2. Recent-login check **before** anything is erased. Firebase refuses `delete()` when
   the last sign-in is older than about five minutes. If the deletion asked only after
   erasing, a user who then gave up would be left with an account and no backup. So the
   controller compares `AuthService.lastAuthenticatedAt` (sign-in, sign-up or
   re-authentication on this install; Firebase's `lastSignInTime` otherwise) against a
   4-minute window and asks first: the password for email accounts, Google for
   Google-only accounts. If Firebase still answers `requires-recent-login`, the same
   prompt runs and the delete is retried; the erase is idempotent, so running it twice
   is safe.
3. `FirestoreDataEraser` deletes every document in each synced collection under
   `users/{uid}` in batches of 400, server reads only (so an offline cache can't look
   empty), then the head document. Its collection list must match `syncedCollection()`
   in `firestore.rules`; a test parses the rules file to keep them equal.
4. `currentUser.delete()`, then the Google grant is revoked with `disconnect()` for
   Google accounts.
5. Local workouts are kept; the snackbar says so. If the erase fails (for example
   offline), the account is kept and the error starts "Your account wasn't deleted."

**Sign-out** always keeps the phone's workouts (roadmap U18: sign-out defaults to Keep).
The "Remove workouts from this phone" choice and the unsynced-changes warning need the
sync outbox, so they come with the sync chunk. Sign-out also signs out of
`google_sign_in`, so the next Google tap shows the account chooser.

**Not wired in yet, on purpose.** Settings still shows the old local account and the
"Cloud sync" teaser; the merge with P0-P1 replaces them. `AccountScreen.push(context)`
(route name `/account`) uses an `AccountController` provided above the navigator if
there is one, and otherwise creates a Firebase-backed one for the route's lifetime from
the `CloudBootstrap` provider. At merge, `main.dart` should provide one app-wide
`AccountController.firebase(cloud: cloud, prefs: prefs)` (the sync engine needs the same
instance) and Settings should call `AccountScreen.push(context)`. `AccountController`
awaits `cloud.ready`, so it shows "Backup isn't available right now" with "Try again"
when Firebase didn't start, and the rest of the app is unaffected.

**Google "G".** Google's branding rules ask for the mark on Google sign-in buttons. It is
drawn in code (`GoogleMark`) rather than bundled, because downloading the official asset
needs approval. Swapping in the official asset is a manual step.

**Glass and Hevy patterns.** The screen uses the existing pieces (`GlassScaffold`,
`ScreenHeader`, `GlassPanel`, `GlassSegmented`, `PrimaryButton`, `GlassButton`,
`showGlassSheet`, `confirmDialog`). As in Hevy, secondary actions are glass pills, the one
solid fill is the primary submit, and red is used only for the destructive "Delete account"
text. Errors show next to the action that caused them and are live regions for screen
readers. The list tiles on glass get a transparent `Material` so their ink shows (without
it Flutter asserts in debug).

**Not used, with reasons** (override 1):
- `CupertinoPageScaffold` on iOS (money.md §6): every screen uses `GlassScaffold`, and one
  Cupertino screen would look bolted on.
- `Image.asset` for brand marks: there's no asset yet (see the Google "G" above).
- Sign in with Apple: needs the Apple Developer Program (manual-steps.md).

---

## P9 groundwork, chunk cloud-c-billing: Pro, prices and billing

Built on `cloud-groundwork`. Nothing can be sold yet: there is no RevenueCat project, no
store product and no shipped Pro feature. Everything sits behind the `Billing` interface,
with a test store standing in for the real one.

| File | What it holds |
|---|---|
| `lib/config/pricing.dart` | `ProPlan`, `PriceTier`, `Money`, `Pricing` (every price, in one file) |
| `lib/config/pro_features.dart` | `ProFeature` (what Pro adds, and which features have shipped) and `FreePromise` |
| `lib/services/billing/billing.dart` | `Billing` interface, `PlanOffer`, `PurchaseOutcome`, `BillingFailure` |
| `lib/services/billing/entitlements.dart` | `StoreEntitlement`, `Entitlements` (all the rules for who has Pro) |
| `lib/services/billing/entitlement_cache.dart` | `EntitlementCache` (prefs `pro.cache`, `pro.previewStartedAt`) |
| `lib/services/billing/fake_billing.dart` | `FakeBilling`, the test store |
| `lib/services/billing/revenuecat_billing.dart` | `RevenueCatBilling` and `RevenueCatClient` (`purchases_flutter`) |
| `lib/services/billing/billing_config.dart` | API keys from `--dart-define`, store and RevenueCat ids, links for managing a subscription |
| `lib/services/billing/preview_ledger.dart` | `PreviewLedger`, `FirestorePreviewLedger`, `FakePreviewLedger` |
| `lib/services/upsell_policy.dart` | `UpsellPlace`, `UpsellPolicy` (the no-nagging rules) |
| `lib/state/pro_controller.dart` | `ProController` (ChangeNotifier): Pro status, plans, buy, restore, preview |
| `lib/widgets/pro_gate.dart` | `ProGate`, `ProBadge`, `ProLockedPanel`, `ProTrendsTile`, `ProPreviewBanner` |
| `lib/screens/pro_screen.dart` | `/pro`: what Pro adds, the plans, the preview, the free promise, restore and manage |

**Paths.** The brief puts billing code under `lib/services/billing/` and the policy under
`lib/services/`, not money.md's `lib/billing/`. `ProController` sits in `lib/state/` next to
the other ChangeNotifier stores. The feature list and the free promise are app copy, so
they live in `lib/config/`, like the prices.

**Packages** (both resolve on Flutter 3.47.6 / Dart 3.13.5):

| Package | Version | Why |
|---|---|---|
| `purchases_flutter` | ^10.14.0 | RevenueCat (roadmap §5.2, money.md §2.1). It bundles Play Billing Library 8.3.0, which Play requires (§5.3 item 7), and installs through Swift Package Manager on iOS, so there is still no Podfile change. Native SDKs: iOS 5.92.0, Android 10.24.0. |
| `url_launcher` | ^6.3.3 | "Manage subscription" opens the store's subscription page, and both stores require it to be easy to reach. P7 needs it later for the dontkillmyapp link and the privacy and deletion pages. |

`purchases_ui_flutter` (RevenueCat's paywall and Customer Center) was not added. It would
need `FlutterFragmentActivity` and a second package. Managing a subscription goes through
the store's link: `managementURL`, or the Play or App Store subscriptions page when that
is missing.

**Prices (`pricing.dart`).**
- US: $2.99 a month, $19.99 a year, $49.99 lifetime.
- Tier B: about $1.49, $11.99 and $29.99.
- Egypt: EGP 39.99 a month, EGP 299.99 a year, EGP 299.99 prepaid, and EGP 2,499.99
  lifetime (owner override 3).
- Countries not listed get Tier A.
- Prepaid is sold in EG and IN only, at the yearly price. The roadmap's table gives it only
  in the Egypt/Tier C column; the EG and IN list comes from money.md.
- The other Tier C markets (IN, PK, NG, BD) keep money.md's dollar equivalents, about
  $0.79, $5.99 and $19.99. The override names only Egypt's lifetime.
- **Open question for the owner.** At EGP 51.9 per dollar, EGP 2,499.99 is about $48. That
  is above Tier B's $29.99 lifetime and 8.3× the Egyptian yearly price. money.md's store
  line "Pro for life costs less than one month at most gyms" no longer holds.
- No Founding lifetime offer (roadmap §7 decision 5): lifetime is never sold cheaper in a
  country within 12 months (`Pricing.lifetimeNeverCheaperMonths`).
- Revisit the tiers after 90 days of conversion data.
- **The store's price string is always shown as it is.** `Pricing.display` prefers it. A
  list price is shown only by the test store, which has no store string. Offline, the Pro
  screen says "Connect to the internet to see prices" and never shows a cached price
  (RevenueCat doesn't keep offerings between launches; money.md §2.4).

**Who has Pro (`Entitlements`).** This is money.md §2.4, made exact:
- **Lifetime never expires on the phone.** Being offline, errors, an unconfigured SDK
  and stale answers never touch it; a test covers 10 years offline. Only a fresh answer
  for the same store customer ends it, which means a refund (money.md §2.7 lists "refund
  → Free").
- **Only a fresh answer downgrades.** Each answer carries RevenueCat's `requestDate` as
  `verifiedAt`. The SDK's offline copy of CustomerInfo keeps the old date, so an
  "inactive" answer no newer than the cache is ignored, and an older one is ignored
  completely. Without this, RevenueCat's cached copy would downgrade a subscriber the
  moment the paid period ended offline, before the 7-day grace could apply.
- **Subscriptions:** Pro until `expiresAt`, plus 7 days offline grace when the
  subscription renews. A cancelled or prepaid subscription is known to end, so it gets no
  grace.
- **Lifetime belongs to the phone's store account.** If an answer comes from a different
  store customer (RevenueCat's `originalAppUserId`, for example after sign-out or in
  another account), it can't revoke a cached lifetime or replace it with something
  weaker. This is money.md §2.5's "unless lifetime and the store account still owns it".
  Sign-out clears a cached subscription and keeps lifetime. Restore is never automatic.
- **Clock moved back** more than a day before the last verification: the verification time
  is used instead, so a paying user is never locked out. The preview fails closed instead,
  because it costs nothing.
- **A broken cache reads as free** and logs. Only an app bug can write one, and the next
  store answer replaces it.

**Starting without blocking.** The cache is read synchronously in the constructor, so Pro
shows from the first frame. `ProController.start()` runs after the first frame, from a
post-frame callback in `main.dart`. It counts the launch, configures the store and asks
for a refresh. Every store failure is kept as a typed code for the screen and never
changes `isPro`. `main.dart` gets one import, three lines, one provider and the post-frame
start.

**The test store (`FakeBilling`).**
- Used whenever no RevenueCat key was passed at build time
  (`REVENUECAT_ANDROID_KEY` / `REVENUECAT_IOS_KEY`).
- It models a store account: purchases are attached to one store customer. Signing in
  moves an anonymous customer's purchases to the account. Signing out starts a new
  anonymous customer. Restore moves purchases to the current customer.
- Offline, it either fails or returns the last answer, like RevenueCat's cache.
- In app runs it remembers test purchases in prefs (`billing.fake.state`).
- **It sells nothing in release builds** (`purchasesEnabled: !kReleaseMode`), so a
  shipped build without a key can't give Pro away. It opens no preview there either
  (`Billing.simulatesSales`, added in the review round below).
- The Pro screen labels it: "Test store: purchases here are simulated and nothing is
  charged." `BILLING_TEST_COUNTRY=EG` lets you try regional prices in debug.

**RevenueCat setup.**
- `pendingTransactionsForPrepaidPlansEnabled`: prepaid plans in Egypt and India report a
  pending top-up instead of failing.
- `shouldShowInAppMessagesAutomatically = false`: billing-problem messages are shown only by
  `ProController.showStoreMessages`. That refuses the never-places and any workout in
  progress (§5.3: nothing in the session). The Pro screen calls it.
- `automaticDeviceIdentifierCollectionEnabled = false`: data minimisation.
- RevenueCat error codes map to typed `BillingErrorCode`s. Cancelling is an outcome that
  shows nothing; a pending payment is an outcome too, with no Pro until the store confirms
  it.
- The adapter calls the SDK through `RevenueCatClient`, so tests can replace the native
  side.

**Sales stay closed until a Pro feature ships.** `ProFeature.shipped` is empty, because no
Pro feature exists yet (they come with the rest of P9). With a real store this means no
purchase and no preview. The screen says "Pro isn't on sale yet", and every feature is
marked "Coming soon". Selling features that don't exist, or using up someone's one free
preview on nothing, would not be honest. The test store stays open in debug and profile
builds so the flows can be tested.

**The 14-day preview.**
- No card. The user starts it with a tap, and it can't turn into a charge.
- Once per phone: prefs `pro.previewStartedAt`.
- Once per account: `users/{uid}.proPreviewStartedAt`, through `FirestorePreviewLedger`.
  It writes with a merge, so it never overwrites what the sync engine keeps in the head
  document, and the rules let that field be set once.
- If the account already used it on another phone, that start is adopted and the screen
  says so.
- Offline, it starts on the phone. At the next sign-in or launch the phone and the account
  are reconciled, and the earliest start wins. A guest preview used on a phone is recorded
  on the account the user then signs in to.
- It is written only for a signed-in user, who agreed to the cloud consent to get there.
  It is account bookkeeping, not workout data.
- A new rules test covers the merge write (18 rules tests now, all passing against the
  emulator).

**No nagging (`UpsellPolicy`, roadmap §5.3 items 1 and 6).**
- **Never** at app start, in onboarding, at workout start, in the active session, on the
  finish summary, in the routine builder or in History. Not even a badge.
- **User-initiated** (a Pro badge, Settings › Pro): always allowed elsewhere, from the
  first launch.
- **Unsolicited:** nothing in the first 3 launches, never to Pro users or mid-workout, and
  at most one a day. The one already shown may stay on screen.
- **The only unsolicited upsell** is the Insights+ tile for Trends (`ProTrendsTile`). It
  needs 10 finished workouts and hides for 90 days after "Not now".
- The counters live in prefs (`upsell.*`).
- The rating prompt rules (money.md §1.4) were not built: `in_app_review` isn't in the
  app.

**`ProGate` can't land in a forbidden place.**
- It needs an `UpsellPlace`. In debug builds it asserts on a never-place, and on any
  ancestor screen named `ActiveSessionScreen`, `RoutineBuilderScreen`, `HistoryScreen`,
  `SessionTile`, `SessionDetailScreen`, `WorkoutSummaryScreen`, `FinishSummaryScreen` or
  `Onboarding…`. The ancestor check is debug-only because release builds may obfuscate
  type names.
- In a release build, a gate in a forbidden place shows nothing to a free user.
- `pro_gate_test.dart` also scans every workout, builder, History, summary, launcher,
  welcome and onboarding file in `lib/` and fails if any of them mentions a Pro widget
  (roadmap §5.3 item 1).

**What a free user sees.** A PRO badge on the control, with a tap opening `/pro` with
`{'feature': name}`; or `ProGate.panel`, which lists what the feature does. Never a blurred
copy of the user's own data. Roadmap §5.1 and U32 win over money.md §1.2's "lock over a
blurred preview".

**The Pro screen** follows the account screen and Hevy:
- **Buttons:** the one solid button is the purchase. The preview is a glass button, and
  restore is a text button.
- **Plans** are selectable glass cards with radio semantics. Each shows the store's price
  as it is and says plainly how it renews.
- **Prepaid** is a text link under Yearly, as money.md says.
- **Fine print** names the store and how to cancel.
- **Status, for Pro users:**
  - lifetime, with a thank-you;
  - a subscription, with its renewal date or "Waiting for Google Play to confirm your
    renewal" during the grace, plus Manage;
  - the preview, with its end date;
  - a payment-problem line during a store grace period.
- **The free promise** is listed in full.
- **Buying lifetime while a subscription still renews** opens a dialog that sends the user
  to cancel it.
- **Route arguments** are read through `ModalRoute`.
- **Not used** (override 1): `CupertinoPageScaffold`, for the same reason as the account
  chunk.

**Known limits.** The time-based ends (the preview, the offline grace) take effect on the
next rebuild or store answer; no timer runs. The merge should call `pro.refresh()` when the
app resumes and no workout is open.

**For the merge with P0–P1 (not done here; shared files):**
- Settings: a "Pro" row that calls `ProScreen.push(context)`. Restore is on the Pro screen,
  which guests can reach too.
- `AccountController` user changes call `pro.setUser(uid)` (null on sign-out and
  deletion). That runs RevenueCat `logIn` / `logOut` and the preview reconcile.
- Trends: `ProPreviewBanner`, and `ProTrendsTile(finishedWorkouts: …)` counted through
  `NudgeQueue`'s one nudge a day once that exists.
- On app resume, when no workout is open: `pro.refresh()` and
  `pro.showStoreMessages(place: UpsellPlace.home)`.

---

## P9 groundwork, chunk cloud-d-sync-core: the sync engine core

Built on `cloud-groundwork`. Pure Dart, no package added, no shared file touched. The
engine doesn't know SQLite: it talks to a `SyncStore` that the v7 migration on `main`
implements (money.md §3.4 numbers it v5; the roadmap's registry order makes it v7).

| File | What it holds |
|---|---|
| `lib/services/cloud/sync_schema.dart` | `SyncSchema`: every synced entity, its table, collection, fields and conflict rule; `SyncCodec` (SQLite row ↔ document) |
| `lib/services/cloud/sync_models.dart` | `HybridClock`, `OutboxEntry`, `LocalRecord`, `RemoteDoc`/`RemoteWrite`/`RemoteHead`, `SyncState`, `SyncLimits`, `SyncReport` |
| `lib/services/cloud/sync_store.dart` | `SyncStore` + `SyncTxn` (the contract the v7 store implements), `InstallIdStore` |
| `lib/services/cloud/sync_remote.dart` | `SyncRemote`, `SyncRemoteException`, `SyncErrorKind` |
| `lib/services/cloud/sync_engine.dart` | `SyncEngine`: attach/detach, `syncOnce` (pull, then push), restore/import hooks, body-data purge |
| `lib/services/cloud/firestore_sync_remote.dart` | `FirestoreSyncRemote` (`users/{uid}/{collection}/{id}`) and `FirestoreSyncFormat` (the document format, testable without Firestore) |
| `lib/services/cloud/memory_sync_store.dart` | `MemorySyncStore`: the reference store. It also does what the v7 triggers and SQLite's foreign keys will do, so tests act like the app |
| `lib/services/cloud/fake_sync_remote.dart` | `FakeSyncRemote`: an in-memory Firestore that enforces `firestore.rules` |

**The store contract** (`sync_store.dart`, shown by `MemorySyncStore`). What the v7
migration has to provide:
- Tables `sync_state` (device id, owner uid, clock, last pulled head, write budget, last
  health time), `sync_outbox` (entity, id, **seq**, queued_at, attempts, last_error,
  retry_at), `sync_tombstones`, `sync_cursors` and `sync_parked` (a pulled document kept
  as JSON text, plus what it waits for).
- Triggers stamp every write with `HybridClock.stamp`. In SQL:
  `MAX(MAX(MIN(hlc + 1, NOW + 43200000), NOW), OLD.updated_at + 1)`.
  They record a tombstone on every delete, guest or not, and fill the outbox only while
  an account is attached.
- `SyncTxn` writes are the engine's own and fire no trigger (`applying_remote = 1`).
  Foreign keys are deferred to commit. Writes are UPDATE-then-INSERT; routine items are
  matched by id.
- `test/cloud/sync/memory_sync_store_test.dart` lists the expected behaviour. The SQLite
  store should pass the same cases.

**The registry (critic E8).**
- `SyncSchema` describes every synced column through v7: the v4 columns from roadmap P1,
  the v5/v6 ones named in the post-course table, and `workout_sessions.device_id` (v7).
  Each field has a `since` version.
- `sync_schema_test.dart` opens a real database and fails if any table or column is
  neither synced nor listed as local-only with a reason. It also checks each field up to
  the current version against its column and type.
- The test runs every field of every entity through row → document → row, the app's own
  model rows included.
- `trackedColumns()` gives the triggers' `UPDATE OF` lists, so `set_type`, `exercise_id`,
  `duration_seconds` and the rest can't be forgotten.
- `programs` is an entity, pulled before routines.
- Routine items are embedded with their own ids and updated by id.
- Local-only on purpose: `machine_photo_url` (photo sync is later),
  `instructions`/`demo_images` (bundled library content) and `last_active_at`. That last
  one is a heartbeat; syncing it would push the session on every touch.
- **Not in the registry yet:**
  - `body_measurements` (P8): its columns aren't designed. It will be a body-data entity
    in a `measurements` collection, which needs a rules update.
  - `exercise_aliases` (P7): an import helper, likely local-only.
  - `meta/settings`: its keys move into `TrainingProfile` in P1/P5.

  The coverage test makes each one a decision when its table appears.

**Document format** (refines cloud-a's contract):
- Sets and routine items carry `exerciseName`, `muscleGroup` and `equipmentType`, copied
  from the exercise. A device without that exercise (an older bundled library) builds a
  placeholder row from them (money.md §3.6 step 6). Placeholders are never uploaded and
  a real document replaces them.
- The session's writer is `writerDeviceId`. Every document already has a bookkeeping
  `deviceId` (who wrote this version), and they differ once a finished workout is edited
  on another phone.
- The profile is `meta/profile`. Per-device health is `meta/device_{id}`: pending count,
  age of the oldest pending change, parked count, app version. It is written at most
  hourly in a normal batch (money.md §3.11, roadmap §5.3 item 3) and ignored by pulls.
- **Live documents are written with `mergeFields`**, listing every field the app knows.
  This changes cloud-a's "set() with no merge". Fields from a newer app version survive an
  older app's edit, and each listed field is still replaced whole.
- **Tombstones are `set()` without merge**, so they replace the document and keep no data,
  as the rules require.
- Six new emulator rules tests write exactly these shapes. All 24 pass.

**Conflict rules** (money.md §3.6, made exact):
- **Last writer wins** on `updatedAt`.
  - A tie goes to the copy the server kept: the rules allow an equal write, and a pull
    treats an equal remote as winning. Every device ends with the server's copy.
  - A local copy newer than the remote is queued if it isn't already. Guest-era rows
    therefore always reach the cloud.
- **Sets are append-only:** UUIDs, so two devices never create the same document.
- **Deletes are final.** A local tombstone beats any pulled copy, and a pulled tombstone
  deletes the row and its cascade.
  - The randomized test found that a delete could be refused forever. If an edit stamped
    after the delete reaches the cloud first, the tombstone is older and `notStale`
    rejects it. The engine now re-stamps the tombstone past the edit it beats.
- **`finishedAt` is never cleared.** A pulled null keeps the local value, and the result
  is pushed as a new version.
- **Missing parents:**
  - a set whose session hasn't arrived is **parked**;
  - a set whose session was deleted here goes too, and its tombstone is pushed, so the
    cloud doesn't keep orphans;
  - a reference to a routine or program deleted here is cleared, and the cleared copy is
    pushed.
- **Parking replaces "hold the cursor back"** (money.md §3.6 step 5). Holding the cursor
  re-reads every later set on every pull until the parent arrives, forever if it never
  does. A parked document is retried after each pull, keeps its newest version, and goes
  away if its record is deleted. The cursor always moves on.
- **Reported for the UI:**
  - `sessionsTakenOver`: "This workout continued on another device";
  - `openSessionsDeleted`;
  - `routinesOverwritten`: "'Push Day' was updated from your other device";
  - `changed`: the stores to reload.
- **A library exercise keeps its bundled name and muscle.** Only the user's changes sync:
  notes, single side, step and unit.

**Pull (critic E7).**
- The pull is skipped only when the head's `lastWriteAt` is no newer than
  `lastPulledHeadMicros`. That value is the head read at the start of the last *complete*
  pull. The device id plays no part.
- A test runs the exact critic sequence: B writes, A pushes only, then A must still pull
  B's write.
- Collections are pulled in dependency order: exercises → programs → routines → sessions
  → sets → goals → meta.
- Paging is by `(serverUpdatedAt, document id)`, because all documents of a batch share
  one server time. Paging by time alone would skip some at a page edge.
- Each page of 500 is applied in one transaction with its cursor.
- The 5 s overlap from money.md is kept. It re-reads what changed in the 5 s before the
  cursor: at a normal upload pace, at most one batch.
- If a page fails, its documents are applied one at a time. A document the database
  refuses (a CHECK) is skipped and counted. If the database itself fails (a probe
  transaction also fails), the pull stops with the cursor unmoved.

**Push.**
- Batches are 200 documents plus the head. Each document also carries a server-timestamp
  transform, which used to count as a second write against Firestore's 500.
- The ack guard compares a **sequence number** rather than `queued_at`: two writes in the
  same millisecond would otherwise let an ack remove a newer change. A change made while
  its upload is in flight goes up in a later batch of the same run.
- A workout started here with no sets yet waits, so prune can remove it quietly. It waits
  only on the device that writes it. The randomized test found that a session emptied on
  another phone otherwise stayed queued forever, because only its writer prunes.
- A refused batch is retried one document at a time.
  - For each refused document the engine reads the cloud copy and applies it (a newer
    copy or a tombstone resolves it).
  - Anything else is a real refusal, such as a clock more than a day ahead or an oversized
    document. It is counted in `rejected`, kept, and retried with per-entry backoff
    (2^n s, at most 15 minutes). It is never dropped silently, as cloud-a asked.
- A record stamped while the device clock was more than the server's one-day window
  ahead is re-stamped once the clock is right. A value inside the window is left alone:
  it may be another device's accepted value plus one, and lowering it would lose the
  edit (a test caught the first version doing that).
- Network failures count attempts but don't block entries. The report's `retryAfter`
  drives the caller's schedule instead, so coming back online retries at once.
- Every Firestore call has a 30 s timeout. With the offline cache off, a commit made
  offline would otherwise wait for the network forever.

**Hybrid clock.**
- Local ticks and pulled values are both capped at 12 h past the device clock. That is
  half the rules' one-day window, leaving room for this device's own drift.
- A local edit is always stamped above the version it replaces (`previous + 1`), even
  past the cap. A phone whose clock is wrong can't make another phone's later edit lose.

**Device identity (critic E9).**
- The install id lives in an `InstallIdStore`, outside the database, and is checked on
  every run. A database restored from another install takes this install's id, and the
  report says `deviceIdChanged`.
- **The outbox and cursors are kept**, which goes against the critic's "reset the outbox
  and cursors". Re-sending is harmless: the newer copy wins and tombstones are final. A
  reset would lose changes the old phone never uploaded, and the cursors still describe
  what the restored data contains. Only the last pulled head and the retry times are
  reset.
- ~~`PrefsInstallIdStore` is interim~~ (replaced in the review round below):
  `FileInstallIdStore.noBackup()` keeps the id in Android's `no_backup` folder and in
  iOS `Library/Caches`, which backups and device transfers leave out.

**Restore and import (critic E10).**
- Restore and import write with tracking off, then call `adoptLocalDataset()`. It queues
  every record and re-reads the whole account.
- A test replace-restores an old backup while signed in. Deletes made after the backup
  stay deleted, a newer edit beats the restored copy, sets logged after the backup come
  back from the cloud, and the restore creates no tombstone.
- A second test shows that the same restore with the triggers on would delete the
  workouts everywhere.
- A **daily write budget of 10,000 documents per device** spreads a bulk upload over
  days. A 16K-set import takes two days, and normal use never gets near it. It also caps
  the bill if a bug ever re-queued records forever.
- Blaze with a budget alert is still required before import ships (manual-steps.md).

**Accounts and consent.**
- `attach(uid, mode)` covers money.md §3.8:
  - `merge`: guest data joins a new or existing account, everything is queued, and the
    account is pulled;
  - `replaceLocal`: erase this phone's data and sign in.
- A database bound to another account reports `ownerMismatch` and never syncs into the
  wrong account.
- `detach()` cancels a running sync at its next step, then clears the account and keeps
  the data (roadmap U18). Before offering "Remove workouts from this phone", check
  `pendingCount()`.
- Consent:
  - nothing is read or written without a current `CloudConsent`;
  - every push merges the consent into `users/{uid}` (cloud-b's contract);
  - the profile uploads only with the body-data consent, and `enqueueBodyData()` queues
    it when that consent is given;
  - `purgeBodyData()` hard-deletes `meta/profile` when it is withdrawn.
- Not decided here: reconciling different consents given on two phones of one account.

**Not added: `fake_cloud_firestore`.** It resolves, but it downgrades `equatable`, which
`purchases_flutter` uses at runtime, from 3.0.0 to 2.1.0, for a dev-only helper. Instead:
- the adapter is kept thin;
- its document format, its error mapping and the Firestore `Timestamp` round trip are
  tested as pure functions;
- the exact write shapes and the paged query are tested against the real rules on the
  emulator.

**Tests** (`test/cloud/sync/`): the clock, the registry, the store contract, the fake's
rule enforcement and the document format, uploads, pulls, and multi-device convergence.
- A seeded randomized test runs three phones over random actions, 40 seeds by default.
  The phones have different clocks (one minutes slow, one hours fast). The actions:
  - log, edit, delete, finish, routines and library notes;
  - sign out and back in;
  - full, push-only, pull-only and concurrent syncs;
  - offline calls, lost acknowledgements, quota errors;
  - edits while an upload is in flight.

  Afterwards every phone must equal the cloud, nothing may be left queued or parked, and
  every set that was logged and not deleted (itself or with its session) must be on every
  phone. Nothing deleted may come back. Larger runs:
  `flutter test test/cloud/sync/sync_convergence_test.dart --dart-define=SYNC_FUZZ_SEEDS=4000 --dart-define=SYNC_FUZZ_STEPS=400`.
  That run (4,000 seeds of 400 steps) passed. Earlier runs found the two engine bugs
  described above.
- The test harness settles devices until a whole round moves nothing, instead of a fixed
  number of rounds, and prunes each device's own empty workouts between rounds, as the
  app's next launch would.

**For P9 proper on `main` (not done here):**
- The v7 migration (tables, triggers generated from `SyncSchema`, the backfills from
  money.md §3.4) and the SQLite `SyncStore`. It should pass `memory_sync_store_test.dart`'s
  cases.
- `LibrarySeed.applyTo` fills placeholder rows (`instructions IS NULL`).
- `pruneEmptySessions` gets the device guard, and `startSession` writes `device_id`.
- `SyncController` (an app-level lifecycle observer): sync on resume, push on pause,
  push 2 s after a set, sync on finish and every 10 minutes, `connectivity_plus`, and the
  status text. It reloads the stores in `report.changed` and shows the takeover,
  deleted-workout and routine-overwritten messages.
- Sign-in calls `engine.attach` (with the merge-or-erase sheet on `ownerMismatch`).
  Sign-out calls `engine.detach`, with "Remove workouts from this phone" offered only
  when `pendingCount()` is 0. ~~Account deletion detaches after the erase.~~ Corrected in
  the review round: deletion and consent withdrawal **detach first** (through
  `AccountController`'s `stopSync`), then erase, then delete.
- The "Remove N duplicate routines?" offer after a merge (money.md §3.8).
- ~~P7: the Auto Backup exclusion for the install id.~~ Done in the review round
  (`FileInstallIdStore.noBackup()`). The rest of the review round's handoff is listed
  there.

---

## P9 groundwork, review round: fixes after two adversarial reviews

Built on `cloud-groundwork`. Every finding was checked against the code first; all 24
were real (two pairs were the same bug reported twice) and are fixed below. No package
was added. Shared files: `main.dart` (two imports, the account, its link to Pro, its
provider and its post-frame start) and `settings_screen.dart` (the "Coming soon" teaser
replaced by one `CloudSettingsCard`: 3 lines in, 15 out).

**Release builds without a store key give nothing away.** `FakeBilling.isTestStore` is
true even with purchases off, and `salesOpen` used it, so a release build without a
RevenueCat key opened the 14-day preview before any Pro feature existed and wrote the
set-once `proPreviewStartedAt` to production. `Billing.simulatesSales` (true only for the
test store with purchases on, i.e. debug and profile) now opens sales and the preview;
otherwise only `featuresReady` does. The "Test store" note follows `simulatesSales`, so
a release build shows "Pro isn't on sale yet".

**Install id outside every backup (critic E9, finished).** The prefs store was backed up
with the database, so a real restore cloned the id and the mismatch check never fired.
`FileInstallIdStore.noBackup()` (`lib/services/cloud/install_id_store.dart`) writes a
small file instead:
- Android: `<data dir>/no_backup/` (`Context.getNoBackupFilesDir()`), the sibling of the
  `files` folder path_provider returns. Auto Backup and device-to-device transfer always
  skip it, whatever the rules say, so no manifest or `data_extraction_rules.xml` change
  is needed, and "Clear cache" doesn't touch it.
- iOS: `Library/Caches`, which iCloud and computer backups never include. The Keychain
  (this device only) would survive a full disk too, but needs a package or native code.
  If iOS empties Caches, the id is made again and the engine treats it like a restore: the
  queue is kept, and a workout in progress under the old id counts as another phone's
  until the user continues it here. Rare, visible, and nothing is lost.
- `PrefsInstallIdStore` is deleted. The E9 test now restores the database **and** the
  prefs onto a phone with an empty no-backup folder, which is what Android and iOS do.

**Phones whose clock is behind (two engine bugs).** `HybridClock.isFromTheFuture`
judged values by the device clock. On a phone two days slow, another phone's accepted
value plus one looked like the future and was lowered, so an edit was silently replaced
by the older cloud copy, and a delete that beat a newer edit was re-stamped and refused
forever inside one `syncOnce`. Now:
- "From the future" is judged against the newest server time the device has seen: the
  pull cursors, the last pulled head, and the head and documents read in the run. The
  server has certainly reached that time, whatever the phone's clock says.
- `SyncLimits.maxSendsPerRun` (3) caps how often one record goes up in one run. A
  refusal that keeps re-queuing itself is then recorded with backoff and counted in
  `rejected`, so a run always ends.
- The randomized test now runs four phones, one of them two days slow; without the fix
  it fails on 10 of the first 25 seeds. A run of 2,000 seeds × 300 steps passed.

**Sessions from before v7 have no writer.** A session with `writerDeviceId == null`
counts as this phone's (money.md's prune rule, `device_id IS NULL OR device_id = me`).
A legacy session pulled onto a fresh phone, whose download stopped before the sets,
could be pruned there and deleted everywhere with its sets. Fixed with one invariant:
**the cloud never holds a session without a writer.** `SyncEngine` fills in the
uploading device before a session's first upload (on the phone, and in the document), so
a null writer always means "made here and not uploaded", and the prune rule stays right.
`SyncSchema.isWrittenHere` is the one rule for the engine, `pruneEmptySessions` and the
"In progress on another phone" check. A v7 backfill was the alternative, but the
migration can't know the install id (it lives outside the database). The randomized test
now also makes writer-less sessions, drops the signal mid-download, prunes on "relaunch"
and fails if a phone ever prunes a workout it didn't start; without the claim it fails.

**Registry (critic E8).** Routine items gain `target_duration_seconds` and
`target_distance_m` (v6, P8's rebuild of `routine_exercises`), and `superset_group` is an
integer in both tables, as logging.md §2 defines it. The round-trip test covers them.

**Accounts.**
- `AccountStatus.needsReauth` (money.md §3.3, §3.8): the prefs key `account.uid` remembers
  the account this phone backs up to. It is set at sign-in and cleared only by sign-out,
  deletion or "Use without an account". A user stream that turns null while it is set is
  a lost sign-in (revoked or expired token, the account deleted or disabled elsewhere),
  not a sign-out: backup pauses, nothing local changes, and the account screen says
  "Sign in again to resume backup". `syncAccessDenied()` is for the sync controller: it
  reloads the user and flips to `needsReauth` when Firebase says the sign-in is gone.
- **Withdrawing consent** (money.md §3.9): "Turn off backup and erase the cloud copy"
  on the signed-in view, with a confirmation. The consent is cleared first (nothing
  uploads from that moment), sync stops, then the cloud copy is erased; the sign-in and
  the phone's workouts stay. If the erase is interrupted, `cloudErasePending` survives a
  restart and the screen offers "Erase now"; agreeing again cancels the pending erase.
- **Deletion order** (and the cloud-d handoff, corrected above): stop this phone's sync
  (`stopSync`, the merge passes `engine.detach`, which cancels a running sync through the
  epoch and clears the owner), erase the cloud copy, delete the account, then, only if
  asked and only once the account is gone, erase the phone's workouts. A test runs it
  against the real engine and the in-memory Firestore with a batch in flight and a sync
  started during the deletion: nothing is left. A second test shows the old order leaving
  documents that nobody can delete.
- **Other phones** still signed in to the account can write for up to an hour after the
  deletion, because ID tokens stay valid until they expire. No client-side flag can close
  that window once the head document is gone, so the choice is a server-side cleanup on
  Auth user deletion (manual-steps.md). The rules are unchanged.
- **Erased but not deleted** (money.md §3.3 "can resume"): if the account can't be
  deleted after the erase, `deletePending` survives a restart, backup stays off (nothing
  uploads into the erased account), the error says "Your cloud backup was erased, but your
  account still exists", and the screen offers "Finish deleting" or "Keep my account"
  (backup turns back on and the sync controller uploads everything again).
- The delete sheet links to **Manage subscription** (the Pro controller's management URL,
  or the store's page) and has **"Also erase workouts from this phone"**, off by default
  (money.md §3.3 steps 4-5). The switch shows only once the merge passes `eraseLocalData`
  (`AccountController.canEraseLocalData`): on this branch nothing could erase the phone, and
  the sheet must never say it did.
- The consent is cleared in memory before Firebase deletes the user, and the signed-out
  form follows the consent on file when it changes, so the box is never shown ticked after
  a deletion (Google's `disconnect()` runs after the user stream has already turned null).
- Every eraser call has a 30 s timeout, mapped to "No connection", and any other error
  becomes `unknown` instead of escaping `deleteAccount`.
- Password reset reads as success when Firebase answers `user-not-found` (enumeration
  protection off), so it never says "email and password don't match" or reveals accounts.
- "Try again" on the account screen calls `CloudBootstrap.retry()`, which runs a failed
  Firebase start again (or waits for one still running); `ready` alone never retries.

**Testable adapters.** `FirestoreDataEraser` runs its loop over `AccountDocuments` (page
of ids, delete a batch, delete the head) and `FirestorePreviewLedger` over
`PreviewRecords` (read, merge-write). The Firestore classes are now a few lines each, and
the loops are tested with fakes: several pages, an exact multiple of 400, a failure half-
way then a re-run, a commit that never answers, error mapping, the read-then-write race and
timeouts. `FakeSyncRemote` also serves `AccountDocuments`, for the deletion-with-sync test.

**The free promise at `/promise`** (roadmap §5.1, money.md §2.3): `FreePromiseScreen`
with the panel moved out of the Pro screen as `FreePromisePanel`. The Pro screen still
lists it in full and links to the page; Settings can link to it at the merge.

**Consent names every processor** (money.md §3.9): a line says that if the user buys Pro,
Google Play or the App Store and RevenueCat (in the US) handle the purchase and see an
account number, never workouts. The lawyer-review step covers it.

**Wired into the app.** `main.dart` provides one `AccountController.firebase` and starts it
after the first frame; `linkProToAccount` calls `pro.setUser(uid)` on sign-in, sign-out and
deletion (not on a lost sign-in, so a subscriber stays Pro meanwhile). Settings shows
"Back up & sync" and "Pro" rows (`CloudSettingsCard`). The old local account card and
"Log out" stay until the merge removes local auth.

**Set numbers on Finish** (money.md §3.6): `renumberSets` (`lib/services/cloud/set_order.dart`)
gives each exercise card 1..n in logging order (`logged_at`, then the old number, then the
id), the same answer on every phone. Main calls it on Finish.

**Deferred to P9 proper on `main`, with reasons:**
- Deleting `users`, `PasswordHasher`, `UserRepository`, the README's local test accounts
  and the password-hashing test. They belong to P1's `LegacyAuthMigration` on `main`
  (roadmap P1 keeps them "until P9"), and money.md §3.8 step 4 drops the table in the
  schema version after that migration, so v7 drops `users`. This branch has neither the
  migration nor v7; `SyncSchema.localOnlyTables` lists `users` until then.
- The read-only "In progress on another phone" view and "Continue here" (below).

**For P9 proper on `main` (added to the cloud-d list):**
- `SyncEngine(installIds: FileInstallIdStore.noBackup(), …)`.
- `AccountController.firebase(cloud:, prefs:, stopSync: engine.detach,
  eraseLocalData: () => engine.detach(eraseLocal: true))`; it is already provided in
  `main.dart`.
- `SyncController` follows `account.backupEnabled`: attach (merge) and sync while it is
  true, pause otherwise. On `SyncOutcome.accessDenied`, call `account.syncAccessDenied()`.
  Status text: "Backup paused: sign in again" while `account.needsReauth`.
- The body-data switch: off calls `engine.purgeBodyData(uid)`, retried until it succeeds;
  on calls `engine.enqueueBodyData()`.
- `pruneEmptySessions`: `(device_id IS NULL OR device_id = <this install>)` (the same as
  `SyncSchema.isWrittenHere`), `finished_at IS NULL`, `date < now − 1 h`, no sets.
- On Finish: `renumberSets` over the session's sets, written through the repository.
- A session in progress whose writer isn't this phone (`!SyncSchema.isWrittenHere`)
  opens read-only, "In progress on another phone" (a device name can come from the
  health document later), with "Continue here", which writes `device_id` = this install
  as an ordinary tracked edit. The first phone then gets `sessionsTakenOver`.
- Settings: link `FreePromiseScreen.push` next to the Pro row, and replace the local
  account card and "Log out" when local auth goes.


---

## Merge: cloud-groundwork into main (after P1)

`git merge --no-ff cloud-groundwork` on top of P1. The docs and `pubspec.yaml` were
resolved first; this entry covers `main.dart`, `settings_screen.dart` and the cloud
branch's "at merge" steps.

**`main.dart` follows P1, plus the cloud.**
- There is no local auth. The cloud branch's `AuthController`, `auth.restore()` and the
  demo `auth.signUp(...)` are dropped, because P1 deleted that flow (`DemoSeeder` names
  the lifter instead).
- `CloudBootstrap.start()` still runs first and isn't awaited. `ProController.create` and
  `AccountController.firebase` are built with the stores, and `linkProToAccount` links
  them. Neither is waited for.
- `appProviders(...)` gains `cloud`, `pro` and `account`. Those are all the cloud screens
  read (`AccountScreen`, `ProScreen`, `ProGate`, the account route's fallback).
- `startCloudAfterFirstFrame` runs `pro.start()` and `account.start()` from a post-frame
  callback. It is shared with the harness, so tests start them as the app does.

**The harness never touches Firebase or a store** (`test/support/harness.dart`):
- `UnavailableCloud` is a `CloudBootstrap` that always reports unavailable and prints
  nothing. A failing initializer would log a line in every widget test.
- The `AccountController` runs on `FakeAuthService`. Its readiness is separate from the
  bootstrap: the fake needs no Firebase, and tying it to the unavailable bootstrap would
  show "Backup isn't available" in every account test. `pumpApp(accountsReady: false)`
  acts like a phone where Firebase didn't start.
- The `ProController` runs on `FakeBilling` (US prices) with a `FakePreviewLedger`.
- Every fake runs on `clock.now()`, so it follows a `FakeClock`. They are linked as in
  `main` and disposed at tear-down. `AppHarness` exposes `cloud`, `auth`, `account`,
  `billing` and `pro`.

**Settings.**
- Both main's "Coming soon" teaser and the cloud branch's "Log out" (local auth) are gone.
- `CloudSettingsCard` ("Back up & sync", "Pro") sits under a "Backup and Pro" label just
  below "Your name": two rows, with no badge and no price. Hevy keeps Account and Manage
  Subscription at the top of Settings. The cloud branch had put the card at the bottom,
  where the old account card was.
- There is no separate free-promise row, which keeps Settings short. The Pro row says
  "what stays free", and the Pro screen lists the promise in full and links to `/promise`.
  This replaces the review round's "link `FreePromiseScreen.push` next to the Pro row".

**Back from the background** (cloud-c's resume step).
- `MainShell` observes the app lifecycle. On resume with the tabs on top, it calls
  `pro.refresh()`, then `pro.showStoreMessages(place:)` for the current tab. History is a
  never-place, so there it refreshes but shows no message.
- Only a real trip to the background counts: `paused` or `hidden`, then `resumed`. A
  system prompt (the rest-alert permission before the first workout) or Control Center
  only makes the app `inactive`, and coming back from that does nothing.
- The store can be slow (RevenueCat's `getCustomerInfo` is a network call). After the
  refresh, the shell checks again that it is mounted, that the tabs are still on top and
  which tab is showing, so a message never lands on a workout or on History opened
  meanwhile.
- "Tabs on top" stands for "no workout open", because the workout opens as a route over
  the tabs. If P3 adds a minimised workout bar, this check needs the session's state
  instead.

**Trends.**
- `ProPreviewBanner` is at the top of Trends. It shows only in the last two days of a
  preview the lifter started. It gained a `margin`, so it leaves no gap when hidden.
- `ProTrendsTile` isn't placed yet, for two reasons. cloud-c tied it to P3's `NudgeQueue`
  ("once that exists"). And it advertises Insights+, which hasn't shipped
  (`ProFeature.shipped` is empty), so it would be an unsolicited upsell for a feature
  marked "Coming soon".

**Left for P9 proper, as the cloud branch's own lists say:**
- the SQLite `SyncStore` and v7;
- `SyncController`, with `stopSync` and `eraseLocalData` passed to the account (until
  then the delete sheet doesn't offer "Also erase workouts from this phone");
- `renumberSets` on Finish;
- the "In progress on another phone" view;
- deleting `users`, `PasswordHasher` and `UserRepository`.

**Checked on builds.**
- `flutter build apk --debug` and `flutter build ios --simulator --debug` both succeed.
- On the iOS simulator, a fresh install opened on Welcome and then Home, with no sign-in
  and no paywall. Settings › Back up & sync showed the consent and sign-in, so Firebase
  started for real (not "unavailable"). Nobody signed in, so no account was created on
  the live project.
- Found while checking: a fresh iOS install shows the system notification prompt before
  the first frame. P1's own build (`da9e2bc`) does the same, so it predates the merge.
  It is handed off as a separate task.

**Docs.** Removed a duplicate "Judgement calls made while implementing the roadmap" line
that the docs resolution had left in the middle of this file.

**Review round.**
- **Nothing uploads yet, and the app says so.** Main has no v7 store and no
  `SyncController`, so a signed-in lifter's workouts stay on the phone. The account works
  (sign-in, consent, deletion, and Pro follows it), so Settings keeps the row rather than
  hiding it, and the copy tells the truth, as the Pro screen does with "Pro isn't on sale
  yet". `AccountController.backupUploads` is true only once the sync engine's `stopSync`
  is passed (the same pattern as `canEraseLocalData`), so P9 flips every line by wiring the
  engine, with no flag to remember. Until then:
  - Settings: "Free and optional. Backup starts in a later update", or the email with the
    same note once signed in;
  - the account intro says backup isn't switched on yet and nothing uploads until a later
    update;
  - the signed-in view shows "Backup isn't switched on yet" above the consent summary;
  - "Backup works while you wait", "keeps your phones in sync", "Backup pauses…" and
    "will back up once you sign in" are gone;
  - withdrawing reads "Withdraw my agreement to back up" instead of "Turn off backup".
  The consent text itself is unchanged: it describes what the backup stores, and it is the
  versioned text the lawyer review covers. A widget test fails if any of those claims
  shows while no engine is attached.
- **Settings shows where the account stands**, so a lost sign-in is visible without
  opening the account: the email when signed in, "Backup is off" when the consent was
  withdrawn, and "Sign in again" (with "to resume backup" once sync runs) after a lost
  sign-in.
- **Text colours on the cloud screens follow P1's tokens.** Error lines, the destructive
  text buttons and the delete sheet's button use `dangerText`; the Pro screen's payment
  problem and "Your plan" use `accentText`. `danger` and `accent` stay for fills, icons and
  outlines. `test/support/contrast.dart` (moved out of `contrast_test.dart`) checks the
  colour a text is really painted in, in every palette. `textContrastGuideline` alone (it
  samples the screenshot per semantics label) passed the Pro screen's old error colour.
- **Welcome is onboarding.** `ProGate.forbiddenScreens` gains `WelcomeScreen`, P1's only
  onboarding screen; the `Onboarding*` prefix stays for P5's pages.

---

## P6: Data ownership and polish (no migration)

Built on its own branch (`p6-data`) beside P2, P3 and the cloud merge, so new
code is in new files and the shared screens only gained a line or two each.

- **Two new dependencies.** `share_plus ^13.3.1`, the newest that resolves on
  the upgraded SDK (the roadmap's 12.0.2 pin is lifted by override 4), for
  the export's share sheet. `flutter_timezone ^5.1.1`, because the "Week
  starts on" default needs the IANA zone id (`Africa/Cairo` means Saturday,
  roadmap P6) and Dart only exposes abbreviations such as "EET", which
  several countries share. It needs no permission, and if it fails the
  default comes from the locale alone.
- **The full CSV adds `effort`** after `rpe`. `logging.md` §9.1 predates the
  Easy/Good/Hard rating, and a "full" export that dropped it would lose data.
  The columns for later schema (`workout_notes` and `superset_group` in v5;
  `tracking`, `duration_seconds` and `distance_m` in v6) are written empty
  now, so the layout won't change when they arrive. `workout_name` is the
  stored title (empty for freeform workouts) and `routine_name` the routine's
  current name. In the Strong format, Workout Name falls back to the routine
  and then to "Freeform workout". Weights go out to 3 decimals in kg and 2 in
  lb; the Strong format uses the Settings unit.
- **Row order:** workouts by start, then exercise cards in the order their
  first set was logged, then sets by set number with left before right.
  `logging.md` said "rowid", which gives the same order for straight sets and
  splits a superset's cards apart.
- **Strong's Set Order counts normal sets only**, as the reference parser in
  `tool/data/csvref` does. Failure sets are `F` and drop sets `D`, as
  `logging.md` §9.2 says, and both sides of a single-side set share one
  ordinal.
- **The codec decodes too.** `lib/utils/csv.dart` handles BOM, sniffing and
  quoted line breaks, so P7's importer can reuse it; decimal commas belong to
  the importer's number parsing. Dart's `utf8.decode` drops a leading BOM by
  itself.
- **`Isolate.run` is injected** (`BackgroundRunner`). Widget tests run the
  encoder in place, because work on another isolate never finishes under
  fake time, and one unit test uses the real `Isolate.run`. Sharing sits
  behind `FileSharer` (`SystemFileSharer` in the app, `FakeFileSharer` in the
  harness). `appProviders` gains `csvExport` and `eraser` (both required) and
  `fileSharer` (the system one by default).
- **`SessionRepository.getSessions()` leaves out Recently deleted**, and the
  new `getDeletedSessions()` lists those workouts. Hiding them by default is
  safer for every reader, including the ones the parallel phases add. One
  line of an existing test changed because of this: `database_test.dart`'s v4
  round-trip inserts a session that has a `deleted_at`, so it now reads that
  session back with `getDeletedSessions()`. Its assertion is unchanged.
- **What a delete means.** `HistoryStore.deleteSession` moves a finished
  workout to Recently deleted and deletes an unfinished one for good, so
  Home's Discard keeps its meaning. The session screen's discard and its
  empty-finish path call the repository directly and stay hard deletes.
  Deleting a workout's last set in History moves the whole workout, that set
  included, to Recently deleted, where it used to delete the set and then the
  workout. Restoring it gives back the workout as it was, and both sheets
  close with an Undo snackbar.
- **`StatsService` ignores `isDeleted` sessions** even when a caller passes
  them in. `HistoryStore` already filters them, so this is belt and braces.
- **The purge** runs at startup after `pruneEmptySessions` and removes
  workouts whose `deleted_at` is at least 30 days old
  (`SessionRepository.deletedRetention`); their sets cascade. The harness
  runs it too.
- **Entry points:** an icon in History's header (shown only while something
  is there), a Settings › Data row, and an Undo snackbar after each delete.
  The snackbar uses `persist: false`: Flutter keeps a snackbar with an action
  until it is dismissed, and Recently deleted is the lasting way back.
- **The demo seeds one workout in Recently deleted.** `layout_test`'s count of
  24 is unaffected, because `getSessions` hides it.
- **`sessionTitle` still ignores `WorkoutSession.name`.** That change is P3's
  (`logging.md` §2.6). Recently deleted uses the same title as History.
- **Erase all data (`DataEraser`).**
  - One transaction empties every registry table, children first (the
    registry's reverse order), then any other user table, and re-seeds with
    `DatabaseHelper.addSeedRows`. That function was extracted from
    `_onCreate`, so an erased phone matches a fresh install row for row (the
    test compares them). Edits to library rows (notes, photos, single-side)
    reset because the rows are seeded again.
  - It then deletes the machine photos and clears every preference. If the
    library was applied it keeps `library.assetVersion`, so the next launch
    doesn't apply it again. Last, it runs the registered steps.
  - `addStep(name, step, {beforeDatabase})` is the hook list. At merge, P2
    registers clearing the Hive `favorites` and `progress_photos` boxes and
    the progress-photo folder, and sync registers a `beforeDatabase` step that
    stops it pushing what follows, so erasing the phone never deletes
    anything in the account.
  - A failed `beforeDatabase` step stops the erase before anything is lost.
    Failures after the database step are collected into an
    `EraseIncompleteException`, and every remaining step still runs.
  - The demo-image cache stays: it holds the public library's images, not
    the lifter's data, and keeps demos working offline.
- **The erase UI.** The lifter types ERASE (any case, trimmed) to confirm.
  Afterwards the stores reload, the app returns to the root, and Welcome
  shows. `SettingsController` now reads its fields in `_read()` so that
  `reload()` can reuse it; `TrainingProfile.reload()` only notifies. There is
  no success snackbar: during Welcome's crossfade two Scaffolds show it at
  once, which is a Hero clash, and Welcome already says enough. A partial
  erase shows a dialog instead.
- **Custom exercises.**
  - Only custom exercises can be edited, because library names belong to
    the asset and its refresh. `LibraryStore.updateCustom` (logging.md
    §13.1) changes the name, muscle group and equipment: the name is
    trimmed, 1 to 80 characters, and re-sorts the list; another custom
    exercise's name (any case) is refused with
    `DuplicateExerciseNameException`; a library exercise's name only warns
    in the form ("The library has a Back Squat"), since a lifter may mean
    their own variant. The edit is how an import's guessed muscle group
    (Chest when it couldn't tell) gets fixed.
  - Hide sets `archived_at`. `LibraryStore.search` (the library and the
    picker) leaves hidden exercises out; `all`, `byId` and `find` keep them,
    so History, routines and charts still show them. The library gets a
    "Hidden (n)" chip after the muscle chips (not in pick mode) for finding
    and showing them again. The UI hides custom exercises only, as the
    roadmap scopes it.
  - Delete is blocked while any workout (Recently deleted included, since it
    can still be restored), routine or goal uses the exercise. Goals count
    because `goals.target_exercise_id` cascades and would silently delete the
    goal. The check and the delete share a transaction, and `ON DELETE
    RESTRICT` still backs them. The blocked dialog offers Hide. The actions
    are a ⋮ menu in the details sheet's header (`CustomExerciseMenu`, with
    a "More for <name>" tooltip), as in Hevy's exercise header and
    logging.md §13.2: Edit…, Merge into…, Hide from library (or Show), and
    Delete in the danger colour.
  - Trends' goal picker leaves hidden exercises out, keeping one a goal
    being edited already has. P2's replacement picker must do the same.
- **Week start.** `SettingsController.weekStart` (`settings.weekStart`, a
  `DateTime.weekday`) defaults to `WeekStart.deviceDefault()`: `Africa/Cairo`
  gives Saturday; otherwise a CLDR region table gives Saturday or Sunday, and
  Monday everywhere else (the Maldives' Friday start becomes Saturday). The
  default isn't stored until the lifter picks a day, so it follows the phone.
  The setting reaches `startOfWeek`, `weeklyVolume`, `sessionsInWeekOf`,
  `goalProgress` and `groupSessions` (each defaults to Monday, so the
  existing tests pass unchanged), and from there History, Home and Trends.
  The control's labels shorten to Sat, Sun and Mon when the measured full
  names don't fit.
- **`startOfWeek` builds the date from the calendar**
  (`DateTime(y, m, d − back)`). The old `subtract(Duration(days: …))` landed
  on 23:00 when a daylight-saving change fell inside the week, and the
  session then dropped out of its weekly bucket. Egypt has had DST again
  since 2023. A test checks every day of two years for each start day.
- **480 dp.** `kFormMaxWidth` lives in `layout.dart`. `showGlassSheet`
  went from 640 to 480, which covers the forms that open in a sheet: new
  exercise, new goal, edit set, edit exercise and export. The new dialogs
  (typed erase) size to it as well. The routine builder, a form screen,
  passes it to `GlassScaffold.maxWidth`, and the Settings name and
  body-profile cards keep their fields to it with
  `GlassPanel.contentMaxWidth` while the card spans the column, so the
  cards still line up with the rest of Settings. A 1024 × 768 test checks
  each. Welcome is unchanged: it is shared with the cloud merge. (A
  `FormWidth` widget was dropped: nothing needed it.)

## P7 (data): schema v5 and Strong/Hevy import

Built on `p6-data` with P6. This track owns the v4→v5 migration; the UI
for supersets, workout notes and folders comes later on main.

- **Schema v5 is generated from the registry**, like v4: new tables, then
  every `since: 5` column in registry order, then the new indexes. Every
  new column is nullable, so there is no backfill. `test/db/fixtures/
  schema_v5.dart` freezes it, and the parity tests now run v1, v3 and v4
  to the latest version against a fresh install. `IndexDef` gained `unique`
  and `where` for the partial unique index on `(import_source,
  import_key) WHERE import_key IS NOT NULL` (partial indexes need SQLite
  3.8.0, which Android 5 has).
- **One table more than the roadmap lists: `import_batches`.** Undo has to
  know what a run created besides workouts (the custom exercises and the
  routines from frequent titles) and when it ran, and that belongs next to
  the rows it describes rather than in preferences: it is erased, backed up
  and (later) synced with them, and it is written in the same transactions.
  `workout_sessions.import_batch` references it `ON DELETE CASCADE`, so
  deleting a batch removes its workouts and their sets; Undo still runs the
  roadmap's `DELETE FROM workout_sessions WHERE import_batch = ?` first.
  The created ids are JSON lists read by Dart (no JSON1, as with
  `set_rest_seconds`). The table is in the registry, so the cloud merge's
  sync registry sees it.
- **Vocabularies live in Dart.** `import_source`, `exercise_aliases.source`
  and `import_batches.source` only CHECK that they aren't empty
  (`ImportSource` holds `strong`, `hevy`, `workout_tracker`). A CHECK can't
  change without rebuilding `workout_sessions`, and another importer is
  likely. `import_key` and `import_batch` CHECK that `import_source` is set.
- **`exercise_aliases`** is `(source, external_name COLLATE NOCASE,
  exercise_id)` with that pair as the primary key, cascading from the
  exercise (logging.md §2.3). A second partial index covers
  `import_batch`, for Undo and the batch list.
- **`routines.folder TEXT` is in v5** (hevy-reference H15 defers user
  folders to the P7 migration): the folder's name, NULL for "My routines",
  with a CHECK that it isn't blank. A text column needs no table and no
  join, and the folders UI can still add an order later without a
  rebuild. Until that UI exists it stays NULL; a backup carries it.
- **`file_selector ^1.1.0`, not `file_picker`.** logging.md names
  file_picker; file_selector is the Flutter team's own plugin, adds four
  packages here (its desktop parts already came with `image_picker`) where
  file_picker adds seven, and also uses the Storage Access Framework on
  Android (no storage permission) and the Files picker on iOS. It sits
  behind `DocumentPicker` (`FakeDocumentPicker` in the harness). Every file
  type is offered, because a CSV from Drive or mail often arrives as
  `text/plain`; the parser decides from the header.
- **Parsing follows `tool/data/csvref/workout-csv.ts`** (formats, set kinds,
  0 as "not tracked", grouping, sorting) and adds what logging.md §11 asks
  for beyond it: Strong 6's units in the header (`Weight (kg)`,
  `Distance (meters)`, `Duration (sec)`), `Workout #` grouping that is
  never the title, AM/PM and full month names in Hevy dates, the first
  unreadable date in the error, and our own full export. Strong rows
  noted "Left side" / "Right side" (our Strong-compatible export) become
  the two sides of one set. Parsing runs in `Isolate.run` (injected, as in
  the exporter); matching and writing stay on the main isolate.
- **Sets without reps can't be stored until v6** (`actual_reps > 0`).
  Timed, distance and weight-only sets are written into the workout's notes
  ("Sets without reps, kept as a note: Plank: 1:00"), and a workout with
  nothing else is left out and counted. Re-importing after v6 adds those
  workouts, but not the timed sets of workouts already imported: P8's v6
  work should match existing `import_key`s and add only the missing sets.
- **Workout notes** take the other app's workout notes, then its exercise
  notes as "Bench Press (Barbell): …", then the sets without reps. Strong
  keeps notes per set: every distinct one is kept with its sets' numbers
  ("Set 2: paused · Sets 4, 5: belt on"), and the text of a Strong "Note"
  row joins its exercise's note instead of being skipped. History's
  workout detail shows the notes, selectable, under the header.
- **`logged_at` is the workout's start** for Strong and Hevy sets (§11.5
  said NULL): v4 backfilled unknown times the same way, and "last time"
  orders by it. Our own export keeps each set's time.
- **Weights are converted to kg without rounding**, so 225 lb shows as 225
  lb again. A unitless (Strong classic) file asks "kg or lb?", defaulting
  to the Settings unit with a sample set; distances follow (km with kg,
  miles with lb).
- **Limits:** a set with more than 999 reps or 2000 kg is skipped as a
  typo, an RPE outside 1–10 is dropped from its set, and each is counted
  in the report.
- **Matching order:** our export's exercise id, then a saved alias, the
  exact name (case, punctuation, plurals, spacing and word order aside),
  `kKnownAliases` (105 Strong/Hevy names, each checked against the
  asset), "Name (Equipment)" read as "Equipment Name", then a score on the
  words in common. A saved alias comes before the exact name because it is
  the lifter's own choice. A fuzzy match is accepted without review only
  when it has every word, no extra ones, the right equipment and a clear
  lead; otherwise it is preselected as "Check". The matcher is its own
  file because §6's library search belongs to P2.
- **Assisted guard without a tracking column:** an "(Assisted)" name only
  meets exercises whose name says "assist" (known aliases and guesses
  alike); an exact name or a saved alias still wins. The review warns that
  the weight is assistance.
- **Aliases** are saved for every choice the matcher wouldn't make by
  itself (not for exact names or unchanged aliases), per source, and a
  file from one app falls back on what was learned from the other. Our own
  format saves none: its names are ours.
- **Our own full export imports too** (§9.4's round trip). Workouts keep
  their ids, so importing a phone's export back into that phone adds
  nothing, and a custom exercise keeps its id on another phone. A
  `seed-` or `fedb-` id the library doesn't have becomes a new id.
- **Dedupe:** a workout whose key is already here, Recently deleted
  included, is left alone. The key is
  `<source>:<local start>|<title>` (logging.md §11.5); two Strong 6
  workouts in the same minute with the same title but different numbers
  get `|2`. Each chunk re-checks keys inside its transaction.
- **Routines from frequent titles:** titles with 3 or more workouts in the
  file, except ones that only say when ("Morning Workout"). Each routine is
  built from the latest imported workout with that title (the most
  frequent weight × reps of its working sets, the heavier on a tie; its
  warm-up count; rest from `TrainingProfile.restFor`; superset groups only
  for neighbouring members) through `RoutineRepository.save`, then the
  roadmap's `UPDATE workout_sessions SET routine_id=? WHERE import_batch=?
  AND name=?`. A routine with that name already is used instead. The
  option is on by default and lists the titles; a stopped import makes no
  routines.
- **Undo** removes the batch's workouts, then the routines it created
  unless a workout logged since uses one, then puts back the aliases it
  learned, then the custom exercises it created unless anything uses one,
  then the batch, in one transaction. The batch records each alias it
  saved with the exercise the name meant before
  (`import_batches.learned_aliases`, JSON like the id lists): Undo deletes
  a new one and restores a replaced one, unless something changed it
  since. A wrong match is the likeliest reason to undo, so importing the
  file again asks about it instead of marking it "Matched".
  The report has Undo, and the import screen lists earlier imports with
  Undo. A run that wrote nothing keeps no batch.
- **Progress and Stop:** 100 workouts per transaction, with
  `onProgress` awaited between chunks. Stop ends after the current chunk;
  what was written stays (and can be undone), and importing the file again
  adds the rest. Leaving the screen is blocked while it runs; back from the
  review returns to the start page.
- **The review** lists each exercise of the new workouts (most sets
  first) with Matched / Check / New, always as an icon and a word, and
  filters "Needs check (n)" and "New (n)". A row opens a sheet with the
  suggestions, a library search and "Create a new exercise" (name, group,
  equipment) rather than `ExerciseLibraryScreen`, whose pick mode is
  multi-select and which P2 is reworking. Exercises with only timed sets
  aren't listed: their sets go into the notes, so there is nothing to
  match, and none is created for them.
- **The entry points:** Settings › Data › "Import from Strong or Hevy", and
  a "Coming from Strong or Hevy?" text button on Welcome (`kImportPrompt`,
  `openWorkoutImport`), one self-contained widget so the cloud merge's
  Welcome can keep it. After the import the lifter is back on Welcome:
  "Start training" still comes next. P5's onboarding reuses the same pair.
- **Imported workouts show their own title in History.** One line in
  `sessionTitle` uses `WorkoutSession.name` when the workout was imported;
  P3 makes every workout do so.
- **The full CSV export now fills `workout_notes` and `superset_group`**,
  and the Strong format's Workout Notes, from the v5 columns.
- **The full CSV gained an `occurrence` column** after `equipment`
  (logging.md §9.1 fixed the header without it). Without it the importer
  grouped our own rows by exercise id, so a workout with the same
  exercise twice came back as one card with two "set 1"s, and deleting
  one deleted both. Our own rows now group by (exercise id, occurrence);
  a file from before the column starts a new card when a set number (and
  side) repeats.
- **The demo's first week is marked as a Strong import** (one batch, notes
  on its first workout), so the import screen has an earlier import to show
  and undo. The workout count `layout_test` checks is unchanged.
- **Existing tests changed on purpose:** `migration_test.dart` expects
  migrations 2–5 and version 5, reads the upgraded version from
  `DatabaseHelper.schemaVersion`, names its parity tests "→ latest", and
  its ADD COLUMN rule no longer mistakes a CHECK's `IS NOT NULL` for a
  `NOT NULL` constraint. `data_eraser_test.dart` fills the v5 tables, checks
  that every registry table had a row, and expects 3 sessions where it had
  2. Its "fresh install" comparison opened a second in-memory database,
  which sqflite hands back as the same one, so it compared the database
  with itself; it now opens a file (and the harness comment says so).

## P7 (data): backup and restore, exercise merge, routine sharing

- **The `.wtbackup` file is a zip, through `archive ^4.3.0`** (logging.md
  §12.2 said gzip JSON). Photos then travel as files, written into the zip
  one at a time, instead of as base64 inside one JSON string held in
  memory with everything else. `archive` is pure Dart and is what
  `flutter_tools` itself uses; it adds two packages (`archive`, `posix`;
  `posix`'s FFI is only reached by extracting to disk, which the app never
  does). Layout: a `format` entry stored first (EPUB's `mimetype` trick, so
  a download cut short reads as damaged rather than "not a backup"), the
  sections' entries, then `manifest.json` with each entry's SHA-256 and
  size. The checksums matter: archive 4.3 doesn't check the zip's CRCs (the
  code is commented out). Entry names are checked against "zip slip", and
  a zip claiming more than 1 GiB is refused before unpacking.
- **Sections are a registry** (`BackupSection`, `BackupService.addSection`):
  the database (required, restored first), the portable preferences and
  the machine photo folder. P2's two Hive boxes plug in as
  `JsonBackupSection`s and its progress photo folder as a
  `DirectoryBackupSection` at merge, with no format change. A backup
  without a section leaves that part of the phone as it is; a section this
  build doesn't know is skipped and named in the summary. Each section has
  its own version; a newer one is refused like a newer schema.
- **The database section is generated from the schema registry**: every
  table as columns plus rows in rowid order, so the format follows
  `schema.dart` with no per-table code. Every registry table must have a
  `TableBackupPolicy` (a test checks), so a migration that adds a table
  decides whether it travels. `users` stays behind (password hashes,
  §12.2). The cloud merge lists its sync bookkeeping tables as excluded and
  `workout_sessions.device_id` as a device-local column.
- **Library exercises are backed up whole, but restore only the lifter's
  columns.** A restore adds library rows the phone lacks (a backup from a
  phone with a newer library) and copies notes, photo, single side, hidden
  and weight step onto the rest; the name, instructions, images and
  metadata stay the phone's library's. "The lifter's columns" are every
  column except `BackupTables.libraryColumns`, so a later user column
  travels without a code change. Library rows the backup doesn't have lose
  the lifter's nullable columns (Replace means the phone becomes the
  backup).
- **Preferences are allow-listed** by prefix (`settings.`, `training.`,
  `profile.`). Left out: `rest.permissionAsked` (this phone's prompt),
  `library.assetVersion` (this phone's library), `auth.*` and `data.*`
  (this phone's backup date). A key no group claims never enters a backup
  and is never overwritten by one, so the cloud merge's `account.*` and
  `consent.*` stay put unless added on purpose.
- **Device-local ids never travel.** The cloud merge keeps the install id
  in the no-backup folder (Android `no_backup`, iOS `Library/Caches`),
  outside the database and the preferences, so no backup file can carry
  it, and Auto Backup can't either. Sync registers `BackupService.addStep`s:
  one before a restore (pause uploads; a failure stops the restore) and one
  after (mark the restored rows for upload).
- **Replace and Merge** (§12.3). Merge adds what the phone lacks, by id,
  and keeps every row it has: a workout or routine this phone has keeps
  its own children (`BackupTables.containers`), so a workout never mixes
  two phones' sets; a workout this phone has under another id (its import
  key) stays out with its sets; the backup's unfinished workout stays out
  while one is open here; preferences and photos already here are kept.
  Both write a safety copy first. "Merging into the phone it came from
  ignores every duplicate" is a test.
- **The dry run checks everything before the safety copy**: container,
  schema and section versions, checksums, known tables and columns, value
  types, columns the backup's schema must have, duplicate ids, and every
  link (the `REFERENCES` in the registry, a library exercise on this phone
  counting as a target), naming the row. Only CHECKs are left to SQLite: a
  row it refuses rolls the whole restore back, naming the table.
- **Safety copies** go to `documents/backups/pre-restore_<time>.wtbackup`,
  the newest 3 kept, and are listed on the screen so going back is a tap.
  If the copy can't be written, nothing is restored. "Erase all data"
  deletes them (they are the lifter's data) and the last backup date.
- **Row upgraders exist but are empty at v5**, the first schema with
  backups. P8's v6 must register its backfills in
  `DatabaseBackupSection.upgrades` (rows from a v5 backup lack the new
  columns, which otherwise take their defaults).
- **The weekly local copy and the Home nudge** (§12.4).
  `BackupService.writeWeeklyCopyIfDue` runs 20 seconds after launch, off
  the first frame: when the newest copy in `documents/backups/weekly/` is
  7 days old or there is none, it writes one and keeps the newest 4. An
  empty phone writes none. Weekly copies are listed and open like any
  backup, are kept out of iCloud with the safety copies, and are erased
  with them. The nudge (`BackupNudge`, one self-contained card at the top
  of Home so P2's Home can keep it) shows from 10 workouts when no backup
  file was made for 30 days; Not now hides it for 30 days. Only a file the
  lifter shared counts, not a weekly copy, which stays on the phone.
- **One screen, not two sheets.** The summary is a three-column table that
  needs room at text scale 1.3, and the safety copies list goes under it.
  Settings › Data gets one row, "Back up and restore", which shows the last
  backup's date. Welcome is shared with the cloud merge, so it has no
  "Restore from a backup" yet; `openBackupScreen` is there for onboarding.
- **A restore doesn't reach a workout's live screen.** On this branch a
  workout covers the whole app, so Settings can't be opened during one;
  the summary warns when an unfinished workout would be replaced. P3's
  minimise (on main) must end or block the live workout before a restore.
- **Android Auto Backup uses an include list** (`data_extraction_rules.xml`
  for API 31+, `backup_rules.xml` below): the database,
  `FlutterSharedPreferences.xml` (not the notification plugin's file of
  scheduled alerts) and `app_flutter/machine_photos`. An include list leaves out
  new storage until it is added on purpose, as the backup file does, and
  keeps a large photo folder from pushing Auto Backup past its 25 MB quota,
  above which it stops. §12.5 named `file/app_flutter/…`, but
  path_provider's documents folder on Android is `app_flutter` beside
  `files`, which is the `root` domain.
- **iOS exclusions are set natively**: a `workout_tracker/backup_exclusion`
  method channel in `AppDelegate.swift` sets `isExcludedFromBackup` on
  `Documents/demos` (downloadable again; Apple's storage guidelines) and
  `Documents/backups` (copies of what is backed up already), called at
  launch through `PlatformBackupExclusion`. Moving the folders to
  `Library/Caches` instead would let iOS empty the safety copies.
- **Exercise merge** (`ExerciseRepository.mergeCustom`, §13.1): only a
  custom exercise merges, into any other. Sets move (numbered after the
  kept exercise's in a workout with both; left and right stay a pair),
  routine slots move (dropped where the routine had both, the order closed
  up), goals and aliases move, and the name an import created it under
  becomes an alias for that source, so importing the file again matches;
  the import's Undo stops looking for it. Notes and the photo carry over
  when the kept exercise has none, else the photo file is deleted. Goals
  aren't de-duplicated: two targets on one exercise are both kept, rather
  than one silently lost. Blocked while an unfinished workout uses it (its
  sets or its routine), and left out of the details sheet when that is
  opened from a workout (found through the opener's
  `ActiveSessionController`) or from the routine builder (an
  `ExerciseHolderScope`), whose screens hold the exercise's id: a merge or
  delete from there left a builder draft pointing at nothing, invisible,
  and Save then failed on the foreign key.
  `LibraryStore.addMergeListener` lets P2's favourites box re-point ids.
- **The target picker reuses the import's matcher** for "Closest names",
  then a library search; a confirmation names what moves.
- **Routine sharing** (`lib/services/routine_share.dart`): a `.wtroutine`
  JSON file, or a message for chat apps (the routine as readable lines,
  then `wtr1:` + gzipped JSON as base64url + a closing `.`, which base64url
  never contains, so text a chat app adds after it is ignored). Weights
  stay out unless "Include my weights" is on, as in Hevy. Adding resolves
  each exercise by our id (library ids are the same on every phone), then
  by the import matcher's no-review matches only; anything else becomes a
  custom exercise with the sharer's name (never a guess; merge fixes a
  duplicate later, history and all). Values are brought into range, so a
  hand-edited file can't hit a CHECK. Entry points: a routine's ⋯ › Share,
  and Settings › Data › "Add a shared routine" (`showAddSharedRoutine` is
  for P2's Routines tab). Opening a `.wtroutine` straight from Files or a
  chat app needs an Android intent filter and an iOS document type:
  deferred.
- **`FileSharer` gained `shareText`** for the message; the harness's fake
  records it.

## P6 and P7 (data): review fixes

Two reviews of the uncommitted track. The entries above were corrected in
place where a fix changed them (480 dp, custom exercise edit, the ⋮ menu,
the Trends picker, `routines.folder`, notes, Undo and aliases, the Welcome
entry, `occurrence`, Merge, the weekly copy and nudge, Auto Backup, the
exercise holder). New calls:

- **A share sheet closed without a target is not a backup.**
  `FileSharer.shareFile` and `shareText` return a `ShareOutcome` from
  share_plus's `ShareResult`: `shared`, `dismissed`, or `unknown` (the
  platform can't tell, e.g. some Android targets). Only `shared` and
  `unknown` record `data.lastBackupAt`; `unknown` words its snackbar as
  "handed over. Check that it was saved." A dismissed export keeps its
  sheet open, and a routine shared nowhere doesn't say "Shared".
- **Device-local preferences and Auto Backup.** Android backs up a
  preferences file whole (the rules can include a file, not keys), so
  `rest.permissionAsked` would come back on a new phone and its
  notification prompt never show. Splitting the preferences into a second
  file would mean a second store beside `shared_preferences`; instead
  `InstallMarker` keeps a marker file where no backup reaches (Android
  `files/`, outside the include list; iOS `Library/Caches`). At launch, an
  install without one forgets `InstallMarker.deviceLocalKeys` and writes
  it. An install upgrading to this build has no marker yet either, so it
  asks for the notification permission once more (the system answers at
  once when it was granted); if iOS empties its caches, the same. The
  `.wtbackup` file leaves the key out through `PreferencePolicy`.
- **Erase empties the temporary folder** (`TemporaryFiles`, an erase step):
  share_plus keeps every shared file in `cache/share_plus` until the next
  share, and file_selector copies each picked file to `cache/<uuid>/`, so
  the last backup or CSV survived an erase. Nothing the lifter keeps lives
  in that folder. `SystemDocumentPicker` also deletes its copy once the
  bytes are read, only when the path is inside the temporary folder.
- **A storage registry guards later storage** (`AppStorage`,
  `lib/services/app_storage.dart`). Each place the app keeps files or a
  Hive box outside the database and the preferences is a `StoredData`: its
  erase step, its backup section and Auto Backup path, or why it is left
  out. `AppStorage.register` adds the erase steps, and `main` and the test
  harness both call it. `app_storage_test.dart` scans `lib/` for
  path_provider folders and Hive boxes and fails on any file without an
  entry, and on an entry whose step, section or Auto Backup line isn't
  registered. P2's boxes fail it until wired; the merge checklist in
  `manual-steps.md` names every hook. `main` no longer looks up the
  documents folder itself: the iOS exclusion takes `DemoService.directory`.
- **Counts below 1 are "not tracked".** A reps (or seconds) value under
  0.5 rounded to 0 and hit `actual_reps > 0` mid-import, rolling its chunk
  back and stopping the rest. The parser now returns null below 1, so the
  set goes to the notes or is reported as empty.
- **Workouts with only timed or distance sets are counted apart.** Their
  sets were counted as "kept in the workout's notes", but such a workout is
  left out whole. The review and the report now say "N workouts with only
  timed or distance sets can't be imported yet", and the sets kept in notes
  aren't in the "Left out" total.
- **An unknown length shows "—"**, not "0 min" (logging.md §11.5), in
  `formatWorkoutLength`, so History, its detail and Recently deleted agree.
- **Dates in another language** (logging.md §11.7): the error gets a "How
  to export in English" button that opens an in-app sheet with the steps,
  which works offline; there's no web help page to link to.

---

## Merge: p6-data into main (P6 and P7 data, after the cloud merge)

`git merge --no-ff p6-data` on top of the cloud merge. Seven files conflicted; the rest
merged cleanly. This entry covers the conflicts and the hooks the data track left for
the cloud ("Merge checklist" in `manual-steps.md`).

**Conflicts.**
- `decisions.md` and `manual-steps.md`: both sides only appended after P1. Main's cloud
  sections come first (merged at 07:27), then p6-data's (committed at 14:12), then this
  entry. Nothing was in both.
- `pubspec.yaml` is the union: main's `firebase_core`, `firebase_auth`, `cloud_firestore`,
  `google_sign_in`, `purchases_flutter` and `url_launcher`, and p6-data's `share_plus`,
  `flutter_timezone`, `file_selector` and `archive`. No constraint changed.
  `pubspec.lock` was regenerated with `flutter pub get`, starting from main's lock. It
  added only p6-data's 11 packages, at the versions p6-data had locked, and no shared
  package moved.
- `main.dart`: one `appProviders()` with both sides' providers. From main: `cloud`,
  `pro` and `account`. From p6-data: the CSV export, the eraser, the file sharer, the
  importer, the document picker, the backup and the routine files. `CloudBootstrap`
  still starts first. p6-data's `purgeDeleted`, install marker and week-start default
  keep their places, and `startCloudAfterFirstFrame` still runs after `runApp`.
- `test/support/harness.dart`: one harness with both sets of fakes, and `AppHarness`
  exposes both. Cloud and billing still run on fakes (`UnavailableCloud`,
  `FakeAuthService`, `FakeBilling`), next to `FakeFileSharer`, `FakeDocumentPicker` and
  `runInPlace`.
- `settings_screen.dart`:
  - The first column has the name, then "Backup and Pro" (`CloudSettingsCard`), as on
    main.
  - The second column has Preferences (with "Week starts on"), Body profile, then
    p6-data's Data section.
  - p6-data's "Coming soon: Cloud sync & AI coach" teaser is gone, as main's was: the
    cloud rows are there now.
  - "Back up & sync" (the account) and "Back up and restore" (a file) sit in different
    sections, and their subtitles tell them apart.

**The sync registry at v5.** The coverage test (critic E8) failed on the merge until
each new table and column was placed:

| v5 | Sync | Why |
|---|---|---|
| `workout_sessions.import_source`, `.import_key` | yes (already listed) | Re-importing a file on any phone adds nothing (`idx_workout_sessions_import`) |
| `workout_sessions.notes`, both `superset_group`s | yes (already listed) | The lifter's data |
| `routines.folder` | yes: new field `folder`, `since: 5` | The lifter's data, last writer wins with the routine. The rules don't list entity fields, so they don't change |
| `workout_sessions.import_batch` | **no** (it was listed): local-only column | It references `import_batches(id)`, which is local-only. On another phone the deferred foreign key would refuse the workout at commit. The engine would then skip that document and park its sets forever |
| `import_batches` | no: local-only table | The importing phone's undo log. Undo runs there, and its deletes reach every phone as tombstones |
| `exercise_aliases` | no: local-only table | Import matching memory, keyed by name rather than a UUID. cloud-d expected this. Syncing it would need a new collection and a rules deploy |

The goal's rule text changed too. An exercise merge points `goals.target_exercise_id` at
the merged exercise, so goals do get edited. The engine already treated them as last
writer wins.

**Recently deleted.** It stays as main's registry had it. `deletedAt` is a synced
field: last writer wins, and it isn't sticky. So a deleted workout shows in Recently
deleted on every phone, and any phone can restore it. "Delete for good" and the 30-day
purge are hard deletes, which v7's triggers turn into tombstones, and deletes are final.
Pushing a tombstone at the soft delete would close the 30-day window at the next sync.

**Erase all data with sync.** `AppStorage.register` takes the engine as `sync:` and
registers a `beforeDatabase` step: `engine.detach(eraseLocal: true)`.
- A running sync stops at its next step.
- The engine drops its whole record of this phone without sending anything: queue,
  tombstones, cursors, parked documents and the account binding.
- It keeps the device id and the clock, so erasing the phone never deletes anything in
  the account.
- Changes that hadn't gone up are erased with the phone. The confirmation already says
  the erase can't be undone.
- `stopSync` or a plain `detach()` would not be enough. Tombstones are recorded guest or
  not, and the next sign-in queues all of them. A test shows a tracked erase would then
  delete the account's workouts.
- After the erase, P9's sync controller attaches again while `backupEnabled`, which is
  a full download, as when a fresh install signs in.

**Restore with sync.** One step after the sections: `adoptLocalDataset()` (critic E10).
It runs after a replace and after a merge. It queues every record and resets the cursors
and the last pulled head. Without it, restored rows that never reached the account
would never go up, and the account's newer copies would never come back down.

There is no step before the restore, although the data track's checklist planned one
("pause uploads"):
- the database section restores in one transaction;
- `adoptLocalDataset` is one of the engine's exclusive operations, so it runs after
  any sync in flight;
- whatever that sync did is then read again and merged by the usual rules.

If the adopt fails, the restore reports it as the "sync" step.

**Main has no engine yet**, so `main.dart` and the harness pass no `sync:` and nothing
changes on a phone today. `test/cloud/sync/erase_restore_sync_test.dart` wires the
real `DataEraser` and `BackupService` through `AppStorage.register` to a `SyncEngine` on
`MemorySyncStore` and `FakeSyncRemote`. With the steps removed, three of its five tests
fail.

**What the erase keeps of the cloud's preferences.** p6-data's `prefs.clear()` would
also have wiped main's `account.*`, `consent.*`, `pro.*` and `upsell.*` keys. The
Firebase sign-in lives in Firebase's own storage, which the erase never touches, so
clearing those keys would have:
- left a signed-in account without its consent, a state no flow creates;
- dropped a cloud erase or deletion the lifter asked for and that hasn't finished
  (`cloudErasePending`, `deletePending`);
- let an erase restart the once-only Pro preview.

`DataEraser.keepPreferences` now takes prefixes, and `AppStorage.keptPreferences` keeps
`account.`, `consent.` and `pro.`, each with its reason. `upsell.*` and everything else
still go. The erase doesn't sign out: it leaves the account alone, as it leaves the
cloud. While an account is attached, the confirmation adds "Your account isn't touched:
nothing in it is deleted."

**Backups and the cloud's keys.**
- `PreferencePolicy` claims none of the cloud's prefixes, so no `.wtbackup` carries them.
- `InstallMarker.deviceLocalKeys` is unchanged, for these reasons:
  - `account.uid` travels in Auto Backup with the database it describes. A restored
    phone asks to "Sign in again", which is right, since its data is that account's.
  - The consent and the pending erasures only act when that uid signs in.
  - `pro.*` is the store's answer, refreshed at start.
  - `upsell.*` is harmless either way.
- The install id file (`services/cloud/install_id_store.dart`) gets an `AppStorage`
  entry. The erase keeps it, as the engine's own erase keeps the device id, and no
  backup carries it (critic E9).

**Pro stays off the lifter's data.** `ProGate.forbiddenScreens` gains
`DataSettingsSection`, `BackupScreen`, `WorkoutImportScreen` and
`RecentlyDeletedScreen`. The free promise lists export, import, backup files and
Recently deleted as free.

**Database.** The cloud merge added no table or column, so v5 is p6-data's alone. The
parity tests pass unchanged: v1, v3 and v4 → v5 against a fresh install, comparing
columns, foreign keys, indexes and stored SQL. The registry coverage test reads a fresh
v5 database, and parity makes every upgraded one the same.

**For P9 with the v7 store** (in the checklist):
- Pass the engine to `AppStorage.register(sync:)`, and `stopSync`/`eraseLocalData` to
  the account.
- Run the eraser's database step and `DatabaseBackupSection`'s restore and merge with
  tracking off (`applying_remote = 1`), and keep `sync_state`'s row.
  - Otherwise the eraser's deletes and the library re-seed leave tombstones.
  - Otherwise a restore deletes everywhere (the E10 test).
- Exclude the sync tables in `BackupTables`, and make `workout_sessions.device_id`
  device-local.
- Pause the controller's schedule during an erase or a restore.
- **Import key collisions.** Two phones that import the same file before syncing make
  two workouts with one `(import_source, import_key)`. The unique index refuses the
  other phone's copy, and its sets park forever. The store should keep the workout
  with the smaller id and delete the other one, tracked. Its sets' tombstones then
  clear the parked copies.
- **Purge race.** The 30-day purge on a phone with a stale `deletedAt` beats a restore
  made on another phone near the end of the window, because deletes are final.
- The delete sheet's "Also erase workouts from this phone" is still unwired
  (`canEraseLocalData` is false). `DataEraser` could do it now, but the account screen
  would also need what `eraseAllData` does after an erase: reload the stores and go
  back to Welcome.
- Once backup uploads, the erase confirmation should say that this phone downloads
  the account again unless the lifter signs out first.
- Still open from the data track's list, and not a cloud hook: "Restore from a backup"
  on Welcome (P5's onboarding).

**Tests added** (11):
- `test/cloud/sync/erase_restore_sync_test.dart` (5):
  - an erase while signed in, with unsent changes;
  - why a plain sign-out plus a tracked erase isn't enough;
  - a restore of another phone's backup;
  - a merge of an old backup that loses to the account's newer edit;
  - Recently deleted across two phones.
- `app_storage_test.dart` (2): the kept preferences, using the real keys, and the sync
  step registered first.
- `data_eraser_test.dart` (1): kept prefixes.
- `sync_schema_test.dart` (1): the v5 placements.
- `data_ownership_test.dart` (2): an erase while signed in, and the guest's dialog.
- The existing erase widget test now allows only the kept prefixes.
- The ProGate tests cover the four data screens.

**Checked.** `flutter analyze`: no issues. `flutter test`: 922 passed (911 after the
merge before these additions, 3 of them failing until the registry and the install id
entry were placed). `flutter build apk --debug` builds.

---

## P2: Course concept pass and navigation

### P2a: glass skin on Material widgets, scaffold slots, Settings, light theme

- **The glass widgets keep their API and look; the widget underneath is
  Material.** `GlassPanel` is a `Card` (transparent, elevation 0, the glass
  edge as its shape) inside the same blur and shadow; `PrimaryButton` an
  `ElevatedButton`; `GlassButton` an `OutlinedButton` over the blur;
  `GlassIconButton` an `IconButton`; `GlassSegmented` a `SegmentedButton<T>`;
  `GlassChip` a `ChoiceChip`, with `GlassChip.filter` (`FilterChip`, the
  library's muscle row) and `GlassChip.action` (`ActionChip`, the notes
  cues). The look lives in `buildAppTheme` as component themes written with
  `styleFrom` (elevated, filled, outlined, segmented, plus card, chip, app
  bar, FAB and drawer), so a plain Material widget anywhere is on-brand. The
  P0 screenshot script, rendered before and after into a scratch folder,
  shows Home, the session, the dialogs and the builder unchanged apart from
  the AppBars. No call site changed except the two new chip kinds.
- **The plate's lower lip is a `backgroundBuilder` of translucent black**
  (`0x40000000` bottom border over the fill), which is exactly the old
  `alphaBlend(0x40000000, primary)` and follows any background colour. It
  insets the label by 3 dp, as the old `Container` border did.
- **Disabled glass buttons dim as a whole, as before.** `PrimaryButton` and
  `GlassButton` keep their `Opacity` and give the button its enabled colours
  for the disabled state; the theme's own disabled colours (primary at .5,
  `textDisabled`) are for plain Material buttons. Press feedback is now the
  M3 overlay (the label colour at 10 %) instead of a 20 % splash.
- **Component text styles carry the type geometry.** The text theme gets
  letter spacing and line height merged in when it is read; component
  themes don't. Button and chip labels are built from
  `typography.englishLike.bodyMedium` merged with the palette's colours,
  which is what the hand-built labels inherited. Without it the labels were
  1–3 % narrower than before.
- **`GlassIconButton` keeps its 44 dp circle in a 48 dp target.** It is an
  `IconButton` with `fixedSize: 44` and the padded tap target. Its tooltip
  wraps the whole target under a `MergeSemantics` (an `IconButton` puts its
  own tooltip inside the 44 dp circle), so the button and its name are one
  node and `active_session_input_test`'s 48 dp check is unchanged. The blur
  sits behind the circle in a `Stack` under `IgnorePointer`: a clip around
  the button would also clip its taps to the circle. A disabled icon is now
  `textDisabled` (it looked enabled before).
- **`GlassSegmented` draws its pill as the segment's label.**
  `SegmentedButton` forces square segment shapes and can only fill a whole
  segment, so the segments are bare (no fill, no side, no splash, as the
  hand-built control had none) and each label is the inset pill. The track
  grows from 46 to 48 dp so each segment is a 48 dp target (`ux.md` §6). An
  optional `iconOf` puts an icon before the label (the Mode control).
- **Chips are 36 dp pills in 48 dp targets, without their own blur.**
  `ux.md` §2 keeps only the pill radius and accent edge for chips; a blur
  clipped to the 48 dp target would show a halo around the 36 dp pill, and
  chips sit on panels that are already blurred. The library's and Trends'
  chip rows are 48 dp tall to hold the target; rows of chips in a `Wrap`
  (rest presets, RPE in the edit sheet, cues) are further apart.
- **Tappable panels are one button node.** A `GlassPanel` with `onTap` is a
  `Semantics(container, button)` around its `InkWell`, so a routine card or
  history row reads its text with the button role. Other panels set
  `semanticContainer: false` on the `Card`, so their text stays separate
  nodes, as before.
- **`GlassPanel(blur: false)` exists, but the session cards don't use it
  yet.** P3 rewrites `active_session_screen.dart` and the session widgets in
  parallel; the one-word change belongs in that rewrite (the set table on a
  solid surface, `hevy-reference.md` §7.1). The solid path is also taken
  when the system asks for more contrast (`MediaQuery.highContrastOf`).
- **GlassScaffold slots:** `appBar` (the backdrop runs behind it:
  `extendBodyBehindAppBar`), `floatingActionButton` (+ location, default
  `endFloat`), `drawer`, `endDrawer` and `endDrawerEnableOpenDragGesture`
  (default false: the right-edge swipe is Android's back gesture).
- **AppBars on Library, the routine builder and Settings (Android).** The
  title keeps the Big Shoulders face (26). The bar is transparent and takes
  the card fill once its list scrolls (`WidgetState.scrolledUnder`); the
  roadmap's "blur when content scrolls under it" doesn't apply, because the
  body's `SafeArea` keeps content below the bar. The back arrow is the
  theme's `actionIconTheme` (`AppIcons.back`). The builder's back still goes
  through its `PopScope`, which asks before discarding edits. Library's
  "New exercise" and the builder's "Delete routine" are plain `IconButton`s
  in `actions`. `ScreenHeader` lost `showBack`/`onBack`, which nothing uses
  any more.
- **iOS Settings is a `CupertinoPageScaffold` with a translucent
  `CupertinoNavigationBar`, and a transparent `GlassScaffold` inside it** for
  the Material that list tiles and fields need and for SnackBars (the
  adaptive test saves the body profile and finds the SnackBar inside the
  Cupertino page). The bar's back button is wrapped in `MergeSemantics`: the
  SDK's button puts its "Back" label on a child of the node that takes the
  tap, which the label guideline flags. The body (`_SettingsBody`) is shared.
- **`AppPlatform.isIOS` reads `defaultTargetPlatform`, not `dart:io`'s
  `Platform.isIOS`** (`lib/utils/app_platform.dart`, exported by
  `lib/widgets/adaptive.dart`). On a phone they agree; this one follows
  `TargetPlatformVariant` in tests, works on the host, and matches what the
  theme's page transitions read. `AppPlatform.debugIsIOS` forces it alone.
- **`confirmDialog` picks its dialog with `AppPlatform.isIOS`**
  (`showCupertinoDialog` + `CupertinoAlertDialog`, or `showDialog` +
  `AlertDialog`) instead of `showAdaptiveDialog`, so the dialog and its
  `AdaptiveTextButton.dialogAction`s always agree. The Material actions look
  as before (muted Cancel, bold confirm in accent or danger text).
- **`AdaptiveTextButton`** is `CupertinoButton` / `TextButton`, and
  `.dialogAction` is `CupertinoDialogAction` / `TextButton`. Its first user
  is `confirmDialog`, the course's "Dialogs" demo step; text links elsewhere
  ("See all", "+ Add goal") belong to the Home and Trends chunks.
- **Cupertino widgets take `accentText` as their primary colour**
  (`cupertinoOverrideTheme`). They used the CTA red, about 3:1 as text on a
  dark Cupertino dialog; now an iOS confirm reads in the same accent as the
  Android one, and the iOS back chevron is accent too.
- **`AppIcons`** (`lib/widgets/adaptive.dart`): Cupertino glyphs on iOS for
  the tabs (house, list, calendar, chart), add, delete and the theme modes;
  `Icons.adaptive.arrow_back_rounded` and `.more_rounded` for back and the
  routine card's ⋯/⋮ menu. The shell's tab items use them; the nav widgets
  themselves are the navigation chunk's.
- **Theme mode:** `SettingsController.themeMode`, key `settings.themeMode`
  (`system | light | dark`, default and fallback dark). `MaterialApp` gets
  `theme` (Chalk), `darkTheme` and `themeMode`; the preset id is shared, so
  Garage stays Garage in light. Settings' Appearance card starts with
  "Mode", a `GlassSegmented<ThemeMode>` (a `SegmentedButton<ThemeMode>`)
  with System / Light / Dark and icons; the preset swatches show the preset
  in the mode on screen. The `AnnotatedRegion` moved into
  `MaterialApp.builder`, under the theme, so "System" is already resolved;
  the AppBar theme sets the same overlay style, because a transparent bar
  can't work out its icons from its colour. Both bars stay transparent
  (edge to edge) and both bars' icons follow the brightness.
- **Chalk is one set of surfaces for all three presets**; each keeps its
  primary and accent. A warmer chalk for Garage left the met-target badge at
  4.47:1. Values follow `ux.md` §3 with two changes found by the contrast
  test: `successText` is `#1B733E` (`ux.md`'s `#1E7F45` is 4.18:1 on the base
  and 3.89:1 on the badge tint), and Garage's `accentText` is that green. The
  CTA red is `#C62D32` (5.5:1 under white), Blue plate keeps the 20 kg blue
  (4.8:1), Garage keeps yellow with dark text.
- **What else a light theme needed:** `buildAppTheme` takes the brightness
  from the palette (it was hard-coded dark); `AppPalette.muscle(group)`
  swaps the white 5 kg plate for steel `#6B7178` on chalk (muscle tags,
  thumbnail rims, Trends' muscle bars); `selectionEdge` (accent, or
  `accentText` on chalk, where the yellow is 1.6:1) outlines the chosen chip,
  the chosen backdrop swatch and the focused field; `shadow` and `barShadow`
  are fainter on chalk, where the dark palettes' black read as a grey slab
  under every card and the tab bar. The scheme's `secondaryContainer` is the
  highlighted glass, so `FilledButton.tonal` and other M3 "selected" fills
  stay glass.
- **Dead Settings rows removed:** the disabled "Dark mode" switch and its
  "Light glass themes arrive in Phase 3", the "Language" placeholder, and the
  "Coming soon: Cloud sync & AI coach — Phase 4" card. The Body profile card
  stays: roadmap P2 #11 doesn't list it (`ux.md` §5.11 would remove it).
  "Save profile" is 48 dp tall (it was 46, which the tap-target guideline
  fails).
- **The keyboard-dismiss tap is excluded from semantics.** The app-wide
  `GestureDetector` in `KeyboardDismissScope` gave the root semantics node
  an unlabelled tap action; the label guideline found it on every screen.
- **Tests added:** `test/platform/adaptive_test.dart` (Settings chrome on
  both platforms with a SnackBar on iOS, `debugIsIOS`, tab and back icons,
  `AdaptiveTextButton`, `confirmDialog`), `test/state/theme_mode_test.dart`
  (stored mode, `MaterialApp` switching, System following the phone, status
  bar icons, the Mode control), `test/a11y/guidelines_test.dart` (Settings in
  dark, light, at 360 dp × 1.3, and on iOS, checked a page at a time down the
  whole list), `test/widgets/glass_widgets_test.dart` (each glass widget's
  Material widget, role, state and target), and the contrast test now covers
  the three Chalk palettes, `selectionEdge`, the theme's brightness and the
  steel Arms colour. The roadmap's "no FAB and a header +" adaptive case
  belongs to the Routines-tab chunk, which adds the FAB.

### P2b: named routes, Routines tab, drawer, rail, Up next

- **Named routes live in `lib/app_routes.dart`** (`AppRoutes.table`, given
  to `MaterialApp.routes` with `initialRoute: '/'`; `home:` is gone). `'/'`
  is `AppGate`, then `/settings`, `/library` `{'pickMode', 'alreadyAdded'}`
  and `/routine-builder` `{'routine'}`. The table's builders read the map
  with `ModalRoute.of(context)!.settings.arguments`; the builder gets its
  routine there because it reads it once in `initState`. Callers use typed
  helpers: `openRoutineBuilder` is now a `pushNamed`, and the builder's "Add
  exercises" calls the new `pickExercises()`.
- **`pickExercises` casts the result instead of `pushNamed<List<Exercise>>`.**
  A route built from `MaterialApp.routes` is a `MaterialPageRoute<dynamic>`,
  and a typed `pushNamed` throws a cast error on it (checked on this SDK).
- **`/progress-photos` is named (`AppRoutes.progressPhotos`) but not
  registered**: its screen is P2 #12, a later chunk, which adds the builder
  and the drawer tile together. A tile that led nowhere would be the kind of
  dead row P2a removed.
- **An unknown route lands on `/` without stacking a second shell.**
  `onUnknownRoute` returns a zero-duration page that is `AppGate` when it is
  the first route (a bad link at launch) and otherwise pops back to the first
  route, so a typo'd `pushNamed` returns to the tabs underneath.
- **The workout screen keeps constructor injection** through
  `adaptiveFullscreenRoute()` (`CupertinoPageRoute(fullscreenDialog: true)`
  on iOS, `MaterialPageRoute` otherwise) in `workout_launcher.dart`.
  `active_session_screen.dart` is untouched (P3 rewrites it in parallel): its
  "Add exercise" still pushes `ExerciseLibraryScreen` directly. **Merge
  note:** P3's version should call `pickExercises(context, alreadyAdded: …)`.
- **Routines tab = `DefaultTabController(2)`: Routines | Exercises.** The
  Exercises page is `ExerciseLibraryView`, the body of the library screen
  moved to `lib/screens/exercise_library_view.dart` (search, muscle chips,
  rows, new-exercise sheet; keep-alive, so the search survives a page
  switch). `ExerciseLibraryScreen` is that view plus its AppBar and the
  pick-mode button. P2 #5 (SearchBar, browse grid, sort, favourites) builds
  on the view. The unlabelled book icon is gone.
- **`RoutinesTabController`** (owned by `MainShell`) holds the page on show
  (`ValueNotifier<RoutinesSection>`) and the "New …" action, so the shell's
  FAB follows the page and the drawer can open Exercises. A small sync
  widget keeps it and the `DefaultTabController` in step either way; a jump
  from the drawer sets the index without the slide.
- **FAB:** `FloatingActionButton.extended` "New routine" / "New exercise" on
  the shell's Scaffold while the Routines tab shows, `endFloat`, the P2a FAB
  theme (`RoundedRectangleBorder(AppRadii.md)`), hidden while the keyboard
  is up. Android only (`RoutinesFab.shown` = `!AppPlatform.isIOS`); iOS gets
  a header `GlassIconButton(AppIcons.add)` (an `IconButton`) whose tooltip
  follows the page. "New exercise" opens the same sheet as the library's +,
  prefilled from the page's search.
- **Routine cards follow Hevy (`hevy-reference.md` §3.1, H14):** name,
  "Last done Tue · 3 exercises" (or "Not done yet"), the exercise names on
  two lines, and a full-width **Start workout**, replacing the small play
  icon. The Start is `FilledButton.tonalIcon`, not the red plate: a list of
  red Starts breaks "one red fill per screen" (§7.1). A routine with no
  exercises shows "Add exercises" instead. Tapping the card edits it.
- **Reorder:** `ReorderableListView.builder` (`onReorderItem`; `onReorder`
  is deprecated on this SDK) with a 48 dp drag handle and a long press
  anywhere on the card (Hevy). `RoutineStore.reorder(ids)` shows the new
  order at once and writes `routines.position` through the existing
  `RoutineRepository.reorder`; a failed save returns to the saved order with
  a SnackBar. Screen readers get the list's own Move up / Move down actions,
  so the handle is excluded from semantics. Cards cap at 720 dp wide, centred,
  with the margins still scrolling.
- **The ⋯ menu is Edit / Duplicate / Delete.** "Start" left the menu (the
  card has it). `RoutineStore.duplicate` saves "Push Day (copy)" with new
  item ids and every target (rep range, rest plan, warm-ups) right after the
  original, as the lifter's own routine even when the original is a program
  day. Hevy's Share is skipped: no sharing until P6 brings `share_plus`.
- **Up next is `NextWorkout.resolve`** (`lib/services/next_workout.dart`,
  pure; replaces `_featuredRoutine`): the routine after the newest finished
  workout's, in list order, wrapping round. Freeform (or a deleted
  routine's) last: never-done routines first, then the one done longest
  ago. No finished workout: the first routine. No routine with exercises:
  the first routine with "Add exercises to start" (no more disabled Start).
  Added from `ux.md` §4.7: a routine finished in the last 20 h is skipped
  (it was done out of turn), and if all were, the one done longest ago.
  Sessions are ordered by start date, so a backfilled workout never counts
  as the newest.
- **"Change" is a sheet, not a carousel.** A `RadioGroup` of
  `RadioListTile.adaptive` rows (the deprecated `groupValue` is avoided)
  lists the routines with exercises; picking one makes it Up next without
  starting it. The pick lasts until another workout is finished, then the
  rotation takes over again. It shows only when there are two or more to
  choose from. `ux.md`'s `CarouselView` is skipped, as the §6 matrix already
  says: it duplicates the sheet.
- **Home keeps no routine list (Hevy H14 #4 skipped).** Hevy's Workout tab
  is both its Home and its routine list; ours are two tabs, and the Change
  sheet starts any routine from Home in three taps. A list on Home would
  bring back the "All routines" duplication `ux.md` §5.3 removed.
- **Freeform is one full-width `GlassButton`** (the P2a glass-skinned
  `OutlinedButton`, icon and label) under Up next; "All routines" is gone.
  "See all" and "Change" are `AdaptiveTextButton`s (48 dp; "See all" was a
  bare `GestureDetector`). `SectionLabel` now aligns its trailing widget on
  the title's baseline, so a 48 dp text button reads on the title's line.
- **The drawer is kept: it is where every tab, and every tablet layout,
  reaches Settings.** Before, only Home's avatar did. `MainDrawer`
  (`lib/widgets/main_drawer.dart`) is the shell's `endDrawer` (the avatar is
  on the right), edge drag off. A `DrawerHeader` with the `CircleAvatar`,
  the name and the workout count, then `ListTile`s: Exercise library (opens
  Routines › Exercises), Settings (`pushNamed('/settings')`), and About &
  licences (`showAboutDialog` with the free-exercise-db credit; its licence
  page lists the Unlicense next to the packages', registered once by
  `AppInfo.registerLicenses`). The app had no licence page at all before.
  Settings costs one tap more from Home.
- **Drawer rows not added yet:** Progress photos (with its screen, P2 #12),
  RPE guide (P3 writes `lib/data/rpe_guide.dart` in parallel; the tile
  comes with it at the merge), Log out (accounts arrive with the cloud
  merge, whose Account rows are in Settings), the app mark (`Image.asset`
  waits for P2 #14's icon art), and the app version (needs
  `package_info_plus`, not worth a dependency here).
- **`MenuAvatarButton`** (Home's header and the rail's foot) is an
  `IconButton` around `UserAvatar`, which is now a `CircleAvatar` ring around
  a plate-coloured `CircleAvatar`. Its tooltip is Material's "Open
  navigation menu"; the initials are excluded from semantics. **Merge
  note:** tests that opened Settings by tapping `UserAvatar` now call
  `openSettings(tester)` from `test/support/navigation.dart` (avatar, then
  the drawer's Settings); the cloud merge's `test/cloud/app_cloud_test.dart`
  needs the same one-line change.
- **The rail is a `NavigationRail` from 600 dp** (`useNavRail` is now
  `windowSize != compact`, so an 800 dp tablet in portrait gets it). It sits
  in the same glass capsule, sized to its tabs with `IntrinsicHeight`, with
  `MenuAvatarButton` as `trailing`. Its look is `navigationRailTheme`
  (transparent, labels always, highlighted-glass stadium indicator, primary
  icon, readable labels). The custom easeOutBack pill is gone with it. The
  phone keeps the lens bar (`NavigationBar` not adopted, as the §6 matrix
  says). The rail's screen-reader label gains NavigationRail's "Tab n of 4";
  the TalkBack test matches the name at the start.
- **History's badge leads somewhere.** `NavItem.badge` ("unfinished
  workout") puts a `Badge` dot on the History icon in the bar and the rail
  while `history.inProgress` is not empty, and is read after the label
  ("History, unfinished workout"). History now shows the unfinished workout
  at the top, with Resume and Discard, so a tap on the badged tab finds it.
  The banner moved from Home to `lib/widgets/resume_banner.dart`; its
  buttons are 48 dp (they were 46). `badgeTheme` uses `selectionEdge`.
- **Theme additions:** `tabBarTheme` (primary-text label over a 3 dp
  `selectionEdge` bar; the Routines tabs are 48 dp), `navigationRailTheme`,
  `badgeTheme`, and
  `listTileTheme` (secondary icons and subtitles, for the drawer and the
  sheet).
- **"Last done" copy is one function**, `lastDoneLabel` in
  `utils/date_grouping.dart`: today / yesterday / short weekday within the
  week / date. It counts calendar days in UTC, so a daylight-saving night
  can't turn yesterday into today.
- **The app name is `AppInfo.name`** (`lib/config/app_info.dart`), used by
  `MaterialApp.title`, the About dialog, the drawer and the photo-permission
  copy, so a rename is one line plus the platform launcher labels.
- **Tests added:** `test/nav/navigation_test.dart` (bar at 599, rail at
  600, rail selection and its drawer avatar, the badge on bar and rail and in
  semantics, History's banner, the drawer and its edge drag, Settings,
  Exercise library, About & licences), `test/nav/routes_test.dart` (each
  route and its arguments, `openRoutineBuilder` through ModalRoute, pick mode
  returning a `List<Exercise>`, back-out null, unknown routes from the tabs,
  from a screen and as the only route, the session route on both platforms),
  `test/services/next_workout_test.dart` (PPL rotation, wrap, 20 h skip,
  freeform last, never-done first, deleted routine, emptied routine,
  unfinished/deleted sessions, the empty-routine CTA),
  `test/screens/routines_screen_test.dart`, `test/screens/home_screen_test.dart`,
  `test/state/routine_store_test.dart`, `test/utils/date_grouping_test.dart`,
  the adaptive "no FAB and a header +" case, and the guideline checks on
  Home, both Routines pages, the drawer, and iOS Home and Routines.

### P2c: exercise library (search, browse, filters, favorites, details)

- **Search is `lib/services/exercise_search.dart`, an index built once per
  library change** (`LibraryStore._set`), and `LibraryStore.search`
  delegates to it, gaining `equipment`, `ids`, `customOnly`, `usage` and
  `sort`. Matching follows `design/logging.md` §6: every word (or its
  stem) is a word prefix in the name, muscle or equipment; or the query run
  together (5+ letters) is inside the name run together ("pull up" →
  Pullups, "lat pull down" → Lat Pulldown); or either after synonyms. The
  stemmer is a little stronger than §6.2's "strip s/es": flies, flyes and
  flye are all "fly", crunches "crunch", presses "press", biceps "bicep".
- **Synonyms:** the roadmap's rdl, ohp, db, bb, kb, ez, bw and pec deck
  (also pecdeck, pec fly) → Butterfly, plus `logging.md`'s sldl and a few
  that resolve to real library names: dl, ohs, bp, cgbp, ghr, hspu, pec/pecs
  → chest, abs → core. Whole words only ("rdl" is not inside "hurdle"), and
  the typed word still counts, so "db bench" also finds "… DB Bench Press".
- **Ranking weights differ from `logging.md` §6.4**, tuned on the real
  library with a scratch script: §6.4's +40 "compact name starts with the
  query" put Lunge Sprint above Dumbbell Lunges for "lunges", and Deadlift
  with Bands above Barbell Deadlift. Now: the whole name equal to the query
  +100; per word, an exact word 30, a stem match 15, a prefix 5; every word
  in the name +20; the first word that isn't equipment ("Barbell Lunge"
  starts at Lunge) matching +10; the original ten seed lifts +50;
  stretching, plyometrics, cardio and strongman −30 (uxOther's "default to
  strength" without hiding anything); −5 per name word. Done before: +100,
  +5 a workout up to 10; only planned in a routine: +60. Ties A–Z. With no
  search, Relevance is: the lifter's exercises, the seed lifts, then A–Z
  with the non-lifts last.
- **Usage comes from finished workouts and saved routines**
  (`ExerciseUsage.from`): sessions, the last date, and "in a routine". An
  unfinished workout isn't history yet. The view rebuilds it only when
  History's or Routines' lists change.
- **Archived exercises are left out of the library** (`includeArchived` is
  for later; nothing archives yet).
- **Hevy's two filters replace the muscle chip row** (`hevy-reference.md`
  H17). "All muscles ▾" and "All equipment ▾" are `FilterChip`s that open
  a radio sheet with counts; once chosen the chip reads "Legs", lights up
  and gets a ✕ (the chip's delete button, "Clear muscle filter", 48 dp to a
  screen reader). Each sheet counts within the other filter and hides
  empty options, so the two visibly combine (AND). Then ours: ★ Favorites,
  and My exercises when the lifter has made any.
- **Browsing (no search, no filter): Recent, "Browse by muscle", All
  exercises.** Recent is the last 5 done, not H17's 10: on a phone 10 rows
  push the grid off the first two screens. It is hidden when sorted by
  Recently used, which lists them first anyway. In pick mode a recent
  exercise already in the routine shows "Added" and can't be picked.
- **The grid is a `GridView.count` of 8 cards**: the six muscle groups,
  then Favorites and My exercises, each with its count (or "None yet"). The
  columns (2, 4, 8) follow the width the grid gets, not the window: at 840
  dp the rail takes ~100 dp and 8 columns would be 76 dp wide. Card height
  follows the text scale. Cards are built with `tiles.map(...).toList()`.
- **Muscle art is drawn, as masks.** `tool/art/muscle_art.py` describes a
  pictogram lifter (head, delts, pecs, abs, arms, legs; a rear view with
  traps, lats and lower back) and renders, with `rsvg-convert`, white masks
  at 1x/2x/3x: `body_front`, `body_back` and one per group. `MuscleArt`
  stacks the body tinted faint and the group tinted in its plate colour
  (`BlendMode.srcIn`), so one set works on graphite and chalk and follows
  `AppPalette.muscle` (steel Arms on chalk). PNG rather than the roadmap's
  webp: no webp encoder is installed, and the masks are 0.3–5 KB each.
  Favorites and My exercises use icons: they aren't muscles.
- **Sort sheet:** `RadioGroup` + `RadioListTile.adaptive<LibrarySort>`
  (Relevance, A–Z, Recently used, each with a one-line explanation), as
  Home's Change sheet. It opens from "Sort: Relevance" on the list's header
  rather than `ux.md`'s icon button in the search bar: the current order is
  visible. The header wraps the button under the count when both don't fit.
  A new `radioTheme` gives selected radios the selection edge on Android
  (they were the CTA red); iOS keeps its own radios and checkboxes.
- **The `SearchBar` is one node to a screen reader.** Its text field is a
  single line (the SDK sets it dense with no padding), which failed the
  48 dp guideline, so the bar is wrapped in `MergeSemantics` with the label
  "Search" (the hint labels it only while empty). The clear ✕ sits over the
  bar in a `Stack`, outside the merge, so it stays its own button.
- **Favorites are a Hive box, `favorites`**: the exercise id → `{'addedAt':
  epoch ms}`, no adapters. `FavoritesStore` wraps the box (not a
  ChangeNotifier): each ★ is a `ValueListenableBuilder` on
  `listenable(keys: [id])`, and the list on the whole box, so a star
  toggled in a row, in the details sheet or from anywhere shows everywhere
  at once. `main.dart` calls `Hive.initFlutter()`, opens the box and
  prunes stars on exercises that no longer exist after the library loads.
  A box that can't be opened falls back to an in-memory box for that
  launch; hive 2.2.3 also fails a future nobody awaits, which `open`
  swallows in a guarded zone. A failed write puts the star back with a
  SnackBar.
- **New dependencies: `hive ^2.2.3` and `hive_flutter ^1.1.0`** (the
  roadmap's versions; they resolve on Flutter 3.47.6). Pure Dart with Map
  values, so no `hive_generator`/`build_runner`. They hold device-local,
  non-relational, reactive state; nothing relational moves out of SQLite.
- **Tests use Hive two ways.** The store test uses `Hive.init(tempDir)` and
  real files, as the roadmap asks. Widget tests get an in-memory box per
  test (`openTestFavorites` in the harness, `bytes: Uint8List(0)`): file
  I/O never completes in `testWidgets`' fake time. `pumpApp` takes a
  `librarySeed` (`bundledLibrary` is the real asset) for the screenshots.
- **Pick mode: `Checkbox.adaptive`, and the row is the checkbox to a screen
  reader.** `GlassPanel` gained `checked`: a tappable panel with it reads
  as one checked/unchecked node with the exercise's text; the visual
  checkbox is excluded from semantics (it still takes taps). The ⓘ
  (`AppIcons.about`, "About Overhead Press") opens the details sheet,
  demo first, without picking. It sits before the checkbox rather than at
  `ux.md`'s leading edge, where it would push the thumbnail and name in.
  "Select exercises" stays as the disabled button at 0 (Hevy hides it):
  the button doesn't jump in, and the label says what to do.
- **Rows:** name on up to two lines, the muscle tag, the equipment, a
  "Custom" badge for the lifter's own (H17), the camera badge only when a
  photo exists (`ux.md` §5.4; it showed on every row), and ★ while browsing.
  Pick mode has no ★ (three targets on a row); the Favorites chip and card
  are one tap away.
- **"New exercise" now also starts from the equipment filter**, as it did
  from the search and the muscle filter.
- **Exercise details (P2 #13):** the sheet's header has the name, its ★,
  and muscle · equipment · level. `ExerciseDemo` shows the start frame with
  `Image.network(DemoService.urlFor(path))` (progress while loading, a
  spinner if the web fails while the download keeps trying) only when the
  frames aren't on the phone yet; after that it is `Image.file`, so offline
  is unchanged. Frames are labelled "Squat, start position" / "end
  position", and a tap pauses the loop (WCAG 2.2.2). The steps are an
  `ExpansionTile` "How to do it · N steps" on a glass panel, open when the
  lifter has done the exercise in fewer than 3 workouts (`ux.md` §5.6),
  closed otherwise so long instructions no longer bury the notes. Step
  numbers are `accentText` (the yellow is 1.6:1 on chalk).
- **Theme additions:** `searchBarTheme` (glass fill, control outline, the
  selection edge while typing), `checkboxTheme` (selection-edge fill),
  `radioTheme`, `expansionTileTheme` (no rules above and below).
- **Skipped or deferred (best fit):**
  - Hevy H18, exercise detail as a full screen with Summary | History |
    How to tabs: its Summary needs P3's `pr_service` (rep-max table,
    records), built in parallel. The sheet keeps the role; the How-to
    section is ready to move into that tab.
  - `ux.md` §5.4's cached demo frame as the row thumbnail: only viewed and
    routine exercises have frames, so the list would mix photos and icons.
  - `ux.md` §5.5's separate Favorites section in pick mode: the Favorites
    chip and card do it in one tap without a third list.
  - `ux.md` §5.6's "Setup photo" ExpansionTile (a P2 item there, not in the
    roadmap): the machine photo section is unchanged.
  - The levels doc's "Beginner-friendly" chip is P5a; `search` takes the
    filters it will need.
- **Tests added:** `test/services/library_search_test.dart` on the real
  asset (the roadmap's five queries plus `logging.md` §6.5's, stems, run
  together, shorthand, ranking by past use, routines, non-lifts after
  lifts, sorting, AND filters, archived, `ExerciseUsage`),
  `test/state/favorites_store_test.dart` (toggle and its Map, reopen,
  listeners, prune, the in-memory fallback), `test/screens/exercise_library_view_test.dart`
  (Recent, grid counts and art, grid filters, the facet sheets combining,
  sort, shorthand and clear, stars syncing across row/sheet/filter, pick
  mode's checkbox, ⓘ and semantics, Recent and `alreadyAdded`, New exercise
  from the filters), `test/widgets/exercise_demo_test.dart` (web frame then
  files, cached frames never fetch, pause, offline retry, How to), two
  details-sheet tests, and the guidelines on Library pick mode (dark, light,
  360 dp × 1.3, iOS) and on the filtered list, both sheets, a search and
  the details sheet. The screenshot script adds the library in both modes,
  on iOS and on two tablet widths.
- **Merge notes:** `appProviders` takes a required `favorites:` (the cloud
  merge adds its own providers there; anything else that builds the list
  must pass a `FavoritesStore`, e.g. `openTestFavorites()` in tests).
  `active_session_screen.dart` (P3) still pushes `ExerciseLibraryScreen`
  directly, which keeps working; `pickExercises()` is the intended call.

### P2d: Trends, History "Change date", progress photos, app identity

- **Trends is a `TabBar` (Overview | Lifts | Goals) under 840 dp and a
  dashboard from 840** (`TrendsScreen`, roadmap P2 #8). Overview has the
  totals, the weekly bars and the muscle bars; Lifts has the 1RM chart and
  the records; Goals has the goals. Each page keeps its scroll position
  while another shows. The page heading is one header node, so "Trends" is
  not read twice beside the tab bar.
- **Dashboard rows are pairs (`_pair`): the titles share one
  baseline-aligned row, and the cards share an `IntrinsicHeight` row.**
  Wrapping whole sections in `IntrinsicHeight` lined up the cards but not the
  titles: the Goals title sits about 10 dp lower than the 1RM title because
  of its 48 dp "Add goal" link. Titles and cards are built apart (`_Card`),
  and `OrdinalSortKey`s keep each title read with its own card; a test
  checks that order. The pairs are (weekly, muscles), then upright
  (1RM chart, Goals) with the records full width, as `ux.md` §5.10 asks.
  Sideways, the pair is (chart, records) with Goals full width. The chart
  card grows to its neighbour's height (`SparkLine.fill`).
- **`OrientationBuilder` reads the space Trends gets, not the device's
  orientation.** The rail takes part of a tablet's width. Sideways, the Lifts
  tab on a medium window (an 800 × 600 tablet) shows chart and records side
  by side, and the dashboard swaps its second pair. Rotating an iPad
  visibly changes the layout, which is the course's demo step. Phones are
  locked to portrait, so they never see it.
- **Weeks are labelled `DateFormat.MMMd` ("Oct 5").** The current week is an
  outlined bar in the selection colour with "so far" under it, so a
  half-finished week doesn't read as a drop. The chart is one screen-reader
  node that reads the weeks as words ("…, this week so far 4.7k kg").
- **The 1RM chart's lift is a `DropdownMenu<String>` of the logged lifts,
  A–Z.** Typing to filter turns on only from 9 lifts (`_LiftPicker.filterFrom`).
  With fewer, it opens as a plain menu without raising the keyboard over
  the chart. A record row also charts its lift and is marked selected. The
  caption reads "Latest 105 kg · +12.5 kg since Aug 10". The chart's line is
  the selection colour (accent on dark, accent text on chalk), so it passes
  contrast on both themes.
- **The goal sheet's exercise picker is a `DropdownMenu(enableFilter: true,
  requestFocusOnTap: true)` over the exercises with logged sets** (a 1RM is
  measured from them), instead of the 866-entry list. An edited goal keeps
  its own exercise even if its sets were deleted. With nothing logged, the
  sheet says so and Save is off. A missing exercise is an inline error.
- **The weekly target is `Slider.adaptive(1..7, divisions: 6)` with the
  number written beside it.** CupertinoSlider shows no value, so the number
  is always written. A screen reader hears one node, "Workouts per week,
  3 workouts". The slider can't produce 0 or 0.4, which the database's CHECK
  refuses. A goal saved before the slider (up to 14) keeps its value (see
  the review fixes below).
- **Goal cards get a ⋯ (`AppIcons.more`) menu with Edit and Delete**, which
  replaces long-press. Delete asks first. Edit reuses the sheet and can change
  the type too. `GoalStore.update` / `GoalRepository.update` are new, and a
  weekly goal drops any exercise id. "Add goal" is a 48 dp
  `AdaptiveTextButton` beside the section title.
- **History "Change date" sits beside the date line in the session
  sheet**, as an `AdaptiveTextButton`. That is the slide's `Row(Text, TextButton)`
  pattern, rather than `ux.md`'s outlined button among the actions at the end
  of a long set list. It opens `showDatePicker(...).then((picked) { if
  (picked == null) return; ... })` with "Workout date" as help text and
  dates from 2000 (old logs) to today. `HistoryStore.updateTiming` calls P1's
  `SessionRepository.updateTiming`, which moves the end, `last_active_at`
  and every set's `logged_at` by the same amount.
  `movedSessionStart` keeps the time of day to the millisecond. If the
  workout would end in the future (today, at a later hour), it ends now
  instead (`ux.md` §5.9). The same day, or a cancel, changes nothing. The
  open sheet follows the stored workout, and a failed save is an inline
  error (a SnackBar would sit under the sheet).
- **Progress photos (`/progress-photos`, from the drawer's first row)** use a
  Hive box, `progress_photos`: a uuid key → `{'imagePath':
  'progress/<epoch ms>.jpg', 'takenAt': ms, 'note': String?}`. There is no
  body weight, as the roadmap says. The files go to `<documents>/progress/`,
  never the gallery, under relative paths. `ProgressPhotoStore` copies and
  deletes them synchronously (a few hundred KB after compression), and
  writes a record only once its file is in place. A failed write removes the
  copy. A missing file still lists, as a "File missing" tile, and can be
  deleted. A record this version can't read is skipped.
- **One Hive opener for both boxes**: `openBoxOrMemory` (`lib/state/hive_boxes.dart`)
  is P2c's favorites fallback moved out of `FavoritesStore`. A damaged box
  becomes an in-memory one for the launch (for photos, adding is then off;
  see the review fixes below).
- **Capture:** `PhotoService.takeProgressPhoto()` is
  `pickImage(camera, preferredCameraDevice: front, imageQuality: 85,
  maxWidth: 1440)`, dated now. `chooseProgressPhotos()` is
  `pickMultiImage(limit: 10)` (same compression), then one `showDatePicker`
  for the batch ("When were these taken?", today by default). A past day is
  stored at noon, clear of either midnight. Cancelling the date adds
  nothing. Android before 13 can't enforce the limit, so the app takes the
  first 10 and says so. Permission errors explain themselves as the
  machine-photo ones do. `PhotoService.forTesting` takes a fake
  `ImagePicker` (a subclass), so no extra test package is needed.
- **The source chooser is `showAdaptiveChooser`** in `lib/widgets/adaptive.dart`:
  a `SimpleDialog` of 48 dp `SimpleDialogOption`s on Android, and a
  `CupertinoActionSheet` with a separate Cancel on iOS. Android adds with a
  `FloatingActionButton.extended` "Add photos" and iOS with a + in the app bar.
  The empty page's own Add button shows only on iOS, beside the small bar
  icon; on Android it would be a second red button doing the FAB's job.
- **The grid is a `GridView.builder`** (3, 4 or 5 columns, 3:4 tiles,
  newest first) inside `ValueListenableBuilder(box.listenable())`. Each
  tile decodes at its own pixel width (`cacheWidth`) and has a date caption
  over a shade (Hevy H21), and is one screen-reader button: "Progress photo,
  Oct 3, 2026, <note>". A tap opens the photo zoomable, with its note
  (Add/Edit in a sheet, 140 characters) and Delete, which confirms, leaves
  the page, then removes the file and the record.
- **Info.plist copy** now covers progress photos as well as machine photos,
  and says the photos stay on the device. Android needs no new permission:
  `image_picker` uses the system camera and photo picker.
- **App icon: a red 25 kg competition plate on the bar, end on, on the app's
  graphite** (`PlateColors.red`, `PlateColors.steel`, `#1E2124`).
  `tool/art/app_icon.py` draws it as SVG and renders it with `rsvg-convert`,
  as the muscle art is made. A first draft with an empty hole read as a
  disc, so the bar's sleeve fills the hub. The variants are: the opaque
  1024 px icon; an adaptive foreground inside the 66 dp safe circle (so
  `adaptive_icon_foreground_inset: 0`); an Android 13 themed silhouette; and
  an iOS 18 dark version on transparent, which the tool also desaturates
  for the tinted icon. It also writes a 48 dp `assets/images/app_mark.png`
  for the About dialog.
- **New dev dependency: `flutter_launcher_icons ^0.14.4`** (the roadmap's
  pin, resolved on Flutter 3.47). It writes the mipmaps, the adaptive and
  themed XML, `colors.xml` and the iOS AppIcon set. Two clean-ups follow
  each run, noted in `pubspec.yaml`. It rewrites
  `ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS` in
  `project.pbxproj` from YES to "AppIcon" (a bug), which I restored; a
  test checks it. It also leaves the old 1x Flutter icons unreferenced in
  the set (Xcode warns about them), so I removed them.
- **The rest alert's status-bar icon is `res/drawable/ic_stat_rest.xml`, a white
  stopwatch whose face is a plate.** `ux.md` asks for an hourglass, but a
  stopwatch is what the rest timer is. `AndroidInitializationSettings` and the
  notification use it, with the plate red as the accent.
  `res/raw/keep.xml` keeps it through release resource shrinking, because
  only Dart names it.
- **`pubspec.yaml` description:** "Offline-first strength training logger:
  routines, per-set rest, plate math and progress charts (CSEN 1114, GUC)."
- **Screenshots:** `tool/screenshots/p2_compare_test.dart` renders Home,
  Routines, the library, Trends, Settings and the workout screen at 360 × 640 dp into
  `docs/devices/p2/after/` (dark and light) and, run in a copy of the
  `phase-1` tag, into `docs/devices/p2/before/`. The before set is dark only,
  because phase 1 had no light mode. `capture_test.dart` adds this chunk's
  screens (Trends tabs and iPad dashboards, the goal sheet, Change date, the
  photos in both modes, About). Images are pre-decoded with the widgets' own
  keys, because a load a widget starts never finishes in fake time.
- **Skipped or deferred (best fit):**
  - `ux.md` §5.10's 4W | 12W | All range on Overview: the totals are
    all-time and the weekly chart is a fixed 8 weeks, which the caption
    says. A range would change what three cards mean at once.
  - Hevy H20's sets per muscle per week: it belongs behind P5's
    `strengthCharts` flag, which doesn't exist yet. Overview keeps volume
    by muscle.
  - Renaming "1RM" to "Estimated max (1 rep)" with an (i): the title says
    "Estimated 1RM" and each record "est. 1RM". Another control there earns
    little.
  - Record rows opening an exercise-history sheet: they chart the lift
    instead, which keeps the two halves of Lifts working together. Per-lift
    history belongs to Hevy H18's full-screen exercise detail.
  - Hevy H21's photo Compare, the ghost overlay, and `ux.md`'s weight on a
    photo: Compare needs a two-photo selection mode and a side-by-side page,
    and the overlay needs a custom camera. Both go to P8, with
    measurements, where a weight belongs.
  - `ux.md` §5.9's "Save as routine" / "Repeat workout" in session detail
    are not roadmap P2 items.
- **Tests added:** `test/screens/trends_screen_test.dart` (tabs in both
  themes, MMMd labels and "so far", the lift picker A–Z and record rows,
  empty tabs, the dashboard's paired titles and cards in both themes,
  reading order, iPad sideways, small tablet both ways) and
  `test/screens/trends_goal_test.dart` (slider bounds and semantics, the
  filtered exercise picker, the 1RM goal's guards, Edit and Delete,
  pre-slider goals, failed edits, `GoalStore.update`).
  `test/screens/history_change_date_test.dart` (the move keeps time,
  length and sets; picker bounds; cancel and same day; the clamp to now; a
  failed save). `test/state/progress_photo_store_test.dart` (relative path
  and the Map shape, batches and order, delete removes the file, a missing
  file is tolerated, a moved documents folder, notes, unreadable records,
  listeners, the in-memory fallback). `test/screens/progress_photos_screen_test.dart`
  (drawer route, SimpleDialog vs CupertinoActionSheet, FAB vs bar +, front
  camera arguments, the batch date, the limit, cancels, the permission
  explanation, note and delete, a missing file, tap targets and labels).
  `test/app_identity_test.dart` (icon sizes and alpha, adaptive and themed
  icons, the iOS set, the pbxproj setting, the white notification icon and
  its keep rule, the description). Also a `/progress-photos` route test.
- **Merge notes:** `appProviders` now also requires `progressPhotos:` (a
  `ProgressPhotoStore`, opened in `main.dart` after `Hive.initFlutter()`
  with `photos.documents`). Anything else that builds the list, such as the
  cloud branch's `test/cloud/app_cloud_test.dart` if it calls it directly,
  must pass one (`openTestProgressPhotos(dir)` in tests).
  `PhotoService.forTesting` takes optional named `documents:` and
  `picker:`, so existing calls still compile. `pumpApp` gives every test its
  own temporary documents folder and accepts `imagePicker:`.
  `rest_alert_service.dart` (rewritten in P4) only changed its icon and
  accent: keep `PluginNotificationsGateway.androidSmallIcon`.

### P2 review fixes

- **A progress photo opens from a screen reader.** Each grid tile is one
  `Semantics(button: true, excludeSemantics: true)` node, which dropped the
  `InkWell`'s tap: TalkBack heard a button it couldn't press, so the
  viewer, its note and Delete were out of reach. The node now has
  `onTap` as well, like the other excluded wrappers. A test activates it
  through the semantics tree.
- **A photo box that can't be opened turns adding off.** `openBoxOrMemory`
  now returns `(box, inMemory)`. `ProgressPhotoStore.canSave` is false on
  the in-memory stand-in: there is no Add button or bar +, the page says
  "Photos can't be opened right now" and why, and `add` throws. Before, a
  photo added then was copied into `progress/` and its record forgotten at
  the next launch, leaving a file the grid never shows. Rebuilding records
  from stray files is skipped: none are made now, and a file name is when
  it was added, not when it was taken. Favorites keep the quiet fallback (a
  star kept for one launch is harmless).
- **Search reads any script.** `ExerciseSearch.words` splits on
  `[^\p{L}\p{N}]+` (Unicode) and drops combining marks (`\p{Mn}`, Arabic
  short vowels), so an Arabic or accented custom exercise has words and is
  found. Text with no letters or digits ("-", "!!") matches nothing instead
  of listing all 876, so the "Create" action shows. Tests cover an Arabic and
  a French name.
- **A weekly goal above 7 keeps its value.** The old field took up to 14.
  The slider now ends at the stored value when it is higher, so opening
  Edit and saving changes nothing; a line under it says "More than one a
  day. New goals go up to 7." New goals still stop at 7.
- **VoiceOver reads the weekly slider in workouts.** `Slider.adaptive`
  builds a `CupertinoSlider`, which ignores `semanticFormatterCallback` and
  reads "33%". The slider sits in `MergeSemantics` under a `Semantics` with
  the label and the value, increased and decreased value in workouts; the
  parent's value wins. An iOS test checks the node and an increase.
- **The rail fits short windows.** Below 480 dp of height the capsule
  leaves the 96 dp inset under the title for the top margin, and
  `NavigationRail(scrollable: true)` scrolls the tabs and the avatar when
  even that is too short (a split-screen or resized tablet window). Tests at
  1280 × 420 and 1280 × 300 open the drawer from the avatar.
- **Hevy H19, History's Calendar, is built** (`lib/widgets/history_calendar.dart`).
  It is a fourth `GlassSegmented` option. Two `StatTile`s: weeks in a row
  with a workout (`weekStreak`; this week joins once trained, so a Monday
  morning doesn't read 0) and rest days since the last workout
  (`restDays`). Then one month per card, newest first, six at a time back
  to the first workout ("Show earlier months"). A `GridView.count(7)` from
  Monday (History's week start until P6's setting) has workout days as
  filled circles in the selection colour and today outlined. A workout day
  is a 48 dp button that opens the workout, or a sheet listing them when
  there are several; empty days are not targets, and a screen reader hears
  the month's count and each workout day. The numeral on a filled day is
  white or ink, whichever contrasts more (a contrast test checks every
  preset). The side margin narrows on a 360 dp phone so each day stays 48 dp.
  **Deferred: "Log a past workout" on an empty past day.** It starts a
  workout and sets its date when it finishes, which is the session
  controller's finish path that P3 is rewriting on `main`; it comes after
  the merge, with P6's week-start setting. Until then a freeform workout
  and "Change date" do the same.
- **Hevy H20's Overview chart is built:** Duration, Volume and Sets
  `GlassChip`s (`ChoiceChip`) under the weekly bars, with "this week" first
  as a headline ("4.7k kg this week · 2 workouts"). The title, the
  caption, the bar labels and the spoken summary follow the metric.
  `WeeklyPoint` gains `durationSeconds` and `sets` (`StatsService.setCount`,
  so a left and right pair is one set). The choice lasts until the app
  closes (the tabs live in an `IndexedStack`); it isn't saved.
- **Hevy H15, routines grouped by program, is deferred to P5.** No program
  exists until P5's `ProgramInstaller` makes one, so the only section would
  be "My routines" over the same list, and its Hive collapse state would
  keep nothing. It arrives with the first program.
- **Hevy H14 #3 is not followed: Home keeps "Freeform workout" as an
  `OutlinedButton`** (`GlassButton`) instead of a tonal "+ Start empty
  workout". The §6 matrix shows `OutlinedButton` on Home through this
  button, and roadmap P2 #10 names it. "Freeform workout" is also what the
  workout screen and History call such a workout, and Trends' empty states
  offer "Start freeform workout".
- **`DemoSeeder` stars three exercises** (Bench Press, Back Squat, Dumbbell
  Lunges; one missing from the library is skipped) through an optional
  `favorites:`, which `main.dart` passes when `DEMO_DATA` is set. The
  Favorites card and the "Star syncs" demo step start with something.
  Progress photos are not seeded: they are image files on the device, and
  the demo adds one live.
- **`StatsService.startOfWeek` counts calendar days.** It subtracted
  24-hour days from midnight. Egypt changes its clocks at midnight, so
  across the autumn change it returned Sunday 23:00: History grouped that
  week twice, the weekly chart lost a week's workouts, and the new streak
  broke there. It is now `DateTime(y, m, d - (weekday - 1))`, and the
  week's end in `sessionsInWeekOf` likewise. A test checks every day of
  2026 (run with `TZ=Africa/Cairo` it failed before).
- **New dev dependency: `integration_test` (SDK).** It runs the §6 demo
  steps (`integration_test/demo_script_test.dart`) and the workout screen's
  frame timings (`integration_test/session_perf_test.dart`, with
  `test_driver/integration_test.dart`) on an emulator or simulator. It
  ships with Flutter, so there is no version to pin. `flutter test` alone
  doesn't run that folder. Results are in `manual-steps.md` under P2.
- **The demo script on iPadOS turns the app's window, not the device.**
  iPadOS ignores `SystemChrome.setPreferredOrientations` for an app that
  supports multitasking, so when the window doesn't turn the script swaps
  the view's width and height and checks that Trends swaps its pairs.
  Turning the simulator itself stays a manual step.
- **The logging loop is tested through real taps**
  (`test/screens/logging_loop_test.dart`, with
  `WidgetController.hitTestWarningShouldBeFatal`): Log alone stores the
  prefilled set, and one weight + then Log stores +2.5 kg (5 lb in lb), two
  taps; − then Log goes back down.
- **The workout screen is in the before/after screenshots**
  (`docs/devices/p2/{before,after}/session_*.png`, before from the
  `phase-1` tree). The dark pair differs in 307 of 921,600 pixels, all
  anti-aliasing: no padding moved.

---

## Merge: p2-ui into main (P2, after the cloud and p6-data merges)

`git merge --no-ff --no-commit p2-ui` on top of main (P0, P1, the cloud groundwork and
p6-data). 23 files conflicted. P2's look and navigation (component themes, Chalk and
the Mode setting, named routes, the Routines | Exercises tabs, the drawer and rail,
adaptive widgets) is the shell; every main feature is reachable inside it. This entry
covers the conflicts, the hooks both sides left (main's "Merge checklist" in
`manual-steps.md`, P2's "Merge notes"), and what the merge changed beyond them.

**Conflicts.**
- `decisions.md` and `manual-steps.md`: both only appended after P1. Main's sections
  come first (cloud 07:27, p6-data 14:12, its merge 18:09), then P2's (18:29), then this
  entry. Nothing was in both. The checklist's P2 items are marked done.
- `pubspec.yaml` is the union: P2's `hive`, `hive_flutter`, the `integration_test` and
  `flutter_launcher_icons` dev dependencies, the icon config, the muscle art and app
  mark assets and the description. No constraint changed. `pubspec.lock` was
  regenerated with `flutter pub get` from main's lock. It added only P2's 11 packages,
  at P2's versions: pub picked `webdriver` 3.2.0 (a transitive of `flutter_driver`),
  which was set back to P2's locked 3.1.0. No shared package moved.
- `main.dart`: one `appProviders()` with main's cloud, Pro, account and data services
  and P2's `favorites` and `progressPhotos`. Hive starts through `initHive()` (moved
  into `state/hive_boxes.dart`, so the storage scan finds one opener), the boxes open
  before the stores load, `favorites.prune` runs after the library loads, then
  `linkFavoritesToLibrary`. `AppStorage.register` takes both stores.
- `test/support/harness.dart`: one harness with both sides' fakes. P2's per-test
  `documents` folder is the one folder; `photoDir` (main's name) is a getter for it, so
  exports, shares and backups land there as before. Favourites and photos are
  in-memory Hive boxes, registered with `AppStorage` and linked to the library as in
  `main`.
- `PhotoService.forTesting([documents, picker])`: main's ten callers pass the folder
  positionally, P2's one passed named `documents:`/`picker:`. Dart can't mix optional
  positional and named parameters, so both are positional now.
- `settings_screen.dart`: P2's chrome (an AppBar on Android, a `CupertinoNavigationBar`
  on iOS, around one `_SettingsBody`) and its Appearance › Mode control. Main's rows go
  where main had them: "Backup and Pro" (`CloudSettingsCard`) under the name, "Week
  starts on" in Preferences, the Data section after Body profile, and the 480 dp
  `contentMaxWidth` on the name and body profile cards. P2's dead-row removals stand
  (Language, the Phase 4 teaser), so every row does something.
- `settings_controller.dart`: main's `_read()`/`reload()` and `defaultWeekStart`, with
  P2's `themeMode` read in `_read`, so "Erase all data" puts the mode back to dark.
  `settings.themeMode` is under `settings.`, so the backup file carries it.
- `library_store.dart`: P2's `ExerciseSearch` index, with main's `hidden:` (only the
  hidden exercises, through `includeArchived`).
- `exercise_library_screen.dart`: P2's screen (AppBar, the shared
  `ExerciseLibraryView`). Main's "Hidden (n)" chip moved into the view's filter row as a
  `FilterChip`, outside pick mode, shown once something is hidden. While it is on, the
  muscle and equipment sheets count the hidden exercises, and an emptied Hidden list says
  so with "Clear filters".
- `exercise_details_sheet.dart`: the header is the name, P2's ★, then main's ⋮ for a
  custom exercise; P2's muscle, equipment and level line; then main's hidden or "can't
  merge here" note.
- `routines_screen.dart`: P2's tab, cards and reorder. Main's Share joins P2's ⋯ (Edit,
  Duplicate, Share, Delete), for routines with exercises, as on main.
- `routine_builder_screen.dart`: P2's AppBar with main's `kFormMaxWidth` and
  `ExerciseHolderScope`.
- `main_shell.dart`: main's lifecycle observer (Pro refreshes on a return from the
  background) with P2's tab controller, drawer, rail and History badge; one `dispose`.
- `home_screen.dart`: imports only; main's `BackupNudge` had merged into P2's Home.
- `history_screen.dart`: P2's Day | Week | Month | Calendar with main's week start, and
  main's Recently deleted button in the header.
- `trends_screen.dart`: P2's tabs and dashboard. `TrendsData.from` takes `firstWeekday`
  for the weekly chart, and `_GoalCard` passes it to `goalProgress`. Main's
  `ProPreviewBanner` sits above the tab bar, and at the top of the dashboard. P2's goal
  picker (a `DropdownMenu` of logged lifts) leaves hidden exercises out, as main's
  did, keeping the one chosen and the edited goal's own.
- `stats_service.dart`: both sides had made `startOfWeek` count calendar days (P2 for
  Egypt's midnight clock changes, main with its week-start setting). The result is
  main's signature with both reasons in the comment; `sessionsInWeekOf` keeps main's
  Recently deleted filter.
- `glass.dart`: both sides' parameters (`contentMaxWidth` and `checked` on
  `GlassPanel`; `maxWidth` and P2's Scaffold slots on `GlassScaffold`).
- `demo_service.dart`, `demo_seeder.dart`, `photo_service.dart`: both sides' members
  and imports.
- `test/theme/contrast_test.dart`: P2's version (the Chalk palettes, the calendar day)
  on main's shared `test/support/contrast.dart` helpers.

**What else the merge needed.**
- **Two `ExerciseUsage` classes.** Main's (what references an exercise and blocks its
  delete: workouts, routines, goals) and P2's (how much the lifter uses it, for search
  ranking) clashed. Main's is now `ExerciseReferences`; P2's keeps the name, since search
  ranking is what "usage" reads as.
- **Main's pushed screens get P2's AppBar.** P2 dropped `ScreenHeader.showBack`. Back up
  and restore, Recently deleted, Import, Back up & sync (titled "Account" once signed
  in), Pro and the free promise now use `GlassScaffold(appBar: AppBar(...))` like the
  Library and the builder. The back button still goes through each screen's
  `PopScope`, and Back up and restore hides it while a backup is checked or restored,
  as before.
- **Weeks follow the setting everywhere.** `HistoryCalendar` takes `firstWeekday` (its
  first column, the weekday initials and "weeks in a row"), and so does `weekStreak`.
  P2 had deferred this to "P6's setting".
- **The picker knows who opened it.** P2's pick mode has an ⓘ that opens the details
  sheet, which on main offers Merge and Delete for a custom exercise: from the routine
  builder's picker that would leave the builder's draft pointing at nothing, the bug
  main's `ExerciseHolder` prevents. `pickExercises` takes a `holder` (the builder passes
  `routineBuilder`), and `/library` reads it from its arguments. Pick mode without one
  counts as a workout's, since the workout screen still pushes the picker directly
  (P3 should call `pickExercises(..., holder: ExerciseHolder.workout)`).
- **"Add a shared routine" is under the Routines list**, and under its empty state, as a
  text button. Main's checklist said "the Routines tab's ⋯", but the tab has no ⋯ (only
  the iOS +), and a menu for one item would hide it.
- **Pro stays off the progress photos.** `ProGate.forbiddenScreens` gains
  `ProgressPhotosScreen`, with the other screens of the lifter's own data. The free
  promise's text is unchanged; whether it names progress photos and favourites is the
  owner's call, since it is published word for word.
- **Routes.** Main's screens keep their typed `push`/`route()` helpers (`/account`,
  `/pro` and `/promise` are names on their `RouteSettings`, and they take a controller or
  arguments); `AppRoutes` documents them but doesn't register them, and nothing pushes
  them by name. `/library` gains `holder`. `/workout-summary` is P3's.
- **Tests that changed with the shell.** Main's tests opened Settings by tapping
  `UserAvatar`; they use P2's `openSettings` (avatar, then the drawer). The restore and
  merge dialogs' buttons are found inside the `AlertDialog`: P2's Replace | Merge control
  is a `SegmentedButton`, made of `TextButton`s. The hidden-exercise picker test checks
  P2's `DropdownMenu`, and the hidden-library test searches instead of reading the
  lazily built "All exercises" list.

**The storage hooks** (`AppStorage`, the backup, the erase, Auto Backup, sync).
- **Registry.** Three entries: the `favorites` box and the `progress_photos` box (owner
  `state/hive_boxes.dart`, which opens both and holds `initHive`), and the progress
  photo folder (owner `services/photo_service.dart`, whose documents folder it is in).
  `StoredData` gains `hiveBox` and `autoBackup`.
- **Erase.** Steps `favorites` (clear the box) and `progress photos` (clear the box,
  delete `documents/progress`). The boxes are cleared, not closed and deleted as the
  checklist planned: the app carries on after an erase (it reloads and goes to
  Welcome), and the open boxes keep every `ValueListenableBuilder` working.
- **Backup file: favourites yes, progress photos yes.** The format carries folders
  (machine photos already travel), so the records go as the `progress_photos`
  `JsonBackupSection` and the images as `progress_photo_files`, a
  `DirectoryBackupSection` restored first, so a record is only there once its image is.
  They are the lifter's own and can't be downloaded again, and leaving them out would
  lose them on a phone switch. The cost, written down for a device check: a file grows
  a few hundred KB per photo, the three safety copies and four weekly copies carry them
  too, and a restore reads the whole file into memory. A record whose image path
  leaves `progress/` is refused in the dry run. Merge adds records by id and images by
  name, never overwriting; two phones would need photos added in the same millisecond
  to collide. A restore while the photo box is the in-memory stand-in fails that section
  (reported), since its records would be forgotten at the next launch.
- **Android Auto Backup.** `app_flutter/favorites.hive` goes everywhere (it is tiny).
  The progress photos (`app_flutter/progress` and `progress_photos.hive`) go by
  device-to-device transfer only (`AutoBackupScope.deviceTransferOnly`): Drive backup
  stops altogether once an app passes 25 MB, and the photos would take the database's
  backup down with them. `backup_rules.xml` (Android 11 and below) has one list for both,
  so it leaves them out. The registry test checks each of the three lists. The Hive
  `.lock` files stay out. iOS keeps Documents in the iCloud backup, as for machine
  photos.
- **Sync.** The engine syncs SQLite rows only, so both boxes are local-only, listed in
  the new `SyncSchema.localOnlyStores` with their reasons. The registry test fails on a
  Hive box that is neither there nor synced. P9 note in `manual-steps.md`: favourites
  could sync as a field set; progress photos need Cloud Storage and their own consent
  line.
- **Favourites follow the library.** `linkFavoritesToLibrary` (called in `main` and the
  harness) moves a star on a custom exercise's merge (the earlier date wins when both
  were starred) and drops it on a delete, through `addMergeListener` and a new
  `addDeleteListener`. The startup `prune` stays as the fallback (an import's undo
  deletes exercises without the store).

**Tests added** (17):
- `test/services/hive_storage_test.dart` (7): erase empties both boxes and the folder,
  and the stores still work after; a backup round trip replaces the stars and photos
  (images, notes and dates) of the other phone; merge adds what is missing and a second
  merge adds nothing; a record outside `progress/` is refused in the dry run; a star
  follows a merge, keeps the earlier date, and goes with a delete.
- `app_storage_test.dart` (2 new, 1 rewritten): the Hive boxes are `<name>.hive` and
  local-only for sync; the photo folder entry is where the store keeps its images; and
  the rules check now reads Drive backup, device transfer and the Android 11 list
  apart.
- `test/utils/week_start_test.dart` (2): Saturday weeks across Egypt's two 2026
  changeovers, every day at four hours, and one week of History, the weekly chart, the
  weekly goal and the streak across Fri 30 Oct. Under `TZ=Africa/Cairo` both fail with
  the old 24-hour steps.
- `test/screens/history_calendar_test.dart` (2): with Monday and with Saturday weeks,
  the month's first day sits in its weekday's column, the initials start on the setting
  and the streak follows it.
- `test/screens/exercise_library_view_test.dart` (3): from the builder's and the
  workout's picker a custom exercise offers no Merge or Delete; from the library it
  does.
- `test/screens/routines_screen_test.dart` (1): Share on a card's ⋯ (not for an empty
  routine) and "Add a shared routine" under the list.
- The ProGate test covers `ProgressPhotosScreen`.

**Checked.**
- `flutter analyze`: no issues.
- `flutter test`: 1211 passed, also under `TZ=Africa/Cairo`. When the resolution first
  compiled (with the two new registry tests) it ran 1196, 43 of them failing: main's
  tests reaching Settings through `UserAvatar`, the dialog finders and the two picker
  tests above.
- `flutter build apk --debug` and `flutter build ios --simulator --debug --no-codesign`
  both build.
- `DemoSeeder` (`demo_seeder_test.dart`) and `test/layout_test.dart` pass unchanged.
