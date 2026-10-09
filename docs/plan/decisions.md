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

---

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

---

## Merge: P3 into main (after the cloud, p6-data and p2-ui merges)

`git merge --no-ff --no-commit p3-verified` on top of main (P0, P1, the cloud groundwork,
p6-data and p2-ui). 15 files conflicted. P3's workout (set table, dock, effort, PRs,
pause, minimise, summary, change set, nudges, prefill) runs inside P2's shell and theme,
with main's data and cloud features around it. This entry covers the conflicts, the hooks
both sides left (P2's "Merge notes", main's "Merge checklist" in `manual-steps.md`), and
what the merge changed beyond them. `pubspec.yaml` didn't change on P3, so the lock is
main's.

**Conflicts.**
- `decisions.md`: main's sections (P6, P7, the p6-data merge, P2, the p2-ui merge) come
  first, then P3's five, then this entry, as the p2-ui merge did with its branch. P3 was
  committed beside P2 (18:29), before the p2-ui merge entry (19:04), so strictly by time
  it would sit inside main's run; the branch's work kept together reads better.
  `manual-steps.md` auto-merged with P3's section after P1; it moved to after "Merge:
  p2-ui into main" for the same order.
- `app.dart`: P2's `MaterialApp` (named routes, light and dark themes, Mode, the overlay
  style under the theme) with P3's clamp, `WorkoutTrackerApp.maxTextScale` = 2.0 instead
  of P2's 1.3.
- `workout_launcher.dart`: P3's launcher (the open-once guard, Repeat workout, previous
  performance, records, layouts, the minimised reopen) pushing all three of its screens
  with P2's `adaptiveFullscreenRoute` (a Cupertino full-screen page on iOS).
- `settings_screen.dart`: P2's chrome and sections. P3's "Rate each set" and "Pre-fill
  sets from" sit once each in Preferences, after main's "Week starts on" and before
  Default rest. P3's backdrop row height (grows with the text) replaces P2's fixed 136.
- `settings_controller.dart`: main's `_read()`/`reload()` holds P3's three keys too
  (`prefillFrom`, `effortScale`, `platesExpanded` are fields now, not reads on each call),
  so "Erase all data" and a restore reset them with the rest. Setters follow main's
  order (field, notify, write). `sessionLayouts` stays a `late final` store: it reads
  prefs on every call and holds nothing to reload.
- `history_store.dart`: P3's incremental store with main's Recently deleted. `_put` now
  files a row by its own state (deleted, finished or in progress), so `deleteSession`
  (soft for a finished workout), `restoreSession`, the last set of a workout going to
  Recently deleted, and P2's `updateTiming` (Change date) all read back one workout
  (`applyFinished`) instead of reloading the history. `deleteForever` and a discard stay
  `applyDelete`. Main's rule wins over P3's on the last set: the workout goes to Recently
  deleted with that set, not deleted for good.
- `stats_service.dart`: main's `_live` (Recently deleted never counts) and calendar-day,
  week-start `startOfWeek`, with P3's set-type rules and `PrRecords`. Nothing in P3 does
  its own week arithmetic; every week goes through `startOfWeek(firstWeekday:)`.
- `session_tile.dart`: main's imported-title rule first, then P3's stored-name fallback.
  The detail sheet has P2's Change date, P3's Repeat workout and Save as routine (finished
  workouts only), and main's Delete (to Recently deleted, with Undo).
- `set_entry.dart`, `demo_seeder.dart`, `harness.dart`: both sides' members and imports.
- `app_palette.dart`: both sides' getters (P2's `selectionEdge`, `shadow`, `muscle`; P3's
  `cardSurface`, `rowAlt`), then the light counterparts below.
- `exercise_library_screen.dart`: P2's (the row moved to `exercise_library_view.dart`,
  which already wraps the muscle and equipment line, P3's only change there).
- `contrast_test.dart`: both sides' tests; P3's set-table test now runs for the Chalk
  palettes too.
- `demo_seeder_test.dart`: both tests. P3's counts only live workouts: main's demo
  puts a short bench duplicate in Recently deleted.

**What else the merge needed.**
- **The summary is a named route.** `AppRoutes.workoutSummary` (`'/workout-summary'`)
  builds `WorkoutSummaryScreen`, which reads `{'sessionId', 'plan'}` itself. The workout
  pushes it with `pushReplacementNamed` and `WorkoutSummaryScreen.arguments(...)`; the
  `route()` helper is gone. Done's `popUntil(ModalRoute.withName('/'))` matches P2's
  initial route, `AppRoutes.home`.
- **The workout's picker is P2's `/library`** through
  `pickExercises(alreadyAdded:, holder: ExerciseHolder.workout)`, for Add exercise and
  the ⋮ menu's Add exercise below.
- **Session cards are a solid `GlassPanel(blur: false)`**, P2's deferred item: the same
  fill (`cardSurface`), border and radius as P3's `DecoratedBox`, now a Material, so the
  header's ink shows, and the high-contrast path is P2's.
- **Every colour P3 added has a Chalk shade** (getters, one hunk in `AppPalette`; the dark
  palettes keep P3's exact colours):
  - `warmupText`: W, the plate yellow on dark, `_goldText` on chalk (5.0:1 on a done row,
    where the yellow is 1.3:1).
  - `dropText`: D, P3's `#8AB4F8` on dark, `#1F5BBF` on chalk (5.1:1 on a done row).
    `set_labels.dart`'s `dropSetText` constant is gone; `setTypeColor` reads the palette.
  - `recordText`: the PR medal, the toast's text and border, and the summary's records.
  - `accentLarge`: the rest countdown, its ring and line, the effort guide's numerals and
    the summary's lit band (3:1; `accentText` on chalk). The current row's bar and ✓, the
    effort chip's edge, the dock's emphasised button, the Duration sheet's outline and the
    set-type sheet's ✓ use P2's `selectionEdge`.
  - `rowAlt` steps darker on chalk (4% ink): a lighter stripe on a near-white card didn't
    show.
  - Icons in `accent` stay, as on P2's own screens (accent is for fills and icons).
- **The minimised workout and main's data screens.** `LiveWorkout.end()` runs before
  "Erase all data" and before a replacing restore (a merge leaves it alone), so no
  controller writes to a workout that is gone and its rest alert is cancelled; its sets
  stay in the database until the erase or restore, so a failure leaves it resumable.
  `LiveWorkout.holds(id)` makes the library's details sheet treat an exercise of the
  minimised workout as held: no Merge or Delete, "after your workout". The merge's own
  `ExerciseInWorkoutException` covers an open workout's logged sets and its routine's
  exercises, not one added mid-workout (or a repeated workout's) before its first set;
  since the review round `holds` covers those too, minimised or not (below).
- **The drawer's guide row** (P2's note): "RPE guide", "RIR guide" or "Effort guide",
  after Settings' scale (RPE when off), opens P3's `showEffortGuide`.
- **200% text reaches main's screens.** The drawer header overflowed (Flutter's
  `DrawerHeader` is a fixed 160 dp): it is now a container with DrawerHeader's look and
  a minimum height, so it grows. Back up and restore, Recently deleted, Import, Progress
  photos, Account, Pro, the free promise, the export sheet and the session detail needed
  nothing on Android; on iOS the session detail did, and the exercise details sheet's
  offline demo did on both (review round, below).

**P3's preferences, key by key** (`PreferencePolicy`, `AppStorage.keptPreferences`).
- `settings.prefillFrom`, `settings.effortScale`: the lifter's choices. They travel in
  the backup file (under `settings.`), and the erase resets them.
- `session.platesExpanded`: how the card was last left, like a remembered tab. It stays on
  the phone (no portable prefix) and the erase clears it.
- `session.order.<sessionId>` (`SessionLayoutStore`): an open workout's tables. Not in the
  backup file: a restored unfinished workout comes back as its routine and sets have it,
  as when the key can't be read. The erase clears it with the workout. A replacing
  restore leaves the phone's old key, keyed by an id nothing reads again (P3 already
  accepts the same for a discard from Home).
- `nudge.lastShownDay`, `nudge.lastShown` (`NudgeQueue`): this phone's bookkeeping, like
  `upsell.*`. Not in the backup; the erase clears them.
- None needs `InstallMarker.deviceLocalKeys`: Android Auto Backup carrying them to a new
  phone does no harm.

**Tests added** (20):
- `test/screens/workout_in_shell_test.dart` (4): Add exercise opens `/library` as the
  workout's; a minimised workout holds its exercises against Merge and Delete until it
  ends; the erase ends a minimised workout before it starts (an erase step checks) and
  its rest alert is cancelled (fails without the change); History's detail has Change
  date, Repeat workout, Save as routine and Delete, which moves it to Recently deleted.
- `contrast_test.dart` (2 per palette, 12): the records, W, D and the large accent on
  every surface; the dark palettes keep P3's colours, chalk gets its shades. The set-table
  test now covers the chalk rows, the zebra's visibility and the medal.
- `set_table_test.dart` (1): in Chalk the card is a solid `GlassPanel` with no blur above
  the table, and W, D, F and the medal read on every row shade.
- `history_store_test.dart` (1): Change date reads back one workout.
- `text_scale_test.dart` (1): main's screens behind Settings and the drawer, and the
  session detail, at 200%.
- `navigation_test.dart` (1): the drawer's guide row follows the scale.

**Tests adapted to the merged UI.**
- `history_store_test.dart`: the last set's delete moves the workout to Recently deleted
  (with its set), restore and delete-forever stay incremental, and no full read happens.
- `effort_picker_test.dart`: Settings through P2's drawer (`openSettings`), and each of
  P3's rows found once.
- `logging_loop_test.dart` (P2's): a stepped weight shows in the dock and in the current
  row, so it is looked for in each.
- `text_scale_test.dart`: Settings through the drawer (the avatar opens the drawer now),
  and P2's pages inside the tabs (Exercises, Calendar, Lifts, Goals) scrolled too.
- `set_table_test.dart`: W and D compared with the palette's getters.
- `workout_summary_test.dart`: the summary pushed by name.
- `backup_service_test.dart`, `app_storage_test.dart`, `week_start_test.dart`: P3's keys
  in the portable and device-local sets, the erase, and `reload`.

**Left as they were.**
- P2's "Log a past workout" on an empty calendar day stays deferred: it needs the finish
  path to take a date, which is a feature, not a merge.
- Hevy H18 (exercise detail with Summary | History | How to) stays deferred; P3's
  `pr_service` it waited for is here now.
- P3's "Try the set table with 3 gym users before the merge" in `manual-steps.md` is still
  open, and nothing here waives it (review round, below).
- `tool/screenshots/capture_test.dart` merged cleanly and analyses; it wasn't run (it
  rewrites `docs/devices/after/`).

