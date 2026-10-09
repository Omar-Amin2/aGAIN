# Manual steps

Things the automated tests can't cover or that need an account we don't have.
Each names the phase that added it.

## P1

- **Run the v3→v4 migration on the oldest Android this build supports.**
  The build's `minSdk` is 24 (`flutter.minSdkVersion` on Flutter 3.47), so
  it can't be installed on the roadmap's API 21 or 23
  (`INSTALL_FAILED_OLDER_SDK`). The oldest SQLite it meets is API 24's 3.9.2. Create an
  API 24 AVD (the image isn't installed here), install the v3 build there,
  sign up and log a workout (or build it with `--dart-define=DEMO_DATA=true`,
  which seeds 8 weeks and signs in as Alex Demo), then install this build
  over it with `adb install -r`. Check that the routines (same order), the
  history and the trends are unchanged, and that a new workout logs. The v3
  build is the `flutter-3.47` tag (`baseline-v3` plus only the compile fixes
  the upgraded SDK needs; `baseline-v3` itself doesn't build any more):
  `git archive flutter-3.47 | tar -x -C <dir>`, then `flutter build apk
  --debug` there. Both builds are signed with the same debug key, so one
  installs over the other. A unit test already rejects SQL newer than
  Android's old SQLite, so this run checks the device, not the statements.
  - **Done on a current emulator (2026-10-06):** Pixel_7 AVD, API 37, run
    read-only so the AVD kept its own data. The v3 demo build (24 workouts,
    272 sets, 876 exercises, 2 goals, signed in, Default rest set to 2:00)
    was upgraded in place. Every row of every v3 table came through
    unchanged (compared column by column on the pulled files), `user_version`
    is 4, `integrity_check` is ok and `foreign_key_check` is empty, and the
    backfills are filled (`name`, `last_active_at`, `logged_at`). The app
    opened on Home with the same greeting and featured routine, Routines in
    the same order (Push, Leg, Pull), Settings showed "Alex Demo" and 2:00
    for both rest rows, and History and Trends matched. A new workout logged
    and finished. A cleared install opened on Welcome with no account fields.
    The API 24 half is still to do.
  - **Also done on the iOS simulator (2026-10-06):** iPhone 17 Pro, iOS
    26.5. The `flutter-3.47` demo build (24 workouts, 272 sets, 876
    exercises, 2 goals, 1 account, signed in, Default rest set to 2:00) was
    upgraded in place with `simctl install`. Every row of every v3 table
    matched the pre-upgrade copy, `user_version` is 4, `integrity_check` is
    ok, `foreign_key_check` is empty, and no `name`, `last_active_at` or
    `logged_at` was left empty. Home, Routines (Push, Leg, Pull) and the
    greeting looked as before, and Settings showed "Alex Demo". The prefs
    had both rest keys at 120, Intermediate, and no `auth.` or
    `settings.defaultRestSeconds` key. A fresh install opened on Welcome
    with no account fields, and "Start training" opened Home.
- **Upgrade a signed-in install.** (Done on API 37 with the demo build, as
  above; repeat on API 24 with a real sign-up.) On the same v3 build, sign up,
  set Settings → Default rest to 2:00 and log a workout, then install this
  build over it. It should open on Home (no Welcome) with the same greeting,
  and Settings should show the name and 2:00 for both rest rows. A fresh
  install should open on Welcome, with no account fields.

Steps that need a console, an account we don't have yet, or a person. Each one says
when it is needed. Tick them off here when done.

---

## Firebase (from P9 chunk cloud-a-firebase)

Already done from the CLI:
- debug SHA-1 and SHA-256 registered on the Android app;
- `google-services.json` and `GoogleService-Info.plist` downloaded again;
- `firestore.rules` and `firestore.indexes.json` deployed. A signed-out REST read of
  `users/probe` now returns 403.

Still to do:

- [ ] **Release signing keys for Google sign-in** (P7, when the upload key and Play App
  Signing exist). Add the SHA-1 and SHA-256 of the upload key **and** of the Play App
  Signing key (Play Console → Test and release → App integrity):
  `firebase apps:android:sha:create 1:564199385688:android:8f873870b6c14ad58af82d <sha> -P workout-tracker-csen1114`.
  Then download `google-services.json` again:
  `firebase apps:sdkconfig ANDROID 1:564199385688:android:8f873870b6c14ad58af82d -P workout-tracker-csen1114 -o android/app/google-services.json`.
  Until then, Google sign-in fails with `DEVELOPER_ERROR` in release and Play builds.
- [ ] **If the app id or bundle id changes** (roadmap §7 decision 6):
  - register new Firebase apps;
  - run `flutterfire configure` again;
  - copy the new `CLIENT_ID` / `REVERSED_CLIENT_ID` into `ios/Runner/Info.plist`;
  - add the SHAs again.
  `test/cloud/firebase_config_test.dart` fails until all of this matches.
- [ ] **OAuth consent screen** (Google Cloud console, OAuth consent screen / Google Auth
  Platform → Branding):
  check the app name and the support email. They are what users see on the Google
  sign-in sheet. Add the privacy policy URL once it exists (P9 consent work).
- [ ] **Restrict the API keys** (Google Cloud console → APIs & Services → Credentials):
  - limit the Android key to package `com.csen1114.workout_tracker` plus the
    registered SHA-1s;
  - limit the iOS key to bundle `com.csen1114.workoutTracker`;
  - limit both to the Firebase APIs that the app uses, following Firebase's guide to API
    key restrictions. Test Auth and Firestore on both platforms afterwards, because a
    missing API breaks sign-in quietly.
- [ ] **Firestore delete protection.** It is off today:
  `firebase firestore:databases:update "(default)" --delete-protection ENABLED -P workout-tracker-csen1114`.
  Do it before real users sync.
- [ ] **Move to Blaze with a budget alert** before any bulk push: the first backup of a
  big history, a CSV import, or an undo of an import (critic E10; money.md §1.5). On
  Spark, one large import can use up the shared 20K writes a day for every user.
- [ ] **Auth email templates** (Authentication → Templates): verification and password
  reset, in English and Arabic (money.md §3.3).
- [ ] **Sign in with Apple** (needs the Apple Developer Program, roadmap §7 decision 8):
  - a Services ID and a key in the Apple developer portal;
  - enable the Apple provider in Firebase Authentication;
  - then add `sign_in_with_apple`.
- [ ] **App Check** (later): Play Integrity needs the app on Play Console; App Attest
  needs the Apple Developer Program.
- [ ] **Run the rules tests in CI** (`npm --prefix tool/firestore_rules_test ci`, then
  `npm --prefix tool/firestore_rules_test run test:emulator`, with Java 21+), next to
  `flutter analyze` and `flutter test`.

## Accounts (from P9 chunk cloud-b-auth)

- [ ] **Check email enumeration protection is on** (Authentication → Settings → User
  actions). It is the default for new projects. The sign-in messages assume it, so they
  never reveal whether an email has an account. Password reset no longer depends on it:
  the app treats `user-not-found` as success.
- [ ] **Password policy** (Authentication → Settings → Password policy): require at least
  8 characters for new passwords, matching the app. The app checks it too, but only the
  server can enforce it.
- [ ] **"One account per email address"** (Authentication → Settings → User account
  linking) must stay on. The Google-to-password linking flow depends on it.
- [ ] **Official Google "G" asset**: replace the drawn `GoogleMark`
  (`lib/widgets/google_mark.dart`) with the asset from Google's sign-in branding
  guidelines before a store launch.
- [ ] **Privacy policy and web deletion page** (Play requires both): say where Firebase
  Authentication processes sign-in data (not verified yet; the in-app text says only that
  workout data is kept in the EU), list Google Firebase and RevenueCat (US, purchases
  only) as processors, as the in-app consent now does, and link the policy from the OAuth
  consent screen and the store listing. Get a lawyer to confirm the consent text,
  including the purchase line and "Turn off backup and erase the cloud copy", before
  commercial launch (roadmap §5.3 item 8).
- [ ] **Clean up after account deletion on the server** (needs Blaze). The app stops its
  own sync before erasing, but another phone still signed in to the account keeps a
  valid ID token for up to an hour and can write documents back after the erase; once the
  user is deleted, no client can remove them. Install the Firebase *Delete User Data*
  extension (or an Auth `onDelete` Cloud Function) with a recursive delete of
  `users/{UID}`, and have it run again an hour later for late writes. Say in the privacy
  policy how long deletion takes. Until then, a deletion with a second phone online can
  leave orphan documents under the deleted uid.
- [ ] **Try sign-in on a real device** (Settings › Back up & sync, linked since the
  merge): email sign-up and verification email, password reset email, Google on Android
  (debug SHA is registered) and on iOS, and deleting an account more than 5 minutes after
  signing in (the app asks for the password or Google first). Use a throwaway test
  account and delete it afterwards. Already checked on the iOS simulator (2026-10-06):
  Firebase starts and the screen shows the consent and sign-in. Nobody signed in.

## Billing and Pro (from P9 chunk cloud-c-billing)

Builds without a RevenueCat key use the test store (`FakeBilling`). It sells nothing in
release builds. The identifiers below must match `lib/services/billing/billing_config.dart`
exactly, and the prices must match `lib/config/pricing.dart`.

- [ ] **Owner decision on Tier C prices.** Egypt lifetime is EGP 2,499.99 (about $48),
  while the other Tier C markets keep a lifetime of about $19.99. Confirm both before
  setting store prices (see decisions.md, cloud-c-billing).
- [ ] **Ship at least two Pro features first** (roadmap §5.3 item 4). Add them to
  `ProFeature.shipped` in `lib/config/pro_features.dart`. Until then a real store build
  sells nothing and offers no preview.
- [ ] **Google Play Console** (needs the P7 Play account, final `applicationId` and
  Play App Signing):
  - subscription `pro` with base plans `monthly` (auto-renewing, 1 month), `yearly`
    (auto-renewing, 1 year) and `yearly-prepaid` (prepaid, 1 year, available in Egypt and
    India only);
  - one-time product `pro_lifetime`, never consumed;
  - set every price by hand per country from `pricing.dart`, never the auto-converted
    defaults;
  - turn on the grace period and account hold;
  - add license testers;
  - enrol in the 15% service-fee tier where it applies (money.md §1.5).
- [ ] **App Store Connect** (needs the Apple Developer Program, roadmap §7 decision 8):
  - subscription group "Pro" with `pro_monthly` and `pro_yearly`;
  - non-consumable `pro_lifetime`;
  - prices by hand;
  - Billing Grace Period on;
  - sandbox testers;
  - the In-App Purchase capability on the Runner target in Xcode;
  - the Small Business Program.
- [ ] **RevenueCat project** (free up to $2.5K monthly tracked revenue):
  - add the Android app (`com.csen1114.workout_tracker`) with a Play service-account JSON
    that has the financial permissions;
  - add the iOS app with an App Store Connect in-app purchase key;
  - entitlement `pro`, attached to every product above;
  - offering `default` with packages `$rc_monthly`, `$rc_annual` and `$rc_lifetime`;
  - offering `prepaid_markets` with the same three plus a custom package `yearly_prepaid`,
    shown in EG and IN through country targeting (check that targeting is in the free
    plan);
  - set restore behaviour to *Transfer to new App User ID* (money.md §2.5);
  - list RevenueCat (a US processor) in the privacy policy and the Play Data safety form.
- [ ] **API keys.** Use only the RevenueCat *public SDK* keys (`goog_…`, `appl_…`), never
  the secret REST key. Pass them at build time and keep them out of git (CI secrets):
  `flutter build appbundle --dart-define=REVENUECAT_ANDROID_KEY=goog_…` and
  `flutter build ipa --dart-define=REVENUECAT_IOS_KEY=appl_…`.
  Without a key the build quietly uses the test store, so check the Pro screen of a
  release candidate: it must not say "Test store".
- [ ] **Billing QA before charging** (roadmap §5.3 item 5). With Play license testers and
  the App Store sandbox, try:
  - every plan, and restore;
  - Manage subscription;
  - lifetime on a second device after restore;
  - lifetime bought while a subscription renews (the app asks the user to cancel the
    subscription);
  - the grace period (payment-problem line) and account hold;
  - a prepaid top-up;
  - a pending purchase (carrier billing);
  - a refund (Pro ends, no data is touched);
  - airplane mode for a week with lifetime and with a subscription (Pro stays; the plans
    say "Connect to the internet to see prices").
- [ ] **Terms and listing.**
  - Publish the free promise (`FreePromise` in `pro_features.dart`) on the store listing
    and in the terms, word for word.
  - Add the lifetime clause ("every Pro feature that runs on your phone, now and later",
    with an allowance for anything charged per use) and the shutdown clause (a final
    update unlocks Pro offline).
  - Get a lawyer to review both.
- [ ] **Write down the lifetime fallback** (money.md §2.6): if RevenueCat is ever dropped,
  `in_app_purchase` restore can confirm `pro_lifetime` straight from the store, with no
  server.

## Sync (from P9 chunk cloud-d-sync-core)

The engine is tested against an in-memory store and an in-memory Firestore that enforces
the rules; the write shapes are also tested against the real rules on the emulator. It has
not run against the live project.

- [ ] **Two phones on the real project**, once the v7 store and `SyncController` exist on
  `main`. Check each of these:
  - log on both phones in airplane mode, then go online: every set is on both;
  - delete a workout on one phone: it goes from the other, sets included;
  - sign out keeping the data, sign back in: no duplicates;
  - set one phone's date two days ahead: it says changes can't back up, and backs up once
    the date is fixed;
  - restore an Android Auto Backup (and an iPhone backup or Quick Start transfer) onto a
    second phone. It must get its own install id (`FileInstallIdStore.noBackup()`:
    Android's `no_backup` folder, iOS `Library/Caches`; `report.deviceIdChanged` on its
    first sync), and the old phone stays the writer of a workout in progress;
  - set one phone's date two days **behind**: its edits and deletes still win as usual;
  - delete the account while a second phone is online, then check the console for
    documents left under the uid (see the server-side cleanup step above).
- [ ] **Watch sync health during the beta** (roadmap §5.3 item 3; money.md §3.11).
  Read the `users/*/meta/device_*` documents weekly with an admin script, or the BigQuery
  export on Blaze. Charging needs 4 weeks with:
  - `oldestPendingAgeSec` under 86,400 on 99% of devices;
  - `parkedCount` 0;
  - no confirmed lost set.
- [ ] **Optional cost trim**: only `serverUpdatedAt` is queried. Exempt the big fields
  from single-field indexing with `fieldOverrides` in `firestore.indexes.json`, for
  example `routines.items` and the copied exercise names on `sets`. Test on the emulator
  first, then `firebase deploy --only firestore:indexes -P workout-tracker-csen1114`.

---

## P6

- **Share an export on real devices.** On Android and an iPhone, use Settings
  › Data › Export workouts (CSV) in both formats and save to Files or Drive,
  then mail one. On an iPad, check that the share popover points at the
  Export button. Open the full file in Excel (Windows and Mac) and Google
  Sheets: an Arabic exercise name must display correctly (the BOM), and each
  set must be one row.
- **Import the Strong-compatible file into Hevy and Strong.** This needs
  their apps and accounts. It confirms the column layout and the `W`, `D`
  and `F` set orders end to end, which the tests can only check against the
  reference parser.
- **Week-start default on a device.** Set the time zone to Cairo and the
  language to English (United States), then do a fresh install (or clear the
  `settings.weekStart` preference): Settings should show Saturday. With
  New York it should show Sunday, and with London, Monday. This exercises
  `flutter_timezone` on both platforms.
- **Erase all data on a device.** Add a machine photo and log a workout,
  erase, then relaunch the app. It should open on Welcome, the photo folder
  under the app's documents should be gone, and the library should still
  have all 876 exercises.

## P7 (data): schema v5 and Strong/Hevy import

- **Import one real export from each app** (logging.md §11.8's acceptance
  check). Export a workouts CSV from Strong and one from Hevy (each app
  has the export in its settings), from the student's own account or a
  volunteer's (anonymize names first if shared), and
  import each through Settings › Data › Import from Strong or Hevy. Every
  workout should arrive with its date, title, set order (W/D/F), weights in
  the right unit, RPE and notes; the report's "Left out" lines should only
  name rest timers and workouts with only timed or distance sets (a
  workout's other timed sets are in its notes, which History shows). Least certain: Strong 6.x's Set
  Order values and the classic export's distance unit. If a file fails,
  add a trimmed copy to `test/fixtures/import/` with a golden.
- **The file picker on devices.** On Android (API 24 and current), pick a
  CSV from Downloads, from Drive and from a mail attachment saved to Files:
  no storage permission should be asked, and a `.txt` copy of the file
  should import too. On an iPhone, pick from Files (On My iPhone and
  iCloud Drive). This exercises `file_selector` on both platforms; the
  tests use a fake picker.
- **A large history on a phone.** Import a file of about 20,000 rows (a
  long Strong history, or `_bigStrongCsv` in `import_service_test.dart`
  written out at 1,000 workouts × 20 sets): the progress bar should move
  every 100 workouts, the screen should stay responsive, and Stop should
  end after the current 100. Then Undo it from the import screen.
- **Upgrade a v4 install to v5.** Install a P6 build (schema 4), log a
  workout and add a custom exercise, then install this build over it: the
  data should be unchanged, `user_version` 5, `integrity_check` ok and
  `foreign_key_check` empty, and an import should work straight away. Do
  it on API 24 (SQLite 3.9) as well as a current emulator; the statement
  check in `migration_test.dart` already rejects SQL newer than Android 5's
  SQLite, and partial indexes are 3.8.0.

## P7 (data): backup and restore, exercise merge, routine sharing

- **Back up on one phone, restore on another.** On phone A, add a machine
  photo, log a workout, put one in Recently deleted, set lb and a Saturday
  week, then Settings › Data › Back up and restore › Back up to a file and
  save it to Drive (Android) or Files / iCloud Drive (iPhone). On phone B
  (a fresh install, past Welcome), choose the file: the summary should list
  A's counts next to B's, and after Restore B should show A's workouts,
  routines, photo, unit and week start. On an iPad, check that the share
  popover points at the button. Also restore the safety copy that appears
  afterwards to get B's own data back.
- **A large backup.** Restore a backup of a long history (a 20,000-row
  import) with 20 or so machine photos on a low-memory Android phone: the
  file is read into memory, so watch for slowness or a crash, and time it.
- **Android Auto Backup.** With a Google account on an emulator (API 31+
  and API 28): `adb shell bmgr enable true`, `adb shell bmgr backupnow
  com.csen1114.workout_tracker`, uninstall, reinstall from the same build
  and launch: the workouts, settings and machine photos should be back, the
  exercise demo images should download again, and `files/` and
  `app_flutter/backups/` should not have come back. Before the backup,
  start a rest timer once so the notification prompt has been answered;
  after the reinstall, the first rest timer should ask again
  (`InstallMarker` forgets `rest.permissionAsked`, which the restored
  preferences file carried). Auto Backup's timing on a real phone isn't
  guaranteed, so don't promise it to users. Once the cloud merge lands,
  also check that the install id (in `no_backup`) is new after the
  restore.
- **iOS backup exclusions.** Build for a device (not verified here) and run
  once, then check in Xcode's Devices window (Download Container) or with
  `xattr -l` on the simulator's container that `Documents/demos` and
  `Documents/backups` carry `com.apple.metadata:com_apple_backup_excludeItem`.
  An iCloud backup of the phone (Settings › Apple Account › iCloud ›
  Manage Storage › Backups) should then list a smaller app size.
- **Share a routine through real apps.** Share a routine as a message into
  WhatsApp, Telegram and Messages, copy the received message on another
  phone and add it through Settings › Data › Add a shared routine; then
  share it as a file to Drive and pick it. Chat apps wrap or linkify long
  lines; the `wtr1:` line must still read.

## Merge: p6-data into main

- **Erase all data while signed in, on a device.** Sign in under Settings › Back up &
  sync with a test account, then erase from Settings › Data. The confirmation should
  say the account isn't touched. After a relaunch, the app should open on Welcome, and
  Back up & sync should still show the account, signed in and with its consent. In the
  console, nothing under `users/{uid}` should have changed. This exercises Firebase's own
  sign-in storage, which the erase doesn't touch; the tests use a fake.

## Merge checklist: the data track's hooks (p6-data into main)

Each is a place where P2, P3, the cloud merge or P8 must plug in. Tests
catch the ones marked (test); the rest need doing by hand.

- **P2's Hive boxes and progress photos** (`favorites`, `progress_photos`,
  the progress photo folder). Merged on main; see decisions.md, "Merge: p2-ui
  into main". Done there:
  - Done: three `StoredData` entries (the two boxes, owned by
    `state/hive_boxes.dart`, which now also has `initHive()`; the image
    folder, found through `PhotoService`'s documents folder).
  - Done: `AppStorage.register` takes `favorites:` and `progressPhotos:`. The
    erase clears both boxes (they stay open: the app carries on) and deletes
    the folder. The backup gains `favorites` and `progress_photos`
    (`JsonBackupSection`s) and `progress_photo_files` (a
    `DirectoryBackupSection`, restored before the records).
  - Done: Auto Backup carries `app_flutter/favorites.hive` everywhere. The
    progress photos (`app_flutter/progress` and `progress_photos.hive`) go by
    device transfer only, because of Drive's 25 MB quota; `backup_rules.xml`
    (API 30 and below) leaves them out. `StoredData.autoBackup` records it,
    and the test checks each list.
  - Done: `linkFavoritesToLibrary` re-points a star on a merge
    (`addMergeListener`) and drops it on a delete (the new
    `addDeleteListener`).
  - Done: the Trends goal picker (P2's `DropdownMenu` over logged lifts)
    leaves hidden exercises out, except the one chosen or the edited goal's.
  - Done: "Add a shared routine" sits under the Routines tab's list (there
    is no tab-level ⋯), and a routine card's ⋯ has Share.
  - Sync: both stores are local-only (`SyncSchema.localOnlyStores`); see P9
    below.
- **The cloud merge** (account and sync). Merged on main; see decisions.md, "Merge:
  p6-data into main". Done there:
  - Done: the SyncSchema registry covers v5. `folder`, the import source and key, the
    notes and both `superset_group`s sync. `import_batches`, `exercise_aliases` and
    `workout_sessions.import_batch` are local-only, each with its reason.
  - Done: `AppStorage.register(sync: engine)` registers the `beforeDatabase` erase step
    (`detach(eraseLocal: true)`) and the after-restore step (`adoptLocalDataset`). No
    before-restore step is needed (the reason is in the decision).
  - Done: `PreferencePolicy` claims none of the cloud's keys, and
    `InstallMarker.deviceLocalKeys` gains none. The erase keeps `account.*`,
    `consent.*` and `pro.*` (`AppStorage.keptPreferences`).
  - Done: the install id file has an `AppStorage` entry.
  - Done: the data screens are in `ProGate.forbiddenScreens`.
  - Still for P9, with the v7 store and the sync controller:
    - (test) Give the sync bookkeeping tables a `TableBackupPolicy` in `BackupTables`
      (excluded), and list `workout_sessions.device_id` as a device-local column.
    - `main.dart`: pass the engine as `AppStorage.register(..., sync: engine)`, and
      `stopSync`/`eraseLocalData` to `AccountController.firebase`.
    - Run the eraser's database step and `DatabaseBackupSection`'s restore and merge
      with tracking off (`applying_remote = 1`), and leave `sync_state`'s row (device
      id, clock) in place. Otherwise the erase's library re-seed and a replace-restore
      leave tombstones that would delete account data.
    - Pause the controller's schedule while an erase or a restore runs.
    - Resolve two imports of one file made on two phones before they synced: keep the
      workout with the smaller id and delete the other (tracked), so the unique import
      key never parks sets forever.
    - Once backup uploads, the erase confirmation says the phone downloads the account
      again unless the lifter signs out first.
    - Favourites and progress photos are local-only (`SyncSchema.localOnlyStores`):
      the engine syncs SQLite rows only. Favourites could sync as a field set; progress
      photos need Cloud Storage and their own consent line (body photos). Either one
      moves out of `localOnlyStores` when it is built.
  - Welcome: keep the "Coming from Strong or Hevy?" button (`kImportPrompt`,
    `openWorkoutImport`) in the merged Welcome (kept). "Restore from a backup" there
    (`openBackupScreen`) is still open, for P5's onboarding.
- **P3** (session and logging rewrite). Merged on main; see decisions.md, "Merge: P3
  into main". Done there:
  - Done: a minimised workout ends (`LiveWorkout.end`) before a replacing restore
    (`BackupScreen`) and before "Erase all data"; a merge leaves it alone. Its sets stay
    in the database, so a failed restore leaves it resumable from Home.
  - Done: the minimised workout has no screen, so `LiveWorkout.holds` stands in for one:
    the library's details sheet leaves out Merge and Delete for an exercise it holds,
    logged or not ("after your workout").
  - Done (review round): the same exercise twice in a workout. The workout's picker passes
    `alreadyAdded`, so a workout logged here has one card per exercise; the full CSV's
    `occurrence` column and the importer keep imported cards apart, each numbered from 1.
    P3's readers of a past workout (PREVIOUS and prefill, Repeat workout, Save as routine)
    number an exercise's later cards after its first (`numberedAsOneCard`), so neither
    block is lost, and the set counts count each card's sets (`StatsService.loggedCount`).
  - Done (review round): an exercise on an open workout's list before its first set is
    held (`LiveWorkout.holds`) whether the workout is minimised or the app was closed on
    it (its `session.order.<id>` tables): no Merge or Delete in the library, and an
    import's Undo keeps it. A minimised workout counts as open for the shell's return
    from the background (`LiveWorkout.keeping`): no store refresh or billing message.
  - Done: "Add exercise" (and the ⋮ menu's "Add exercise below") calls
    `pickExercises(context, alreadyAdded: …, holder: ExerciseHolder.workout)`.
    `/workout-summary` is in `AppRoutes.table`; the workout pushes it with
    `pushReplacementNamed`.
  - Done: the drawer's guide row ("RPE guide", "RIR guide" or "Effort guide", after the
    Settings scale) opens `showEffortGuide` with `lib/data/rpe_guide.dart`.
  - Done: P3's preferences are sorted. `settings.prefillFrom` and `settings.effortScale`
    travel in the backup file; `session.platesExpanded`, `session.order.<id>` and
    `nudge.*` stay on the phone (`PreferencePolicy`); the erase clears all five.
- **P8** (schema v6): register row backfills in
  `DatabaseBackupSection.upgrades` for v5 backups, and match existing
  `import_key`s to add the timed sets that v5 kept in notes.

## P2

- **Check the light theme and the iOS Settings bar on devices.** Widget
  tests can't show system bars or the San Francisco font. On an Android
  emulator, switch Settings › Appearance › Mode to Light, then System with the
  phone in light and dark mode: the status bar and gesture bar icons should
  be dark on chalk and light on graphite, on Home and on Settings. On an iOS
  simulator, open Settings: the translucent bar should blur the backdrop,
  its title and ‹ back should be legible in both modes, and "Save profile"
  should show its SnackBar.
- **Check the new navigation on devices.** On an Android phone: the Routines
  tab's "New routine" button sits above the tab bar, hides with the
  keyboard, and its shadow is soft (widget tests draw shadows as a black
  outline); long-press a routine card and drag it, then relaunch: the order
  stays. On an iPad simulator, or an Android tablet or foldable between 600
  and 840 dp: the glass rail shows with the avatar at its foot, the avatar
  opens the drawer, and the drawer's Settings and About & licences open.
- **Check the exercise library on devices.** Widget tests run offline and
  can't load CupertinoIcons or the San Francisco font. Online, on a fresh
  install: open Routines › Exercises, tap an exercise you've never opened
  (e.g. "Zottman Curl"): its start photo should appear from the web almost
  at once, then the demo starts looping; close and reopen it in airplane
  mode and it should still loop. Star an exercise in its sheet: the row's
  star and the Favorites card follow; quit and relaunch, and it is still
  starred. Search "rdl", "ohp", "pec deck" and "pull up". On the iOS
  simulator, open "Add exercises" from the routine builder: the ⓘ and the
  checkboxes should be the Cupertino ones, the sort and filter sheets
  Cupertino radios, and "Sort: Relevance" should sit on the same line as
  the count.
- **Check progress photos on devices.** Widget tests use a fake camera and
  library. On an Android phone (API 33+) and an iPhone: open the drawer ›
  Progress photos › Add photos › Take a photo. The front camera should open,
  and the iOS prompt should read the new camera text. Then Choose from
  library, pick three photos, set a date three weeks back: three tiles with
  that date. Open one, add a note, delete it; relaunch, and the rest are
  still there. On Android 12 or older, pick more than ten: ten are added and
  the SnackBar says so. Deny camera access once and check the explanation.
  The photos must not appear in the phone's gallery.
- **Check the app icon and the rest notification on devices.** On an Android
  launcher, the adaptive icon should show the whole plate under circle and
  squircle masks. With themed icons on (Android 13+, Wallpaper & style), it
  should be the white silhouette. On iOS 18+, check the home screen in
  light, dark and tinted. Start a rest, lock an Android phone: the status
  bar should show the white stopwatch, not a white square, and the shade
  the plate-red accent. Check it in a release build too
  (`flutter build apk --release`), where resource shrinking runs.
- **Check Trends on an iPad.** Rotate an iPad simulator on Trends: upright,
  the 1RM chart pairs with Goals and Personal records spans the width.
  Sideways, the chart pairs with the records and Goals spans the width.
  With VoiceOver, swiping through the dashboard should read each title with
  its own card.
- **Run the §6 demo steps (P2 acceptance).** `integration_test/demo_script_test.dart`
  walks the P2 rows of roadmap §6 through the real app, branching for the
  platform and the window, and prints `DEMO ✓ <step>` for each:
  `flutter test integration_test/demo_script_test.dart --dart-define=DEMO_DATA=true -d <device>`
  on a fresh install.
  - **Done (2026-10-06):** the Pixel_7 AVD (API 37, 411 × 914 dp, run
    read-only), all 21 steps; and the iPad Pro 13-inch (M5) simulator (iOS
    26.5, 1032 × 1376 dp), all 22 steps (the rail is one more). On the iPad
    the script turned the app's window for the rotation step, because
    iPadOS ignores an app's preferred orientations, and Trends swapped its
    pairs.
  - **Still by hand,** since a test can't reach them: the system camera and
    photo picker (Progress photos, above), the launcher icon, a first view
    online (`Image.network`), turning the iPad simulator itself (Device ›
    Rotate) on Trends, and VoiceOver and TalkBack.
- **Check the session screen's frame times (P2 acceptance).**
  `integration_test/session_perf_test.dart` logs three sets with the
  weight stepper, flings the list up and down three times and lets the
  rest timer tick, inside `watchPerformance` (the `FrameTiming` data
  DevTools' frame chart shows). Run it in profile mode with
  `flutter drive --profile --dart-define=DEMO_DATA=true
  --driver=test_driver/integration_test.dart
  --target=integration_test/session_perf_test.dart -d <device>`, here and
  in a copy of the `phase-1` tag (with the two files copied in).
  - **Done on the Pixel_7 emulator (API 37, 2026-10-06), three runs each,
    medians, in ms:**

    | | phase-1 | P2 |
    |---|---|---|
    | build, average / p90 / p99 | 0.81 / 1.68 / 4.16 | 1.02 / 2.42 / 4.87 |
    | raster, average / p90 / p99 | 9.58 / 16.70 / 19.16 | 10.21 / 17.09 / 21.20 |
    | frames over budget (raster) | 142–184 of ~805 | 113–205 of ~795 |
    | frames over budget (build) | 0–1 | 0–2 |

    Raster time, which decides the missed frames here, overlaps from run to
    run. Build time is up about 0.2 ms on average and 0.7 ms at the 90th
    percentile (likely the Material widgets now under the glass), far inside the
    16 ms frame. No regression a lifter would see.
  - **Still to do:** the same check in DevTools' Performance view on a
    physical Android phone in profile mode. The emulator rasterises
    through the host, so its raster numbers say little about a phone's GPU.

## Merge: p2-ui into main

- **Progress photos by device transfer, not by Drive.** On an Android 12+ emulator with a
  Google account, add three progress photos and star two exercises, then
  `adb shell bmgr backupnow com.csen1114.workout_tracker`, uninstall and reinstall: the
  stars should be back, and the photos should not (Drive backup leaves them out, as
  `data_extraction_rules.xml` says). Then try a device-to-device transfer (Pixel setup's
  "Copy apps & data", or `adb shell bmgr` with the D2D transport): the photos and their
  notes should arrive. On Android 11 or older neither carries the photos.
- **A backup file with progress photos.** Add 30 or so progress photos (the camera at
  1440 px), back up to a file, restore it on a second phone: every photo, date and note
  should be there, and the summary should list "Progress photos" and "Progress photo
  images". Time the restore and watch memory on a low-end Android phone: the restore
  reads the whole file into memory. Also check the size of `documents/backups/` after a
  few weekly copies: each copy carries the photos too.
- **Week start in the new shell.** In Settings › Preferences set "Week starts on" to
  Saturday: History's Week groups, the Calendar's first column and its "weeks in a row",
  Trends' weekly chart and a weekly goal on Home and Trends should all start on Saturday.
  With the phone in Cairo's time zone, check the week of 30 Oct 2026 (the clocks go back
  that Friday) groups as one week.
- **iOS Settings with the data rows.** On the iOS simulator, scroll Settings past Body
  profile to the Data section: each row should open its screen (export sheet, import,
  Back up and restore, Recently deleted, erase), and "Back up & sync" and "Pro" under the
  name should open theirs, each with the AppBar's back chevron.

## P3

- [ ] **Profile on a mid-range Android** (roadmap P3 performance). The budgets:
  `startWorkout` under 300 ms from the tap on Start to the workout's first frame, and a
  History edit (correct a set in a finished workout) under 100 ms to the sheet closing
  with the new value shown. Build with `flutter run --profile` (demo data:
  `--dart-define=DEMO_DATA=true`, or import a long history) on a phone of the Pixel 6a /
  Galaxy A54 class, open DevTools › Performance, record the tap, and read the frame
  timeline (the `startWorkout` reads, the session insert and the first frame of
  `ActiveSessionScreen`; for the edit, `updateSet` through the rebuilt row). Note the
  slowest of 3 runs. Only the 20k-set guard in `test/services/large_history_test.dart`
  runs today (about 12 ms of reads and under 1 ms per edit on the test machine), which
  says nothing about a phone's disk or GPU.
- [ ] **Try the set table with 3 gym users before the merge** (roadmap P3 risks). In a
  real session each: start a routine, log 3 sets with ✓ and 2 with the dock's Log,
  change a weight by ±2.5 and by typing, rate a set, swipe one away and bring it back,
  change a set to warm-up from the SET cell, minimise the workout (chevron) and open it
  again from Home, and finish. Watch for: a ✓ tapped on the wrong row, the dock's Undo
  being missed (it lasts 10 s), the effort row read as the next set's, and whether the
  PREVIOUS tap-to-copy is found. Write what each did in `decisions.md` and fix before
  merging.
  **Still not run when the P3 merge was staged.** This gate is the owner's: either run it
  before the orchestrator commits the merge, or record in `decisions.md` that the merge
  goes first and the trial runs on main afterwards (then reword this step). See
  decisions.md, "Merge: P3 into main", review round.
- [ ] **Check the 360 × 640 layout on a device with real insets** (hevy-reference §7.6).
  `test/screens/session_layout_test.dart` checks it with a 24 dp status bar and a 16 dp
  home indicator (5 rows in view idle, 4 while resting, the next exercise's name and Log
  above the home indicator). On a 360 × 640 dp Android (or an emulator with that size and
  gesture navigation) and on an iPhone SE (375 × 667, no home indicator) at 100% and
  200% text: start an 8-set exercise and count the rows above the dock, idle and resting;
  check that Log never moves from the first set to the last, and that nothing is cut off.

## P4 (rest engine, chunk p4a)

The engine, the alerts service and the permission flow are tested on fakes (fake time, a
fake notification plugin). Nothing has run on a phone yet. Roadmap §3.17's device checklist,
now that the whole UI is in (the panel, the cards and Settings › Rest timer, chunk p4d). Use
a 2-minute rest throughout: Settings › Rest timer › Default rest › Big lifts › 2:00, then a
fresh workout with a barbell lift.

- [ ] **Android 14 with exact alarms denied** (system Settings › Apps › Special app access ›
  Alarms & reminders › Workout Tracker off; new installs on 14 start that way):
  - Settings › Rest timer shows "Exact timing" with "Off: alerts can be minutes late." and
    [Allow]. Don't tap it yet.
  - Log a set and lock the phone: the lock-screen countdown shows at once, and the alert
    arrives (inexact, so possibly late) as a heads-up on the lock screen.
  - Finish the workout: if the alert came more than 5 s late, the summary shows "Rest
    alerts were late on this phone." once (`rest.lateAlertSeen` set), with Allow exact
    timing and the battery tips.
  - Settings › Rest timer › Exact timing › Allow opens Alarms & reminders; turn it on and
    come back: the row reads "On: alerts arrive on time." without leaving Settings (the
    `resumed` re-check). Repeat the locked rest: the alert is on time.
- [ ] **A Xiaomi (MIUI / HyperOS) and a Samsung A-series phone**, default battery settings,
  screen locked through the 2-minute rest: the alert arrives on time, or the late card
  explains it after the workout. Then apply the card's tip for that maker (Xiaomi: battery
  saver No restrictions and Autostart; Samsung: Never sleeping apps) and repeat: on time.
  Note which phones needed the tip in this file.
- [ ] **`adb shell am kill com.csen1114.workout_tracker` mid-rest**:
  - the alarm still fires at the end of the rest, with the app dead;
  - opening the app and the workout from Home's banner restores the rest (`rest.active`),
    in overtime if it ran out meanwhile;
  - kill mid-rest again, open the app but not the workout, and switch Settings › Rest timer
    › Rest timer off: the alarm does not go off, and the workout opens with no rest. Once
    more with "Alert when rest ends" off instead: no alarm, but the workout opens with the
    rest still counting (and its alert comes back if alerts are on again).
- [ ] **A minimised workout follows Settings.** Log a set, minimise the workout (chevron
  down), open Settings › Rest timer: turning "Alert when rest ends" off and locking the
  phone gives no alert; on again, the alert comes. "Lock-screen countdown" off: no
  countdown on the lock screen. "Rest timer" off: the rest ends, and reopening the workout
  shows no panel.
- [ ] **API 34**: check what the lock-screen chronometer shows past zero (it keeps
  counting until the overtime ends or it times out 5 minutes after the end). The
  roadmap's API 21–23 check (the chronometer counts up there) doesn't apply: `minSdk` is
  24 (see P1).
- [ ] **iOS**, on an iPhone:
  - the alert arrives with the phone locked (banner and sound), and with the app in front
    only the sound plays (no banner over the workout);
  - Settings › Rest timer has no "Exact timing" and no "Lock-screen countdown" rows;
  - after denying the prompt, the status line says "Blocked in the phone's settings…" and
    Open settings lands on the app's Notifications page (iOS 15.4+; older iOS lands on
    the app's page); allowing there and coming back turns the line into "Notifications
    are on for this app." at once.

## Merge: P3 into main

- **The workout in the light theme.** Settings › Appearance › Mode › Light, then start a
  routine with a warm-up and log through it: W (gold), D (dark blue) and F (red) should
  read on every row shade, the zebra should show, the current row's bar and ✓ should be
  the dark gold, and a PR's medal and toast gold, not the plate yellow. Check the rest
  countdown and the Duration sheet too. Widget tests read the colours, not the screen.
- **200% text across main's screens on a device.** P3's clamp is 2.0 (P2's was 1.3). At
  the system's largest text on a 360 dp Android and an iPhone SE, open the drawer,
  Settings to its end, Back up and restore, Recently deleted, Import, Progress photos,
  Back up & sync and Pro, a History workout's detail (Change date under the date), and an
  exercise's details in flight mode (the demo's "Try again" box): nothing should be cut
  off. `text_scale_test` checks layout overflow only, on Android and iOS widgets.
- **Minimise, then restore or erase.** With a workout minimised and a rest running,
  restore a backup (Replace) from Settings › Data: the rest alert should not go off, and
  Home should show the backup's state. Repeat with "Erase all data".

## Merge: integrated main into p4

- [ ] **The rest notifications' icon on Android.** All three (the end alert on the heads-up
  and the in-app channel, and the lock-screen countdown) now use main's white stopwatch
  (`@drawable/ic_stat_rest`) with the plate-red accent. On an Android 13+ phone, start a
  2-minute rest, lock the phone, and check the status bar and the shade: a stopwatch, not
  a white square, on the countdown and on the alert when it arrives. Repeat with the app
  in front (the in-app channel). Use a release build once (`flutter build apk`), so
  resource shrinking is in play (`res/raw/keep.xml` keeps the icon).
