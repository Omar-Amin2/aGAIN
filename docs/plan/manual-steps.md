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
- [ ] **Check the 360 × 640 layout on a device with real insets** (hevy-reference §7.6).
  `test/screens/session_layout_test.dart` checks it with a 24 dp status bar and a 16 dp
  home indicator (5 rows in view idle, 4 while resting, the next exercise's name and Log
  above the home indicator). On a 360 × 640 dp Android (or an emulator with that size and
  gesture navigation) and on an iPhone SE (375 × 667, no home indicator) at 100% and
  200% text: start an 8-set exercise and count the rows above the dock, idle and resting;
  check that Log never moves from the first set to the last, and that nothing is cut off.

## P4 (rest engine, chunk p4a)

The engine, the alerts service and the permission flow are tested on fakes (fake time, a
fake notification plugin). Nothing has run on a phone yet. The device checklist from
roadmap §3.17, once the rest bar (P4's UI chunk) is in:

- [ ] **Android 14 with exact alarms denied** (Settings › Apps › Special app access ›
  Alarms & reminders off): a 2-minute rest gives an inexact alert plus the lock-screen
  countdown, and after the workout the late-alert card appears if the alert came late
  (`rest.lateAlertSeen` set).
- [ ] **A Xiaomi and a Samsung A-series phone**, screen locked, with a 2-minute rest: the
  alert arrives on time (or the late card explains why not).
- [ ] **`adb shell am kill com.csen1114.workout_tracker` mid-rest**: the alarm still
  fires, and reopening the workout from Home restores the rest (`rest.active`).
- [ ] **API 34**: check what the lock-screen chronometer shows past zero (it keeps
  counting until the overtime ends or it times out 5 minutes after the end). The
  roadmap's API 21–23 check (the chronometer counts up there) doesn't apply: `minSdk` is
  24 (see P1).
- [ ] **iOS**: the alert arrives with the phone locked, and with the app in front only
  the sound plays (no banner over the workout).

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
