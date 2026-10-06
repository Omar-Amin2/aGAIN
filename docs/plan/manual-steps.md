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
