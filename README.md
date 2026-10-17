# workout_tracker

CSEN 1114 Phase 2: Flutter workout tracker (iOS + Android), fully offline. An
optional account backs up to Firebase; nothing needs it.

## Run

```bash
flutter pub get
flutter test
flutter run
```

Firebase needs no setup to run: the generated config is committed
(`lib/firebase_options.dart`, `android/app/google-services.json`,
`ios/Runner/GoogleService-Info.plist`, project `workout-tracker-csen1114`). Its API keys
identify the project and aren't secrets; access is controlled by `firestore.rules`.
Firebase starts in the background at launch without being waited for (it needs no
network to start). If it can't start (a missing or broken config, or no answer within
10 s), the app runs as before and Back up & sync says backup isn't available. Widget
tests never start it: the harness uses fakes for the account and the store.

- Pro billing: without a RevenueCat key the build uses a test store that charges nothing
  (and sells nothing in release builds). Real keys are public SDK keys passed at build
  time, never committed: `--dart-define=REVENUECAT_ANDROID_KEY=goog_…` /
  `REVENUECAT_IOS_KEY=appl_…`, or both at once from the git-ignored `config/billing.json`
  (copy `config/billing.example.json`) with `--dart-define-from-file=config/billing.json`.
  `docs/plan/store-setup.md` sets up the stores and RevenueCat.
  `--dart-define=BILLING_TEST_COUNTRY=EG` shows the test store's Egyptian prices.
- Security-rule tests (Firestore emulator; needs the Firebase CLI, Node 20+ and Java 21+):
  `npm --prefix tool/firestore_rules_test ci`, then
  `npm --prefix tool/firestore_rules_test run test:emulator`.
- Publishing: `docs/release/publish-checklist.md` is the one list of what's left before
  the app is public on both stores (who does what, the archive and export commands).
- Config, rules or app ids changing: `docs/plan/manual-steps.md` (Firebase) lists the
  steps; `test/cloud/firebase_config_test.dart` fails until the files agree.

Xcode 27 note: `flutter build ios --simulator` fails on Flutter 3.32 because of a
`lipo -verify_arch` change. `flutter run -d <simulator>` works because it builds
the active architecture only. The iOS deployment target is 15.0 (the Xcode 27 minimum).