**Review round** (two reviews of the staged merge and an audit of the p2-ui merge; each
finding was checked against the code first, and three pairs were the same finding).
- **Chalk on main's screens.** Main's import "Check" (label and icon) and the mapping
  sheet's assisted-weight note were the plate yellow, 1.4 to 1.65:1 on chalk. They read
  the new `AppPalette.warningText`: the yellow on every dark palette, `_goldText` on chalk.
  Not `accentText`, which is green on Garage and would read as "Matched". Marks of state
  take `selectionEdge`: Pro's chosen plan (edge and radio), the summary's change-set
  checkboxes (their overrides are gone, so P2's `checkboxTheme` applies) and the cloud
  consent box. That one is `CheckboxListTile.adaptive`, and a `CupertinoCheckbox` doesn't
  read the theme, so it spells out the theme's colours. Main's "in every palette" tests
  (Pro, Account) now loop over the Chalk palettes too, checking those marks at 3:1, and
  Import (review list, mapping sheet) and Back up and restore have their own.
- **What a backup file holds is said.** Back up names favourites and progress photos,
  and its count line adds "N progress photos" when there are any, so body photos aren't
  shared unknowingly. Info.plist's "Photos stay in the app, on this device" stays: the
  app sends them nowhere, and sharing a file is the lifter's own act. Deleting a progress
  photo now says that backups made before, this phone's safety and weekly copies
  included, keep it until they're replaced. Taking the photo out of those copies was
  rejected: a safety copy is a snapshot to go back to, and rewriting every zip on a
  delete is a lot of work for it.
- **A photo box in memory refuses the images too.** `DirectoryBackupSection` takes
  `writable`; the progress images pass `progressPhotos.canSave`. A restore or merge then
  fails both photo sections, reported, before the folder is touched, so the phone's
  images stay with the records in the box that didn't open. The p2-ui merge entry's
  "fails that section (reported)" is now true of both.
- **One app name.** The share subjects, the routine message and its error, the backup
  errors and the importer's label for our own CSV use `AppInfo.name`; a test greps `lib/`
  for the literal (comments aside, split literals joined).
- **Large text on iOS.** There `AdaptiveTextButton` is a `CupertinoButton`, which doesn't
  shrink, and at 200% the session detail's Change date and `SectionLabel`'s action
  (Trends' "Add goal") overflowed; Android's `TextButton` fitted. `isLargeText` (over the
  1.3 these rows were drawn for) puts the action under its line; at 1.3 and below they
  look as before. Both platforms also pass at 130% and 160%. The offline demo box is a
  frame's 3:2 height, or as tall as its message and Try again need. `text_scale_test`
  runs on Android and iOS, and opens the details sheet offline from the library and from
  a workout's card.
- **Holding an exercise.** `LiveWorkout.holds` also reads the saved tables
  (`session.order.<id>`) of every unfinished workout, so an exercise added before its
  first set is held after a relaunch as when minimised: in the details sheet, and in an
  import's Undo, which takes a `keepExercise` (the screen passes `holds`). Rejected:
  rewriting `session.order.*` when an exercise merges (a delete would still drop the
  card), and ending the workout before Undo as the erase does (Undo takes back what the
  import made; the lifter's open workout isn't that).
- **A minimised workout is open for the shell.** `LiveWorkout.keeping`; the return from
  the background then skips the refresh and the store's messages, as with the workout's
  screen up (the cloud merge's note).
- **Home's backup card goes through `NudgeQueue`** as `Nudge.backup`: it waits for a day
  with no other nudge or Pro tile, and records itself once shown, so Pro's tile waits a
  day after it. `SettingsController.nudges` holds the queue, as `sessionLayouts` (both read
  prefs on each call).
- **An exercise on two imported cards.** Each card is numbered from 1
  (`SetEntry.occurrence`). `numberedAsOneCard` numbers later cards after the first, and
  PREVIOUS (so prefill and Repeat workout) and Save as routine read past workouts through
  it: Repeat gives one card with both blocks, Save as routine one item with every working
  set and the usual most frequent weight × reps. One item per card, as main's importer
  makes, was considered: a workout here has one card per exercise and the change set
  matches items by exercise, so it couldn't carry two. `StatsService` counts sets by card
  too.
- **Supersets** survive Save as routine: `RoutineExercise.withSupersets` is main's
  importer's rule (2 or more members next to each other, renumbered 0, 1, 2…), moved out
  of `ImportService` so both use it. Repeat workout doesn't carry them: P3's workout has
  no supersets to show.
- **Warm-ups in the copy.** Trends' volume and sets captions say warm-ups are left out.
  Home's banner counts every saved set, warm-ups too (`StatsService.loggedCount`): "0
  sets saved" after two warm-ups was wrong, since Resume brings them back.
- **Tests only**, for behaviour that was right: the erase puts the Mode back to dark and
  a backup carries it; a replacing restore ends a minimised workout and cancels its rest
  alert, and a merge leaves it minimised and resting.
- **Open, for the owner.** P3's "Try the set table with 3 gym users before the merge" is
  still not run. This merge doesn't waive it: running it first, or committing first and
  running it on main, is the owner's call (`manual-steps.md` says so under the step).

**Checked.**
- `flutter analyze`: no issues.
- `flutter test`: 1518 passed, also under `TZ=Africa/Cairo`. The first run once the
  resolution compiled (with the contrast tests above, before the other new tests) had 4
  failures: P3's HistoryStore test (main's Recently deleted), P3's Settings test (P2's
  drawer), P3's 200% test (the drawer header) and P2's logging-loop test (P3's dock).
- After the review round: `flutter analyze` no issues; `flutter test` 1560 passed, also
  under `TZ=Africa/Cairo` (42 more, the iOS runs of `text_scale_test` among them). Each
  fix's new test was run without the fix first and failed (the iOS 200% overflows, the
  offline demo box, the photo box in memory, Chalk's import yellow, the minimised
  workout's store messages, the Undo and relaunch holds, the banner's warm-ups).
- `DemoSeeder` (`demo_seeder_test.dart`) and `test/layout_test.dart` pass.

## Feature flags core (pre-P4/P5)

The experience-level flag core (roadmap §4.1–§4.4, the first two test bullets of §4.13),
built on main before P4 and P5 start in parallel. Nothing in the UI reads a flag yet: P4's
rest UI consumes `Feature.restControls`, and P5 builds onboarding, Training settings,
programs and progression on top.

**The API (kept small; P4 and P5 build on it as is).**
- `lib/models/feature.dart`: `enum Feature { restControls, builderAdvanced, setTypePicker,
  strengthCharts, formCues, autoApplyProgression }`, each documented with what it controls
  (§4.3), plus `Feature.fromName`.
- `lib/config/level_presets.dart`: `LevelPresets.flags` (the B/I/A table as a const
  `Map<ExperienceLevel, Map<Feature, bool>>`), `LevelPresets.defaults` (a `LevelDefaults`
  per level), `LevelPresets.isOn(level, feature)` and `LevelPresets.defaultsFor(level)`.
- `TrainingProfile`: `isOn(Feature)`, `overrides`, `setFlag(Feature, bool)`,
  `resetOverrides()`, `setLevel(ExperienceLevel)` and `defaultEffortScale`.
- `lib/widgets/feature_gate.dart`: `context.feature(f)` (a `select`, for build methods),
  `context.featureNow(f)` (a `read`, for callbacks) and `FeatureGate(feature:, child:,
  fallback:)`, whose fallback is nothing unless given.

**Flags.**
- `isOn(f)` is the stored `training.flag.<f.name>` when it is a bool, else
  `LevelPresets.isOn(effectiveLevel, f)`. No level chosen means Intermediate, as before, and
  P1's `migrateLegacy` already stores Intermediate for legacy installs.
- Intermediate is on for the four flags whose controls exist today and off for `formCues`
  and `autoApplyProgression`, which are P5's Beginner help. So no existing control can
  disappear for a current install. The presets test lists the four "today" flags
  explicitly, so a new `Feature` fails it until someone decides which group it is in.
- `setFlag` to the value the current level's preset gives removes the key, so the flag
  follows the level again. Any other value stores the bool. Both notify.
- Overrides outlive `setLevel`, including one that now matches the new preset: it applies
  again if the level changes back, and it still counts as the lifter's in `overrides` (P5's
  "Your 2 custom settings stay"). Considered and rejected: dropping overrides that match the
  new level on a level change, because that would make a round trip B → I → B lose them.
- Unknown `training.flag.*` keys (from a newer build, or a restored backup) and values of
  the wrong type are ignored by `isOn` and `overrides`. `resetOverrides` removes every
  `training.flag.*` key, unknown ones included, because "Reset to level defaults" means all
  of them.
- `setLevel` stamps `levelSetAt` and keeps the overrides. Choosing the level already
  stored does nothing, so the level-up rule's weeks at the level keep counting (§4.10).
  Choosing Intermediate with no level stored does store it. It doesn't touch `onboardedAt`.
  `completeOnboarding` and `migrateLegacy` now write the level through the same private
  `_writeLevel`.

**Defaults.** `LevelDefaults` is a small const class, not a record, so P5 can add the rest
of §4.4 (new builder items, start weights, freeform reps, the NULL progression rule) as
fields without touching every caller. This pass holds only rest compound/other (90/90,
120/90, 180/120) and the effort scale (simple, rpe, rpe). P1's private `_restPreset` is
gone: `restCompoundSeconds` and `restOtherSeconds` read `LevelPresets`, and nothing they
return has changed. P5 still owns `training_defaults.dart` and `training_limits.dart`'s
start weights and steps.

**The effort scale follows the level until picked.**
- The key stays P3's `settings.effortScale` in `SettingsController`. Moving it to
  `TrainingProfile` (as the roadmap says for P5) would need a key migration, and the P3
  tests and widgets all select it there, so that is left to P5.
- A stored value is the lifter's pick and always wins, even one that equals the level's
  default (unlike a flag, no key is removed). The Settings row is a choice between four
  options, not a toggle away from a preset. With no stored value the controller returns
  `TrainingProfile.defaultEffortScale`: `simple` for Beginners, `rpe` otherwise.
- Existing installs don't change. Any install with a stored scale keeps it. Every install
  from before levels has no level or Intermediate, so it gets `rpe`, the old default. Only
  a Beginner (P5's onboarding, or a backup with `training.level: beginner`) gets
  Easy/Good/Hard.
- `SettingsController(prefs, {defaultWeekStart, TrainingProfile? training})`. `main` now
  builds the profile first and passes it, and the test harness does the same. The
  controller listens and notifies only when the level's scale actually changes while
  nothing is picked, so a rest change doesn't rebuild every effort row. `dispose` removes
  the listener. Without a profile (unit tests that build the controller alone) it uses a
  private `TrainingProfile` over the same preferences, so it still reads the stored level
  but hears of no change. Rejected: having the controller read `training.level` itself
  (a second owner of the key), and wiring the listener in `appProviders` (the harness
  would have to repeat it).

**Storage.** `training.flag.*` follows the other `training.*` keys, all by prefix, so no
registry needed a new entry:
- The backup file carries it (`PreferencePolicy`'s `training.` prefix; its doc now names
  the flags).
- "Erase all data" clears it (not in `AppStorage.keptPreferences`).
- `InstallMarker` leaves it alone: it is the lifter's choice, so Android Auto Backup
  bringing it to a new phone is right.
- Sync carries no preferences.
- Tests: `backup_service_test`'s portable set gained `training.flag.restControls` and
  `training.flag.formCues` (the file must hold exactly the portable keys), and
  `data_eraser_test`'s setup gained `training.flag.restControls` (the erase must leave only
  the library version).

**Small fix.** `integration_test/session_perf_test.dart` now writes the install marker
(`InstallMarker.resetIfNewInstall(prefs, await InstallMarker.directory())`) before setting
`rest.permissionAsked`, as `demo_script_test.dart` does. Before this, on a fresh install
`main` forgot the key at launch and the notification prompt blocked Start on iOS and
Android 13+. Only `flutter analyze` covers it; the integration tests weren't run.

**Tests added.**
- `test/config/level_presets_test.dart` (5 tests): every level lists every feature and has
  defaults; Intermediate hides nothing that exists today; B/A match §4.3; the §4.4 rest and
  effort defaults; `Feature.fromName`.
- `test/state/training_profile_test.dart`, 17 more:
  - feature flags (10): the Intermediate preset with no level; flags follow the level;
    `setFlag` stores and wins; back to the preset removes the key; `setLevel` keeps
    overrides and stamps `levelSetAt`; the same level is a no-op and none → Intermediate
    stores; `resetOverrides`; unknown keys and wrong types are ignored; each setter
    notifies once; rest and effort defaults come from the presets.
  - the effort scale (7): by level; a level change moves it and notifies until picked; a
    pick that matches the level is kept; a stored scale is kept; no profile still reads the
    level; after an erase; dispose stops listening (checked to fail without the
    `removeListener`).
- `test/widgets/feature_gate_test.dart` (3): `context.feature` rebuilds on a flip and only
  then; `context.featureNow` reads without subscribing; `FeatureGate` child, fallback,
  default nothing, and an override outliving a level change.
- `test/widgets/effort_picker_test.dart` (1): a Beginner's open workout rates
  Easy/Good/Hard, and a level change switches it to RPE in place.

**Checked.** `flutter analyze`: no issues. `flutter test`: 1586 passed (main's 1560 plus the
26 above). `DemoSeeder` (`demo_seeder_test.dart`) and `test/layout_test.dart` pass.

---

## Merge: integrated main into p4 (P4a on top of the cloud, p6-data, p2-ui and P3 merges)

`git merge --no-ff --no-commit merged-p3` on `p4` (P4a's rest engine, branched from
`p3-verified`). Main brings P0–P3, the cloud groundwork, p6-data, P2's shell and the P3
merge with its review fixes. 7 files conflicted. This entry covers the conflicts and what
compiled but would have broken.

**Conflicts.**
- `decisions.md`: main's sections as they were, then P4a's (committed at 19:14, before
  the P3 merge at 21:11), then "Merge: P3 into main", then this entry. `manual-steps.md`:
  P4a's copy of the P3 section is dropped (main's copy, with its note on the 3-lifter
  trial, is kept). P4a's section moves after it, before "Merge: P3 into main", in the same
  order.
- `pubspec.yaml`: both dev dependencies (P4a's `fake_async`, main's
  `flutter_launcher_icons`) and main's icon block. The lock merged without conflict
  (`fake_async` as a direct dev dependency).
- `main.dart`: main's launch steps (Hive, favourites, progress photos, `AppStorage`, the
  backup exclusions, the weekly copy) plus P4a's: the countdown cleared after `init`,
  `restColdStart` once the stores are loaded, and the `RestPermissionFlow` provider. The
  import of `rest_timer_controller.dart` is gone (`RestAlerts` lives in the service now).
  Main's erase step called `restAlerts.cancel`, which P4a's interface doesn't have; the
  step is now `RestStore.eraseStep`, running `stopRest` (see below).
- `rest_alert_service.dart`: P4a's service (three channels, the desired-state loop) with
  main's `androidSmallIcon` and `androidAccent`. The init settings and the end alert use
  them as main's did, and the lock-screen countdown uses them too, since it is also a
  status-bar icon.
- `settings_controller.dart`: main's `_read()`/`reload()`. P4a's `restTimersEnabled` and
  `restLockScreen` are now fields read there (before, they read prefs on every call), and
  their setters follow main's order (field, notify, write). `_restPermissionAsked` and
  `markRestPermissionAsked` are gone because `RestStore` owns the flag. It reads prefs on
  every call, so `reload` has nothing of its own to refresh. Both sides added `nudges`;
  one is kept, with both doc comments.
- `exercise_card.dart`: main's solid `GlassPanel(blur: false)` with P4a's chip value
  (`restSeconds: _restShown(c, exercise)`).

