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

## P3, chunk p3a: the iOS prompt, previous performance, prefill and set types

**The "prompt before the first frame" on a fresh iOS install was a stale system alert, not
the app.** Found with the simulator's unified log (`xcrun simctl spawn booted log show`):
- The only authorization request this app ever made on the iPhone 17 Pro simulator was
  `Requesting authorization with options 6` (alert + sound) at 06:35:24, 64 ms after a
  touch event. That is `requestPermissions(alert: true, sound: true)`, i.e.
  `startWorkout`'s `_askForRestAlertsOnce`, as designed. The plugin's init defaults would
  have asked for 7 (badge too).
- 13 s later the simulator host terminated and uninstalled the app while that prompt was
  still up. SpringBoard keeps a pending authorization alert (`SBAlertItemWindow`) across
  `simctl terminate` and `simctl uninstall`.
- Every later fresh install (06:49, 06:51 ×2) launched under it: SpringBoard logged
  `suppressedBundles: com.csen1114.workoutTracker` and the deactivation reason
  `systemModalAlert`, so the new app's scene stayed black until the old prompt was
  answered at 06:51:56. Its answer was then recorded against the new install.
- Reproduced on purpose: start a workout (prompt shows over Home), then terminate,
  uninstall, install and launch: black screen plus the prompt; the new process made no
  request. A clean fresh install launches straight to Welcome, and the prompt appears only
  when the first workout starts.
- Checked and ruled out: `DarwinInitializationSettings` sends every `request*Permission`
  as false (the plugin's own defaults are true for alert, sound and badge); no Firebase
  Messaging or other pod calls `requestAuthorization`; `AppDelegate` only sets the
  notification-centre delegate, which never prompts; `SceneDelegate` is unrelated.
- Nothing in the app changes. `test/services/notification_permission_test.dart` guards it at
  the method channel: on iOS, `RestAlertService.init()` sends all six request flags false
  and never calls `requestPermissions`; the only request is alert + sound, no badge; Android
  init asks for nothing; a launched app that changes tabs shows no prompt.
- **For device checks:** answer (or dismiss) a pending prompt before uninstalling, or
  reboot the simulator. Otherwise the next install inherits it.

**Previous performance (`lib/services/previous_performance.dart`).**
- `PreviousPerformance.load` makes two `recentSetsFor` reads: the newest finished,
  non-deleted workout of the routine being started (`routineId`, `maxSessions: 1`), and the
  three newest anywhere. Routine first, global fallback. Workouts in progress never count,
  so a resumed workout is never its own "last time" (no `excludeSessionId` needed).
- `recentSetsFor` gains `routineId`, through a second `@visibleForTesting` statement,
  `recentRoutineSessionsSql`. Its `EXPLAIN QUERY PLAN` is checked like the first.
- Slots are `(SetClass, ordinal, side)`. `SetClass` is warm-up, work (normal and failure)
  or drop, on `SetType.setClass`. Sets count in set-number order and both sides of a set
  count once. When sides don't match, any entry of that set stands in (two-sided first).
- "The last value anywhere" is the newest working set in the global reads, skipping
  warm-ups and drops (a workout of warm-ups only is skipped). Only when the exercise has
  no working set at all is it the newest set.
- `PreviousSession.date` is its first set's `logged_at`; `recentSetsFor` returns sets
  only, and nothing on screen needs more yet.

**Prefill (`lib/services/prefill_policy.dart`, `seedFor`).** The roadmap's 8 rules, with
these readings:
- **Rule 8 (second side copies the first) is checked right after rule 1**, not last: listed
  last it could never fire, because rule 7 always gives a value. The first side's slot
  still lines up by side.
- **Rule 4 doesn't apply to warm-ups.** Copying the warm-up before would flatten the ramp;
  a warm-up with no slot last time always takes the ramp step (rule 5).
- **Rule 2 (target mode) also ramps warm-ups from the target.** Drop sets have no target, so
  they fall through to last time.
- **Δ is snapped to the unit's step only when it moves the weight.** A copied weight (last
  time's, today's, the target, the last anywhere) is never moved, so 100 kg in lb stays
  exactly 100 kg (the existing "no drift" test) and micro-plate weights survive.
- **The ramp:** n warm-ups spread evenly from 40% to 80% of the first working set (40/60/80
  for three, 40/80 for two, 60% for one), reps 10 / 5 / 3 by share (≤ 45%, ≤ 65%, above).
  The first working set is today's if logged, else its own seed. Barbell lifts never ramp
  below the empty bar (20 kg / 45 lb), unless the working weight itself is lighter.
- Defaults are 10 reps at 0 kg. Duration and distance aren't in `DraftSeed`: timed and
  cardio tracking don't exist yet (P8).
- `PrefillSource` adds `warmupRamp` and `otherSide` to the design's list so tests can name
  the rule; `suggested` is reserved for P5.
- `settings.prefillFrom` (`lastTime` | `routineTarget`) is read by `SettingsController` and
  passed in by the launcher. (Its Settings row, "Pre-fill sets from", came with the P3
  review fixes below.)

**Controller.**
- `_lastSets` is gone. `startWorkout` and `resumeWorkout` read `PreviousPerformance` from the
  database, started before the notification prompt so the two overlap. A failed read starts
  the workout without "last time" rather than not at all.
- `SessionExercise.plan` holds each set's planned type: the routine's warm-ups, then its
  working sets. Without a target it repeats last time's sets ("W W 1 2 3"), which is what
  the set table (H1) will pre-allocate. Sets past the plan are normal; deleting a set
  removes its planned row, so plan and set numbers stay in step.
- Every draft is seeded through `seedFor` when the workout starts, after each log, after a
  delete and when an added exercise's history arrives. `updateDraft` marks it dirty, and a
  dirty draft is kept until it is logged. A failed insert puts the failed set's values back
  (unless the lifter edited meanwhile).
- `addExercise` stays synchronous: the card appears at once with what is known, then
  `lookupPrevious` fills in last time and re-seeds. A lookup that fails, or finishes after
  the screen closed, changes nothing.
- A planned warm-up is logged as `SetType.warmup`. Its rest is
  `min(TrainingProfile.warmupRestSeconds, exercise rest)` (logging.md §7.4). P4's resolver
  replaces this.
- Copy follows H3's numbering: the Log button says "Log warm-up" (no number since the P3
  review fixes; screen readers still hear "warm-up 1"), then "Log set 1" for the first
  normal set; logged rows show "W" (read as "Warm-up set"). The target line adds "· 2
  warm-ups".

**Set types.** The getters take the roadmap's names: `countsForVolume`, `countsForPr`,
`countsTowardTarget`, `countsAsHardSet` (P1's `countsTowardVolume`, `countsForRecords` and
`isHardSet` had no callers).
- `StatsService`: warm-ups are out of `setCount`, `totalVolume`, weekly volume and volume by
  muscle; only working and failure sets reach PRs, the e1RM progression and 1RM goals. A
  warm-up is never an exercise's PR baseline.
- `SetEntry.countedVolume` is the volume a set adds (0 for a warm-up); `volume` stays the raw
  product.