The iOS host uses the UIScene lifecycle (`ios/Runner/SceneDelegate.swift`, scene manifest
in `Info.plist`, engine created in `AppDelegate.swift`). Apps built with the iOS 27 SDK
without it are terminated at launch on a real device (the simulator doesn't enforce this).
Flutter 3.38+ generates this itself; on 3.32 it's hand-written.

## Structure

```
lib/
  main.dart      Opens the database, builds the stores, appProviders() (shared with the test harness)
  models/        Plain data classes, one per table (toMap/fromMap)
  db/            DatabaseHelper (schema, FKs, CHECKs, seed) + repositories/
  cloud/         CloudBootstrap: starts Firebase without holding up launch
  config/        Prices and the Pro feature list, each in one place
  services/      StatsService (volume, PRs, 1RM, goals), PhotoService, LegacyAuthMigration
    cloud/       Account (Firebase Auth), consent, cloud erase, the sync engine core
    billing/     Billing interface, RevenueCat adapter, test store, entitlements
  state/         Provider ChangeNotifiers (training profile, settings, stores, active session,
                 rest timer, the optional account, Pro)
  theme/         AppPalette theme object + presets, type and spacing tokens
  widgets/       Glass panels, buttons, nav bar, barbell loadout, charts
  screens/       The course's numbered screens, plus Account (Back up & sync), Pro and the free promise
  utils/         Units (kg/lb), validators, history grouping
test/            DB constraints, repositories, stats, session logging, widget test
```

## Data

SQLite with `PRAGMA foreign_keys = ON` plus CHECK constraints (no negative reps or
weight, RPE 1-10, 1RM goals must reference an exercise). IDs are UUID strings and
timestamps are epoch ms, so rows map 1:1 onto Firestore documents in Phase 4.
Repositories read one table per query and never JOIN.

- Deleting a routine cascades its items; past sessions keep their data (`routine_id` becomes NULL).
- Exercises referenced by history can't be deleted (RESTRICT).
- Schema v7 (sync) gives every synced table an `updated_at` (a hybrid clock),
  adds the sync bookkeeping (`sync_state`, `sync_outbox`, `sync_tombstones`,
  `sync_cursors`, `sync_parked`) and the triggers that fill it
  (`lib/db/sync_triggers.dart`, generated from `SyncSchema`), and drops the
  `users` table older builds' local sign-up left (their names are kept first).
- Machine photos are copied into the app documents folder, and only the
  *relative* path is stored, because iOS moves the app container on update.
- Schema v3 adds exercise `instructions` / `demo_images`, `set_entries.side`
  and `workout_sessions.finished_at` (NULL = in progress, resumable).
- Schema v2 (migrated in place from v1) adds exercise `notes`, `is_unilateral`,
  `weaker_side`, and `routine_exercises.rest_seconds` (0-900 s). This extends
  the original data model: notes and single-side setup belong to the lifter's
  exercise, and rest time belongs to each exercise within a routine.

## Design: "Plate room"

The identity comes from competition bumper plates. Plate colors (red 25, blue 20,
yellow 15, green 10, white 5) carry meaning: primary actions, muscle-group
tags, chart series. Backgrounds are drawn from gym surfaces. Barbell exercises show the
weight as a loaded bar with the correct plates. Type: Big Shoulders Display
(titles and numbers) and Barlow (text), both bundled under the OFL in `assets/fonts`.
Settings switches between three color presets (Competition, Blue plate, Garage) via
`AppPalette`, and five backgrounds (Plain, Rubber floor, Tread plate, Plate face, Concrete)
via `BackdropStyle`; see `docs/background-options.png`. The tab bar is a floating
"liquid glass" capsule whose selection lens can be tapped or dragged. Settings opens
from the avatar on Home.

## Responsive and adaptive layout

`lib/theme/layout.dart` defines Material 3 window size classes (compact < 600,
medium < 840, expanded). Phones get the floating glass tab bar and single-column
lists; tablets get a glass side rail, two-pane Home and Settings, and card grids
(Routines, History, Trends, Library, workout cards). Phones are locked to portrait
and tablets rotate; this is decided from the real window size, so foldables and
split-screen work. Dialogs and spinners use Cupertino on iOS and Material on
Android; Android gets predictive back and edge-to-edge system bars; text size
follows the system setting up to 130%. Screenshots: `docs/responsive-devices.png`.

Keyboard: tap outside a field to close it; on iOS a Done bar sits above the number
pad (which has no return key).

Demo data for screenshots: `flutter run --dart-define=DEMO_DATA=true` seeds 8 weeks
of workouts on an empty install, for "Alex Demo" at the Intermediate level.

## Workout features

- Rest per routine: one time for every exercise, or a time per exercise; adjustable
  per exercise mid-workout. Settings holds the defaults for new routine exercises and
  freeform workouts: one for big (compound) lifts, one for everything else.
- Exercise details (tap any thumbnail): single-side setup with the weaker side to
  start on, free-text notes with quick cues, machine photo.
- RPE explainer (ⓘ next to the RPE buttons).
- Single-side exercises log left and right separately (weaker side first); a set
  counts once both sides are done, and rest starts after the second side.
- Finished workouts: tap any set in History to correct or delete it.
- Interrupted workouts (app closed mid-workout) show a Resume / Discard banner on Home.
- Rest alerts: a local notification when rest ends, even with the phone locked
  (toggle in Settings).

## Exercise library

866 exercises from [free-exercise-db](https://github.com/yuhonas/free-exercise-db)
(public domain, The Unlicense) are bundled in `assets/data/exercises.json`
(~810 KB: names, instructions, photo paths, level, mechanic and category),
generated by `python3 tool/import_exercises.py tool/data/fedb.json`. Each demo has two photos (start
and end position) that loop like a GIF. They're downloaded the first time you
open that exercise, or ahead of time for exercises in saved routines, and then kept
on the device. Bundling all ~1,750 photos would add roughly 100 MB, so they are
not in the app itself.

## No account (backup is optional)

The app needs none. A new install opens on Welcome, and "Start training" goes
straight to Home; your name, for the greeting, is in Settings. An install from an
older build (which had a local sign-up) opens on Home as before: the signed-in name,
the default rest and all the data carry over (`LegacyAuthMigration`). The training
profile (`lib/state/training_profile.dart`, prefs under `training.*`) records that
you are past Welcome, your level (Intermediate until P5 asks) and the rest defaults.

Settings › Back up & sync is the optional account: Google or email (Firebase Auth), with
consent asked before anything leaves the phone, and the data kept in Firestore in the EU
(`eur3`) under `users/{uid}`, which only that user can read or write. Signing out keeps
the phone's workouts, and the account can be deleted in the app. Settings › Pro shows what
Pro adds and the free promise; nothing about Pro appears at launch, in a workout, in
History or in onboarding. While signed in with the consent given, the phone backs up and
syncs on its own (`lib/state/sync_controller.dart`): on returning to the app, on leaving
it, when the network comes back, every 10 minutes, a moment after each set and at once on
Finish. Logging never waits on the network, and Settings › Back up & sync says where
backup stands ("Backed up · just now", "2 changes waiting, will back up when online").

## Not in Phase 2

Light theme, languages, full settings persistence and chart polish (Phase 3);
two-way sync and AI features (Phase 4 and later).
