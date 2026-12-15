# AGAIN (workout_tracker)

CSEN1114 Mobile Application Development, GUC, Winter 2026. A Flutter workout tracker for
iOS and Android. Logging is offline-first (SQLite on the phone). An optional account backs
up and syncs to Firebase, and a lifter can link to a personal trainer who sees their
progress, sends programs and asks for check-ins. The technical report is
[`docs/report/technical-report.md`](docs/report/technical-report.md) (PDF beside it).

## What it covers

| Course requirement | Where in the app |
|---|---|
| UI/UX, responsive layouts | Plate-room design system, phone and tablet layouts (`lib/theme/layout.dart`), English and Arabic (RTL) |
| Firebase Auth, profiles | Email, Google and Apple sign-in; profile name and avatar (Settings › Account) |
| Firestore, Storage, REST API | Backup and sync, coaching data, progress photos; the app's own REST API in `functions/` |
| Provider and StreamProvider | `lib/main.dart` (`appProviders`); live coaching streams in `lib/state/coach_streams.dart` |
| Navigation, protected routes | `lib/app_routes.dart`, `lib/widgets/route_guard.dart` |
| AI | Form check (Gemini), coach PDF import (Gemini), InBody scan (on-device text recognition) |
| Camera, gallery, extra capability | Progress photos and form-check video (camera or gallery); QR code scanning for coach invites |
| Push notifications (FCM) | Coaching events open the relevant screen when tapped |
| Local persistence | SQLite, Hive, SharedPreferences |
| Two-account workflow | Coach and client: invite, link, program, workout, check-in |

## Run

Requirements: Flutter 3.47 or newer (Dart SDK ^3.8), Xcode for iOS (deployment target 15.0)
or the Android SDK.

```bash
flutter pub get
flutter test
flutter run
```

The app runs with no setup and no account. The Firebase config is committed
(`lib/firebase_options.dart`, `android/app/google-services.json`,
`ios/Runner/GoogleService-Info.plist`, project `workout-tracker-csen1114`). Those API keys
identify the project and are not secrets: access is controlled by `firestore.rules` and
`storage.rules`. Firebase starts in the background without holding up launch; if it cannot
start, the app runs as before and Back up & sync says backup is not available.

- **Demo data:** `flutter run --dart-define=DEMO_DATA=true` seeds 8 weeks of workouts on an
  empty install.
- **Billing:** without a RevenueCat key the build uses a test store that charges nothing.
  Real keys are public SDK keys passed at build time and never committed:
  `--dart-define-from-file=config/billing.json` (copy `config/billing.example.json`; the
  real file is git-ignored). A release build that sells nothing uses
  `--dart-define=PRO_SALES=off`. See `docs/plan/store-setup.md`.
- **Cloud Functions** (`functions/`, Node 22): `npm --prefix functions ci`, then
  `npm --prefix functions test`. The Gemini model IDs are in
  `functions/.env.workout-tracker-csen1114`; the Gemini API key is a secret set on the
  deployed functions and is not in the repository.

## Testing

```bash
flutter analyze
flutter test                         # widget, unit and database tests
tool/check.sh                        # analyze, then the whole test suite
npm --prefix functions test          # Cloud Functions tests
npm --prefix tool/firestore_rules_test ci
npm --prefix tool/firestore_rules_test run test:emulator   # security rules (Firebase CLI, Node 20+, Java 21+)
```

Widget tests run the real app against in-memory fakes for the account, Firestore, push,
billing and the clock (`test/support/harness.dart`), so they need no network or Firebase.

## Trying the two-account workflow (coach and client)

Coaching is off for an account until it is switched on: Remote Config `coach_enabled` for
everyone, or a `coach_access/{uid}` document for one account (both set in the Firebase
console; the app cannot write them). With it on:

1. Phone A and phone B (two simulators or devices) each sign in with a different account
   (Settings › Back up & sync).
2. On A: Settings › Account › **Be a Coach**, then Clients › invite. It shows a code and a QR.
3. On B: Settings › Account › **Be a Client**, then enter or scan the code and accept.
4. A can now send B a program, ask for a check-in, and see B's finished workouts, progress
   and (if B shares it) body data. B gets push notifications that open the right screen.

## Platform notes

The iOS host uses the UIScene lifecycle (`ios/Runner/SceneDelegate.swift`, scene manifest in
`Info.plist`, engine created in `AppDelegate.swift`); apps built with the iOS 27 SDK
without it are terminated at launch on a real device. Config, rules or app ids changing:
`docs/plan/manual-steps.md` lists the Firebase steps, and `test/cloud/firebase_config_test.dart`
fails until the files agree. Publishing is in `docs/release/publish-checklist.md`.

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
  screens/       All screens: Home, Programs, Progress, workout, Settings, Account, Coach, Pro
  utils/         Units (kg/lb), validators, history grouping
functions/       Cloud Functions (TypeScript): coach API, PDF import, form check, push triggers, MCP
test/            Database, repositories, stats, sessions, widgets, screens, coach flows
```

## Data

SQLite with `PRAGMA foreign_keys = ON` plus CHECK constraints (no negative reps or
weight, RPE 1-10, 1RM goals must reference an exercise). IDs are UUID strings and
timestamps are epoch ms, so rows map 1:1 onto Firestore documents.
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
follows the system setting up to 200%. Screenshots: `docs/responsive-devices.png`.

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

871 exercises from [free-exercise-db](https://github.com/yuhonas/free-exercise-db)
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
you are past Welcome, your level and the rest defaults.

Settings › Back up & sync is the optional account: Google, Apple or email (Firebase Auth), with
consent asked before anything leaves the phone, and the data kept in Firestore in the EU
(`eur3`) under `users/{uid}`, which only that user can read or write (the coaching documents are in the technical report). Signing out keeps
the phone's workouts, and the account can be deleted in the app. Settings › Pro shows what
Pro adds and the free promise; nothing about Pro appears at launch, in a workout, in
History or in onboarding. While signed in with the consent given, the phone backs up and
syncs on its own (`lib/state/sync_controller.dart`): on returning to the app, on leaving
it, when the network comes back, every 10 minutes, a moment after each set and at once on
Finish. Logging never waits on the network, and Settings › Back up & sync says where
backup stands ("Backed up · just now", "2 changes waiting, will back up when online").
