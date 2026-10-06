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
