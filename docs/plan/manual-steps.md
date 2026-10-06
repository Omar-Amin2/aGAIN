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
- **The cloud merge** (account and sync):
  - The SyncSchema registry covers v5: `import_batches`,
    `exercise_aliases`, `workout_sessions.import_source`, `.import_key`,
    `.import_batch`, `.notes`, `set_entries.superset_group`,
    `routine_exercises.superset_group` and `routines.folder`.
  - (test) Its sync bookkeeping tables get a `TableBackupPolicy` in
    `BackupTables` (excluded), and `workout_sessions.device_id` is listed
    as a device-local column.
  - `BackupService.addStep(..., beforeRestore: true)` pauses uploads (a
    failure stops the restore), and an after step marks the restored rows
    for upload. `DataEraser.addStep(..., beforeDatabase: true)` stops sync
    before an erase, so erasing the phone never deletes account data.
  - `PreferencePolicy` leaves `account.*` and `consent.*` out unless added
    on purpose. A preference key that describes the install rather than
    the lifter goes in `InstallMarker.deviceLocalKeys` too.
  - Welcome: keep the "Coming from Strong or Hevy?" button
    (`kImportPrompt`, `openWorkoutImport`) in the merged Welcome, and add
    "Restore from a backup" there with `openBackupScreen`.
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