**What else the merge needed.**
- **Erase and restore stop the rest.** `LiveWorkout.end()` disposes a minimised workout's
  timer, and P4a's `dispose` clears its alert, its countdown and its snapshot. That path
  needed no change; its tests now also check the countdown and `rest.active`. What it
  misses is a rest left by an earlier run. `restColdStart` keeps that alarm while its
  workout is open, and no timer holds the rest until the workout is opened again.
  `stopRest(alerts:, store:)` in `rest_store.dart` cancels the end alert and the
  countdown and removes `rest.active`, whichever workout they were for.
  - The erase runs it as its `rest alert` step. `main` adds the step, and so does the test
    harness now, so widget tests run the app's real erase.
  - The backup screen runs it after a replacing restore that went through, complete or
    not. It doesn't run after a merge (the open workout stays, alarm and all), or when the
    restore failed (nothing changed).
  - Rest edits (`rest.sessionPlan.<id>`) stay. The erase clears every preference anyway.
    After a restore, the next cold start drops the edits of workouts that are no longer
    open, as with `session.order.<id>`.
- **P4a's preferences, key by key** (`PreferencePolicy`, `AppStorage.keptPreferences`,
  `InstallMarker`; the doc comments now list them).
  - `settings.restTimersEnabled`, `settings.restLockScreen`: the lifter's choices. They
    are under `settings.`, so they travel in the backup file. The erase resets them, and
    `reload` reads them.
  - `rest.active`, `rest.sessionPlan.<id>`: this phone's rest and an open workout's edits.
    They have no portable prefix, so the backup file leaves them out, and the erase clears
    them. `InstallMarker` doesn't forget them: they belong to a workout that Auto Backup
    brings along, and cold start and the timer's `restore` treat them as after any
    relaunch (a rest long past is cleared).
  - `rest.permissionAsked`, `rest.exactAsked`, `rest.lateAlertSeen`: the install's flags.
    The backup file leaves them out, and the erase clears them (main's rule: the phone
    starts over as a new install). `InstallMarker.deviceLocalKeys` now lists all three,
    by `RestStore`'s constants. Before, an Auto Backup restore would carry the last two
    over, so the new phone would never offer "Exact timing" or explain a late alert of
    its own.
  - `nudge.requested`: like main's other `nudge.*` keys (this phone's, cleared by the
    erase).
  - P4a adds no `training.*` key: `TrainingProfile`'s rest keys came with P1.
- **Asked at most once per install.** The key string is the same (`rest.permissionAsked`,
  now `RestStore.permissionAskedKey`). `InstallMarker` runs before the controllers are
  built, and `RestStore` reads the flag on every call, so a reset is seen at once. One
  install asks once across launches, and a phone restored from Auto Backup asks once
  more. The erase still clears the flag, as on main, so the permission card can show
  once more after an erase; where the OS remembers the answer, it replies without a
  prompt. Keeping the flag through the erase (an `AppStorage.keptPreferences` entry) is
  the owner's call.
- **Colours.** P4a adds no coloured text. The chip's "Rest off" is in the theme's text
  colour and its ⏳ is accent (icons stay accent, as main decided). The rest panel is
  main's (`accentLarge`, `selectionEdge`). Main's contrast tests already cover all of it,
  so they are unchanged.
- **The summary's snack.** The change-set card saves inside the summary's route, so P4a's
  "Routine changed; rest times not saved." still shows. The workout's rest plans
  (`PlannedExercise.rest`) reach the card through the named route's arguments.
- **`setRest` with an unchanged value no longer rebuilds a card** (P4a). Main's Chalk
  set-table test relied on it to repaint the medal; it now uses `updateDraft`, as P4a did
  for P3's tests.

**Tests added** (7):
- `workout_in_shell_test.dart` (3): a rest left by an earlier run (its workout open,
  nothing minimised, the alarm still set): "Erase all data" cancels it and its snapshot;
  a replacing restore does the same and keeps the phone's flags; a merging restore leaves
  it. The erase and replace tests failed without `stopRest`.
- `install_marker_test.dart` (2): the rest flow's three flags are forgotten on a new
  install, while the rest under way, a workout's edits and the two switches stay; and the
  prompt is asked once per install across launches, and once on a restored phone.
- `rest_timer_controller_test.dart` (1): `stopRest` on the real alert service takes down a
  killed run's alarm and countdown that cold start kept, and the snapshot, and keeps the
  flags and the rest edits.
- `workout_summary_test.dart` (1): through the named route, a rest change shows in the
  change set ("rest 2:00 (was 1:30)"). With the routine's item replaced meanwhile,
  updating shows the snack.

**Tests adapted.**
- `install_marker_test.dart`: `settings.rest.markPermissionAsked()` in place of the
  removed `markRestPermissionAsked()`.
