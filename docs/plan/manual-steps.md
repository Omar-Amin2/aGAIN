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
  the progress photo folder):
  - (test) Add a `StoredData` per box and folder to `AppStorage.entries`
    (`lib/services/app_storage.dart`). `app_storage_test.dart` fails while
    any `lib/` file opens a box or finds a path_provider folder without an
    entry.
  - (test) In `AppStorage.register`, add each one's `DataEraser.addStep`
    (close and delete the box; delete the photo folder) and its
    `BackupService.addSection` (`JsonBackupSection` per box,
    `DirectoryBackupSection` for the folder). The same test fails until
    the entry's step and section are registered.
  - (test) Add each backed-up box file and folder to both
    `android/app/src/main/res/xml/data_extraction_rules.xml` (cloud-backup
    and device-transfer) and `backup_rules.xml`, and set the entry's
    `autoBackupPath` (with `Hive.initFlutter()` the boxes are
    `app_flutter/<name>.hive`). Weigh Auto Backup's 25 MB quota for the
    photo folder.
  - Favourites hold exercise ids: register `LibraryStore.addMergeListener`
    to re-point them when a custom exercise is merged, and drop ids that a
    delete removes.
  - The Trends goal picker leaves hidden exercises out
    (`!e.isArchived`); keep that in P2's replacement, and in any new
    exercise picker (`LibraryStore.search` already does).
  - `showAddSharedRoutine(context)` is for the Routines tab's ⋯.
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
  - Welcome: keep the "Coming from Strong or Hevy?" button (`kImportPrompt`,
    `openWorkoutImport`) in the merged Welcome (kept). "Restore from a backup" there
    (`openBackupScreen`) is still open, for P5's onboarding.
- **P3** (session and logging rewrite):
  - The minimised workout must end or block before a restore
    (`BackupScreen`), since a restore replaces an unfinished workout.
  - A screen that keeps exercise ids in memory (the minimised workout, a
    new editor) provides `ExerciseHolderScope` or an
    `ActiveSessionController`, so the details sheet opened from it leaves
    out Merge and Delete.
  - The same exercise twice in a workout: the full CSV's `occurrence`
    column and the importer already keep the cards apart.
- **P8** (schema v6): register row backfills in
  `DatabaseBackupSection.upgrades` for v5 backups, and match existing
  `import_key`s to add the timed sets that v5 kept in notes.
