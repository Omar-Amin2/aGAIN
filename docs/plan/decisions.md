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