- `set_table_test.dart` (main's Chalk test): `updateDraft` rebuilds the card.
- `workout_in_shell_test.dart` (main's erase and restore tests): also check the countdown
  and `rest.active`, gone after the erase and a replace and kept after a merge.
- `backup_service_test.dart`: P4a's keys in the device-local and portable fixtures. A new
  phone gets none of the old phone's `rest.*` keys, and it does get the switches.
- `app_storage_test.dart`: the erase clears P4a's keys. `week_start_test.dart`: `reload`
  reads the two switches.

**Checked.**
- The first full run, once the resolution compiled, had one failure: main's Chalk
  set-table test, which relied on `setRest` repainting the card (fixed above).
- `flutter analyze`: no issues. `flutter test`: 1653 passed, 0 failed, also under
  `TZ=Africa/Cairo`. Each new erase and replace test failed with `stopRest` taken out.
- `DemoSeeder` (`demo_seeder_test.dart`) and `test/layout_test.dart` pass. Not run: the
  integration tests and the screenshot tool (they need a device), and device builds.

---

## Merge: p4 (P4a rest engine) into main

- Only two conflicts: this log (both sides appended; the flag core first, then the p4 merge entry, by time) and the `PreferencePolicy` doc comment (both lists combined: the rest switches and the hand-set feature flags).
- Kept main's erase behaviour that clears `rest.permissionAsked`, so after "Erase all data" the permission card may show once more. Erase means starting over, and the OS never re-prompts after a denial anyway; the card only explains and offers the system setting.


---

## P4, chunk p4b: the workout's rest UI

The in-workout half of P4's UI on the P4a engine: the rest panel's states (roadmap §3.9
with hevy-reference H7), the resting dock's budget, the card's rest row and rest sheet
(H9), the shared strip widgets for the builder chunk, the permission card and the
late-alert card (§3.12), and keeping the screen awake (H22). Not in this chunk: the
builder's card and strip (H16), Settings' "Rest timer" section.

**The rest panel (`lib/widgets/rest_timer_bar.dart`).**
- `restBarState(phase, workoutComplete, timersOffAfterLog)` picks the state: a rest
  under way wins, then "All sets done", then the timers-off note; otherwise there is no
  panel at all (H7). Each state has a key (`RestTimerBar.runningKey`, …) for tests.
- **Running:** the 44 dp ring, the countdown (`numeral(32)`), the caption, −15 / +15 /
  Skip (48 dp pills, Skip tonal with an accent edge: Log stays the screen's one red).
  - **The caption leaves the exercise's name out when the next set is the same
    exercise's**: "Next: Set 2 · 5 × 100 kg", and "Next: Leg Press · Set 1 · 10 × 160 kg"
    when the focus moves on. Beside three 48 dp buttons the caption has about 115 dp on a
    360 dp phone, so the full "Next: Back Squat · Set 2 · …" was cut to "Next: Back
    Squat …", which says nothing the dock below doesn't. The semantics label and the lock
    screen keep the full `nextUpLabel`. `nextUpLabel(unit, withExercise:)` is the only
    engine change for it.
  - **Keep:** after −15 / +15, "Keep 1:45" takes the caption's line (so the panel keeps
    its height), with the whole time block as its 48 dp target. It calls `keepAdjusted`
    and shows the engine's snack ("Back Squat rest after set 2 is 2:45 for this
    workout."). The timer gained `markKept()`: the kept length becomes the rest's, so
    Keep goes away until the next ±15. **Beginners get no Keep**: they have no rest
    controls to keep it in (§3.14); their ±15 changes this rest only.
- **Overtime:** "+0:12" in green over "Go · Back Squat set 2" (one line, so the panel
  keeps its height), and Done. The engine clears it on the next log or after five minutes.
- **All sets done:** "All sets done" with a tonal Finish that runs the header's Finish.
- **Timers off:** "Rest timer off" with [Start 1:30], shown for five minutes after a set
  is logged (the time a rest would have taken to run out and go), then nothing; the
  header's ⏱ starts the same fallback. H7 has only the ⏱ here; the roadmap's note is kept
  as feedback right after a log, when the lifter would expect a rest.
- **The header's progress line** (2 dp, accent) is drawn over its bottom edge while
  counting down (`RestProgressLine`), so the header keeps its height.
- **Keyboard form:** with a text keyboard up, the glass shows only a rest under way, as
  one 48 dp line just above the keys (`−15 · 01:30 · +15 · Skip`, or `Go · +0:12 ·
  Done`); with no rest, nothing is drawn over the keys. The bottom bar keeps one widget
  tree in every case (offstage parts, not removed ones), so the set dock keeps its element
  while the keyboard comes and goes, and a value dialog it opened keeps its opener.
- At least 64 dp, growing with the text (at text scale above 1.35 the buttons go on a
  line of their own); no `AnimatedSize`. The list's bottom padding is the glass's real
  height through the scaffold's `extendBody`, as P3 had it.
- **Zero in front** is the engine's (three heavy pulses, "Rest over. Next: …"); the
  screen's timer uses the defaults (`SystemRestHaptics`, the implicit view's
  announcement). A widget test now checks both through the platform channels.

**The resting dock's budget.** Measured at 360 × 640 with §7.6's insets (24 dp status
bar, 16 dp home indicator): while resting, the glass is the panel (64), the effort row
(62), the steppers (50) and Undo/Log (51) with their gaps and the 16 dp inset: 253 dp,
40% of the phone, and the current row plus three more (4 set rows) in view; idle it is
195 dp and 5 rows. That is the floor with all four parts: a fifth row needs about 40 dp
more, which only dropping the effort row or the steppers while resting would give, and
the steppers are the two-tap ±step this chunk must keep. So the work here was keeping
the new panel (ring, caption, Keep) at P3's 64 dp in **every** state, the timers-off note
included (its detail was cut to one line: "Turn it back on in Settings.").
`session_layout_test` now checks, in each state (running, Keep, overtime, timers off):
4 rows and the current row in view, Log where it was, the panel at 64 dp, every panel
button at least 48 × 48 dp, and the glass at most 40% of the phone.
- **P3's effort row ⓘ is now a 48 dp target** (`EffortPicker.infoWidth`), so the dock
  meets Android's tap-target guideline at 390 dp. At 360 dp the RPE row's six chips are
  46.7 dp wide (P3 keeps them at 44 dp at least, the iOS minimum); 48 dp chips and a
  48 dp ⓘ need 336 dp, and moving the ⓘ to the label line would cost 33 dp of the
  budget. Left as P3 decided.

**The card's rest row (H9).** It is the header's second line, as P3 placed the chip
(a line of its own would cost a set row on every card, §7.6). The target ("4 × 5 ·
100 kg") follows it only when both fit whole; on a 360 dp phone it gives way, since the
rows below show it. Copy: "Rest 2:00", "Rest 2:00 · 2 custom", "Rest off", or "Rest 3:00 ·
next set" when the next set rests a value of its own (a per-set value, → Next or a
warm-up's), all from `previewRest`, so the row, the ⏱ and the panel agree. Beginners
(`Feature.restControls` off) see the same line as plain text with no tap action.

**The rest sheet (`lib/widgets/session/rest_sheet.dart`).** "Rest for Bench Press":
"Every set" (`RestStepper(allowOff)` and the presets Off / 1:00 / 1:30 / 2:00 / 3:00 /
5:00 as `ChoiceChip`s through `GlassChip`), then the strip, then "Applies to this
workout. You can save it to Legs when you finish." Every change goes to the workout's
plan at once (`setRest`, `setSetRest`, `setNextRest`, kept in `rest.sessionPlan.<id>`).
- **The strip only for routine exercises.** An exercise added in the workout rests one
  value (the resolver's rule 8 has no per-set values for it), so its sheet is the stepper
  and "Applies to this workout."
- Sets done are off (50%, `enabled: false`); the box the next set takes is highlighted
  with an accent-tinted fill and an accent label, never the accent edge a custom box has
  (the first build used the edge, and the two looked the same).
- **Reset** says where it goes. A box the workout changed from the routine's value goes
  back to it ("As in Legs (2:30)"); otherwise "Same as set 1 (1:30)" or, for → Next,
  "Use app setting". Because an empty box in the workout falls back to the routine's
  value, "Same as set 1" on a box the routine sets writes set 1's value.
- Closing the sheet puts the list back at the offset it had when the sheet opened (review
  C6), whatever moved it meanwhile.

**Shared widgets (`lib/widgets/rest_plan_strip.dart`, for the builder chunk).**
`RestBox` (64 × 48 dp at least, growing with the text; styles `standard`, `ghost` (dashed
edge, secondary text), `custom` (accent edge and a dot); semantics like "Rest after set
3, 3 minutes, custom"), `RestPlanStrip` (`slotsFor`, `valueOf`, `styleOf`, `nextSlot`,
`describe`; a `Wrap`, so more than about six boxes take a second line), `RestPresetChips`,
`showRestPicker` (a glass sheet: the stepper with Done, presets that pick at once, the
reset; returns a `RestPick`), `restSummary`, `restText` and `spokenRest`. "→ Next" draws
its arrow as an icon: Barlow has no "→" glyph. `RestStepper` gained `allowOff` (below
0:15 is Off, + from Off is 0:15) and a pure `RestStepper.step`.

**The permission card (`RestPermissionCard`, `lib/widgets/rest_alert_cards.dart`).**
- **It replaces the launcher's prompt.** `startWorkout` and `resumeWorkout` no longer ask
  for anything; the workout opens at once. The card sits at the top of the list before
  the workout's first set, and goes for good with that set (an undone set doesn't bring
  it back), so nothing ever asks mid-set. A workout resumed with sets has none.
- Step 1 (alerts on, never asked): "Hear when rest is over, even with your phone locked.
  [Not now] [Allow]". Allow is `RestPermissionFlow.run()` (marked before the prompt, so
  one prompt whatever the answer); Not now is `decline()`. Asked at most once per install
  across the card and P5's onboarding switch, through the same flow. A denial says
  "Notifications are off, so rest alerts won't show with the phone locked."
- Step 2, right after Allow, on Android 12+ with exact alarms off: "Exact timing
  (recommended): alerts can be minutes late without it. [Not now] [Allow]", which opens
  Alarms & reminders. Offered once (`rest.exactAsked`, set by either button). A lifter
  asked before (onboarding asks step 1 only) gets this step alone at the top of a later
  workout, before its first set.
- `RestPermissionFlow` gained `declineExact()` and `exactDenied()`, and `needsExactStep()`
  is false while the phone blocks the notifications themselves (on time or late, none
  would show). Settings' "Exact timing" row (a later chunk) can still call
  `requestExact()` at any time.
- The card is `Nudge.restPermission`, critical, so the no-nagging caps let it show in the
  workout.

**The late-alert card (`LateRestAlertsCard`).** Last on the workout summary, once: when
`Nudge.lateRestAlerts` was requested (P4a, on resume) and `NudgeQueue.mayShow` allows it
there. Shown, it is recorded as the day's nudge and resolved; if another nudge already
showed today, it waits for a later summary. "Rest alerts were late on this phone.", then
[Allow exact timing] where exact alarms are off, and on Android the battery settings for
Xiaomi, Oppo / Realme, Transsion (Tecno, Infinix, itel) and Samsung. The app reads no
device info, so all four show; `BatteryTip.forManufacturer` narrows them once a
manufacturer is known (no dependency added just for this). On iOS it says what to check
instead (notifications on, no Focus holding them).

**Keeping the screen awake (H22).**
- **Dependency: `wakelock_plus: ^1.8.0`** (Android's `FLAG_KEEP_SCREEN_ON` on the
  activity's window, iOS's `isIdleTimerDisabled`; no permission, and it only acts while
  the app is in front). 1.8.0 is the newest that resolves on Flutter 3.47.6: 1.8.1
  depends on `dbus ^0.8.0`, and `flutter_local_notifications` 22's Linux plugin on
  `dbus ^0.7.8`. It brings `package_info_plus` 10.2.2 as a transitive dependency.
- `lib/services/screen_awake.dart`: `ScreenAwake` (the phone, behind an interface;
  `WakelockScreenAwake` never throws) and `KeepScreenAwake`, which keeps the screen on
  while anything holds it and tells the phone of changes only. Holders, not a switch: a
  workout screen opening while the last one is still closing (minimise, then Resume at
  once) must not let the screen sleep. `appProviders` takes `screenAwake` (the harness
  passes `FakeScreenAwake`).
- `ActiveSessionScreen` holds it while mounted and the setting is on, re-checked on every
  Settings change, and releases it in `dispose` (finish, discard, minimise).
- `settings.keepScreenAwake` on `SettingsController`, on by default, read in `reload`,
  switched by "Keep screen awake" in the Workout settings sheet. Classified like the
  other switches: the backup file carries it (`settings.*`, the `PreferencePolicy` doc
  names it), "Erase all data" clears it, and `InstallMarker` leaves it (the lifter's
  choice travels with Auto Backup). The four classification tests list it.
- The rest's end sound stays the notification channel's (H22's hearing-aid note); nothing
  holds an audio session.

**Tests added.**
- `test/widgets/rest_bar_test.dart` (16): idle shows no panel and the ⏱ starts
  `previewRest(focus)`; the running panel and its caption; timers off and its five
  minutes; the final set's "All sets done" (and an exercise added after); overtime, Done,
  the next set and the five minutes; Keep for the rest after each set and for a per-set
  value; a Beginner's ±15 without Keep; the tap-target and label guidelines in every
  state; the lock-screen countdown on paused / resumed; the three pulses and the
  announcement at zero; no overflow at text scale 2.0 on 360 × 640 in five states; the
  keyboard form.
- `test/widgets/session_rest_sheet_test.dart` (13): the row's copy; "Rest off";
  Beginners' read-only row; the sheet edits this workout only and is kept for a restart;
  the strip (done boxes off, next highlighted, one box edited, reset, → Next); no strip
  for an added exercise; the list's offset restored; the strip's helpers, the summary,
  `RestStepper.step`, the box sizes and wrap, and the picker's results.
- `test/widgets/rest_permission_card_test.dart` (9): Start opens at once and the card asks
  once (the flow then says `alreadyAsked`); Not now; a denial; the exact step once on
  Android 12+; none where it doesn't exist; the exact step alone after onboarding;
  logging never asks (and an undone set doesn't bring the card back); alerts off; a
  resumed workout.
- `test/widgets/late_rest_alerts_card_test.dart` (5): found late mid-workout, shown only
  on the summary, once, with exact timing and the four makers; no button with exact
  allowed, and Close; another nudge today; iOS; `BatteryTip.forManufacturer`.
- `test/services/screen_awake_test.dart` (5): `KeepScreenAwake`'s holders; the setting's
  default, write and reload; on only while the workout screen is up (minimise, Resume,
  finish); the Workout settings switch at once and kept; off before, never on.
- `session_layout_test` (1, above), `rest_permission_flow_test` (1: no step 2 where it
  can't help or doesn't exist, `declineExact`, `exactDenied`), `rest_timer_controller_test`
  (1: `markKept`), `notification_permission_test` (1: Start shows no prompt, the card's
  Allow does).

**Tests adapted.**
- The harness: `pumpSession(firstWorkout:)`, false by default, sets `rest.permissionAsked`
  (unless `prefs` says otherwise), as on every workout but the first, so the card doesn't
  take the top of every test's list. `FakeRestAlerts.exactApplies` stands for a phone
  without the exact-alarm switch. `AppHarness.screenAwake` is the fake phone.
- The old "Resting" label is gone (the panel says what comes next), so tests find the
  panel by its key. With "All sets done" up there are two Finish buttons, so tests that
  finish a complete workout tap the header's (`.first`). The rest row now reads "Rest 2:30
  · next set" where the chip read "Rest 2:30".
- `active_session_logging_test`'s three launcher-prompt tests are replaced by the card's
  tests; `active_session_rest_test` expects no prompt from Start.
- The integration tests (`demo_script_test`, `session_perf_test`) set `rest.exactAsked`
  as well as `rest.permissionAsked`: nothing prompts by itself any more, but the card (and
  on Android 12+ its exact step) would take the top of the first workout's list and move
  what the scripts tap.
- The four key-classification tests (backup, erase, install marker, reload) list
  `settings.keepScreenAwake`.
- `text_scale_test`'s details-sheet test starts its workout with the card answered: at
  200% the card pushed the exercise card's thumbnail (what the test taps) under the dock.

**Not done here (later P4 chunks or P5).** The builder's card rebuild and strip (H16):
the widgets above are ready for it, and the builder chunk keeps new-item defaults behind
one function for P5's `TrainingDefaults`. Settings' "Rest timer" section, with its
"Exact timing" row.

**Checked.** `flutter analyze`: no issues. `flutter test`: 1728 passed, 0 failed. The
panel's states, the sheet and the permission card were also rendered to PNGs at 360 ×
640 with the app's fonts and looked over (that is how the truncated caption, the cut
"1 custom" and the look-alike highlight were found). `DemoSeeder` (`demo_seeder_test`)
and `test/layout_test.dart` pass. Not run: the integration tests and device builds (no
device), so `wakelock_plus` on a phone and the Android 12+ exact step are on the manual
checklist with the rest of §3.17's.

---

## P4, chunk p4c: the routine builder's card and rest

The builder half of P4's UI (roadmap §3.8 with hevy-reference H9 and H16, which win where
they differ): the builder's exercise card rebuilt as the workout's card, the per-set rest
sheet it opens, the routine's own rest under the list, and the Beginner view. Not in this
chunk: Settings' "Rest timer" section (a later P4 chunk), P5b's rule picker and target RPE.

**The card is the workout's card without ✓ or PREVIOUS (H16, the full rebuild).**
- `RoutineExerciseCard` (`lib/widgets/routine_builder/routine_exercise_card.dart`): the
  header (drag handle, thumbnail, name with muscle and equipment, Remove), the note line as
  before, the rest row, then SET · KG · REPS with one 48 dp row per set, warm-ups first,
  striped like the workout's (`SetTable.rowColor`, its column and row sizes), and "+ Add
  set". Solid (`GlassPanel(blur: false)`), as the workout's cards are.
- The rebuild did not need H16's fallback: every builder test could be adapted (below), so
  none was dropped.
- **One target per item.** `routine_exercises` has one `target_reps`/`target_weight` for
  all working sets (per-set targets would need a migration; P4 has none). So the rows show
  that target in every working row, and a KG or REPS cell on any of them opens the number
  dialog titled "Weight for all 3 sets" / "Reps for all 3 sets": the lifter is told before
  typing that it is every set's. Values are checked in the dialog (0 to 2000, 1 to 999),
  so the Sets/Reps/Weight fields, their validators and "Check the sets for …" are gone;
  the form keeps the name. A weight left untouched keeps its exact kilograms (the dialog
  returns the initial value as is), which is what P1's `_shownWeight` did.
- **Sets are rows.** "+ Add set" adds a working set (up to 999, the old field's limit);
  the SET cell's sheet removes one, and so does a swipe left, with Undo (each row has an
  identity, so the swiped row is the one that goes and Undo puts it back). The last
  working set can't be removed or made a warm-up: "Keep at least one working set."
- **Warm-ups through the set-type sheet (H2), not the stepper.** The SET cell opens
  `showSetTypeSheet(full: false)`: Warm-up, Normal, Remove set. A routine stores no drop or
  failure sets (no column for planned set types), so those stay the workout's. A working
  row made a warm-up joins the W rows at the top (warm-ups come first in the workout too);
  a warm-up made Normal becomes the first working set. `warmup_sets` is the number of W
  rows, at most 10 (the CHECK): "At most 10 warm-up sets."
- **The 40/60/80% ramp is kept.** W rows show what the workout will prefill, worked out by
  the workout's own rule (`PrefillPolicy.seedFor` with the item as target, the empty bar
  as floor), with the share under the weight ("25 / 40%"). They are read-only: there is
  nothing per warm-up to store.