- [ ] **Erase or restore after a kill mid-rest.** Start a 2-minute rest, then
  `adb shell am kill com.csen1114.workout_tracker` and open the app again without opening
  the workout (its alarm is still set: the workout is open). Settings › Data › "Erase all
  data": the alarm should not go off. Repeat with Back up and restore › Replace, and once
  with Merge, where it should still go off. Widget tests cover this on a fake alert
  service only.

## P4 (the workout's rest UI, chunk p4b)

The rest panel, the rest sheet and the two cards are tested on fakes (the alert service,
the phone's screen flag). With the UI in, run the P4a checklist above too.

- [ ] **Keep screen awake.** On an Android phone and an iPhone with a 30-second
  screen timeout, start a workout and leave it for a minute: the screen stays on. Minimise
  it to the tabs: the screen sleeps on time again. Workout settings › "Keep screen awake"
  off: the screen sleeps in the workout too. (`wakelock_plus` 1.8.0; nothing to set up.)
- [ ] **The first workout's card.** On a fresh install (or after "Erase all data"), start
  a workout: it opens with no system dialog, and the card "Hear when rest is over…" sits
  at the top. Allow shows the OS prompt (Android 13+, iOS). On Android 14, where exact
  alarms are off for new installs, the card then offers "Exact timing", which opens
  Alarms & reminders. Log a set before answering: the card goes, and nothing asks
  mid-set.
- [ ] **The late-alert card.** With exact alarms off on Android 14, lock the phone through
  a 2-minute rest. If the alert comes late, the summary after the workout shows "Rest
  alerts were late on this phone." with Allow exact timing and the battery tips; it shows
  once.
- [ ] **The keyboard form.** Open an exercise's note while resting and type: the rest's
  one-line form (−15 · time · +15 · Skip) sits right above the keyboard, under the
  sheet's scrim, and the set dock comes back when the keyboard goes.
- [ ] **The panel (H7).** While resting, a 3 dp accent line runs along the glass's top
  edge and shortens as the rest runs down, over the 40 pt countdown; with Workout settings
  › "Compact rest bar" on, every rest is the one-line form above the dock instead. With
  Settings › Rest timer off, logging a set shows no panel at all; the header's hourglass
  starts a 1:30 rest.
- [ ] **TalkBack and VoiceOver on Keep.** After −15 or +15 (Intermediate), the time left
  and the next set are still read, and "Keep 1:45 for this workout" is its own button.

## P4 (the routine builder's card and rest, chunk p4c)

The builder's card and rest sheet are covered by widget tests; these need a phone.

- [ ] **Swipe, scroll and drag.** In a routine with five exercises, on an Android phone
  and an iPhone: a vertical scroll that starts on a set row scrolls the list; a swipe left
  on a row removes that set (Undo puts it back); the drag handle still reorders exercises;
  a long press on a row does nothing.
- [ ] **The rep-range dialog on iOS.** REPS header › Rep range: the number pad's "Set" bar
  above the keyboard sets the range from either field.
- [ ] **TalkBack and VoiceOver.** A warm-up row reads as one line ("Warm-up 1, 40% of the
  working weight: …"), a working row's cells read "Set 2 weight, 60 kilograms, change it
  for every set", and the rest row "Rest 2:00, 1 custom, change".

## P4 (Settings › Rest timer, chunk p4d)

The section is covered by widget tests on the fake alert service; the P4a checklist above
now runs through it. These need the phone's own settings screens:

- [ ] **The status line on Android 13+.** On a fresh install, before any workout: Settings ›
  Rest timer shows "Not asked yet…" with Allow. Allow shows the system prompt once; deny it:
  the line turns into "Blocked in the phone's settings…" with Open settings, which opens
  the app's notification page. Turn notifications on there and come back: "Notifications
  are on for this app." Start a workout: no permission card asks again.
- [ ] **Android 11 or older** (any API 24–30 phone or emulator): Settings › Rest timer has
  no "Exact timing" row (the app reads the API level through `MainActivity.kt`'s
  `workout_tracker/device` channel; those versions have no exact-alarm switch). On Android
  12+ the row is there.
- [ ] **iOS: the card's Not now asks nothing.** On a fresh install, start a workout and tap
  Not now on the card. Settings › Rest timer then reads "Not asked yet…" with Allow (not
  "Blocked"), and Allow shows the system prompt once; after it, iOS Settings › the app
  lists Notifications.
- [ ] **TalkBack and VoiceOver.** Each time reads as one button ("Big lifts, 2 minutes,
  change"); with Rest timer off, every row below it is read as dimmed / not enabled; the
  status line and its button read together ("Blocked in the phone's settings…, Open
  settings").
- [ ] **200% text on a 360 dp phone.** "Before next exercise" turns into three chips that
  wrap, and nothing in the section is cut off.

## P7 (rest, part 1): lock-screen actions, rest sound choice, release hygiene

The lock-screen buttons, the sound choice and the Gradle setup are tested on fakes and by
reading the native files (`test/platform/release_config_test.dart`). A release APK was built
with the debug key (no upload key exists yet). Everything below needs a Play Console
account, a real key or a phone.

### Before the first Play upload

- [ ] **Decide the app id, once.** `com.csen1114.workout_tracker` (Android
  `applicationId` in `android/app/build.gradle.kts`) and `com.csen1114.workoutTracker`
  (iOS) stay for now (IMPLEMENTATION.md override 6). After the first upload to Play the
  Android id can never change, so pick the final one before it. If it changes: the
  `applicationId` line only (the Kotlin `namespace` and `MainActivity.kt`'s package can
  stay), then in Firebase add an Android app with the new id, download its
  `google-services.json` over `android/app/google-services.json`, and run
  `flutterfire configure` again so `lib/firebase_options.dart` matches. The display name
  is in `lib/config/app_info.dart` and the platform name files, as before.
- [ ] **Make the upload key** (never commit it; `android/.gitignore` ignores
  `key.properties`, `*.jks` and `*.keystore`):
  ```sh
  keytool -genkey -v -keystore ~/keys/workout-tracker-upload.jks -keyalg RSA \
    -keysize 2048 -validity 10000 -alias upload
  cp android/key.properties.example android/key.properties   # then fill in the four values
  ```
  `storeFile` is the absolute path to the `.jks`. Keep the keystore and both passwords in a
  password manager and one offline copy: losing the upload key means asking Google for a
  reset, which takes days. Check: `flutter build appbundle` no longer prints "WARNING:
  android/key.properties is missing or incomplete".
- [ ] **Play App Signing.** Create the app in Play Console, then upload the first
  `build/app/outputs/bundle/release/app-release.aab` to a testing track; Play App Signing
  is on by default for new apps (Google keeps the app signing key, we keep the upload key).
  Then, in Play Console › Test and release › App integrity, copy the **app signing key's**
  SHA-1 and SHA-256 (and the upload key's, from `keytool -list -v -keystore …`) into
  Firebase › Project settings › the Android app › SHA certificate fingerprints. Without the
  app signing key's SHA-1, Google sign-in fails on every phone that installs from Play,
  while it still works on debug builds.
- [ ] **Target API.** `targetSdk = 36` is pinned in `android/app/build.gradle.kts`. Before
  each release, check Play Console's current minimum target API for new apps and updates;
  moving it means re-checking exact alarms, the notification permission and edge-to-edge.
- [ ] **Closed test: 12 testers for 14 days.** A new personal developer account must run a
  closed test with at least 12 testers opted in for 14 days in a row before it can apply
  for production. Make a Google Group (or an email list) for the testers, add it to the
  Closed testing track, share the opt-in link, and keep at least 12 opted in for the whole
  14 days (one dropping out can restart the count). Make the opt-in feedback form (a Google
  Form under the developer account) and put its link in the track's description; the app
  has no feedback entry of its own yet (deferred in decisions.md, P7 rest part 1 review
  fixes). Note the start date here.

### On an Android phone (release build: `flutter build apk --release`)

- [ ] **The three buttons, app alive.** Log a set in a routine workout, lock the phone: the
  countdown shows Complete set, +15 and Skip. +15 moves the countdown and the alarm 15 s
  on (the chronometer jumps); Skip takes both away and no alarm fires; Complete set logs
  the next set as the workout showed it, and the countdown turns into the next set's rest
  ("Next: … Set 3 …"). Unlock: the workout shows the set logged. With the workout
  minimised to the tabs, the same, and Home's banner counts the set.
- [ ] **Overtime.** Let a rest run out while locked: after the alert, the countdown (now
  past zero) shows Complete set and Done, no +15. If it still shows +15 (the phone froze
  or killed the app, so nothing re-posted it), +15 does nothing: the rest is over.
- [ ] **After `adb shell am kill com.csen1114.workout_tracker` mid-rest:**
  - +15 on the countdown: it and the alarm move 15 s on; tap +15 again: 15 s more. Open the
    app and the workout from Home: the rest ends where the countdown said (not 15 s later
    again).
  - Skip: the countdown goes and the alarm doesn't fire. Open the workout: no rest.
  - Complete set: the countdown becomes "Set saved · It's logged when you open …" and the
    alarm doesn't fire. Open the app, then the workout: the snackbar says "Logged 1 set
    from the lock screen.", the set's time is when it was tapped, and the next rest runs
    from then.
- [ ] **A stale button.** Log a set, lock, unlock and log the next set in the app, then
  quickly lock again before the countdown updates (or use `adb shell cmd notification`
  to look at the old one): an old countdown's Complete set must not log a third set.
- [ ] **The countdown names what Complete set logs.** Log Bench Press set 2; during the rest
  tap Add set (or a Squat row, or raise the weight), then lock: the countdown says the new
  set ("Next: … Set 4 …", the new weight), and Complete set logs exactly that one.
- [ ] **Quick +15s.** Right after a rest starts (the first tap starts the plugin's engine),
  lock and tap +15 twice quickly: the countdown and the alarm move 30 s, with the app
  alive and after `adb shell am kill`.
- [ ] **The last set.** On the last set's rest, lock and tap Complete set: the countdown
  becomes "All sets done · Open Workout Tracker to finish the workout." (no buttons) and no
  alarm fires; unlock and open the app: it goes.
- [ ] **A tap while the app starts.** Tap Complete set on the countdown and open the app at
  once (the tap lands while it launches): the set is logged once, either straight away or
  with "Logged 1 set from the lock screen." when the workout opens.
- [ ] **Release build survives R8.** With the release APK: a rest's alarm fires; reboot the
  phone mid-rest (a 5-minute rest), and the alarm still fires after the reboot (the
  plugin's `ScheduledNotificationBootReceiver` reads its Gson-stored notification back,
  which `proguard-rules.pro` keeps; if the rest ended during the reboot, the alarm goes off
  as soon as the phone is up); the same after installing an update mid-rest (`adb install
  -r`); the status bar icon is the stopwatch; each bundled sound plays (`res/raw/keep.xml`).
- [ ] **The sounds.** Settings › Rest timer › Sound: each of Bell, Round bell, Chime,
  Countdown and Plates plays once when tapped (a "Rest over" notification that goes after
  4 s), "Phone's default" plays the phone's notification sound, "No sound" plays nothing.
  Then for two of them, a locked 30-second rest: the heads-up alert plays the chosen sound;
  with the app in front only the sound plays. With notifications blocked for the app, the
  picker says "Nothing to hear…".
- [ ] **Vibrate.** On: the alert vibrates with the phone locked, and the app buzzes three
  times at zero in front. Off: neither, with the ringer on normal **and** on vibrate (check
  whether the phone's vibrate mode buzzes the alert anyway; note the phone here).
- [ ] **Channels after the upgrade from P4.** Install the P4 build, open it once, then
  install this one over it: system Settings › Apps › Workout Tracker › Notifications lists
  "Rest timer", "Rest timer (in the app)" and "Rest countdown" once each (P4's two were
  deleted; Android may say "2 categories deleted"). Changing the sound replaces the two rest
  timer channels again. **Limitation:** a P4 channel the lifter had turned off comes back
  on as a new channel; the app's own "Alert when rest ends" switch is the supported way.
- [ ] **Hearing aids / Bluetooth.** With headphones or a hearing aid connected, the
  rest-over sound comes through as a notification sound would (the app holds no audio
  session; H22), and music playing in another app is only ducked, not stopped.
- [ ] **dontkillmyapp.com.** Make the late-alert card show (P4's steps above), tap "Other
  phones: dontkillmyapp.com": the browser opens the site.
- [ ] **TalkBack.** Each row of the sound picker reads as one radio button with its name
  and description, and the chosen one as checked; double-tapping the chosen one plays it
  again; with notifications blocked, "Nothing to hear…" is read out when it appears; the
  countdown's three buttons are read on the lock screen.

### On an iPhone

- [ ] **Complete set on the rest-over alert.** Log a set, lock the phone, wait for the
  alert; long-press it: Complete set logs the next set without opening the app (the
  plugin's headless engine, `setPluginRegistrantCallback` in `AppDelegate.swift`). Again
  with the app swiped away from the app switcher first: the set is kept and logged when
  the workout is opened ("Logged 1 set from the lock screen."); if iOS doesn't run the
  action for a force-quit app at all, note it here. An alert from an earlier rest left in
  Notification Center doesn't log a set once a newer one was logged in the app.
- [ ] **The sounds.** Each bundled sound plays on the locked alert (`ios/Runner/Sounds/*.caf`
  are in the bundle); "No sound" shows a silent banner; Settings › Rest timer › Vibrate's
  subtitle says iOS follows its own Sounds & Haptics settings with the phone locked.
