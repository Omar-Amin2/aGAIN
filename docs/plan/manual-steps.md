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