- **Rep range (`Feature.builderAdvanced`).** The REPS header is then a button ("Reps or a
  rep range for Bench Press"): a sheet with Reps / Rep range. Range opens a two-field
  dialog (From, To, the top above the bottom, "To" selected and starting at reps + 4), and
  every row shows "8–12"; Reps clears the top. Without the flag the header is a label, a
  stored range still shows "8–12" (hidden is not deleted), the cell asks for the reps
  alone, and reps past the top make it a fixed count (the CHECK; P1's rule, kept).
  Considered: a separate max field under the table (rejected: H16 says the header).
- **New-item defaults behind one function**, `newRoutineItem(exercise, restSeconds:)` in
  `lib/state/routine_item_draft.dart` (3 × 10 at 0, no warm-ups). **For P5:** swap its body
  for `TrainingDefaults` at the merge (§4.4: targets by level and kind, the last top set or
  the equipment's start weight); if that needs history, make `_addExercises` await it
  before its `setState`. The rest it is given stays the builder's (below).
- **For P5 also:** the builder never shows the full set-type sheet, so `setTypePicker`
  needs no gate here. P5b's rule picker and target RPE belong on this card behind
  `builderAdvanced`; `RoutineItemDraft.base` already carries those columns through a save.

**The editing model (`RoutineItemDraft`, a `ChangeNotifier`).** Rows (with identities),
reps and the range, the weight in kilograms, the `RestPlan`, and the saved item it started
from (`base`, so the target RPE, rule and superset survive). The screen listens to every
draft for "unsaved changes"; each card rebuilds on its own draft only. `toItem` saves the
rest through `RestPlan.normalizedFor(n)`, the same rules as `encodeOverrides(n)` (which
`toMap` applies again).

**The rest row and the per-set sheet (§3.8 in a sheet, as H9/H16 say).**
- The row is H9's copy, as the workout's card: "Rest 2:00", "Rest 2:00 · 2 custom", "Rest
  off" (`restSummary`), in accent, a 48 dp button read "Rest 2:00, 2 custom, change". The
  roadmap's "Rest 2:00 after each set" title and its `ExpansionTile` are replaced by the
  row and its sheet (H16: "the rest row opens P4's per-set RestPlanStrip sheet"); the
  lecture's `ExpansionTile` is still used by the exercise details' how-to.
- `showRoutineRestSheet` (`routine_rest.dart`), laid out like the workout's: "Rest for
  Bench Press", "Every set" (`RestStepper(allowOff)` and Off / 1:00 / 1:30 / 2:00 / 3:00 /
  5:00), then p4b's `RestPlanStrip` (`max(1, n − 1)` boxes plus "→ Next"; "Every set" and
  "→ Next" with one set), then "Set 1 sets the rest for every set. Tap another set to
  change only that one." It listens to the draft, so the boxes follow every edit; it
  restores the list's offset on close (review C6), as the workout's does.
- Box semantics as §3.8: box 1 moves every ghost; box k ≥ 2 writes only `overrides[k − 1]`;
  a value equal to box 1's stays custom (`withSet` stores it). The picker offers a way back
  only for a box with a value of its own: "Same as set 1 (2:00)", and for "→ Next" "Use
  app setting (Same as sets)" or with Settings' own value ("(Off)", "(2:30)"). A ghost
  "→ Next" shows Settings' "Before next exercise" (`training.restBeforeNextSeconds`), or
  box 1 when that is "Same as sets".
- **Sets going down and up.** The draft's `overrides` keep their full length, so 4 → 2 → 4
  brings set 3's value back; it is dropped only on save. The number of boxes follows the
  rows. §3.8's "an empty or invalid Sets field keeps the last valid n" has nothing left to
  guard: the count is rows, never empty or invalid.

**The routine's own rest, under the list (`RoutineRestPanel`).**
- The "One for all / Per exercise" toggle and its inference are gone; each exercise keeps
  its own rest (the old toggle overwrote it).
- **Intermediate and Advanced:** "Rest for new exercises 1:30 [stepper]" and "Apply to
  all", which asks "Apply 1:30 to 5 exercises? Custom per-set times are kept." and sets box
  1 of every exercise (per-set values and "→ Next" stay). The stepper alone changes no
  exercise.
- **Its starting value** (design/rest.md §5.2): an existing routine starts at the rest most
  of its exercises share (a tie: Settings' if it is among them, else the first exercise's
  of them; `routineRestOf`), and new exercises then take it. A new routine (or one with no
  exercises) follows Settings: big lifts get `restCompoundSeconds`, others
  `restOtherSeconds`, as P1's builder did; the panel shows the "other" time and, while the
  two differ, "Big lifts get 2:00, from Settings." Once the lifter moves the stepper or
  applies it, every new exercise takes that one time. It is not saved itself.
- **Beginners (`Feature.restControls` off):** only "Rest between sets", the same stepper,
  which sets box 1 of every exercise as it moves and never touches a per-set value or
  "→ Next". No rest rows on the cards. A card whose rest differs from the routine's (its
  own box 1, a per-set value or a "→ Next") shows "Custom rest on this exercise · Show";
  Show draws its boxes read-only (`RestPlanStrip` with no `onTap`: no button semantics),
  and saving keeps them. The flag, not the level, decides (a Beginner with
  `builderAdvanced` on gets the REPS header and still the single stepper).

**Smaller changes.**
- `RestPlanStrip.onTap` is optional (read-only boxes); `RestBox` with no `onTap` is not a
  button to screen readers. The workout's sheet always passes one, so it is unchanged.
- **The builder's snackbars float above Save.** Save sits at the bottom of the body, where
  a floating snackbar covered it (the old "Check the sets" snackbar did, and an Undo there
  would have blocked Save for four seconds). `_notice` lifts them by the Save bar's
  measured height; the "first edit takes a problem snackbar away" rule is kept.

**Tests added.**
- `test/widgets/routine_builder_rest_test.dart` (11), §3.17's builder list: Sets 3 → 5
  gives 4 boxes plus Next (and one set gives Every set + Next); editing set 1 updates the
  ghosts, not a box of its own (the sheet's stepper too); editing set 3 marks only it
  custom, at box 1's value, saved as `[null,null,120]`, and "Same as set 1" clears it;
  4 → 2 → 4 restores the override and saving at 2 stores NULL; a 90/120/180 routine with
  per-set values and → Next saved unchanged keeps every row; Apply to all keeps the
  per-set values and → Next; a Beginner sees only the routine stepper (no rest rows, no
  Apply), sees the custom line and its read-only boxes, and saves the hidden values
  unchanged; a Beginner's stepper moves every box 1 and no per-set value; → Next's own
  value and "Use app setting"; → Next following Settings' Off; the list's offset restored.
- `test/widgets/routine_builder_card_test.dart` (9): the rows and their labels (the ramp
  read as "Warm-up 1, 40% of the working weight: 25 kilograms for 10 reps"); warm-ups added
  and removed through the set-type sheet (basic sheet only) and saved as `warmup_sets`; a
  value on any row is every working set's and moves the ramp; swipe with Undo, the
  snackbar above Save, the last set never swipes; the REPS header's range (the top above
  the bottom) and back to Reps; without `builderAdvanced` a label with the range read-only;
  the flag, not the level; a new exercise's 3 × 10; the tap-target and label guidelines.
- `test/state/routine_item_draft_test.dart` (12): the draft's rows and limits, Undo's
  identities, reps and ranges, the rest edits, the full-length plan and the save's
  normalisation, the columns it keeps, `newRoutineItem`, no notify for a no-op,
  `hasCustomRest`, `routineRestOf`, and the copy. Checked to fail when box 1 clears the
  per-set values or a removed set trims the plan.
- `test/support/builder.dart`: helpers to drive the cards (cells, the set-type sheet, Add
  set, the rest sheet).

**Tests adapted (none deleted).**
- `routine_builder_test.dart`: the off-screen invalid-field test now types an out-of-range
  weight into the dialog (refused there) and saves edits made on a card no longer built;
  "switching rest modes" became "each exercise keeps its own rest: no mode" (the toggle is
  gone); "follow the shared one" became the routine's rest going to new exercises and
  Apply to all after asking; the two new-routine tests read the panel ("Big lifts get
  2:00" / one time) and the cards' rest rows; one new test (a set routine rest goes to new
  big lifts too). Its `_add` helper says "Add 1 exercise" for one.
- `routine_builder_roundtrip_test.dart`: the fields became cells and sheets (a set
  removed, the range's bottom, the weight); "reps typed past the top of a range" runs
  without `builderAdvanced`, where the cell asks for the reps; "the warm-up stepper"
  became warm-ups through the set-type sheet, 0 to 10, saving only `warmup_sets`; the
  rounded weights show on every working row.

**Checked.** `flutter analyze`: no issues. `flutter test`: 1761 passed (1728 + 33). The card,
the rest sheet and picker, the REPS sheet and range dialog, the set-type sheet, the
Beginner view and 200% text were rendered at 360 × 640 with the app's fonts and looked over
(a temporary capture script, removed). `DemoSeeder` and `test/layout_test.dart` pass. Not
run: the integration tests (the demo script still scrolls to "Add exercises" and taps it).

---

## P4, chunk p4d: Settings › Rest timer

The last piece of P4's UI: the "Rest timer" section of Settings (roadmap §3.12, rows 1–7),
its permission status line and "Exact timing" row, the `resumed` re-check, and making every
switch reach a rest that is running when it changes. Nothing else in Settings moved: the
section goes between "Backup and Pro" and "Appearance", and the old Default rest rows and
"Alert when rest ends" switch leave Preferences for it (P5's `TrainingSettingsEntry` goes in
after the name card, so the two edits don't touch the same lines).

**The section (`lib/widgets/rest_timer_settings.dart`, `RestTimerSettings`).**
1. **Rest timer** (`settings.restTimersEnabled`). Off, rows 2–7 are greyed out as real
   disabled controls (`onChanged: null`), so a screen reader says so too. `GlassSegmented`
   and `GlassChip` gained a nullable callback for that, drawn in `textDisabled`; every
   other caller is unchanged.
2. **Default rest**, "For new routines and freeform workouts." (the §3.16 copy bug). With
   `Feature.restControls` on, "Big lifts" and "Other exercises"
   (`training.restCompoundSeconds` / `restOtherSeconds`); off (Beginners), one "Default
   rest" that writes both. A Beginner whose big-lift rest differs (set at another level)
   sees "Big lifts rest 3:00. Changing this sets both." (hidden is not deleted). The flag
   decides, not the level, as in the builder.
3. **Warm-up rest** (`training.warmupRestSeconds`), Off allowed: no rest after warm-ups.
4. **Before next exercise**: Same as sets (removes the key) / Off (stores 0) / Custom (a
   time of its own, no Off in its picker since Off is its own choice). Custom starts at the
   custom time used before, else at the big-lift rest (90 s if that is Off): moving to the
   next station takes at least as long as a set's rest. Material 3's `SegmentedButton`
   (through `GlassSegmented`); at large text (> 130%) the same three as chips that wrap,
   since three equal segments cut "Same as sets" to "Sam…" at 200%.
5. **Alert when rest ends** (`settings.restAlerts`) and its status line, read with
   `RestAlerts.refreshPermissions`:
   - "Notifications are on for this app.";
   - "Blocked in the phone's settings, so rest alerts won't show." with **Open settings**;
   - "Not asked yet. Allow notifications to hear it with the phone locked." with
     **Allow**, which is `RestPermissionFlow.run()`, so the prompt is still offered at most
     once across this row, the workout's card and P5's onboarding;
   - no line when the OS can't say (the service didn't start), or while alerts or the
     timer are off.
   The OS reports "not allowed" both before the prompt and after a refusal, so "not asked"
   is told apart by `rest.permissionAsked`. Turning the switch on when never asked runs the
   same flow: that is the prompt asked in context. Settings is never over a workout, so it
   is never mid-set. The Workout settings sheet's switch still doesn't prompt.
6. **Exact timing**, Android only (`AppPlatform.isAndroid`, new, on `defaultTargetPlatform`
   like `isIOS`) and only where the status has an exact-alarm answer. It reads "On: alerts
   arrive on time." or "Off: alerts can be minutes late." with **Allow**
   (`RestPermissionFlow.requestExact`, which also marks `rest.exactAsked`, so the card
   doesn't offer it again). Greyed out with alerts off, since it only changes the alert.
   **Limitation:** below Android 12 the plugin reports exact alarms as allowed, so the row
   reads "On" there instead of being hidden. Hiding it needs the API level, which the app
   doesn't read (no device-info dependency, as for the late card's battery tips). It is on
   the manual list.
7. **Lock-screen countdown** (`settings.restLockScreen`), **Android only**. The roadmap
   lists it everywhere, but the countdown is an Android notification (1115), and iOS has
   nothing behind the switch until P8's Live Activity.

**Each time opens the rest picker, not an inline stepper with chips (deviation).** The
roadmap asks for "`RestStepper` and presets". A row shows the time in a box, and the box
opens the shared `showRestPicker`: `RestStepper(allowOff)`, the presets Off / 1:00 / 1:30 /
2:00 / 3:00 / 5:00 and Done. That is how Hevy's Settings › Default Rest Timer works, and
how our builder's rest boxes work. Inline chips for two values cost about 270 dp at 360 dp,
since six chips wrap onto two lines each, and three lines each at 200%. The inline ±15 the
P2 rows had is gone from Settings: rest times are set rarely, and a preset is one tap in the
picker. Each row is one button to a screen reader ("Big lifts, 2 minutes, change"), at least
56 dp tall.

**The `resumed` re-check.** The section's own state is the `WidgetsBindingObserver`, not
`_SettingsScreenState`, so `SettingsScreen` stays stateless (P5 edits its body). It reads
the permissions when it opens, after every prompt or settings page it opens, and on every
`resumed`. Only the newest read is shown.

**Every switch reaches a running rest at once.**
- A workout on screen: the screen's own Settings listener (P4a: `resync`, and a skip when
  the timer is turned off). Settings is never over the workout screen, though.
- **A minimised workout** (the usual case, since Settings opens from the tabs):
  `LiveWorkout` had forwarded only the lifecycle. It now takes the `SettingsController` and,
  while it keeps a rest, does what the screen does: timer off skips the rest, and the alert
  and lock-screen switches `resync` it. The test failed without this change: the alert
  stayed scheduled with alerts off.
- **A rest an earlier run left** (the app was killed mid-rest, its workout not opened
  since; no timer holds it): `applyRestSwitchesToLeftRest` in `rest_store.dart`. Timer off
  ends it (`stopRest`: alert, countdown, snapshot). Alerts off take its alarm down and keep
  the snapshot, so opening the workout brings the rest back, with its alert if alerts are on
  by then. The section calls it unless `LiveWorkout` keeps a workout.
- The rest times are read at each set (P4a's `_restSettings`), so they apply from the next
  set. Reopening a minimised workout also refreshes the timer's `defaultSeconds` (the ⏱ with
  nothing in focus), which was fixed when the timer was made.

**Engine additions.** `RestAlerts.openNotificationSettings()` (and on
`NotificationsGateway`): the plugin's `openAppNotificationSettings` (Android's app
notification page, iOS 15.4+'s Notifications page). It never prompts, is guarded like the
other calls, and returns false when the service didn't start. The fakes gained
`openNotificationSettings`, plus `FakeRestAlerts.notificationsShown` for a phone that was
never asked (the OS says no until the prompt is answered) and `settingsOpened`.