- The session's "2/3" badge counts `countsTowardTarget` sets; the header's sets and volume
  leave warm-ups out (drops count, as in History).

**Builder.** Each card has a "Warm-up sets − n +" row (0–10, the column's CHECK, as
`RoutineExercise.maxWarmupSets`), with the ramp it will pre-fill ("40% · 60% · 80% of the
working weight"). The buttons are 48 dp `IconButton`s named for the exercise. This is the
roadmap's stepper; H16 later replaces it with set-type rows on the logger's card.

**Demo data.** Push Day's bench press plans 2 warm-ups and its workouts log them (40% × 10
and 80% × 3, never below the bar) before the working sets. They make no random calls, so the
demo's numbers, volumes and PRs are unchanged. Leg Day, which the screenshot script opens,
has none.

## P3, chunk p3b: the set table, the set dock and the effort row

Hevy's grammar (hevy-reference §7.3 H1–H5, §7.6) over the roadmap's P3 items 2 and 3, where
they differ.

**Files.** `active_session_screen.dart` keeps the header, the bottom glass, the rest panel and
the list. The card moves to `lib/widgets/session/`:
- `set_table.dart`, `set_dock.dart` (H1's name for the roadmap's `draft_panel.dart`),
  `set_type_sheet.dart`, `effort_row.dart`, and `pr_chip.dart` (`PrMedal`; the roadmap's
  trophy chip becomes H3's medal in the SET cell);
- three more files: `exercise_card.dart` (the card), `set_labels.dart` (naming and
  formatting shared by the table, the dock and copy) and `session_actions.dart` (what a ✓,
  Log, Undo, a swipe and a typed value do, shared by the table and the dock).
- The table holds no state. Everything goes back through callbacks (`onSelect`, `onLog`,
  `onEdit`, `onSetType`, `onRemove`, `onCopyPrevious`), the lecture's "callbacks to the
  stateful parent".

**Rows.**
- The table shows `SessionExercise.plan` (p3a): the routine's warm-ups, then its working
  sets. Without a target it shows last time's sets, or 3 normal rows until last time
  arrives (H1, in place of "logged sets plus one").
- `rowCount` is the plan or the highest set logged, whichever is more.
- A single-side set is two lines, weaker side first, under one SET cell. Swiping the set
  removes both sides.
- Each row has an identity token, so removing a row above it doesn't move its swipe or
  ink state onto a neighbour.

**✓ and the focus.**
- ✓ on any pending row logs the values that row shows (`logRow`): the lifter's own if
  they set some, else `seedFor`'s. A logged ✓ returns null, so it is never a toggle.
- After a log the focus goes, in order, to:
  1. the other side of the same set, whichever side came first;
  2. the next pending row after it;
  3. a pending row before it;
  4. the next exercise with rows to do.
- When every row is done the dock stays on "a set after the last", so Log logs an extra
  set, as "+ Add set" then ✓ would.
- Logging out of order keeps each set's number at its row (1 and 3 with 2 to do), so
  prefill lines up with the row's own place. `finish()` renumbers 1..n. A gap survives
  only if that write fails, and then shows only in History's numbering.
- A value typed in the number dialog goes to the row it was opened for, even if the focus
  moved while the dialog was open (`updateDraft(row:)`).
- When the focus moves to another exercise, its card scrolls into view unless its top is
  already showing.

**Undo after a log (H1: "add an Undo to the post-log feedback").**
- It lives in the set dock: a tonal 52 dp button left of Log. It is disabled before the
  first set, so Log never moves or changes width.
- It is not a snackbar. A snackbar floats over the rows just above the dock, and its
  action sits in the ✓ column, so a fast "✓ ✓ ✓" would hit Undo.
- `undoLastLog` takes back the newest set, whichever exercise it belongs to. Its row
  becomes pending again, with the values it was logged with. Those stick only if they
  differ from what the row would show anyway. The rating goes with it.
- The focus returns to the row that was current before that log. After a stray ✓ that is
  the row the lifter was on, not the row the ✓ landed on.
- It stops the rest only if that log started it. A rest started from the header ⏱
  (`startRestByHand`) keeps running.
- Nothing logs on that exercise until the delete is written, so a failed delete can put
  the set back. (Since the P3 review fixes Undo takes back only the set just logged, once,
  within 10 s; see below.)

**Removing a set.**
- A swipe, or the type sheet's "Remove set", removes a whole set: both sides, logged or
  still pending. Later rows move up. Undo comes back through a snackbar, and there is
  `CustomSemanticsAction('Delete set 2')`.
- New `SessionRepository.restoreSets` puts entries back with their ids, types, ratings and
  log times in one transaction. It leaves `last_active_at` alone, because putting a set
  back isn't activity.
- Removing a row also removes its row from the plan, for this workout only.

**Set types (H2, H3).**
- The SET cell opens a modal "Set type" sheet on any row, logged or not. It replaces the
  roadmap's `ChoiceChip` row.
- The sheet lists Warm-up, Normal, Failure, Drop set (Hevy's order), each with a (?) that
  opens one line from `lib/data/set_type_guide.dart` (`List<Map<String, Object>>`), then
  "Remove set". The rows are radios.
- `showSetTypeSheet(full: false)` is the beginner list (Warm-up, Normal, Remove set),
  waiting for P5's `setTypePicker` flag.
- A logged set changes in place, with both its entries and its plan row. P3 item 5's
  `pr_service` will recompute PRs on that change.
- Labels: W, D and F as letters; normal sets are numbered among normal sets only.
- Letter colours: W is `PlateColors.yellow`. F is `dangerText`. D is `#8AB4F8`, because
  the plate blue is about 3:1 as text and the lighter blue keeps 4.5:1 on a done row.
- Copy follows the label rule ("drop set", "warm-up"), so it never prints a number the
  table doesn't show. (The first build printed "warm-up 1"; fixed in the P3 review fixes.)
- A PR row reads "Set 1, personal record".

**PREVIOUS (H4).**
- It shows "62.5 × 8", plus "@8" or "· Hard" when that set was rated, and "–" with no
  history. It uses `textSecondary`, never `textTertiary`.
- A tap copies the value into a pending row and makes it current.
- A long press shows "Best: 65 × 8 (12 Mar)": the heaviest set of at least that many reps,
  over sets that count for PRs. It is announced to screen readers too.
- The best comes from `lib/services/best_sets.dart`, an index of the history already in
  memory, built on the first long press only. P3 item 5's `pr_service` will own rep-max
  records; this reads the same rule until then.
- A logged row shows its own rating under its reps ("@8", "Hard"). The old logged rows did
  this, and without it a rating was invisible once the effort row moved on.

**Row look (H5).**
- Rows are 48 dp. Pending values use `textSecondary` at regular weight. The current row
  has a 3 dp accent bar and `textPrimary`. A done row has a green tint, bold values and a
  filled ✓. A PR row adds the medal.
- The done tint is 16%, not ~18%, so F keeps 4.5:1 on it in every palette.
- The zebra uses `AppPalette.rowAlt`, a solid shade one step lighter than the new
  `AppPalette.cardSurface`.
- **Both are getters, computed from each palette's own glass tint, not constructor
  fields.** That is still one token per palette, and it keeps the P2 merge to one hunk
  instead of six.
- `test/theme/contrast_test.dart` checks values, PREVIOUS, ratings and W/D/F at 4.5:1 on
  every row shade of every palette.
- Columns: SET 48, PREVIOUS flex, KG 64, REPS 52, ✓ 48 (§7.6). In a table under 300 dp (a
  320 dp phone) KG and REPS narrow to 56 and 48. That gives PREVIOUS room for
  "117.5 × 5" on one line and keeps every cell a 48 dp target.

**The set dock (H1, §7.6).**
- It sits in the glass at the bottom, the one frosted surface the table scrolls under. Top
  to bottom: the effort row, then [− kg +] [− reps +], then [Undo] [✓ Log set 3 / Bench
  Press].
- **It is two rows, not §7.6's one.** Two steppers with 48 dp ± buttons plus a Log button
  need about 350 dp, more than 328 dp.
- The dock is about 195 dp at 360×640 with the effort row and a 16 dp home indicator, not
  112: 5 rows of an 8-set card in view idle and 4 while resting. (The first build measured
  208 dp and "5 and 4" without the insets; with them it was 217 dp, 4 and 3, and the next
  exercise's name sat under the dock. Fixed in the P3 review fixes, below.)
  `session_layout_test` checks it all with §7.6's insets.
- The ± buttons read the value at tap time, so two taps before a rebuild step twice.
- Log's label wraps to a second line at large text rather than lose "right side".
- Finish is tonal, so Log is the one solid red on screen (§7.1).

**The rest panel.** Only while resting, it sits in the bottom glass above the dock, with
a 3 dp progress line, the countdown, −15, +15 and Skip. The header's ⏱ starts a rest by
hand. This is §7.6's layout, which P3's vertical budget needs; P4 still owns the
resolver, the states and the compact form (H7).

**Plates.** `plateSummary` shows the whole bar on one line ("20 + 2×25 + 2×2.5"). A tap
draws `BarbellLoadout`, and the choice is remembered in prefs (`session.platesExpanded`).
The summary sits beside "+ Add set". If it would need more than two lines there (a heavy
load on a 320 dp phone, large text), it takes a full-width line below instead. It is never
cut off: a lifter loading the bar needs every plate.

**Effort row (item 3).**
- It rates the set logged last (`lastLogged`), across exercises. It is labelled
  "Effort · set 2", or "Effort · Leg Press, set 2" once the focus has moved to another
  exercise.
- Before set 1 it shows "Rate after logging", disabled. It keeps one height throughout and
  is hidden when the scale is off.
- **RPE:** chips 6–10. ½ arms the next tap only, and 10½ is disabled.
- **RIR:** chips 0–4+, stored as RPE 10 − RIR (4+ is 6).
- **Simple:** Easy / Good / Hard goes to `effort` and clears `rpe`, and the reverse.
- Tapping the selected chip clears the rating.
- Chips are at least 44 dp wide with 48 dp targets. The ⓘ joins the chip row when the
  scale's chips and the ⓘ fit at 44 dp each; otherwise it moves beside the label (RPE on
  a 320 dp phone).
- The scale is `settings.effortScale` (prefs `settings.effortScale`, RPE until chosen;
  moves to `TrainingProfile` in P5). It has one Settings row (RPE · RIR · Feel · Off),
  the only Settings edit in this chunk.
- `lib/data/rpe_guide.dart` holds the RPE/RIR guide and the simple scale's meanings as
  `List<Map<String, Object>>`, plus each scale's intro. The guide sheet renders them with
  `...map`.
- History's edit sheet uses the same `EffortPicker` in the chosen scale, and none when it
  is off.

**Rebuilds (item 11).** Each card is a `Selector<ActiveSessionController, (SessionExercise,
int)>` on `SessionExercise.revision`. Every mutation bumps the revisions of the exercises it
touches, both sides of a focus move included. The card list is rebuilt only on
`listRevision`, when exercises come or go. A widget test checks that logging on one card
leaves the other card's widget identical.

**Not in this chunk.**
- H6's PR toast, and the PR check that fills `prEntryIds`: P3 item 5. The medal and its
  semantics are ready and tested with a hand-marked entry.
- H11's chevron-down and list-bottom Discard, and H12's Duration sheet: other P3 items.

**Test fix.** The earlier "a resumed workout rates the set logged last" test logged two
sets on the real clock. In a full run they could share a millisecond and tie, and resuming
then broke the tie by set number. It now runs on a clock that moves a second per read. Two
logs can't share a millisecond on a phone, so the app is unchanged.

## P3, chunk p3c: personal records and the honest clock

Roadmap P3 items 5, 6 and 12, with Hevy's H3, H4, H6 and H12 where they differ.

**PR rules (`lib/services/pr_service.dart`, shared with `StatsService`).**
- Kinds: best e1RM (Epley, 1–12 reps), heaviest weight, best set volume (H6 adds it to the
  roadmap's list), most reps with no added weight ("reps at bodyweight"), and the rep max for
  r = 1–20.
- Headline records (the first four) get the medal and the toast. Rep maxes are kept quietly
  (`SessionExercise.prHits`), as H6 asks, so the toast stays rare.
- An exercise's first-ever set is a baseline. Each kind also needs a best of its own to beat:
  filling an empty rep-max row, or a first e1RM after only 13+ rep sets, is not a record.
- Today's sets can beat today's earlier sets, so a first workout shows medals from set 2 on.
  This is the roadmap's rule, and StatsService already counted it that way.
- "Reps at bodyweight" is a set at 0 kg (within ε). It must beat every earlier set of that side,
  weighted ones included, since those show at least that many reps were possible. Weighted
  bodyweight sets get weight, e1RM and volume records on the added load until P8's effective
  load (logging.md §17).
- ε is 0.01 kg on weight, scaled by (1 + r/30) for e1RM and by r for set volume, so the same load
  within ε is never a record of any kind (the lb case).
- Sides: a side's set is measured against that side's sets and two-sided ones, and a two-sided
  set against all of them. A side's first set is its own baseline.
- Storage is the heaviest set at each exact rep count, per side, so the bests are order-free.
  History is read grouped in SQL (`SessionRepository.setBestsFor`: side, reps, load, first date,
  count), a few dozen rows per exercise however long the history. A plan test checks it uses the
  exercise index.
- Trends: `personalRecords` replays each session's sets in log order through `PrRecords`. A
  session counts once per exercise with a headline record; rep maxes alone don't count. The
  displayed best 1RM is unchanged (any reps, as the chart plots it).
- p3b's `BestSets` is gone. PREVIOUS's long press reads the workout's own records
  (`ActiveSessionController.bestSet`), which load with the workout, instead of indexing
  HistoryStore on the first press.

**PRs in the workout.**
- Records are read with "last time", while the notification prompt is up. If the read fails the
  workout still starts, without PRs. Exercises added mid-workout read theirs through
  `lookupRecords`; sets logged before they arrive are measured silently.
- The records are frozen at the start. Every change to an exercise's sets replays today's sets
  in log order on a copy (`_recomputePrs`): log, failed insert, Undo, correction, set type,
  swipe, restore, resume. A wrong PR goes away when its set is fixed or deleted.
- The record is celebrated on ✓, as Hevy does. A failed insert takes the medal back with the set.
- Feedback: `heavyImpact`, the toast, and an announcement ("Personal record, Back Squat: best
  estimated one-rep max, 122.5 kilograms"). There is one haptic, not logging.md's second medium
  impact 120 ms later. There is no banner: H6's overlay toast takes no layout space.
- The toast (`lib/widgets/session/pr_toast.dart`) is a glass pill under the status bar. It
  names the first headline record plus "+2 more".
  - In, a 2.5 s hold and out run as one `AnimationController`, so no timer outlives it; with
    reduced motion it doesn't slide.
  - It ignores pointers (Finish under it still works) and is excluded from semantics (the
    announcement covers it).
  - The screen owns it (`PrToaster`), so it goes with the workout. A newer record replaces it.
- The lecture's `Badge` isn't used: H3's medal replaces the set number in the SET cell, and a
  Badge would add a chip to a row with no width to spare (override 1).

**The clock (`lib/services/session_clock.dart`).**
- A small mutable value (start, paused seconds, open pause, last activity) whose methods take
  the time; the controller persists it after each change.
- Away: more than 30 minutes since the last activity. The whole gap is left out, with a passive
  snack ("Paused while you were away · 14h 00m") and no undo, as the roadmap says. logging.md's
  "Count it" action is dropped.
- Activity is a set logged, a resume, or leaving the app. Idle time with the app in front isn't
  time away, and a pulled-down shade (`inactive`) is ignored.
- Lifecycle: `touch()` runs on the first of `hidden` and `paused`. Coming back passes through
  `hidden` again, and touching then would erase the gap (a test caught it), so it is skipped.
- A workout reopened from Home has the gap applied when the screen opens, and a paused one stays
  paused. `resumeWorkout` reads the session row again, because HistoryStore's copy can predate a
  pause or touch.
- Writes:
  - `updateClock` writes the whole pause state, so a failed write is put right by the next.
  - `touchSession` writes only `last_active_at`, which is local and never syncs.
  - `finishSession` clears `paused_at` and saves `paused_seconds`.
  - `updateStart` moves only the start. Unlike History's `updateTiming`, the sets keep their
    log times.
- Logging while paused resumes the workout. That is announced, not shown as a snackbar: a
  snackbar would sit over the rows just above the dock, where the next ✓ goes (p3b's reasoning
  for Undo).
- Finishing while paused closes the pause first, so the paused time stays out. `finish()` saves
  the active seconds (the 20-hour bug).
- The rest timer keeps running while paused. P4 wires `RestTimerController.pause/resume` to this
  Pause (roadmap §3.10).

**Pause UI (H12).**
- The header's title, duration and totals are one 48 dp button that opens the Duration sheet:
  - the active time, and how much was paused or away;
  - "Started at", editable with `showTimePicker` (the most recent such time). It can't be in the
    future, after the first set or an open pause, or more than 24 h ago;
  - Pause or Resume, full width and tonal.
- While paused the header clock freezes, with a pause icon in place of the stopwatch.
- The paused banner ("Paused · 4:12", Resume) sits in the bottom glass above the rest panel and
  the dock, not under the header. The rows never move when it comes or goes: a lifter returning
  to a paused workout taps ✓, the workout resumes, and the next row is still under their thumb.
  Log stays put (tested).
- Above 150% text the banner keeps to one line: the hint goes (screen readers still hear it) and
  Resume shows its icon only.

**Text scale (item 12).**
- The clamp is 2.0 (`WorkoutTrackerApp.maxTextScale`).
- `text_scale_test` lays out at 200% on 360×640: every tab with the demo history, Settings and
  Welcome. The session at 200% was already covered by p3b's layout test.
- One fix was needed: Settings' backdrop swatch row had a fixed 136 dp height sized for 130% text.
  It now grows with the text. This is a one-line change, to keep the P2 merge small.

**Second run (the first died on a connection error with the work above in the tree).** I
reviewed it against the roadmap and H3/H4/H6/H12, rendered the toast, medal, Duration sheet and
paused banner at 360×640 at 100% and 200%, and fixed what fell short:
- **Records that can't be read are unknown, not empty.** Before, a failed read started the
  workout with no records, so its second set "beat" the first and got a medal and a toast, for a
  lifter with years of history. Now `PrBaseline.unavailable` measures nothing. An exercise added
  mid-workout (`SessionExercise.recordsReady`) has no records until its read lands: sets logged
  meanwhile get their medals then, silently. If the read fails it gets none. PREVIOUS's long
  press says "Best not available yet" instead of "No best yet". The unused `PrBaseline.merge`
  is gone.
- **Moving the start later drops the pause before it** (`SessionClock.moveStart`). Only the
  total of closed pauses is stored, and storing their times would need a migration, which P3
  doesn't own. So the paused time is taken to fall before the new start first. Otherwise a
  lifter who opened the workout, paused 20 minutes while waiting, then set the start to when
  they began would see the clock stuck at 0:00 for 20 minutes. The trade-off: if the pause was
  really after the new start, the workout reads that much too long (at most the shift). Moving the start earlier keeps
  every pause. `updateStart` saves the new paused time with the start, and a failed write puts
  back the start, the paused time and the last activity together.
- **200% text, beyond the tabs.** The routine builder and the exercise picker overflowed:
  each card's muscle and equipment row was a `Row`. Both are now a `Wrap` (P2's new
  `exercise_library_view.dart` already does the same, so the merge takes P2's version of the
  library row). `text_scale_test` opens both. These were checked at 200% and needed nothing:
  Pro, the free promise, Account, History's session detail and set edit sheets, the set-type
  sheet, every effort guide, the number dialog, the leave sheet and the finish dialog.
  At 200% the header has no room for the totals beside the clock, so they don't show. Screen
  readers still hear them.
- `SemanticsService.announce` is deprecated in this SDK. Its replacement,
  `sendAnnouncement(View.of(context), …)`, is what the PR, "Workout resumed" and Undo
  announcements use.

## P3, chunk p3d: the workout summary, the change set, HistoryStore and NudgeQueue

Roadmap P3 items 7, 8, 9, 10 and 13. Hevy's H13 (the save page and celebration) is not among
the P3 overrides (H1–H12), so the roadmap's summary is built, with the parts of H13 that fit
it (the workout's number, Update / Keep original over the change list).

**The summary (`lib/screens/workout_summary_screen.dart`).**
- Route name `'/workout-summary'`, arguments `{'sessionId': id, 'plan': SessionPlan}`. P2's
  `app_routes.dart` is built in parallel, so the workout screen pushes it with
  `WorkoutSummaryScreen.route` (a `MaterialPageRoute` carrying those `RouteSettings`) and the
  screen reads `ModalRoute` arguments. **At the merge:** register
  `WorkoutSummaryScreen.routeName: (_) => const WorkoutSummaryScreen()` in `AppRoutes.table`
  and push it with `pushReplacementNamed`; nothing else changes.
- It replaces the workout screen (`pushReplacement`), so Back and Done both land on Home.
  Done is `popUntil(ModalRoute.withName('/'))`. The "Workout saved 💪" snackbar is gone.
- It is worked out once, when it opens, from HistoryStore and RoutineStore
  (`WorkoutSummary.build`, `RoutineChangeSet.compute`); no controller is kept. Applying the
  change set therefore never moves the score it was offered under. A workout the stores
  don't have (its read-back failed) shows "Workout saved" and Done.
- **`plan` is an argument because the stores can't know it.** Rows the lifter added,
  removed or retyped without logging them, and rest changed on the card, live only in the
  controller. `ActiveSessionController.finalPlan` hands an immutable `SessionPlan` over at
  the finish; without it the change set falls back to the stored sets (below).
- Top to bottom: "Workout #12" (finished workouts up to this one, deleted ones aside), the
  name and date, the score (routines only), Duration · Sets · Volume with "+4% vs last
  time" (the last workout of the same routine before this one), the records, then the change
  set or, for freeform, Save as routine. Done is pinned below the list.
- Score (`WorkoutScore`): Lab 2's `r_i = min(done_i / target_i, 1)`,
  `round(100 × Σ target_i·r_i / Σ target_i)` over the routine's items as they are when the
  summary opens. done_i is working sets (`countsTowardTarget`), a single-side set once both
  sides are logged. The same exercise twice fills the first item's target, then the next.
  Exercises added mid-workout count toward the totals only. Freeform: no score, no band.
- Bands are `summaryBands` (`lib/data/summary_bands.dart`, `List<Map<String, Object>>`) with
  the roadmap's four labels. The hero shows the band, "6 of 9 planned sets done", and the
  scale of all four bands rendered with `...summaryBands.map`, the current one lit. Equal
  segments: by width, "100" would be a sliver.
- The hero numeral is `(MediaQuery.sizeOf(context).height * 0.12).clamp(56, 120)` with
  `TextScaler.noScaling`: at 200% it would otherwise be 150+ dp and push everything off the
  screen. It is already far larger than any scaled body text.
- Records: the workout's sets replayed in log order on the records of the workouts before it
  (`PrRecords`, the workout's and Trends' rules). One row per exercise with H3's medal, its
  headline record at the day's best ("New best e1RM · 134.2 kg · +2 more"). Rep maxes stay
  quiet, as in the workout.
- At more than 135% text the three stat tiles become full-width rows (label, value), so
  "Duration" never breaks mid-word. Checked at 360×640 at 100% and 200% with widget renders.
- Copy says "4 sets (was 3)", not "3 → 4": Barlow has no arrow glyph (checked in its cmap),
  and the words read the same to a screen reader.
- Not built from H13: the editable title, Duration and When rows (the workout's Duration
  sheet, H12, edits the start before finishing; P2's History "Change date" after), the
  `PageView` of cards, confetti and sharing (`share_plus` arrives in P6).

**The change set (`lib/services/routine_change_set.dart`).**
- Kinds: `setCount`, `warmups`, `target`, `rest`, `added`. Each item's changes are worked out
  against the routine's items as stored; skipped items (no working set logged, warm-ups
  alone included) are listed and **never changed**, whatever is ticked.
- **Explicit (ticked by default):** rows added or removed, a set type changed (the table's
  working and warm-up rows at the finish), sets logged past the plan, rest changed on the
  card, an exercise added and done. **Derived (unticked):** the target, the day's most
  frequent working weight × reps (a tie goes to the heavier, then more reps). A rep range
  keeps its reps; only its weight can move.
- Without the plan (it never fails to come, but the summary doesn't depend on it) a planned
  set not logged reads as skipped, not removed: only more sets than planned can show.
- `rest` covers the one rest value the card edits today; P4 adds the per-set strip and
  "→ Next" to the same kind.
- **Unlike H13, value-only changes are shown**, unticked: H13 hides them, but the roadmap's
  "derived off" needs them visible to mean anything, and nothing is rewritten unless the
  lifter ticks one. Hevy's binary choice is kept as the card's two buttons, Keep original
  and Update Legs (disabled with nothing ticked), over the collapsed `CheckboxListTile` list
  ("2 changes · 1 selected · Details").
- Applied in one transaction through `RoutineStore.save` (`RoutineRepository.save` updates
  items in place by id), against the routine **as it is when applied**: a change for an item
  deleted meanwhile is dropped, and a routine deleted meanwhile is an error, never a new
  routine. Added exercises go at the end with new ids. Shown once: nothing offers it again.
- The same exercise twice in a routine: sets carry no item until P7's `occurrence`, so they
  count for the first copy and the second is left as it is.

**Save as routine and Repeat workout.**
- `RoutineFromSession.items` plans each exercise as it was done (in the order it was first
  logged): its working sets, warm-ups and most frequent weight × reps, rest from
  `TrainingProfile.restFor`. Names are made unique (" (2)"). The default name is the one the
  workout was done under, else "Workout Oct 6".
- A freeform workout saved as a routine is linked to it (`SessionRepository.linkRoutine`
  sets `routine_id` and `name`), so it is that routine's last workout for prefill. A routine
  workout saved again (from History) stays with its own routine.
- History's session detail has Repeat workout and Save as routine above Delete, for
  finished workouts only. Save opens the same form in a sheet.
- **Repeat workout** (`startWorkout(context, repeat: session)`) starts a freeform workout,
  under the repeated one's name, whose exercises have no target: each table repeats that
  workout's sets (warm-ups, drops and all, from `PreviousSession.structure`) and its PREVIOUS
  column and prefill come from that workout. It isn't scored against the routine, which
  would count its own additions and skips against it. New `start(freeExercises:, title:)`.
- `sessionTitle` falls back to the session's stored name, so a repeat, or a workout whose
  routine was since deleted, shows the name it was done under instead of "Freeform
  workout" (`WorkoutSession.name` was stored for this). Resumed workouts take it too.

**The finish.**
- The dialog says "3 planned sets not logged." above the totals when working rows of
  routine exercises are still to do (`plannedSetsNotLogged`; a single side is half a set and
  doesn't count as done). The buttons stay Cancel / Finish: the shared `confirmDialog` (P2
  edits it too) has a fixed Cancel.
- **Leaving with nothing logged discards silently**, from the X (now the minimise chevron,
  H11) and from Finish alike: no sheet, no dialog, no summary. Nothing is lost but a start
  time.

**HistoryStore (item 9).**
- `load()` runs once at launch. Then `applyFinished(id)` reads back one workout (its row,
  `getSetsForSession` through `idx_set_entries_session`), `applyEdit` puts corrected or
  renumbered sets (or a changed row) in place, `applyDelete` takes one out. `updateSet`,
  `deleteSet`, `deleteSession` and the workout screen's finish and discard use them; a test
  counts that none reloads. Every change makes new lists and a new map.
- `sessionById` (finished or in progress) is named apart from P2's `find` (finished only),
  so the merge keeps both. P2's `updateTiming` still calls `load()`; it can switch to
  `applyFinished` after the merge.

**NudgeQueue (item 10, `lib/services/nudge_queue.dart`).**
- Pure over prefs (`nudge.lastShownDay`, `nudge.lastShown`): nothing in the active workout
  but critical nudges; `pick` gives every critical one plus at most one other per screen;
  one non-critical nudge per app-day (a calendar day), the one shown allowed to stay on its
  screen; the rest-permission card is critical and never counted.
- No P3 screen has a nudge yet (P4's late-alert card, P5's level-up, the rating prompt).
  The one nudge that exists, Pro's Trends tile, now **shares the day's one**:
  `UpsellPolicy.mayShowUnsolicited` is false once another nudge showed today, and the queue
  shows nothing on a day the tile showed. Both keep their own keys, so the existing upsell
  tests are unchanged.

**Tests.** Band edges 49/50/74/75/99/100 (pure and as scores) and freeform without a score;
`routine_change_set_test` (skipped kept, ids stable through the real repository, explicit vs
derived, rows, warm-ups, ranges, added, applied to the routine as it is now, duplicates,
save as routine); `nudge_queue_test`; HistoryStore's incremental updates with a counting
repository; the summary on screen (route name and arguments, Back, Done, score and scale,
freeform save, records, change set, hero sizes, 200% text); the finish dialog and silent
discard; Repeat and Save from History; the core loop end to end; and the 20k-set guard
(1,000 workouts: `startWorkout`'s reads about 12 ms of a 300 ms budget, a History edit under
1 ms of 100 ms, the summary about 1 ms of 300 ms, as the fastest of three runs). The
screenshot tool now shoots the summary (`13_workout_summary`) and taps Done.

## P3, review fixes

Two adversarial reviews of the P3 diff. What changed, and the one part not done as asked.

**H11: minimise, not close.**
- The header's X and the "Leave workout?" sheet are gone. A chevron-down ("Minimise
  workout") and the system Back go back to the tabs while the workout goes on. Home's
  existing "Unfinished workout" banner opens it again.
- The minimised workout stays in memory: `LiveWorkout` (`lib/state/live_workout.dart`, one
  `Provider` in `appProviders`) keeps its controller and its rest timer. So the rest goes on
  counting, its alert stays scheduled, and values set on rows not logged yet come back with
  it. One at a time: opening another workout ends the kept one. A kept workout discarded
  from Home (it leaves `HistoryStore.inProgress`) is ended too, so its rest alert is
  cancelled. A workout no longer in memory (another opened, the app closed) is rebuilt from
  the database as before.
- Minimising marks the workout active (`touch`). The time minimised then counts as away
  only past the usual 30 minutes, the same rule as a closed app. Minimising reads the
  workout back into `HistoryStore` (`applyFinished`, after the last insert settles), so the
  banner shows its sets.
- With nothing logged, minimising discards silently, as roadmap item 8 says of leaving: an
  empty workout would have no banner to come back through.
- The end of the list: accent "+ Add exercise", then [Workout settings] [Discard workout]
  side by side when both labels fit, stacked otherwise (a 360 dp phone at 100% already
  stacks them). Discard asks first when sets would go.
- Workout settings (`workout_settings_sheet.dart`): rating scale, pre-fill source (applied
  to this workout's pending rows at once through `ActiveSessionController.prefillFrom`),
  rest alerts and the plates drawing. They are the app's own settings. "Keep the screen
  awake" waits for H22's `wakelock_plus`, which this phase doesn't add.
- The leave sheet's "Finish & save" skipped the "N planned sets not logged" warning. With
  the sheet gone, Finish (with that dialog) is the only way to save.

**H10: the card's ⋮ menu** (`exercise_menu.dart`), in Hevy's order:
- Reorder exercises: a sheet with a `ReorderableListView` of names and drag handles, moved
  live (`moveExercise`). Screen readers get the list's move actions.
- Add warm-up sets: puts warm-up rows at the top so the exercise has three. They pre-fill
  from the ramp already in `PrefillPolicy` (40/60/80% of the first working set). It shows
  only while nothing is logged on that exercise: the ramp comes before the working sets,
  and inserting rows above logged sets would renumber them in the database.
- Exercise notes (H12, below), Add exercise below (H11, the picker, then right after this
  card), and Remove exercise in red. Removing one with sets confirms, then deletes them
  (`removeExercise` is async and puts the exercise back if the delete fails).
- **Replace exercise is not built.** It is P5's "Switch exercise" (H10 names both). P7
  adds the superset entries.
- The card's × for an added exercise is gone; Remove is in the menu.
- **The order and the tables are kept** in prefs as `session.order.<sessionId>`
  (`SessionLayoutStore`, through `SettingsController.sessionLayouts`), as H10 asks. The
  value is `finalPlan` as JSON, so it holds each exercise's rows and rest too, not only the
  order. It is saved after every change to the exercises, their order, rows or rest, and
  cleared on finish and discard. `resumeWorkout` hands it to `ActiveSessionController
  .resume(layout:)`. A workout reopened after the app was closed then comes back
  reordered, without the exercises removed, with those added (with no sets yet), and with
  rows added, removed or retyped. v4 has no column for this, and P3 owns no migration.
  A layout left by a workout discarded from Home's banner stays in prefs (a few hundred
  bytes, keyed by a unique id); nothing reads it again.
- **Order in the change set:** a new `RoutineChangeKind.order` with the workout's order
  of the routine's exercises and the ones it would add. It is explicit, so ticked by
  default. Applied, every item keeps its id and gets a new position; skipped items stay
  after the item they followed. Without it, added exercises still go last. "Add exercise
  below" counts as an order change. The summary words it "Exercise order: Leg Press, Back
  Squat, …".

**H12: the note in the card.** An exercise with a note (or single-side setup) shows it on
one 48 dp line under the header; a tap opens a compact sheet (`exercise_notes_sheet.dart`)
whose field saves as the lifter types (600 ms, and on close), through `LibraryStore` like
the details sheet. **Not done as the review asked:** an empty "Add a note" line on every
card. That line is 48 dp, a whole set row, on every card. §7.6's budget is already spent,
and the review's own layout finding needs that row. So an exercise without a note gets its
first one from the ⋮ menu ("Add a note"). The line appears once there is something to show.

**The layout budget, measured with §7.6's insets** (24 dp status bar, 16 dp home indicator;
`session_layout_test` now sets them). Before: dock 217 dp, 4 rows idle, 3 resting, and Leg
Press's name hidden under the dock. After: header 56 dp (§7.6), the dock 195 dp, the rest
panel 60 dp. That is 5 rows of an 8-set card idle, 4 resting, and the next exercise's name
above the dock. The trims:
- the ± buttons are 48 × 48 dp (were 48 × 56 "for a gloved thumb"; 48 dp is the target);
- Log and Undo are 50 dp tall (were 55);
- the effort caption is one 15 dp line;
- the gaps inside the dock and the rest panel are smaller;
- the card's header puts the "2/3" badge on the name's line, so ⋮ fits without a third
  line.
The effort row stays from before set 1 ("Rate after logging"), as the roadmap has it. A
single dock row ([− kg +] [− reps +] [✓]) would need about 350 dp at 48 dp targets, so it
stays two rows.

**Smaller fixes.**
- Duration sheet: a "Started at" later than now rolls back to yesterday only when the
  workout began yesterday (it crossed midnight). Otherwise `changeStart` turns it down
  ("can't be in the future"), where it used to become a 24-hour workout. The row shows the
  day when it isn't today ("Yesterday 23:30"). The rare start a little before midnight for a
  workout opened just after it can't be picked now. That is the price of never moving a
  start by a day silently.
- A set put back (snackbar Undo, or a failed delete) keeps its place in the log order
  (`RemovedSet.logOrder`), so the effort row and the dock's Undo stay on the set logged
  last.
- The dock's Undo takes back only the set the last Log or ✓ logged, once, within 10 s
  (`undoWindow`), and not once the lifter has picked another row or added one. A double tap
  on Undo can't take back two sets, and it can't reach a set logged long ago on another
  exercise. After that a set goes by swiping it. This is H1's "Undo on the post-log
  feedback".
- Warm-ups are "warm-up" in copy ("Log warm-up", "Effort · warm-up"). The SET column shows
  W, so no number shows that the table doesn't. Screen readers keep the place ("warm-up
  2"), since they can't see the rows (`spokenSetName`, `SetRowData.spokenName`).
- With the RIR scale, the table and PREVIOUS say "2 RIR" ("4+ RIR" at RPE 6 or less), not
  the stored "@8". Screen readers hear "2 reps in reserve".
- `startWorkout` and `resumeWorkout` ignore a second call until the first has pushed its
  screen (or failed). The guard is per navigator (an `Expando`), so nothing outlives a test
  or the app.
- A dock ± at its limit (0 kg, 1 rep) reads as a disabled button.
- Settings has "Pre-fill sets from: Last time / Routine targets" (`settings.prefillFrom`).
- `docs/plan/manual-steps.md` has a P3 section: the mid-range Android profile, the
  3-lifter set-table trial, and a device check of the 360 × 640 layout.
- The screenshot tool shoots the ⋮ menu (`06_exercise_menu`) in place of the leave sheet.
  `docs/devices/after/06_leave_sheet.png` is left from the last run until the tool runs
  again.

## P4a: rest engine

The engine half of P4 (roadmap §3, with hevy-reference H7, H8 and H9 where they differ):
the resolver, `RestPlan`, the timer, the alerts service, the permission flow, the
workout's own rest plan and rest in the change set. The UI half (the builder's
`RestPlanStrip`, the card's rest sheet and the bar's states, the Settings section, the
permission and late-alert cards, `RestStepper(allowOff)`) comes after the P2 merge. The
screen and session widgets got only the wiring that keeps today's rest panel and chip on
the new engine.

**Dependencies.** `clock` was already direct (moved to P0, see there). `fake_async: ^1.3.3`
is now a direct dev dependency (it was only transitive through `flutter_test`; it resolves
to 1.3.3 on Flutter 3.47.6). The timer tests drive its 200 ms ticker, the 180 ms pulses and
the 5-minute overtime in fake time.

**The resolver (`lib/services/rest_resolver.dart`).**
- The rules as §3.6 lists them, plus H8 as its own rule after rule 3 (`RestSource.dropNext`):
  when the next row of the table is a planned drop set, logging starts no rest. Two drops in
  a row rest neither time; the last drop gets rule 4.
- **n is the table's working rows, not the item's `target_sets`.** Rows added with "+ Add
  set" or taken out with a swipe change what this workout plans (P3's
  `plannedSetsNotLogged` counts them the same way). With the item's n, a lifter who added a
  fourth set would get "→ Next" and "Next: Curls" after set 3 with set 4 still to do. A set
  logged past the last row counts itself (the worked example's extra set 5).
- **k counts working sets done**, the set being logged included, not the row's place.
  Logging rows 1 and 3 then 2 rests "between sets" after row 3 and "→ Next" after row 2,
  since the exercise is done only then.
- A drop set before any working set rests as after set 1. A warm-up's rest is
  `min(warm-up rest, the exercise's rest)` as §3.6 says; the workout's own warm-up rest
  ("Keep" on a warm-up) is one value for the workout, since warm-up rest is a Settings value,
  not an item's (per-item warm-up rest is rejected in §3.18).
- The workout's plan starts as a copy of the routine item's, so the `routinePlan`
  fallbacks of rules 6 and 7 only matter for a value the workout cleared: clearing a box in
  the workout goes back to the routine's value, then to Settings.
- **"Workout done"** (rule 3, and the bar's "All sets done") is: there is a routine
  exercise, every routine exercise has its working rows done, and no exercise without a
  target has a row left. The last clause is how "an exercise added after everything else was
  done makes it false again" (§3.15) works, because an added exercise always has rows (H1).
  A freeform workout is never done. For the set being logged, rule 3 also needs it to belong
  to a routine exercise, as §3.2 says.
- `previewRest` looks past the first side of a single-side set (the rest after both sides),
  so the chip and the ⏱ never read "none" between sides. `restAfter(row)` is the literal
  decision, and `logNext` returns it worked out before the set goes in, so preview, log and
  bar always agree (tested on every log).

**Logging and rest (`session_actions.dart`).** A set that starts no rest (the first side,
the last set, a drop set next, timers off, Off) ends the rest under way: the lifter is
lifting again. That is also how overtime clears "on the next log". Rest is timed from the
tap (`startedAt: entry.loggedAt`). A failed write still skips the rest it started (P3's
`_restStartedBy`). Turning the current row into a drop set from the set-type sheet skips the
rest under way (`typeChangeSkipsRest`).

**The timer (`lib/state/rest_timer_controller.dart`).**
- Phases idle / running / overtime; `endsAt` is the only truth; `start(0)` does nothing,
  not even to a rest under way; a new `start` replaces the rest under way (rule 4's
  restart). ±15 works only while counting down (H7: none while idle), so P0's idle `adjust`
  of `defaultSeconds` is gone; `defaultSeconds` stays for the ⏱ with nothing in focus.
- **The end alert is not taken down at zero.** In front, the in-app channel's sound is due
  at that moment and the tick can land first; away, an inexact alarm can still be on its
  way. It stays through overtime and goes when the overtime ends (Done, the next set, five
  minutes) or when the lifter comes back to the app after it ran out, since by then it is
  only noise. The late check runs before that, so a held-back alert is still pending to be
  found.
- Past the five minutes while the app is away, the rest doesn't go idle (that would cancel a
  very late alert and skip the late check); the ticker stops, and coming back checks, then
  goes idle.
- Zero in front: `RestHaptics.pulse` three times, 180 ms apart (timers, cancelled by a skip),
  and an announcement through `SemanticsService.sendAnnouncement` on the implicit view (the
  timer can outlive the screen when minimised). `SemanticsService.announce` is deprecated in
  this SDK (P3 found the same).
- **Pause.** Pausing the workout keeps the time left and takes the alert and the countdown
  down; resuming starts from there. A rest in overtime just ends. A rest started from the ⏱
  while the workout is paused runs (the lifter asked for it). The screen follows the pause
  edge-triggered, so its own listener never pauses a rest started by hand.
- **The snapshot** (`rest.active`) is §3.4's shape, plus `"paused"` (milliseconds left) for
  a paused rest, still `"v": 1` (an older reader ignores it). It is saved after every change
  that alters it, cleared when idle. `restore` ignores another workout's, clears a stale one,
  and brings a rest that ran out back in overtime without haptics (and checks whether the
  killed run's alarm was late).
- `dispose` always clears the alert, the countdown and the snapshot: it runs only when the
  workout ends (finish, discard) or is ended in memory (another workout opened, as P3 does).
  A killed process never gets there, so its alarm fires.

**The alerts service (`lib/services/rest_alert_service.dart`).**
- `RestAlerts` and its value types moved here (§3.11) and `rest_timer_controller.dart`
  re-exports them, so files that only knew the old place keep compiling.
- `RestEndAlert` carries the exercise and the "next" text rather than a title and body; the
  service words them ("Rest over", "Next: Bench Press · Set 3 · 8 × 60 kg").
- `_kick()` drains one loop of platform calls: each notification has a slot (wanted,
  applied), and the loop runs until both match. The same wish twice is one call. A slot the
  timer has never asked about is left alone, so a fresh process doesn't cancel the alarm of
  a run that was killed mid-rest; the first wish (even "none") is always applied.
- Exact alarms allowed since an alert was posted (seen by `refreshPermissions` on resume):
  the alert is posted again, on time.
- Channels as §3.11, all created at init. iOS: the in-app alert plays only the sound; the
  heads-up one also presents the banner if the app comes to the front before it fires. The
  ongoing countdown is Android only.
- A test reads the manifest: `SCHEDULE_EXACT_ALARM` is declared, `USE_EXACT_ALARM` never.

**Permissions (`lib/services/rest_permission_flow.dart`).**
- `RestStore` (`lib/state/rest_store.dart`) owns `rest.permissionAsked`, `rest.exactAsked`
  and `rest.lateAlertSeen`; `SettingsController.restPermissionAsked` now reads it.
- **Until the permission card exists, the launcher runs step 1** (`run()`) just before the
  first workout opens, as P0 did, so the prompt is still never at launch or mid-set. The
  card replaces that call.
- Step 2 (exact timing) is not run automatically: opening a system settings page unasked
  would be a surprise. `needsExactStep()` tells the card when to offer it; Settings'
  "Exact timing" row may call `requestExact()` again at any time.
- **Late alerts.** On resume, `wasLate` runs for a rest that ran out while away; the first
  time it is true, `rest.lateAlertSeen` is set and `NudgeQueue.request(lateRestAlerts)` asks
  for the one card after the workout. `NudgeQueue` gained a small request list
  (`nudge.requested`: `request`, `isRequested`, `resolve`); `pick` still applies the caps, so
  the card can never show in the workout. No card is drawn yet.

**Lifecycle.** The screen forwards every lifecycle event to the timer, which is idempotent
on its side (hidden then paused is one leave). **A minimised workout's rest** (P3's
`LiveWorkout`) had no observer, so its alert stayed on the in-app channel with the phone
locked; `LiveWorkout` now forwards the lifecycle through an `AppLifecycleListener` while it
keeps one. Cold start (`restColdStart`, in `main` after the stores load, since it needs the
open workouts): the countdown always goes; a rest whose workout isn't open loses its alert
and snapshot; the rest edits of every workout not open are dropped (the spec drops them
only with a stale snapshot; a workout discarded from Home would otherwise leave them
forever).

**The workout's own rest plan.**
- `SessionExercise.rest` is a `RestPlan`; `restSeconds` is now its default. Routine
  exercises start from the item's plan, others from `restFor` (a big lift or not, P1's
  `TrainingProfile.restFor`).
- `rest.sessionPlan.<id>` holds only what differs from that start, plus the workout's
  warm-up rest, keyed `item:<id>` (the same exercise can be in a routine twice) or
  `exercise:<id>`. It is saved after every rest edit, restored by `resumeWorkout`, and
  cleared at the finish or discard. P3's layout JSON keeps its `rest` (the default), so an
  older layout still reads; the plan wins where both exist.
- `RestStore` and `NudgeQueue` hang off `SettingsController` (`settings.rest`,
  `settings.nudges`), like P3's `sessionLayouts`, since it is the tree's prefs owner.
- `keepAdjusted(e, decision, seconds)` writes the field that produced the rest (§3.9) and
  returns the snack text; ±15 alone changes nothing.

**Rest back to the routine.**
- The change set's `rest` kind now carries both plans (`fromRest`, `toRest`): the rest after
  each set, per-set values and "→ Next". They are compared as they would be stored, for the
  larger of the item's sets and today's, so a value past the last box never shows as a
  change. They are explicit, so ticked. `restChanges` gives the same list from the
  controller.
- **Applied in P3's one transaction, not `RoutineRepository.updateItems`.** P3 already saves
  the change set through `RoutineStore.save`, which updates items in place by id. A second
  transaction for rest could half-apply a change set, and a set-count change has to land
  first for the per-set values to be stored for the new n. The roadmap's outcome is kept:
  when rest changes were ticked and none of their items is left (edited in the builder, or
  the routine deleted with only rest ticked), `save` returns "Routine changed; rest times
  not saved." and the summary shows it. Exercises added in the workout are never written
  back (their `added` change keeps P3's default rest).
- The summary describes a per-set change as "rest 2:00 · 1 custom · then 2:30 (was …)".

**The chip and the ⏱ (§3.16 "two different values").** The card's chip shows
`previewRest`, or the exercise's rest when the next set rests none for another reason (the
last set, a drop next, timers off), and "Rest off" for 0. The header's ⏱ starts
`previewRest(focus)`; with timers off it starts `RestLimits.fallback` (H7). The chip
rebuilds with its own card (P3's revisions), so "workout done" changing because of another
card can leave it a value behind until its card changes; the bar (UI half) watches the whole
controller.

**Settings.** `settings.restTimersEnabled` and `settings.restLockScreen` (both default on)
on `SettingsController`, read at each set and each sync; the screen listens, re-syncs the
timer, and skips the rest when timers are switched off mid-rest. `settings.restAlerts` was
already read live. `TrainingProfile`'s rest keys and level defaults came with P1.

**Tests.** `rest_resolver_test` (one case per rule, the worked example, extra sets, the
drop restart, the warm-up `min`, H8), `rest_plan_test` (JSON, `normalizedFor`, clamp),
`rest_timer_controller_test` (fake time; every §3.17 bullet, plus pause, the hidden
overtime, the restart and `restColdStart`), `rest_alert_service_test` (every §3.17 bullet,
plus the killed run's alarm, re-posting once exact is allowed, iOS, the manifest),
`active_session_rest_test` (every §3.17 controller bullet, H8 through the table, Keep, the
change set and its note), `rest_permission_flow_test` (asked once across both entry points,
the exact step, the late note), `nudge_queue_test` (requests), and
`screens/active_session_rest_test` (the ⏱ and the chip agree, no rest after the last set,
the lifecycle through the screen and through `LiveWorkout`, Settings live, Pause, the drop
switch, a rest restored after a kill). Two P3 tests changed: one logged twice in the same
fake instant (the same wish is now one alert), one relied on `setRest` with an unchanged
value to rebuild a card.