**Tests added.**
- `test/widgets/settings_rest_section_test.dart` (31):
  - the master switch persists and greys rows 2–7, and nothing in them responds; reload;
  - I/A's two values with presets and Off; a Beginner's one value writing both, the note,
    and the flag deciding; the warm-up rest with the stepper and Off;
  - "Before next exercise": Off persists 0, Same removes the key, Custom's seed, picker and
    memory;
  - the status line: allowed, not asked (Allow asks once), blocked (Open settings, then
    the `resumed` re-check), none while alerts are off;
  - asked at most once: Settings, then onboarding's flow, then the first workout's card;
    the card, then Settings; the switch turned on when never asked;
  - exact timing: logging never asks for it, Settings' Allow does; not where there is no
    switch; greyed with alerts off;
  - iOS (no Exact timing, no countdown);
  - a minimised rest follows the timer switch (skipped, no rest on reopen), the alert
    switch both ways and the countdown switch; a killed run's rest follows the timer and
    alert switches;
  - 200% at 360 × 640 with every row and button up; the tap-target and label guidelines
    with the timer on and off; 4.5:1 text in all six palettes, all three status lines;
  - the section above Appearance.
  The `LiveWorkout`, left-rest and `resumed` paths were each checked to fail with the
  change taken out.
- `rest_alert_service_test` (1): Open settings opens the page, asks for nothing, and does
  nothing when the service didn't start. `adaptive_test` (1): `AppPlatform.isAndroid`.

**Tests adapted.** `settings_screen_test`: the default-rest test goes through the picker,
and the 1.3× test checks the row's 48 dp instead of the old stepper's. `theme_mode_test`:
the Mode control is now below the first screen, so the test scrolls to it.

**Checked.** `flutter analyze`: no issues. `flutter test`: 1794 passed (1761 + 33). The
section was rendered at 360 × 640 with the app's fonts (dark, Chalk, timer off, a
Beginner, 200%, and the picker) and looked over, with a temporary capture script that has
been removed. That pass made the top-level rows (Warm-up rest, a Beginner's Default rest)
bold like the section's other headings. The off-state copy names the header's hourglass
(the first draft said stopwatch; the header's "Start rest" is an hourglass). Not run: the integration tests (the
demo script's Settings step taps Light and Dark through `ensureVisible`, so it still
reaches them below the new section) and device builds. The device checks are in
`manual-steps.md` (P4a's list, updated, and "P4 (Settings › Rest timer, chunk p4d)").

---

## P4, review fixes (two adversarial reviews of p4b–p4d)

Each finding was checked against the code first; all fourteen were real. Where a fix
changes something an earlier P4 entry says, this entry wins.

**The rest panel follows H7 now (owner override over roadmap §3.9).**
- **Running:** H7's "3 dp accent progress line on top edge, `numeral(40)` countdown" replaces
  the roadmap's 44 dp ring and `numeral(32)` (p4b). The line is drawn by the bottom glass
  over its top edge (`RestTimerBar.edgeLineKey`, `RestProgressLine(thickness: 3)`), full
  width and taking no height; the header's 2 dp line stays. The ring is gone (H7's content
  list has none, and the line says the same), which gives the caption the ring's 52 dp: the
  panel holds 64 dp with the bigger numeral because its vertical padding went from 8 to 4
  (40 + 14.4 for the caption = 54.4 of the 64). Overtime uses the same `numeral(40)` and
  place, so the time stays put when it turns green; its static ring went too.
- **Timers off: no panel (H7: "header ⏱ only").** p4b kept the roadmap's "Rest timer off
  [Start 1:30]" for five minutes after each set; that overrode the owner's rule, and with
  sets under five minutes apart it took the panel's 64 dp for the whole workout.
  `RestBarState.timersOff`, its note, timer and Start are removed; the header's ⏱ is the one
  manual start, and with timers off it always starts `RestLimits.fallback` (it used the
  timer's default with nothing in focus). No snackbar or announcement replaces the note: the
  lifter turned the timers off.
- **"Compact rest bar" (H7's user choice, was missing).** `settings.compactRestBar`, off by
  default, switched in the Workout settings sheet (beside Keep screen awake) and as row 8 of
  Settings › Rest timer (never greyed out: a rest started by hand with the timer off shows
  in the panel too). On, every rest is the one-line form above the dock (48 dp, 56 with its
  padding), with no top-edge line (the header's line has the progress); "All sets done"
  isn't a rest and keeps its form. Classified like the other switches: in the backup
  (`settings.*`), cleared by "Erase all data", kept by `InstallMarker`; the four
  classification tests list it.
- **Keep and screen readers.** The Keep button wrapped the countdown with
  `excludeSemantics`, so after ±15 TalkBack and VoiceOver read only "Keep 1:45 for this
  workout". The countdown is now a semantics container of its own inside the Keep button
  (the InkWell is `excludeFromSemantics`, the Keep text excluded), so both are read and the
  48 dp target is unchanged.
- **The ⏱ is never a dead control.** `startRestByHand` falls back to `RestLimits.fallback`
  when the exercise's rest and the timer's default are both Off. And Settings' three Default
  rest rows (Big lifts, Other exercises, a Beginner's one value) no longer offer Off
  (`allowOff: false`; design/rest.md §7 has a plain stepper there; only Warm-up rest and
  "Before next exercise" have Off).

**The workout's rest edits: an empty value follows the default, never the routine (engine
change).** The resolver's rules 6 and 7 fell back from the workout's plan to the routine's,
but the workout's plan starts as a full copy of the routine's, so that fallback only ever
fired for a value the workout had cleared, and turned "Same as set 1" / "Use app setting"
into "the routine's value" again. p4b worked round it by writing fixed numbers (set 1's
value, Settings' value), which showed the box as custom, stopped it following later changes
to "Every set", and saved a fixed number to the routine at Finish instead of NULL.
- `resolveRest` lost its `routinePlan` parameter: the routine's values are in the workout's
  plan, and an empty one goes on to Settings' "before next exercise" / the exercise's rest.
  `RestPlanStrip.valueOf` / `styleOf` and `restSummary` lost `inherited` the same way. The
  roadmap's "else the routine's" is kept by the copy: an untouched workout rests exactly the
  routine's values (resolver tests: "the routine's … in the workout's plan").
- The sheet's resets: "Same as set 1 (1:30)" and "Use app setting (1:30)" write null; "As in
  Legs (2:30)" writes the routine's value, and is also offered on a box the workout cleared.
  `restChanges` then offers NULLs, which `RoutineChange.applyTo` saves as NULL.

**The permission card's Not now asked nothing, but read as "asked".** `decline()` set
`rest.permissionAsked`, so Settings said "Blocked in the phone's settings" with only Open
settings, and on iOS (where an app that never asked has no Notifications switch) rest alerts
could never be turned on. Now `rest.permissionAsked` means only that the OS prompt was shown
(`run()`), and Not now writes `rest.permissionDeclined`: the card stays away (its exact step
too), Settings reads "Not asked yet…" with Allow, and Allow (or turning the alert switch on)
shows the prompt, still at most once. `rest.permissionDeclined` is device-local like the
other rest flags (left out of backups by the `rest.*` prefix, forgotten by `InstallMarker`,
erased); the four classification tests list it.

**"Exact timing" only on Android 12+ (was a recorded limitation).** The app now reads the API
level: `MainActivity.kt` answers `androidSdk` on a `workout_tracker/device` method channel
(`Build.VERSION.SDK_INT`; no dependency), `NotificationsGateway.hasExactAlarmSwitch()` asks
it, and `RestAlertService.refreshPermissions` reports no exact-alarm answer below API 31, so
Settings hides the row and the card's step 2 can't apply. Alerts there are still scheduled
exact (the plugin's answer drives that, as before). If the version can't be read, the
plugin's answer stands. A debug APK was built to check the Kotlin.

**Nothing in the list moves for the permission card.**
- The first set took the card out of the top of the list, so everything jumped up by its
  height (about 126 dp) as the lifter logged set 1. Now its height stays, empty, until a
  scroll leaves it wholly above the view; then it goes and the offset moves up by as much in
  the same frame (`_ExerciseListState._onScrollEnd`: a microtask after the scroll's end, so
  the removal and the jump land together). A list too short to scroll that far keeps the
  empty space at its top.
- The card's step 2 alone (asked before, exact alarms off) was worked out after the list
  had drawn and popped in over it. The launcher now runs `RestPermissionFlow.prepareCard()`
  with the workout's other reads (at most 400 ms, then the card asks itself as before), and
  the card takes the answer in `initState`, so it is there in the first frame.

**Smaller fixes.**
- **The highlighted rest box's label** (the next set's box in the workout's sheet) was
  `accentText` on the accent-tinted fill: 4.34:1 in Garage dark. It is `textPrimary` now (the
  fill and the weight still mark it). `RestBox.fillOf` / `labelColorOf` / `valueColorOf` are
  what `contrast_test` checks, label and every style's value, plain and highlighted, on a card
  and on a glass sheet, in all six palettes.
- **The builder's set Undo after its exercise is removed** called `restoreRows` on a disposed
  draft. Removing an exercise now takes its snackbar away (`_notice(of:)` records whose Undo
  it is), and an Undo for a draft no longer in the builder does nothing.
- **DemoSeeder** (roadmap §2: updated for the phase's features): Push's Bench Press 4 × 6 has
  3:30 after set 3 and → Next 2:30, so the demo shows "Rest 3:00 · 1 custom", "Rest 3:30 · next
  set", a custom box and → Next.

**Tests added.**
- `test/a11y/rest_surfaces_test.dart` (8): the tap-target and label guidelines, and 200% text
  on 360 × 640 with every control reachable, for the workout's rest sheet with its strip, the
  builder's rest sheet, the picker from each (stepper, presets, reset, Done), the permission
  card's two steps, and the late-alert card with all four battery tips.
- `rest_bar_test`: the top-edge line (on the glass's edge, full width at the start, half at
  half time), `numeral(40)` and 64 dp; timers off shows no panel and the ⏱ starts 1:30 (with
  and without focus); the ⏱ with everything Off; Keep's semantics (the countdown still read,
  and counting); "Compact rest bar" from Workout settings; the 200% loop's timers-off case
  became the compact form.
- `session_layout_test`: timers off is the idle budget (5 rows, no panel); compact is under
  64 dp with 4 rows and Log in place.
- `session_rest_sheet_test`: a reset on the routine's own values writes null, follows Every
  set, is offered as NULLs at the finish, and "As in Legs" brings the routine's back.
- `rest_permission_card_test`: Not now asks nothing and the exact step stays away; the first
  set leaves the list where it was and the held room goes once scrolled out (with the offset
  moved); the exact step is in the first frame (checked to fail without `prepareCard`, with
  the fake's permission read taking 60 ms: `FakeRestAlerts.statusDelay`).
- `settings_rest_section_test`: no Off for the default rests; after the card's Not now,
  Settings offers Allow (not Blocked) and prompts once, also from the alert switch; the
  compact switch.
- `rest_alert_service_test`: no exact-alarm answer below Android 12, alerts still exact, and
  the plugin's answer when the version can't be read. `rest_permission_flow_test`: decline
  vs asked. `rest_resolver_test`: a cleared value rests the exercise's rest.
  `routine_builder_card_test`: the Undo after the exercise is removed. `contrast_test`: the
  rest boxes. `demo_seeder_test`: the bench's plan round-trips through `RestPlan`.

---

## P4, verification (final verifier)

**Checked.** `flutter analyze`: no issues. `flutter test`: 1820 passed, 0 failed.
`flutter build apk --debug` and `flutter build ios --simulator --debug --no-codesign` both
succeed on Xcode 27.0 with Flutter 3.47.6 (the README's Xcode 27 `lipo` note was for Flutter 3.32).

**On the iPhone 17 Pro simulator (iOS 26.5)**, new `integration_test/rest_flow_test.dart`
(`--dart-define=DEMO_DATA=true`, plus `REST_SHOTS=true` to pause for screenshots) walks every
P4 surface in dark and then light mode, 20 steps, all passing: the builder's rest row, the
per-set strip with a box made custom and the rest picker, leaving with Discard; the
permission card before set 1 and Not now; idle with no panel, and the header ⏱ starting
`previewRest(focus)`; the running panel (countdown, "Next: Set 2 · …", −15 / +15 / Skip, the
top-edge and header lines); "Keep 2:45" after −15; the card's rest sheet (set 1 done, the
next box highlighted, "Applies to this workout"); overtime ("Go · Barbell Bench Press set
2", Done); every set logged to "All sets done" with no rest after the last; Discard; and
Settings › Rest timer. It also checks H22 on the device: `WakelockPlus.enabled` is true in
the workout and false after it closes. The screenshots (`xcrun simctl io … screenshot`, taken
by a host-side watcher that answers the test's "REST SHOT <name>" through a file in the app's
Documents folder) are in `docs/devices/p4/` (`dark_01`–`dark_12`, `light_01`–`light_12`,
`00_launch`); each was looked over, with no overflow, clipped text, poor contrast, or dock
over the row being logged.

**Careful:** `flutter test` on a device uninstalls the app when the run ends, so the
simulator's earlier install (its demo data and a locally stored sign-in) went with the first
run. The demo data was put back with a `DEMO_DATA=true` build; the sign-in is the owner's to
redo. The test's header says so.

**The test taps in place** where a lifter would (`_tapInPlace`): `tester.ensureVisible` lines
its target up with the top of the list even when it is already in view, which left the first
screenshots scrolled with the card's header under the workout header. That was the test, not
the app.

---

## P7 (rest, part 1), chunk p7d: lock-screen actions, rest sound choice, release hygiene

The rest half of P7 that P4 deferred (roadmap §3.18, §8 "Deferred"): Complete set / +15 /
Skip on the lock screen, the rest-over sound and a vibration switch, the dontkillmyapp link,
and the release setup. Built on main at `merged-p4`. Routine folders, supersets, the same
exercise twice and workout notes are later chunks; nothing here touches onboarding, Home, the
Routines list, the library, Trends, `schema.dart` or the migrations.

**The buttons (design/rest.md §11.1–11.2, hevy-reference §2.12).**
- **Android, on the countdown (1115):** Complete set while there is a next set, +15 while it
  counts down, and Skip, which reads Done in overtime (+15 goes: the rest is over). A rest
  started by hand after the last set has no Complete set. Skip takes the countdown down at once
  (`cancelNotification`); the other two leave it for the app to post again. None opens the app
  (`showsUserInterface: false`).
- **iOS, on the rest-over alert:** the `rest_end` category with Complete set only (the alert
  arrives at zero, so +15 and Skip have nothing to act on), without the foreground option.
  `AppDelegate.swift` sets `FlutterLocalNotificationsPlugin.setPluginRegistrantCallback`, so the
  plugin's headless engine has shared_preferences.
- **Not built: the "not resting" countdown** (§11.1's "Bench Press · Set 3 of 4" with Complete
  set while idle; §15's open question 5). The countdown still shows only while resting, as P4
  made it.
- **The payload is the rest, not the set** (`RestActionTarget`: session, rest generation, and
  the end time while counting down). §11.1 carried the set (`e, n, side, reps, kg`) and checked
  `(e, n, side)` against the focus to catch a set already logged in the app. Instead
  `RestTimerController.generation` is new with every `start` and every `skip`, and every set
  logged does one or the other (a set that starts no rest skips, even with nothing under way),
  so any set logged in the app makes every older button stale. +15 is also checked against the
  end it showed, so the same tap arriving twice (the port and the queue) adds 15 s once.
  Complete set logs what the workout shows next *now* (§11.1: "with the current draft
  values"). The generation is kept in `rest.generation`, so a tap kept across a kill is checked
  against the rest it was for; `restore` doesn't change it.

**The bridge (`lib/services/rest_action_bridge.dart`).**
- `restNotificationBackgroundHandler`, top-level with `@pragma('vm:entry-point')`, is the
  plugin's `onDidReceiveBackgroundNotificationResponse`; the manifest declares the plugin's
  `ActionBroadcastReceiver` (not exported). It never opens the database (sqflite guidance, and
  a locked phone may not open it).
- It looks up the main isolate's port (`workout_tracker.rest_actions`) and sends the tap with a
  reply port; **it waits up to 2 s for an answer**, because a mapping can outlive its isolate
  (the engine went with its activity while the process lives on). No answer: the tap goes to
  `rest.actionQueue` (oldest first, at most 20).
- **Every kind is queued**, not only Complete set as §11.1 had it: a Skip must end the rest the
  workout restores, or it comes back running.
- **The lock screen follows a queued tap by itself (`restActionFallback`, Android only)**, so
  the phone is right even if the app isn't opened: Skip takes the alarm down; +15 moves the
  alarm, the countdown **and the stored rest** (`rest.active`) 15 s on, as `adjust` would
  (capped at `RestLimits.max` left, nothing once the rest is over, no alarm with Settings'
  alert switch off); Complete set takes the ended rest's alarm down and puts "Set saved · It's
  logged when you open …" in the countdown's place for 10 minutes (the next rest's length
  needs the workout, which only the app reads). Moving the stored rest on +15 is what lets a
  second +15 on the updated countdown work, and makes the replay find the rest already moved
  and drop both taps. Only a tap on the rest under way (its workout and generation) is
  followed; iOS is left out (no countdown; its button is on an alert already delivered).
- **The main isolate:** `RestAlertService.listenForActions()` (called by `main` only, never by
  the background isolate's own service) registers `RestActionPort`, replacing a mapping an
  earlier engine left, answers each tap, and passes it to `RestAlerts.actions`. The plugin's
  foreground callback feeds the same stream. It is a broadcast stream that keeps taps arriving
  before anybody listens (early in launch) for the first listener.
- **Known overlap:** the main isolate never reloads its preferences (a reload can drop a write
  still on its way), so it doesn't see what the background isolate queues while it runs. That
  only happens when the main isolate answers late (over 2 s): then the tap is both acted on and
  queued, and the queued copy is dropped as stale when replayed.

**Where the taps land: `LiveWorkout`.** It is made at launch (`lazy: false`) and listens.
The workout screen `attach`es its controller and timer (`detach` in `dispose`); a minimised
workout is the one `LiveWorkout` keeps. A tap for the workout in memory is applied if it is for
its rest; one for an open workout that isn't in memory (the app was closed since) is queued in
the main isolate; one for a workout no longer open is dropped.
- **Complete set** logs through `logWithRest` (below) exactly as the dock's Log: the next row
  with the values it shows, then the rest it calls for, timed from the tap. **A single-side
  set is completed whole:** both sides, then the rest after both, since there is no rest
  between sides to show the second side's button on (logging only "Set 2, left" made the
  countdown disappear with the right side unlogged). Minimised, Home's banner is refreshed.
- **Replay:** after the workout screen's first frame, the workout's queued taps are applied
  oldest first through the same checks; a replayed Complete set is logged at its tap time
  (`logWithRest(at:)` runs the log on a clock fixed at the tap for that call only), and its
  rest starts only if it would still be running, from the tap. "Logged 1 set from the lock
  screen." §11.1 also replayed on `resumed`; with the port answering whenever the main isolate
  runs, the queue only fills while it doesn't, so opening the workout is when to replay.
- **Cold start:** `restColdStart` also drops queued taps of workouts no longer open (and
  unreadable entries).

**Minimal hooks outside LiveWorkout / RestStore / RestTimerController / RestAlertService.**
- `active_session_screen.dart`: `attach` in `initState`, `detach` in `dispose`, and the
  timer's `vibrateEnabled` (8 lines).
- `widgets/session/session_actions.dart`: `logSet`'s log-then-rest moved, unchanged, to
  `lib/state/log_with_rest.dart` (`logWithRest`, with `restStartedBy`), so the lock screen's
  Complete set and the dock share one path; `logSet` and `undoLastLog` call it. The failed-write
  skip now runs even when the screen is gone (it was inside `context.mounted`).
- `main.dart`: the alerts start after Settings (they need its sound), `listenForActions`,
  `linkRestSoundToSettings`, and `LiveWorkout` made at launch with the alerts.
- Nothing in `active_session_controller.dart`, the routine builder or the summary.

**The rest-over sound (Settings › Rest timer › Sound, H22).**
- `RestSound`: Phone's default (the default, as before there was a choice), five bundled tones
  (Bell, Round bell, Chime, Countdown, Plates) and No sound. The tones are synthesised from sine
  partials and seeded noise by `tool/sounds/rest_sounds.py`, so they are our own work,
  dedicated CC0; under 2.5 s, 7–13 KB as Ogg Vorbis in `res/raw/rest_<id>.ogg`, 29–56 KB as IMA4
  CAF in `ios/Runner/Sounds/` (in Runner's Resources phase, so at the bundle's root where iOS
  looks). `res/raw/keep.xml` keeps them from resource shrinking.
- **Versioned Android channels** (`RestChannels`): a channel's sound, vibration and importance
  are fixed once it exists, and a deleted channel's id comes back with its old settings, so
  each choice has a pair of its own: `rest_end_v2_<sound><file version>_<buzz|still>` (the
  heads-up: high, alarm category, vibrating as chosen) and `rest_inapp_v2_<sound><file
  version>` (default importance, never vibrating: the app buzzes). Only the chosen pair is
  kept; the others of ours, P4's `rest_timer` and `rest_timer_inapp` included, are deleted at
  launch and on a change. Changing a sound file means bumping its `RestSound.version`. A new
  sound re-posts the pending alert on the new pair, through the same `_kick` loop, after the
  channels. **Limitation:** a P4 channel the lifter had turned off comes back on as a new one.
- **iOS** names the file on each notification; No sound sets `presentSound: false`.
- **Sound only through the notification (H22's hearing-aid fix):** no audio session and no
  audio package. Picking a sound plays it as a "Rest over" notification on the in-app channel
  (id 1116, taken down after 4 s), so what is heard is what the end of a rest sounds like.
  With notifications blocked the preview posts nothing and the sheet says "Nothing to hear:
  rest alerts can't sound while notifications are off for this app."
- **No volume levels** (Hevy has four): the alert plays at the phone's notification volume,
  which is what a channel-only sound can do.
- **Vibrate** (`settings.restVibrate`, on): the timer's three pulses in the app and the
  heads-up channel. iOS vibrates its alerts as its Sounds & Haptics settings say; the subtitle
  says so. Greyed out only with the timer off (it also governs the in-app buzz); Sound is
  greyed out with the alerts off too.
- **The picker** is a glass sheet of `RadioListTile.adaptive` rows (name and a line on what it
  sounds like) in a `RadioGroup`; a tap picks and plays, Done closes. It is rows 6 and 7 of
  the section; the rows after it are renumbered in the doc comment.
- `settings.restSound` / `settings.restVibrate` are the lifter's choices: in the `.wtbackup`
  (`settings.*`), cleared by "Erase all data", kept by `InstallMarker`. Their keys live on
  `RestAlertSound` so the background isolate reads them without `SettingsController`; the
  alerts follow Settings through `linkRestSoundToSettings`, including after an erase or a
  restore reloads it.

**dontkillmyapp.com.** The late-alert card (Android) ends with "Other phones:
dontkillmyapp.com", opened in the browser with `url_launcher` (already a dependency since the
cloud chunks: no new package). If it can't open, a snackbar says to try the browser. The
four makers' own tips stay above it.

**Device-local keys.** `rest.actionQueue` and `rest.generation` stay out of backups (`rest.*`).
A restored install (`InstallMarker`) forgets the queue (taps on the other phone's lock screen
are that phone's) but keeps the generation: it only grows, so keeping it can't make an old
notification's button match a new rest, and resetting it could (iOS keeps delivered alerts).
Settings' three rest-switch keys are named on `RestStore` (`SettingsController` uses them), so
the background isolate reads the same switches.

**Release hygiene.**
- **Signing:** `android/key.properties` (git-ignored, with `*.jks`) gives the release build its
  upload key; `android/key.properties.example` says what goes in it. Without all four values a
  release is signed with the debug key and Gradle warns, only when a release task runs, so
  `flutter run --release` still works anywhere. No secret is in the build file (a test checks).
- **`targetSdk = 36`, pinned.** Flutter 3.47.6's default is 36 too, so nothing changes today;
  pinned so a Flutter upgrade can't move it before exact alarms, the notification permission
  and edge-to-edge are re-checked.
- **R8:** the Flutter Gradle plugin turns on minify and resource shrinking for release and
  adds `android/app/proguard-rules.pro`. It keeps `flutter_local_notifications`' model classes
  (scheduled notifications are stored as Gson JSON and read back when the alarm fires and after
  a reboot; a renamed field would read back empty) and its receivers and isolate classes. The
  release build's R8 mapping shows them unrenamed, and `resources.txt` the sounds and the icon
  "reachable from keep xml file".
- **The app id stays** (override 6); deciding it before the first upload, the upload key, Play
  App Signing (and the SHA fingerprints Firebase needs for Google sign-in), the target API
  check and the closed test (12 testers, 14 days) are in `manual-steps.md`.

**Tests added.**
- `test/services/rest_action_bridge_test.dart` (20): the payload and a tap round-trip; the
  handler live (the port answers, nothing queued), queued (no port; a port nobody answers), the
  port replacing a stale mapping and refusing junk, the entry point itself and its pragma; the
  queue's order, cap and per-workout take; the generation across a relaunch; the fallback for
  each kind, a second +15, the cap and a rest already over, Settings' alert switch off, a stale
  or foreign tap, iOS; the service's port and plugin callback; taps before anyone listens.
- `test/services/rest_channels_test.dart` (13): the channel matrix (ids unique and versioned,
  importance, sound and vibration per choice, P4's pair ours, the countdown not), the bundled
  files (Ogg in `res/raw` and kept, CAF in the bundle and the Resources phase, none extra), the
  service (init's pair, a new sound re-posting the alert, a killed run's alarm untouched, the
  preview, blocked notifications, the payloads), and on the plugin's channel: Android's
  created and deleted channels, the alert's channel and sound, the buttons' flags, iOS's
  category and file.
- `test/state/lock_screen_actions_test.dart` (12): the buttons and their payload; Complete set
  away; +15 once per tap, then Skip; stale taps (logged in the app, another workout); no
  Complete set after the last set; overtime; a minimised workout and Home; a single-side set
  completed whole; a tap queued while not in memory, replayed at its tap time; after a kill, a
  Complete set replayed and a stale one dropped; two +15s followed by the fallback and not
  added again; launch dropping taps of closed workouts.
- `test/platform/release_config_test.dart` (7): the receiver in the manifest, exact-alarm
  policy, `targetSdk = 36`, the signing fallback without secrets, the git-ignored key and the
  example, the R8 rules and `keep.xml`, and iOS's registrant callback before the engine runs.
- `settings_rest_section_test` (8): the picker plays and keeps a sound, says why nothing
  played, greys out with the alerts or the timer off, Vibrate persists and reaches the alerts
  and the workout's buzz, iOS's subtitle, 200% text and tap targets.
- `rest_timer_controller_test` (4): generations, the countdown's buttons by phase, no buttons
  without a workout, Vibrate off. `late_rest_alerts_card_test` (1): the link opens the browser
  and says so when it can't; none on iOS.

**Tests adapted.** `notification_permission_test` expects the sound's channel pair instead of
P4's ids. The harness's `FakeRestAlerts` taps buttons (`tap`, `tapOngoing`) and records the
sound and previews; `FakeNotificationsGateway` keeps the channels, payloads, buttons, notes and
previews. The four key-classification tests (backup, erase, install marker, reload) list
`settings.restSound`, `settings.restVibrate`, `rest.actionQueue` and `rest.generation`.

**Deferred.** The not-resting countdown above; per-sound volume and a PR sound (Hevy); an
interactive Live Activity (unscheduled, §3.18); opening a `.wtroutine` from Files (P7 data's
deferral, unchanged).

## P7 (rest, part 1), review fixes (two adversarial reviews of p7d)

Ten findings, each checked against the code first. Nine were real and are fixed. The tenth
(the feedback form) is outside this slice, and its deferral is now recorded here. Where a fix
changes something the p7d entry says, this entry wins.

**The queue is read from the phone, and the port opens first (data loss).** Each isolate's
`SharedPreferences` is a copy read once. The main isolate's copy never saw a tap the
background isolate queued after launch had read the preferences, so the replay missed it.
Worse, the main isolate's next write of `rest.actionQueue` (from that stale copy) wiped it.
This happens on iOS, where an action without the foreground option launches a terminated app
in the background (both engines start at once), and on Android when a tap lands while the
app starts. The p7d note "never reloads" took the queue to fill only while the main isolate
doesn't run, which isn't true during launch.
- `main` makes the `RestAlertService` and calls `listenForActions()` first, before
  `SharedPreferences.getInstance()`. A tap during launch now reaches the port and waits in the
  service until `LiveWorkout` listens. The plugin still starts later, with Settings' sound.
- Every queue operation in `RestStore` (`loadQueuedActions`, `queueAction`,
  `takeQueuedActions`, `dropQueuedActionsExcept`) reads the queue from the platform, past
  the copy: `SharedPreferencesStorePlatform.instance.getAllWithParameters` with an allow-list
  of that one key, the same store and decoding the legacy API uses. Each write goes through
  the copy and is based on that fresh read. The sync `queuedActions` getter is gone (it could
  only read the stale copy).
- Not `reload()` in the main isolate. A reload replaces the whole copy with the platform's,
  so a write this isolate makes while the reload is on its way (a snapshot save, which is
  fire-and-forget) would be lost from the copy. Then `saveSnapshot`'s "unchanged, skip" check
  could keep a wrong rest on the phone. The background isolate still reloads
  (`reloadForActions`), because it does nothing else meanwhile.
- **New dependency, declared only:** `shared_preferences_platform_interface: ^2.4.1`. It was
  already in the tree under `shared_preferences` (2.4.2 in the lock file, no new download),
  and is now a direct dependency because `RestStore` imports it (`depend_on_referenced_packages`).
- §11.1's replay on `resumed` is still not added. With the port open from `main`'s first
  line, a tap queued while the app runs is one the app also got, late (over 2 s), and the
  replay drops it as stale (generation) or taken (+15, below). Opening the workout is when a
  queued tap matters.
- **Overlap left:** a background write that lands between one of these fresh reads and the
  write right after it (a few milliseconds, and only while the app starts or doesn't answer).

**+15 counts taps, not end times (`RestSnapshot.taps`).** p7d dropped a +15 whose shown end
was no longer the rest's. So two real taps on one countdown, made before it was posted again,
added 15 s and not 30 s. That always happens on the first tap after a (re)start, when the
plugin holds the events while its engine starts, and also when the app is dead (the fallback
did the same check).
- The rest keeps the +15 taps it has taken, by tap time (`RestAction.at`, ms; the newest 10),
  in memory and in `rest.active`. `RestTimerController.plus15FromLockScreen(at)` adds 15 s
  once per tap (while counting down). `restActionFallback` applies each tap not yet in the
  stored rest's list, from the stored end, and adds it to the list in the same write.
- So the same tap seen twice (port and queue, or followed by the lock screen first and then
  replayed) counts once. Two taps count twice, whatever end their countdown showed. A new
  rest (`start`) or idle clears the list. The p7d fallback rule "the tap's end must be the
  stored end" is gone, and so is `LiveWorkout`'s end check. The fallback also does nothing
  once the stored end has passed (it extended a rest that ended under 15 s ago).
- `RestActionTarget.endsAt` stays in the payload (what the countdown showed), but no longer
  decides anything.

**The countdown names the set Complete set logs (`updateNext`, `RestActionTarget.next`).**
`_next` was set only when a rest started. Focusing another row, Add set or a changed weight
during the rest left the lock screen and the alert naming the old set, while Complete set
logged the current one.
- `RestTimerController.updateNext(next)` changes `_next` while resting and syncs, so the
  countdown, the alert's body and the snapshot follow. An alert already due (overtime) is
  left as it is, because posting it again would cancel one that is running late. Idle does
  nothing.
- `LiveWorkout` calls it whenever the workout in memory changes (on screen or minimised; one
  listener on whichever controller it holds, moved by attach, detach, open, keep and end)
  and when Settings change (the unit is in the label). This is the screen-free hook the
  scope rules ask for: `active_session_controller.dart` is untouched.
- The payload carries the set it named (`n`, optional). A live Complete set whose named set
  isn't `nextUpLabel` now is dropped: it was posted before the workout changed and reached
  the app late. A replayed one isn't held to that. The workout was rebuilt from its sets
  (drafts aren't kept), so values can read differently, and the lock screen said the set
  would be logged. In practice the label is current whenever a countdown is up: edits happen
  with the app in front, and coming back to the front takes the countdown down and cancels a
  delivered alert.

**"All sets done" on the lock screen (design/rest.md §11.1).** A lock-screen Complete set
that logged the workout's last set with the app away made the countdown vanish, with no word
that the set was logged. `LiveWorkout._complete` now calls `RestTimerController.showWorkoutDone()`.
That posts `RestOngoing.workoutDone()` ("All sets done", "Open Workout Tracker to finish the
workout.", no buttons) in the countdown's place, only while away, idle and with the
lock-screen switch on. It goes with the timer's next sync (coming back to the app).
- `RestOngoing.note` is the slot's note form (`endsAt` null: no chronometer, no buttons,
  `showNote` on the gateway, gone after `noteFor`). The fallback's "Set saved" uses it too, so
  `RestAlertService.showNote` (a call around the slot) is gone.
- Still not built: §11.1's "not resting" countdown while idle (p7d's deferral; §15 question
  5). The note shows only after the lock screen's own Complete set, not after the last set
  is logged in the app.

**The replay runs before the time-away check.** `attach` scheduled the replay and the screen
scheduled `_excludeTimeAway` in the same frame, and the replay's first `await` let the check
run first. Last active at 10:00, a lock-screen set at 10:05 and opening at 10:33 left out 33
minutes as "away". `LiveWorkout.attach` now returns the replay's Future, and the screen's
post-frame check waits for it (`whenComplete`). The hook in `active_session_screen.dart` grew
by 4 lines.

**The boot receiver (release hygiene).** flutter_local_notifications 16+ leaves
`RECEIVE_BOOT_COMPLETED` and `ScheduledNotificationBootReceiver` to the app (its README,
"AndroidManifest.xml setup"). Without them a pending rest-over alarm was lost on a reboot,
which manual-steps' R8 check expects to survive. Both are now in the manifest (exported
false; BOOT_COMPLETED, MY_PACKAGE_REPLACED and both QUICKBOOT_POWERON actions). An alarm whose
time passed during the reboot goes off once the phone is up. `release_config_test` checks
the permission, the receiver and its actions.

**The sound picker.**
- **Tapping the chosen sound plays it.** `RadioListTile` ignores a tap on its checked row,
  so "Tap a sound to hear it." was false for the current sound. The rows are now
  `toggleable`, so that tap calls `onChanged(null)`, which `_pick` reads as "the one picked,
  again": it plays, and nothing is unpicked.
- **"Nothing to hear…" is a live region** (`Semantics(container: true, liveRegion: true)`),
  so TalkBack and VoiceOver read it out when it appears while the focus stays on the row.
  This is the pattern SnackBar uses. Not `SemanticsService.sendAnnouncement`, which Android
  16 deprecates.

**Deferred: the opt-in feedback form (roadmap §2's P7 row, §8).** It is not built. This
slice is the lock-screen actions, the sound, the dontkillmyapp link and release hygiene. The
closed test the form belongs to is a manual step (Play Console, testers), and so is the form
itself (a Google Form under the developer account). manual-steps.md says to put its link in
the closed track's description. An in-app entry point (a Settings or drawer row opening a
configured URL with `url_launcher`) comes with the closed test.

**Tests.**
- `lock_screen_actions_test` (+6): a saved Skip ends the rest the reopened workout restores;
  a saved Complete set older than its rest is logged at its time, with no rest left running;
  a lock-screen set counts as activity (35 minutes since the last activity, a set 10 minutes
  ago: nothing left out); a tap written by "the other isolate" after launch read the
  preferences is replayed, and a write here keeps it; the countdown follows Add set and a
  new weight, Complete set logs that set and a tap on the older posting logs nothing; "All
  sets done" after the last set. The +15 tests now count taps (two on one countdown are 30 s).
- `rest_timer_controller_test` (+3): the per-tap +15 and its list across a restore; `updateNext`
  (posted again, overtime's alert left alone, nothing when idle); `showWorkoutDone`'s
  conditions.
- `rest_action_bridge_test` (+2, 1 rewritten): `main` opens the port before reading the
  preferences; the queue read past the copy; the fallback skips a tap already taken and
  applies two quick ones on the same countdown.
- `release_config_test` (+1): the boot receiver. `settings_rest_section_test`: the chosen
  sound plays again and stays chosen; the warning is a live region.

## P7 (rest, part 1), verification (final verifier)

**Checked.** `flutter analyze`: no issues. `flutter test`: 1897 passed, 0 failed.
`flutter build apk --debug` and `flutter build ios --simulator --debug --no-codesign` both
succeed (Flutter 3.47.6). The debug APK has the five `res/raw/rest_*.ogg` and the simulator
bundle the five `rest_*.caf` at its root.

**On the iPhone 17 Pro simulator (iOS 26.5)**, new `integration_test/p7_rest_flow_test.dart`
(`--dart-define=DEMO_DATA=true`, plus `REST_SHOTS=true` to pause for screenshots; it prints
"P7 SHOT <name>" and "P7 MODE <dark|light>", and a host-side watcher takes the screenshot,
matches the simulator's appearance and answers through `Documents/p7_shots`) walks every new
P7 state in dark and then light mode, 20 steps, all passing: Settings › Rest timer's Sound and
Vibrate rows (iOS's Vibrate subtitle); the sound picker; Bell picked, kept and tapped again
(the simulator has notifications off, so "Nothing to hear…" shows, as it should); Vibrate off
persisted; then, in Push Day, the lock screen's taps handed to the app's real port with
`deliverRestAction` (what the plugin's background isolate calls) and the payload the
countdown / alert carries: +15 adds 15 s and the same tap again adds nothing; Complete set on
the countdown logs the next set and starts its rest, and the older countdown's Complete set
logs nothing; Complete set in overtime (iOS's rest-over alert) logs the set; Skip ends the
rest; minimised, Complete set is counted by Home's banner; a Complete set kept in
`rest.actionQueue` is replayed when the workout opens from Home ("Logged 1 set from the lock
screen.", the queue emptied); and the late-alert card's dontkillmyapp.com link (rendered
with `AppPlatform.debugIsIOS = false` on a pushed page, since iOS doesn't show it): a tap
opens the URL, and a failed open shows the snackbar. The workouts are discarded and the
preferences it touches are put back. Screenshots in `docs/devices/p7/` (`dark_01`–`dark_12`,
`light_01`–`light_12`, `00_launch`), each looked over. The demo data was reinstalled
afterwards (a `DEMO_DATA=true` build, `xcrun simctl install`), since `flutter test` uninstalls
the app.

**Not on the device:** the lock screen itself (no `simctl` way to lock or long-press a
notification, and the simulator's notification permission can't be granted from a script),
so the buttons' rendering on Android's countdown and iOS's alert stays with
`manual-steps.md`'s device checklist.

**Fixed during verification.** Settings › Rest timer › Sound: the value and chevron ended
about 45 pt short of the switches' and the rest boxes' right edge (a loose `Flexible` beside
the label's `Expanded` left its half's spare width empty). The trailing half is now an
`Expanded` row aligned to the end (`lib/widgets/rest_timer_settings.dart`, `_SoundRow`).

**Seen, not changed:** the picker's unselected `RadioListTile.adaptive` circles are iOS's own
`CupertinoRadio` (white on the light sheet, grey on the dark one), which read faintly; the
labels carry each row, and the chosen one is clear.
