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

- [x] **Release signing keys for Google sign-in** (done 13 Oct for com.againgym.app: the upload key 9E:02:…:2C:D8 and the Play App Signing key 6A:50:3D:…:60:DE are on the "AGAIN Android" Firebase app) (P7, when the upload key and Play App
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
  consent screen and the store listing. No lawyer review (owner, 18 Oct): the
  consent text, including the purchase line and "Turn off backup and erase the cloud copy",
  ships as written (roadmap §5.3 item 8).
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

- [x] **Egypt lifetime** is the founders price EGP 2,999.99 (owner, 12 Oct; in `pricing.dart`
  13 Oct). After the 3-month founders window: about $69.99 and EGP 3,999.99. The other Tier C
  markets keep a lifetime of about $19.99, and Tier B about $29.99, until decided.
- [ ] **Pick the founders date before the first build that sells** (store-setup.md §5):
  `FOUNDERS_OPENS=<yyyy-mm-dd>` in `config/billing.json`. A release build sells only with it,
  and the Pro screen then shows "Founders price until …". Pick the day Pro really goes on sale on
  both stores (a day from 1 to 28). Three months later, raise the lifetime price by hand in both
  stores (Play and App Store), never back down.
- [x] **Ship at least two Pro features first** (roadmap §5.3 item 4): all of `ProFeature` is
  shipped (13 Oct), and the 14-day preview was replaced by the yearly store trial (17 Oct).
- [ ] **The stores and RevenueCat: follow `docs/plan/store-setup.md`** (17 Oct). It replaces
  the Play Console, App Store Connect, RevenueCat, API-key and billing-QA steps that were here,
  written as a runbook for a browser-driving Claude session with the owner present: agreements,
  products and ids, the yearly 7-day trial, prices from `pricing.dart`, grace periods, server
  notifications, the public SDK keys in `config/billing.json` (kept out of git, passed with
  `--dart-define-from-file`), the device QA list, and the Firebase deploys.
- [ ] **Google Play Console.** Products saved 17 Oct (Claude), all still **drafts**, nothing
  activated:
  - [x] subscription `pro` ("AGAIN Pro") with base plans `monthly` (auto-renewing, 1 month,
    backwards compatible), `yearly` (auto-renewing, 1 year) and `yearly-prepaid` (prepaid,
    1 year, Egypt and India only);
  - [x] one-time product `pro_lifetime` (purchase option `lifetime`, backwards compatible);
    "never consumed" is the app's side (RevenueCat non-consumable);
  - [x] prices: every country set from USD in bulk (Tier A $2.99 / $19.99 / $49.99, which Play
    turns into local, tax-inclusive prices), then Tier B (TR, BR, MX, ZA, MA, JO) at
    $1.49 / $11.99 / $29.99, Tier C (IN, PK, NG, BD) at $0.79 / $5.99 / $19.99, and Egypt by
    hand at EGP 39.99 / 299.99 / 2,999.99 (prepaid EGP 299.99, India INR 690). Play adds VAT
    on top of a bulk price, so Egypt was typed in the tax-inclusive editor;
  - [x] grace period on (7 days monthly, 14 yearly) with automatic account hold;
  - [ ] *Omar*: activate the base plans and `pro_lifetime` when sales open;
  - [ ] *Omar*: license testers (Setup › License testing; needs their emails);
  - [x] the 15% service-fee tier (money.md §1.5): enrolled (Omar, confirmed 17 Oct).
- [ ] **App Store Connect.** Products saved 17 Oct (Claude), all "Prepare for Submission",
  nothing submitted:
  - [x] subscription group "Pro" (display name "AGAIN Pro") with `again_pro_monthly` and
    `pro_yearly`. `pro_monthly` was refused: App Store product IDs are unique across the
    developer account and another app already has it, so `BillingConfig.appStoreMonthly` is
    now `again_pro_monthly`;
  - [x] non-consumable `pro_lifetime`;
  - [x] prices by hand: US base $2.99 / $19.99 / $49.99 with Apple's equalised prices for
    Tier A, and overrides for TR, BR, MX, ZA, MA, JO, IN, PK, NG and Egypt
    (EGP 39.99 / 299.99 / 2,999.99). Bangladesh has no App Store storefront;
  - [x] English display names and descriptions on all three and on the group;
  - [x] Billing Grace Period on: 3 days, all renewals, production and sandbox (Omar's go-ahead,
    17 Oct);
  - [ ] each product needs a review screenshot of the Pro screen, and Arabic names if wanted;
  - [ ] the first subscription and first in-app purchase must be submitted **with a new app
    version** (1.0.1), never 1.0.0;
  - [ ] *Omar*: sandbox testers;
  - [x] *Omar* (17 Oct): accepted the newer Paid Apps agreement;
  - [ ] the In-App Purchase capability on the Runner target in Xcode;
  - [x] *Omar*: the Small Business Program. It covers the whole developer account, so
    Masareefy's enrolment already includes AGAIN; Omar also resubmitted on 17 Oct, which
    does no harm.
- [ ] **RevenueCat project** "AGAIN" (`a1a48ed9`), set up 17 Oct (Claude):
  - [x] iOS app "AGAIN (App Store)" (`com.againgym.app`) with the account's existing in-app
    purchase key `W999DQ9DH3` and App Store Connect API key `TRZRHGCQA4` (the same keys
    Masareefy uses; Apple keys are team-wide), products imported from App Store Connect;
  - [x] Android app "AGAIN (Play Store)" (`com.againgym.app`) with products entered by hand
    (`pro:monthly`, `pro:yearly`, `pro:yearly-prepaid`, `pro_lifetime`);
  - [x] Play service account: reuses Masareefy's `revenuecat-service-account@masareefy-499000`
    (key file in `~/Documents/Recovery`), given the same 4 permissions on AGAIN in Play
    Console; RevenueCat shows "Valid credentials" (17 Oct);
  - [x] Google developer notifications connected in RevenueCat to the new topic
    `projects/masareefy-499000/topics/Play-Store-Notifications`;
  - [x] Play real-time developer notifications saved (subscriptions, voided purchases and all
    one-time products); Google Play has Pub/Sub Publisher on the topic, and RevenueCat
    received the test notification (Omar and Claude, 17 Oct);
  - [x] entitlement `pro`, attached to all seven products;
  - [x] offering `default` (the default) with `$rc_monthly`, `$rc_annual` and `$rc_lifetime`;
  - [x] offering `prepaid_markets` with the same three plus custom `yearly_prepaid`
    (`pro:yearly-prepaid`, Play only), shown in Egypt and India by a live targeting rule.
    Targeting works on the free plan;
  - [x] restore behaviour *Transfer to new App User ID* (the default);
  - [x] RevenueCat is in the privacy policy (`docs/legal/privacy.md`, `docs/site/privacy.html`);
  - [ ] Play Data safety and the App Store privacy label: add purchase history (RevenueCat)
    in the update that ships the store key. The free plan's $2.5K MTR limit counts across the
    whole account, Masareefy included.
- [ ] **Builds and keys** (store-setup.md §4.8 and §5). Only the RevenueCat *public SDK* keys
  (`goog_…`, `appl_…`), never the secret REST key, in `config/billing.json` (git-ignored; copy
  `config/billing.example.json`) with `FOUNDERS_OPENS`. A build that sells:
  `flutter build appbundle --release --dart-define-from-file=config/billing.json` and
  `flutter build ipa --release --dart-define-from-file=config/billing.json`. A release build that
  sells nothing (before the keys exist): `--dart-define=PRO_SALES=off` and neither. Anything else
  fails to compile (`BillingConfig.releaseSetupChecked`).
- [ ] **List RevenueCat** (a US processor) in the Play Data safety form. The privacy policy
  already says it receives the account id when signed in (a random id otherwise).
- [ ] **Check every release candidate's Pro screen:** a release build that sells must not say
  "Test store", "Pro isn't on sale yet" or "This build can't sell Pro: it was built without …".
  (A release build with neither the keys and `FOUNDERS_OPENS` nor `PRO_SALES=off` no longer
  compiles; the screen shows what a compile can't see.)
- [ ] **Billing QA before charging** (roadmap §5.3 item 5): store-setup.md §7.3's list, which
  replaces the one that was here (every plan and restore, Manage subscription, lifetime on a
  second phone and over a renewing subscription, grace and hold, prepaid, pending, refund,
  offline, plus the trial, its reminder, one backed-up phone and photo backup).
- [ ] **Terms and listing.**
  - Publish the free promise (`FreePromise` in `pro_features.dart`) on the store listing
    and in the terms, word for word.
  - The terms are drafted in `docs/legal/terms.md` (built to `docs/site/terms.html`, linked
    by the Pro screen as `LegalLinks.terms`): the free promise, renewing and cancelling, the
    preview, the lifetime clause (with an allowance for anything charged per use) and the
    shutdown clause. No lawyer review (owner, 18 Oct): they ship as
    written, deployed with hosting (publish checklist §8.4) before Pro goes to review.
- [ ] **Write down the lifetime fallback** (money.md §2.6): if RevenueCat is ever dropped,
  `in_app_purchase` restore can confirm `pro_lifetime` straight from the store, with no
  server.

## Sync (from P9 chunk cloud-d-sync-core)

- [ ] **Deploy the v7 rules before any build with schema v7 reaches a phone** (P9 chunk
  p9a). `firestore.rules` gains the `measurements` collection (body measurements, a
  body-data entity). The pull reads every synced collection, so on the old rules a v7
  build's first sync is refused (`permission-denied`, shown as "sign in again") until the
  rules are live. The emulator tests pass (25): run them once more, then
  `firebase deploy --only firestore:rules -P workout-tracker-csen1114`, and check in the
  console (Firestore → Rules) that the deployed text lists `'measurements'`. Nothing
  else changes on the server: no index, and the account eraser already deletes the
  collection (`FirestoreDataEraser.collections`).
- [ ] **A real v6 → v7 upgrade on a phone** (P9 chunk p9a), as for v5 → v6: install the
  `merged-p8a` build with `DEMO_DATA=true`, then this build over it. Check `user_version`
  7, `integrity_check` ok, `foreign_key_check` empty, an MD5 of every v6 column of every
  table unchanged, every table's `updated_at` filled (sessions by their dates, sets by
  `logged_at`, untouched library rows 0), `sync_state` one row with `applying_remote` 0,
  and `sync_outbox` and `sync_tombstones` empty. Then log a set: it gets an `updated_at`
  near now and no outbox row (guest). Also on API 24 (SQLite 3.9): the triggers use
  `IS NOT` and subqueries in `WHEN`, which the statement check allows but no old device
  has run yet.
- [ ] **Import a large history with the triggers on** (P9 chunk p9a): the 20,000-row
  import from P7 (data) again, timed against the P8 build. Every set now runs its insert
  trigger (stamp, and the outbox while signed in), so expect it slower; if it is more
  than about twice as slow, batch the importer's inserts in fewer transactions.

The engine is tested against an in-memory store and an in-memory Firestore that enforces
the rules; the write shapes are also tested against the real rules on the emulator. It has
not run against the live project.

- [ ] **Two phones on the real project**, now that the v7 store and `SyncController` are
  wired in (P9 chunk p9b; after the rules deploy above). Check each of these:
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
    documents left under the uid (see the server-side cleanup step above);
  - (p9b) start a workout on phone A and log a set: within a few seconds phone B's Home
    shows "In progress on another phone" with the set count and no Resume or Discard.
    "Continue here" on B opens it there; A's open workout screen closes with "This
    workout continued on another phone" at A's next sync (bring A to the front). Log a
    set on each, finish on B: the sets are numbered 1..n on both;
  - (p9b) airplane mode on, log a set, airplane mode off: it goes up within seconds
    (`connectivity_plus`), without opening the app's account screen; Settings › Back up
    & sync reads "N changes waiting, will back up when online" meanwhile;
  - (p9b) sign in on a fresh install to an account with a year of workouts: the "Setting
    up your backup" sheet shows the download count, the app stays responsive (scroll
    History meanwhile), and the sheet closes itself;
  - (p9b) sign out with "Remove workouts from this phone": History is empty, the other
    phone still has everything, signing in again brings it all back;
  - (p9b) leave one phone offline for a day with a change waiting: Home shows the
    cloud-off icon, and it goes once a sync gets through.
- [ ] **A release build with `connectivity_plus` on a device** (P9 chunk p9b): the debug
  APK and the iOS simulator build succeed, with no tracked file changed (the plugin brings
  Android's `ACCESS_NETWORK_STATE` through its own manifest and installs on iOS through
  Swift Package Manager). Check on a real phone that turning airplane mode off starts a
  sync (the two-phone list above).
- [ ] **Play Data safety and the privacy policy** (P9 chunk p9b): backup now uploads. The
  form's "data is collected" answers for fitness info (workouts, sets, routines) and,
  with the separate switch, body measurements must be "yes, optional, user can request
  deletion", encrypted in transit, with the EU (Firestore `eur3`) location in the policy.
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
    is no tab-level ⋯), and a routine card's ⋯ has Share. (P5a3 added a
    tab-level ⋯ with Starter plans and Add a shared routine; the link under
    the list stays.)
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
    - Done (P9 chunk p9a): the sync bookkeeping tables have an excluded
      `TableBackupPolicy` in `BackupTables`, and `workout_sessions.device_id` is a
      device-local column (backup_service_test).
    - Done (P9 chunk p9b): `main.dart` passes the engine as `AppStorage.register(...,
      sync: engine)`, and `stopSync`/`eraseLocalData` to `AccountController.firebase`.
    - Done (p9a): the eraser's database step and `DatabaseBackupSection`'s restore and
      merge run with tracking off (`SyncTracking.untracked`), and the erase leaves
      `sync_state`'s row (device id, clock) in place.
    - Done (p9b): the controller's schedule pauses while an erase or a restore runs
      (`SyncController.pausedWhile`, registered as the eraser's and the backup's guard).
    - Done (p9a): two imports of one file made on two phones before they synced keep the
      workout with the smaller id; `SqliteSyncStore` deletes the other with its sets and
      uploads the deletes (sqlite_sync_test).
    - Done (p9b): the erase confirmation says the phone downloads the account again
      unless the lifter signs out first (data_ownership_test).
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
  `import_key`s to add the timed sets that v5 kept in notes. *Done by P8 (data):
  `upgrades[6]` (`_toV6`), and the re-import of v5's notes paragraph, which waits behind
  `TimedSets` (off) with the tracking UI; checked at the merge of main into p8
  (decisions.md, "Merge: main into p8").*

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
  (`flutter build apk --release --dart-define=PRO_SALES=off`), where resource shrinking runs.
  Every release build needs that define until Pro sells: one with neither it nor the store
  keys and `FOUNDERS_OPENS` (`--dart-define-from-file=config/billing.json`,
  `docs/plan/store-setup.md` section 5) refuses to compile.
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
  in front (the in-app channel). Use a release build once
  (`flutter build apk --dart-define=PRO_SALES=off`), so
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

## P5a (chunk p5a1: level defaults, start weights and steps, Training settings)

**At the P4/P5 merge** (P4 rebuilds the builder and edits the session widgets in
parallel, so this chunk left them alone):
- [x] **New builder items follow the level.** *Done at the merge: P4's one new-item function, `newRoutineItem`, now calls `TrainingDefaults.newItem` with the lifter's level, `TrainingDefaults.lastTopSet` over `HistoryStore` and the unit; an empty weight is 0, the hint's value, in the KG cell.* In `routine_builder_screen.dart`'s add path,
  replace the fixed `sets: 3, reps: 10, weight: '0'` with
  `context.read<TrainingProfile>().newItemFor(exercise, lastTopSet:
  TrainingDefaults.lastTopSet(sessions: history.sessions, setsBySession:
  history.setsBySession, exerciseId: exercise.id), unit: unit)`. Map `weightKg == null` to
  an empty weight field with the hint `NewItemDefaults.weightHint` ('0'), and `repsMax`
  and `targetRpe` to H16's REPS range and the target RPE. Until this is done, the level
  switch sheet's "New routine exercises start at …" line is ahead of the builder.
- [x] **"Show" links.** *Builder part done at the merge: a Beginner's "Custom rest on this exercise · Show" now also offers "Change in Training settings" (`focus: Feature.restControls`); and, after the merge's review, a range shown read-only (no `builderAdvanced`) has an ⓘ on its REPS header whose sheet offers "Change in Training settings" (`focus: Feature.builderAdvanced`). The builder shows no target RPE at any level until P5b, so it has no link yet. P5b's "Always show …" item is still to come.* Hidden non-default values in the builder (§4.1.3) and P5b's
  "Always show …" menu item open `openTrainingSettings(context, focus: feature)`.
- [x] **`set_table.dart`: apply the `Feature.setTypePicker` gate.** *Done at the merge (the hunk below, unchanged; `_atMerge` and both skips removed; all four tests pass).* P5a's review took it
  out of the P5 branch (session widgets are P4's while P4 is built); the hunk is under
  "P5a review" below. Then delete `_atMerge` and its two `skip:`s in
  `test/screens/set_type_gating_test.dart`, which must pass.
- [x] **`workout_launcher.dart` and `active_session_controller.dart`.** *Done at the merge: `_freshDraft` kept beside P4's `_prepareRestCard`; the launcher's own prompt went, as P4 decided.* Keep the
  `freshDraft:` wiring next to P4's changes; the hunks are named under "P5a review" below.
  `test/screens/freeform_level_test.dart` covers it.

**On a device:**
- [ ] Settings › Training on an iPhone: the six switches are Cupertino switches, the days
  slider is a `CupertinoSlider`, and the level sheet scrolls at the largest text size.
  Widget tests check only that the layout doesn't overflow.
- [ ] Settings › Training › a switch in VoiceOver/TalkBack: each one reads its name, what
  it shows and "Beginner default: off".

**Next: P5b** (not built; the seams are in place):
- `ProgressionService`. It resolves the rule for an item whose `progression` is NULL
  (`LevelDefaults` documents the rule) and moves weight by `TrainingLimits.stepFor(…,
  prefs: training.steps)`.
- `SessionPlanner` wrapping `PrefillPolicy.seedFor`.
- The suggestion chip and auto-apply.
- Calibration.
- Swaps and "Switch exercise", from `lib/data/swap_groups.dart`.
- Form cues (`Feature.formCues`, from `lib/data/form_cues.dart`).
- The summary's "Next time" list, and the once-only "Want weight suggestions on your own
  routines?" question (it writes `TrainingProfile.setSuggestOwnRoutines`).
- `LevelAdvisor`:
  - it fills the readiness line (`_TrainingBodyState._readiness`, hidden until then) and
    the Settings row's badge;
  - it uses the level-up state already stored (`levelUpLastShownAt`,
    `levelUpSnoozedUntil`, `levelUpCount`, `recordLevelUpShown`, `snoozeLevelUp`) and
    `levelSetAt`.

## P5a (chunk p5a2: programs, the installer, bundled demos, onboarding)

**At the P4/P5 merge:**
- [x] **The permission card.** *Done at the merge: one flow, tested end to end (`levels_rest_ui_merge_test.dart`).* The plan page runs `RestPermissionFlow.run()` itself when
  "Buzz me when rest is over" is on, before the first workout opens, so P4's
  `RestPermissionCard` (and the launcher's own ask, until the card replaces it) sees the
  prompt was asked and stays away. Keep `_settleAlerts` in `plan_preview_page.dart`.
  `test/screens/onboarding_flow_test.dart`'s 7-tap test counts the OS prompt on the plan
  page and must still pass with the card in.
- [x] **Program days in the rebuilt builder (H16).** *Done at the merge: saved unchanged and with one edit, tested (`levels_rest_ui_merge_test.dart`).* Installed items carry
  `targetRepsMax`, `targetRpe` and an explicit `progression`. P4's builder must save them
  back unchanged when the lifter edits a program day (and keep `program_id` /
  `program_day`, which `RoutineRepository.save` already never touches on an update).
- [x] **`demos.prefetch` returns a `Future` now.** *Checked at the merge: still ignored, nothing to change.* The builder's call ignores it, which is
  fine; nothing to change unless P4's builder wants to show progress.

**Regenerating the bundled frames** (after editing `lib/data/starter_programs.dart`):
- [ ] `brew install webp` (for `cwebp`), then `python3 tool/demos/bundle_demos.py` from
  the repo root. It rewrites `assets/demos/` and `lib/data/bundled_demos.dart`;
  `test/data/starter_programs_test.dart` fails until it has run.

**On a device:**
- [ ] Fresh install in airplane mode: Start training › I'm new › 3 › Full gym › Start
  Full Body A. Every exercise's details sheet shows its two frames with no signal.
- [ ] The OS notification prompt appears once, on the plan page's Start (iPhone, Android
  13+), and not again when the workout opens.
- [ ] The units default on a phone in English (United States) set to Cairo: kg. On a US
  phone: lb.
- [ ] The haptic tick on each answer (an Android phone's vibration, an iPhone's Taptic
  Engine).
- [ ] TalkBack and VoiceOver read the answer cards as radio buttons ("I'm new, …,
  selected") and the chips as "3 days a week".
- [ ] Time to first set from Welcome: a median of 60 s or less on a mid-range Android
  (`--profile`), the levels doc §6.3 target.
- [ ] Kill the app on question 2: it reopens on question 1. Kill it just after Start
  (before the workout opens): going through again reuses the same program (no second
  "Full Body A").

**Still to come in P5a:** done in chunk p5a3 (below).

P5b (progression and the rest) is listed under p5a1 above, and again under p5a3 as next.

## P5a (chunk p5a3: Home by program, the Routines tab in sections, the beginner chip)

**At the P4/P5 merge:**
- [x] **The rebuilt builder (H16) keeps `routines.folder`.** *Checked at the merge: P4's builder saves through `RoutineStore.save`, which keeps all three; tested.* `RoutineRepository.save`
  updates only the name of an existing routine, so a folder (like `program_id` and
  `program_day`) survives an edit today. If P4's builder saves another way, it must keep
  all three. `test/state/routine_store_test.dart` ("a copy stays in the original's
  folder") and `test/screens/routines_sections_test.dart` cover the store side.
- [x] **New builder items and Home's estimate.** *Checked at the merge: P4 added no rest field; `WorkoutEstimate` lost `resolveRest`'s removed `routinePlan` argument.* Up next's "about N min"
  (`WorkoutEstimate`) reads each item's `RestPlan`, warm-ups and "→ Next" through
  `resolveRest`. Nothing to change unless P4 adds a rest field to `RoutineExercise`; then
  the estimate picks it up from `item.rest`.
- [x] **The session's rest settings.** *Checked at the merge: P4's Settings section writes the same `TrainingProfile` keys, so nothing moved.* `WorkoutEstimate` builds its `RestSettings` from
  `TrainingProfile` (warm-up rest, "before next", `restFor`), as `workout_launcher.dart`'s
  `_restSettings` does. If P4 moves where those live (its Settings "Rest timer" section),
  change `_UpNextCard` in `home_screen.dart` the same way.

**On a device:**
- [ ] Routines tab with a program, a folder and own routines: long-press-drag a card
  within "My routines" and within the program (the program's order is the rotation; Home's
  Up next should follow); a drag never lands in another section.
- [ ] TalkBack and VoiceOver on a section header: "Starter Full Body, 2 routines, Your
  plan · Up next follows it, expanded", double tap collapses it; on a card, the Move up /
  Move down actions stay within the section.
- [ ] Android Auto Backup: collapse a section, run `adb shell bmgr backupnow
  com.csen1114.workout_tracker`, reinstall, restore: it is still collapsed
  (`app_flutter/routine_sections.hive`).
- [ ] A Beginner's exercise picker from the builder starts on "Beginner-friendly" and
  "Show all 876" shows everything.

**Not built (out of this chunk's scope):**
- Creating, renaming and deleting folders, and dragging a routine between sections
  (Hevy's folder ⋯). The tab shows the folders `routines.folder` holds; nothing writes
  it yet but Duplicate (which keeps it) and a restored backup.
- The Training settings "Plan" row of the levels doc §9.8 ("Starter Full Body · Change ·
  End"); the Routines tab's section ⋯ and "Starter plans" do both.

**Next: P5b** (not built; the seams are in place): `ProgressionService`, `SessionPlanner`
wrapping `PrefillPolicy.seedFor`, the suggestion chip and auto-apply, calibration, swaps
and "Switch exercise" (the sheet over `SwapGroups.swapsFor`, whose table now exists), form
cues on the card (`FormCues.cueFor` / `tipsFor`, written too), the summary's "Next time"
list and the once-only "Want weight suggestions on your own routines?" question, and
`LevelAdvisor` (the readiness line and the level-up card). Details under p5a1 above.

## P5a (review fixes)

**At the P4/P5 merge:**
- [x] **The SET cell gate in `lib/widgets/session/set_table.dart`.** *Done at the merge.* Apply this hunk (against
  `merged-p4a`; P4's branch hasn't touched the file so far), keeping whatever P4 changed
  around it, then remove `_atMerge` from `test/screens/set_type_gating_test.dart`:

  ```diff
  @@ -3,12 +3,14 @@ import 'package:flutter/semantics.dart';
   
   import '../../models/exercise.dart';
   import '../../models/experience_level.dart';
  +import '../../models/feature.dart';
   import '../../models/set_entry.dart';
   import '../../models/set_type.dart';
   import '../../state/active_session_controller.dart';
   import '../../theme/app_palette.dart';
   import '../../theme/app_theme.dart';
   import '../../utils/units.dart';
  +import '../feature_gate.dart';
   import 'pr_chip.dart';
   import 'set_labels.dart';
   
  @@ -74,7 +76,8 @@ class SetRowData {
   ///   nothing (it is not a toggle).
   /// - A value cell of a pending row makes it current ([onSelect]); on the
   ///   current row or a logged row it opens the number entry ([onEdit]).
  -/// - The SET cell opens the set-type sheet for its set ([onSetType]).
  +/// - The SET cell opens the set-type sheet for its set ([onSetType]), while
  +///   [Feature.setTypePicker] is on.
   /// - PREVIOUS copies last time's set into the row ([onCopyPrevious]); a long
   ///   press shows the best ever for those reps ([bestFor]).
   /// - Swiping a set left removes it ([onRemove]); the parent offers Undo.
  @@ -357,6 +360,24 @@ class _RowLine extends StatelessWidget {
           : row.type == SetType.normal
               ? '$setName, normal'
               : setName;
  +    final content = ConstrainedBox(
  +      constraints: const BoxConstraints(minHeight: SetTable.rowHeight),
  +      child: Center(
  +        child: FittedBox(
  +          fit: BoxFit.scaleDown,
  +          child: Row(
  +            mainAxisSize: MainAxisSize.min,
  +            crossAxisAlignment: CrossAxisAlignment.end,
  +            children: [mark, if (sideTag != null) ...[const SizedBox(width: 2), sideTag]],
  +          ),
  +        ),
  +      ),
  +    );
  +    // Without the set type picker (a Beginner's default, roadmap §4.3) the
  +    // cell only shows the set; warm-up rows a routine plans still show W.
  +    if (!context.feature(Feature.setTypePicker)) {
  +      return Semantics(container: true, label: kind, excludeSemantics: true, child: content);
  +    }
       return Semantics(
         container: true,
         button: true,
  @@ -365,19 +386,7 @@ class _RowLine extends StatelessWidget {
         excludeSemantics: true,
         child: InkWell(
           onTap: () => table.onSetType(row.key.setNumber),
  -        child: ConstrainedBox(
  -          constraints: const BoxConstraints(minHeight: SetTable.rowHeight),
  -          child: Center(
  -            child: FittedBox(
  -              fit: BoxFit.scaleDown,
  -              child: Row(
  -                mainAxisSize: MainAxisSize.min,
  -                crossAxisAlignment: CrossAxisAlignment.end,
  -                children: [mark, if (sideTag != null) ...[const SizedBox(width: 2), sideTag]],
  -              ),
  -            ),
  -          ),
  -        ),
  +        child: content,
         ),
       );
     }
  ```
- [x] **`lib/screens/workout_launcher.dart`** *Done at the merge.* (P5a's hunks, all additive): the imports of
  `models/exercise.dart`, `services/prefill_policy.dart`, `state/training_defaults.dart` and
  `utils/units.dart`; `freshDraft: _freshDraft(training),` in `_start`'s and `_resume`'s
  `ActiveSessionController` calls; the `_freshDraft` function after `_restSettings`.
- [x] **`lib/state/active_session_controller.dart`** *Done at the merge (merged without a conflict).* (P5a's hunks): the
  `config/training_limits.dart` import; the `_freshDraft` field after `_restFor`; the
  `freshDraft` parameter of `start`, `resume` and `_configure` and its pass-through; the
  `fallback: _freshDraft?.call(ex, unit)` argument of `seedFor`; and `emptyBarKg` reading
  `TrainingLimits.barWeight(unit)`.
- [x] **The Experienced tap budget.** *Done at the merge: 3 taps, no prompt, the card on screen, its Allow the one prompt.* P4's `RestPermissionCard` asks inside the first
  workout and the launcher no longer asks before it opens. In
  `test/screens/onboarding_flow_test.dart` ("Experienced reaches the plan page in 2 taps"),
  drop the counted OS prompt: expect `app.alerts.permissionRequests` 0 and `tap.count` 3
  when the empty workout opens (roadmap §4.5), and the card on screen. The Beginner's
  7-tap test keeps counting the prompt on the plan page.
- [x] **The effort scale moved** *Checked at the merge: P4's callers unchanged, every test passes.* to `training.effortScale` (`TrainingProfile`;
  `SettingsController.effortScale` / `setEffortScale` / `effortScalePicked` /
  `clearEffortScale` still work and now delegate). P4's
  `workout_settings_sheet.dart` and `effort_row.dart` need no change. P4's tests that seed
  `settings.effortScale` still pass (it is read as the pick until a launch moves it); a test
  that reads the stored key back must read `training.effortScale`.
- [x] **`backup_service_test.dart`'s `_portable` fixture** *Done at the merge: it holds `training.effortScale` and, for an older build's pick, `settings.effortScale`.* still lists the legacy
  `settings.effortScale` (left alone so P4's edit on the next line merges cleanly). It
  passes either way; after the merge it can become `'training.effortScale': 'rir'`.

**On a device:**
- [ ] VoiceOver on Settings › Training › Days a week (an iPhone): "Days a week, 3 days a
  week, adjustable"; swipe up reads "4 days a week", never a percentage. TalkBack the same.
- [ ] Onboard as a Beginner with 3 days, then move the days slider to 5: Home's week bar
  reads "0 of 5 workouts".
- [ ] Merge-restore a backup taken while another starter plan ran: the Routines tab shows
  one "Your plan" and the other plan as ended.
- [ ] A folder with a long Arabic name (a restored backup or a synced routine): collapse
  it, force-quit, reopen: still collapsed, and the other sections' choices too.
- [ ] Demo data (`--dart-define=DEMO_DATA=true`): the Routines tab shows "Upper body · 2"
  (Push Day, Pull Day) and "My routines · 1" (Leg Day); Home's Up next is still Push Day.
  `integration_test/demo_script_test.dart`'s Routines step checks both headers (not run
  here).

## P5a (verification on the iPhone 17 Pro Max simulator)

**At the P4/P5 merge:**
- [x] **The workout card's target line shows a program's range.** *Done at the merge: `targetRepsLabel`, tested on a program day ("3 × 8–12 · 40 kg").* `exercise_card.dart`'s
  line reads `${t.targetSets} × ${t.targetReps} · …`, so Full Body A's leg press shows
  "3 × 8 · 40 kg" where the plan page and the builder say "3 × 8–12". Show
  `targetRepsMax` when it is set ("3 × 8–12 · 40 kg"). Session widgets are P4's while P4
  is built, so P5a left it (seen in `docs/devices/p5/06_first_workout_*.png`).
- [x] **`restControls` in the workout.** *Done at the merge: a Beginner's rest row is text and their builder has the routine's rest only, on P5a's presets; tested through onboarding.* On this branch a Beginner still sees the card's
  "Rest 1:30" chip (`06_first_workout_*.png`); P4's rebuilt rest row and panel read
  `Feature.restControls` (the flag core's note in `decisions.md`). Check it with a Beginner
  after the merge.

**Re-run on a simulator** (it erases the app's data on the way):
- [ ] `xcrun simctl uninstall <device> com.csen1114.workoutTracker`, then
  `flutter test integration_test/onboarding_flow_test.dart -d <device>`. Lines
  `SHOT:<name>_<dark|light>` mark each screen to capture with
  `xcrun simctl io <device> screenshot docs/devices/p5/<name>.png`.
- [ ] The real OS notification prompt isn't driven by that test (it is answered before
  launch). Check it by hand, as under p5a2 "On a device".

**Next: P5b** (not built; see p5a1 and p5a3 above): `ProgressionService`,
`SessionPlanner`, the suggestion chip and auto-apply, calibration, swaps and "Switch
exercise", form cues, the summary's "Next time" list, and `LevelAdvisor`.

## Merge: main (P4) into p5

Every "At the P4/P5 merge" item above is done or checked (marked, with what was done). The
merged behaviour is covered by widget tests on fakes
(`test/screens/levels_rest_ui_merge_test.dart` and the adapted P4/P5a tests); these need a
phone:

- [ ] **Onboarding, then the card, on Android 14** (exact alarms off for a new install):
  Start training › I'm new › 3 › Full gym › Start Full Body A. The OS prompt shows once, on
  the plan page; the workout then opens with only "Exact timing (recommended)…" at the top
  (no "Hear when rest is over…"), and Allow opens Alarms & reminders. On an iPhone, the
  workout opens with no card at all.
- [ ] **A Beginner's first workout** (the same path, an iPhone and a 360 dp Android): each
  card's "Rest 1:30" is plain grey text that does nothing on a tap; tapping a set number
  opens nothing (warm-up rows still read W); on a wide phone the Leg Press header reads
  "3 × 8–12 · 40 kg" (on a 360 dp phone the target gives way to the rest row, as P4 placed
  it). TalkBack and VoiceOver read the rest row as text, not a button.
- [ ] **New builder items by level.** As a Beginner, a new routine's Back Squat starts at
  3 × 10 · 20 kg (45 lb in pounds); as an Intermediate, 3 × 6–10 with the weight at 0; as an
  Advanced lifter with history, the last top set's weight. Edit a starter program's day and
  save: Home's Up next and the Routines tab's program section are unchanged. With Settings ›
  Training › Advanced targets off, an Intermediate's Back Squat starts at 3 × 6 (a fixed
  count, no range), and typing 10 reps makes it 3 × 10.
- [ ] **A Beginner's program day in the builder** (Routines › Full Body A › Edit, an iPhone
  and a 360 dp Android): "Rest between sets" reads "After each set. 1 exercise keeps its own
  rest."; + and − move the other exercises and leave Cable Crunch's 1:00 (its "Custom rest on
  this exercise · Show" stays), also after stepping through 1:00. The REPS header has an ⓘ:
  its sheet explains 8–12 and "Change in Training settings" opens Training settings on
  Advanced targets. VoiceOver / TalkBack read the header "About the rep range for Leg Press"
  and the stepper "Longer rest for this routine".
- [ ] **The level switch sheet in dark mode on an iPhone** (Settings › Training › tap
  another level): the unticked "Also start <program>" box has a visible edge on the glass;
  ticked, it fills blue. The effort line reads "Rate sets as Easy / Good / Hard instead of
  RPE." going to Beginner.
- [ ] **One rest setting.** As an Advanced lifter, Settings › Rest timer shows Big lifts
  3:00 and Other exercises 2:00; set Big lifts to 2:00, then Settings › Training › Beginner:
  the sheet reads "Rest for new exercises: 2:00 after big lifts, 1:30 after the rest."

**Checked at the merge's verification, on the iPhone 17 Pro Max simulator** (`decisions.md`,
"Merge: main (P4) into p5, verification"; screenshots in `docs/devices/merge-p5/`). The boxes
above stay open for the parts a simulator can't do:
- The iPhone half of "A Beginner's first workout": "Rest 1:30" is plain text and does nothing
  on a tap, a SET cell opens nothing, and Leg Press reads "3 × 8–12 · 40 kg". Still to do: the
  360 dp Android phone, and VoiceOver / TalkBack.
- The Intermediate line of "New builder items by level": Back Squat 3 × 6–10 at 0, Rest 2:00.
- The switch sheet in dark mode: the unticked "Also start …" box has a visible edge, and the
  effort line reads "Rate sets as Easy / Good / Hard instead of RPE." going to Beginner (and
  "Rate sets in RPE instead of Easy / Good / Hard." going to Intermediate).
- Not covered: the real OS prompt and the card (the tests answer it before launch), Android
  14's exact-alarm step, and "One rest setting" as an Advanced lifter.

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
  reset, which takes days. Check: `flutter build appbundle --dart-define=PRO_SALES=off` no
  longer prints "WARNING: android/key.properties is missing or incomplete".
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

### On an Android phone (release build: `flutter build apk --release --dart-define=PRO_SALES=off`)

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

## Merge: main into p8

P8 (data: schema v6, exercise metadata, body measurements) with main at `merged-p5a` (P4's
rest UI and builder card, P5a's levels, onboarding and starter programs). P8 had no manual
steps of its own; its one item for this merge (the builder round trip) is done
(`decisions.md`, "Merge: main into p8"). Covered by tests on fakes and in-memory databases;
these need a phone:

- [ ] **Upgrade a phone on main's build to this one** (Android and iPhone): on the
  `merged-p5a` build, onboard as a Beginner into Starter Full Body, log Full Body A, set a
  per-set rest and "→ Next" on one exercise in the builder, file a routine in a folder (a
  restored backup from the demo has one), and enter a body weight in Settings. Install this
  build over it: the program section, Up next ("workout 2 of 2"), the per-set rest strip,
  the folder and History are as they were; the body weight is the first weigh-in; nothing
  is logged as left out (`DatabaseHelper.upgradeReport`, debug console).
- [x] **The integration tests on a v6 database:** *Done at the merge's verification (iPhone Air simulator).* `integration_test/onboarding_flow_test.dart`
  on a fresh install, then `demo_script_test.dart` and `rest_flow_test.dart` with
  `DEMO_DATA=true` (the demo now also has four weigh-ins; nothing on screen shows them yet).
- [x] **A Beginner's new cardio or hold item** *Done at the merge's verification (iPhone Air simulator).* (Routines › New routine › Add exercises):
  Running, Treadmill and Plank start at 3 × 10 · 0, not the machine's 10 kg; Leg Press
  still starts at 3 × 10 · 10 kg. A freeform workout's first Treadmill set reads 10 × 0.
- [ ] **B3 No-Equipment Starter's Superman** (onboarding with no equipment): the plan card
  shows it as 2 × 8–15 with "Bodyweight", and the workout logs it as reps.

**Checked at the merge's verification, on the iPhone Air simulator** (`decisions.md`, "Merge:
main into p8, verification"; screenshots in `docs/devices/merge-p8/`). Two boxes above are
done; the others stay open for what a simulator can't do or what wasn't walked:
- The upgrade, on an iPhone simulator only: main's `af77e9a` build with the demo data and a
  profile body weight (80.5 kg, written to v5's `user_profile` while the app was closed),
  then this build installed over it. It opened on Home with every v5 row unchanged, the
  weight as the one weigh-in and nothing left out; History, Push Day's per-set rest and
  "→ Next", the Upper body folder and Trends were as before. Still to do: Android, and a
  Starter Full Body install on the old build (the demo has no program).
- The integration tests: `onboarding_flow_test` on a fresh install, then
  `demo_script_test` and `rest_flow_test` (`DEMO_DATA=true`) all pass.
- The cardio and hold item, all of it: a Beginner's new Running, Treadmill and Plank are
  3 × 10 · 0 and Leg Press 3 × 10 · 10 kg; a freeform Treadmill set is 10 × 0.
- Not walked: the Superman (B3).

For later chunks (from this merge):
- **The tracking UI chunk (turns `TimedSets` on):** `newRoutineItem`
  (`state/routine_item_draft.dart`) is the one place new builder items get their targets:
  give a hold or a run a time target there (reps 0, `targetDurationSeconds`), and P4's
  builder card a time or distance column for such items (today a hold's REPS cell reads "0"
  and its time is kept but not shown). The workout card's target line
  (`RoutineExercise.targetRepsLabel`, "3 × 0" for a hold), P5a's Best sets (bodyweight-only
  exercises by reps) and `TrainingLimits.movesByWeight` (no weight step for holds and
  cardio) are the other P4/P5a spots that read reps.
- **P5b's Switch exercise:** the abs group's Plank is the one swap option tracked by time
  (`starter_programs_test` pins it); a swap from a reps item to it needs a time target.
  *Done at the merge of main into p5b: while `TimedSets` is off the swap sheet leaves holds
  and cardio out of the like-for-like list (`ActiveSessionController.fitsSwapList`); once it is
  on, a reps item switched to a hold is planned at 0 reps and 30 s, and an item planned by time
  switched to a reps exercise gets reps (`switchedTarget`). The finish's replace writes v6 rows
  (`decisions.md`, "Merge: main into p5b").*
- **P5b's `ProgressionService` and calibration on assisted work:** `TrainingLimits.stepFor`
  gives assisted tracking the equipment's step (5 kg on a Machine) and `startWeightFor` its
  start weight (10 kg), but that weight is the assistance, and less of it is progress (its
  record is `leastAssistance`, logging.md §8.1). Every "+step" in roadmap §4.7–4.8 (linear,
  double, RPE, Easy in calibration) takes the step off instead, down to 0; every deload or
  "−1 step" adds it; the deload floor at the equipment start weight doesn't apply. Only a
  custom assisted exercise on a machine or cable meets this today: the library's one
  assisted row, Band Assisted Pull-Up, is filed under Band, so it has no step and starts at
  0. *Done at the merge of main into p5b: `ProgressionService` and calibration take help off
  for assisted work (linear, double, RPE, Easy), add it for a deload, a "−1 step", a break and
  a Hard set short of its reps, with no start-weight floor; its heaviest sets are those with
  the least help (`progression_tracking_test`).*

## Merge: main into p7

P7 (rest, part 1: the lock screen's Complete set / +15 / Skip, the rest-over sound and
Vibrate, release hygiene) with main at `merged-p8a` (P5a's levels, onboarding and starter
programs, P8's schema v6 data). Neither side marked an item for this merge; what was
integrated is in `decisions.md`, "Merge: main into p7", covered by widget tests on fakes
(`test/screens/lock_screen_levels_merge_test.dart`). These need a phone:

- [ ] **Onboarding, then the lock screen, on Android 13+** (a fresh install, release build):
  Start training › I'm new › 3 › Full gym › Start Full Body A. The OS prompt shows once, on
  the plan page. System Settings › Apps › Workout Tracker › Notifications then lists "Rest
  timer", "Rest timer (in the app)" and "Rest countdown" once each (the default sound's pair,
  made before the prompt). Log Leg Press set 1 and lock the phone: the countdown says "Next:
  Leg Press · Set 2 · 8 × 40 kg" with Complete set, +15 and Skip; Complete set logs set 2 at
  8 × 40 kg and the countdown moves to set 3.
- [ ] **On an iPhone, the same path:** one prompt on the plan page; the first rest-over alert
  (locked) offers Complete set, and it logs the program's next set.
- [ ] **A hold planned by its time** (a routine with a Plank item planned at 45 s and 0 reps:
  restore a backup made by a build with timed targets, or edit a debug build's database for
  the check; this build makes none while `TimedSets` is off): log the set before it and lock
  the phone. The countdown names "Plank · Set 1 · 0 × 0 kg" with +15
  and Skip only (no Complete set); on an iPhone the rest-over alert has no Complete set.
  Unlock, tap the Push-up row (or type a rep on the Plank), lock again: Complete set is back.
- [ ] **A bodyweight move from the lock screen:** in a routine with Pushups (bundled library,
  tracked as bodyweight), Complete set logs the planned reps at 0 kg added weight, and
  History shows "12 × 0 kg" (or the bodyweight wording once the tracking UI lands).
- [ ] **A level switched mid-rest.** Start a freeform workout as an Intermediate, add Back
  Squat and Bench Press, log a squat set, tap Bench's set 1 row, minimise, Settings ›
  Training › Beginner › Switch, lock the phone: the countdown reads "Barbell Bench Press ·
  Set 1 · 10 × 20 kg", and Complete set logs exactly that.
- [ ] **Buzz me off in onboarding:** Settings › Rest timer shows Sound greyed out (alerts off)
  and Vibrate on; turning "Alert when rest ends" on shows the OS prompt once, and no workout
  asks again.
- [ ] **A restored phone** (Android Auto Backup from a phone onboarded as a Beginner with
  Bell picked): the new phone opens on the tabs (no second onboarding), Settings › Rest
  timer › Sound reads Bell, the lock screen replays nothing from the other phone, and the
  first workout's card (or Settings' Allow) still shows this phone's prompt once.
- [ ] **200% text on a 360 dp Android and an iPhone SE, as a Beginner:** Settings' Training
  row, Rest timer's one Default rest, Sound and Vibrate, and the sound picker: nothing cut
  off.
- [ ] **A freeform workout past its planned sets** (from the merge's review; Android, release
  build): start an empty workout, add Back Squat, log sets 1–3 and lock the phone. The
  countdown says "Next: Back Squat · Set 4 · …" with Complete set, which logs set 4; the
  countdown moves to set 5. Then add Bench Press, log its three sets, `adb shell am kill` mid
  rest and tap Complete set ("Set saved"). Opening the workout logs Bench Press set 4, not a
  squat set.
- [ ] **A rest before the first set, then a kill** (from the merge's review): start a routine
  workout, tap the header's ⏱ before logging anything, `adb shell am kill`, lock and tap
  Complete set ("Set saved"). Open the app: Home's banner says "Your set from the lock screen
  is logged when you resume."; Resume says "Logged 1 set from the lock screen." with set 1
  there. On an iPhone, the same with the app swiped away and the rest-over alert's Complete
  set.

**Checked at the merge's verification, on the iPhone 17 Pro simulator** (`decisions.md`,
"Merge: main into p7, verification"; screenshots in `docs/devices/merge-p7/`). Every box above
stays open, since each needs a real lock screen, the OS prompt or a kill. What a simulator
could show: onboarding as a Beginner into Full Body A, then a Complete set handed to the app's
port as the plugin's isolate hands it, which logged Leg Press set 2 at 8 × 40 kg; and a
Beginner's Settings › Rest timer with one Default rest, Sound and Vibrate.

## P7 (rest, part 2): routine folders, entry points, file associations

Covered by widget tests on fakes and a mocked `workout_tracker/open_file` channel, and by
reading the native files (`test/platform/file_associations_test.dart`). Checked once on the
Pixel 7 emulator (API 37) and the iPhone 17 Pro simulator (`decisions.md`, "P7 (rest, part 2),
chunk p7c"). These need real apps and phones:

- [ ] **The feedback form.** Make the closed test's form (manual step above, "Closed test: 12
  testers for 14 days") and build the closed-track release with its link:
  `flutter build appbundle --dart-define=FEEDBACK_URL=https://forms.gle/… --dart-define=PRO_SALES=off`
  (an `https` page or a `mailto:` address). The drawer's "Send feedback" shows only in a build
  given one; check it opens the form in the browser. Keep the same flags for every
  closed-track upload (`PRO_SALES=off` until Pro sells; then the config file of
  `docs/plan/store-setup.md` section 5 instead).
- [ ] **Android, a routine from each app** (release build): share a routine "As a file" from
  phone A into WhatsApp, Telegram, Gmail and Drive. On phone B, tap the received file in each
  app with Workout Tracker closed, then again with it open in the background, then with a
  workout running. Each time: the app (or the "Open with" list, which should name it) opens
  "Add a shared routine" on the routine; with a workout running it opens over the workout, and
  Back returns to it. Then check Recents: one Workout Tracker task, not a second one inside
  the chat app's, and reopening it from Recents doesn't open the routine again.
- [ ] **Android, a backup from Files and Drive:** tap a `.wtbackup` in Files (Downloads) and in
  Drive. The backup screen opens on it, checked ("Restore this backup?"); with a workout open it
  says "The backup opens once you finish or minimise this workout." and opens after Minimise.
  A backup renamed by the app it came through (WhatsApp's "DOC-…") still opens as a backup.
  A 200 MB backup (many photos) copies without the app freezing.
- [ ] **Android, other files:** a `.json` or `.zip` that isn't ours lists the app under
  "Open with"; choosing it says it opens only routines and backups, and changes nothing.
- [ ] **iPhone:** AirDrop a `.wtroutine` and a `.wtbackup` from a Mac, and open each from
  Files, Mail and Messages (Share › Workout Tracker, or a tap where the app owns the type):
  the same sheets as on Android. Files shows both with the app's icon and the type names
  "Workout Tracker routine" / "Workout Tracker backup", and Quick Look shows a routine's JSON.
  After opening, the app's `Documents/Inbox` is empty (Xcode › Devices › Download Container).
- [ ] **Google sign-in still works on an iPhone** with deep linking now off
  (`FlutterDeepLinkingEnabled`): sign in with Google from the account screen, on a device.
- [ ] **Folders on a phone:** make two folders, move routines by long-press drag between them
  and onto "My routines" (the card says "Move to …" and the header lights up), collapse one,
  rename it, then back up, erase and restore: the folders, an empty one included, and the
  collapsed state come back. TalkBack and VoiceOver: a routine's ⋯ › Move to folder, and the
  empty folder's "Add a routine to …" tile.
- [ ] **Folders, from the review fixes:** with three folders, Reorder folders (a folder's ⋯)
  by dragging each handle, then Sort A–Z; with TalkBack, move one with the list's own
  actions. Hold a dragged routine at the bottom edge while the list scrolls: the card's
  "Move to …" and the lit header follow the finger, and it goes where the finger is when let
  go. Tap with a second finger mid-drag: the drag goes on. A folder's ⋯ › Share into
  WhatsApp as a message and as files; on the other phone, paste the message (Add a shared
  routine adds them all, into a folder of that name) and open one file.
- [ ] **P9 merge: kept folders and the folder order sync.** The `routine_sections` box is
  local-only (`SyncSchema.localOnlyStores`), but it is now the only record of a folder with no
  routine in it (`keptFolder:<name>`) and of the folders' order (`folderAt:<place>:<name>`).
  With P9 syncing `routines.folder` and not the box: an empty folder made on phone A never
  shows on phone B; a folder deleted on A stays, kept and empty, on B if B ever kept it; the
  order is per phone. Sync kept folders and the order (a field set per user, or folder rows in
  a synced store), reconcile them with `routines.folder` (a folder deleted on one phone goes
  on the other), and update the box's reason in `SyncSchema.localOnlyStores`.

## P5b (chunk p5b2: suggestions in the workout, calibration, form cues)

Device checks (`decisions.md`, "P5b, chunk p5b2"), on an iPhone and a 360 dp Android phone,
both themes:
- [ ] **A Beginner's first program workout** (onboarding, Full Body A): every card's second
  line has calibration's instruction ("1:30 · Pick a weight or pin / you can do 12 times." on Leg
  Press, on two lines at 360 dp; "Finding your weight / Start with 8 kg" on a dumbbell; a tablet
  adds "3 × 8–12 · 40 kg"), each set's reps show "8–12" under them; a tap
  opens "Finding your weight" with "Pick a weight or pin you can do 12 times." on Leg Press.
  Log set 1, tap Easy: sets 2 and 3 show 45 kg and the line "Next set: 45 kg". The dock's +
  on set 2 turns it to "Your numbers"; Hard then moves nothing.
- [ ] **Form cues:** each card has one cue line under its header (nothing to tap on it); the
  card's ⋮ sheet opens on "More tips" (closed), which lists the tips and "See how it's done".
  "First time? See how it's done" is under the cue on the first workout and opens the exercise's
  details only when tapped. Nothing opens by itself. At 360 dp, all 3 rows of Leg Press are on
  screen above the dock with both lines; on a later workout, 5 rows idle and 4 resting (review
  fixes).
- [ ] **A Beginner's second workout of a day** (Barbell Basics 3×5, day A again after 3 × 5
  at one weight on the squat): "↑ 5 kg · Why? · Undo" (Why? on a tap), the rows 5 kg up; Undo puts
  last time's weight back and offers Use; VoiceOver / TalkBack announce both.
- [ ] **An Intermediate** on an installed program (I1 Upper/Lower) with history: "Try 62.5 kg
  × 8 · Use" on one line in the header's second line at 360 dp (or "Try 62.5 kg" where that
  doesn't fit), five set rows still in view; Use moves the rows, Use after set 1 moves all the
  sets left; Why? lists the last two workouts, the rule and the cap. *Changed at the merge of
  main into p5b: a suggestion to try has no two-line form ("Try 62.5 kg / × 8 (+2.5)" split its
  weight from its reps); see `decisions.md`, "Merge: main into p5b", the chip at 440 dp.*
- [ ] **Large text** (system text size at its largest): the chip takes a line of its own,
  nothing is clipped, and Use / Undo stay 48 dp.

## P5b (chunk p5b3: Replace exercise, the routine's replace, the builder's rule picker)

Device checks (`decisions.md`, "P5b, chunk p5b3"), on an iPhone and a 360 dp Android phone,
both themes:
- [ ] **Before set 1:** a card's ⋮ › Replace exercise (second, after Reorder) lists the
  movement's swaps for the equipment in Training settings; a pick takes the card's place with the
  same sets, rest and reps, at the new exercise's own weight (its last time, or the start weight
  for a Beginner, with "Finding your weight"). Minimise and resume: still switched.
- [ ] **After sets:** log one set, then Replace: the card keeps it and reads "Switched to …",
  the new card appears below with the sets left and the dock moves to it, scrolled into view.
  Force-quit and resume: both cards come back, the first one closed.
- [ ] **Search all exercises:** the library opens titled "Replace …"; a second tap changes the
  pick; "Replace with …" switches.
- [ ] **The finish:** "Replace Leg Press with Hack Squat: … " is ticked in the change set; Update
  and the routine's next workout starts with the new exercise in the same place.
- [ ] **Builder:** an Intermediate's card shows "Progression: Auto" beside the rest row; the sheet
  sets RPE and a target, saved. A Beginner opening PHUL's day sees "Rule: RPE @ 8" read-only and
  saving keeps it. VoiceOver / TalkBack read the rule rows as radio buttons.
- [ ] **Large text:** the swap sheet scrolls, nothing is clipped, the rows stay 56 dp.

## P5b (chunk p5b4: the summary's "Next time", targets, the opt-in question, the level-up card)

Device checks (`decisions.md`, "P5b, chunk p5b4"), on an iPhone and a 360 dp Android phone,
both themes:
- [ ] **A Beginner's summary** (Full Body A after a workout at the suggestions): "Next time"
  lists each lift done, "45 kg × 8 · +5 kg" and why; under it "Targets updated: Leg Press 45 kg"
  with Undo. The routine builder shows 45. Undo: "Targets kept as they were", the builder shows
  40 again; VoiceOver / TalkBack announce it.
- [ ] **An Intermediate's first summary of their own routine:** "Want weight suggestions on your
  own routines?"; Turn on fills in "Next time" below; the next summary doesn't ask; Settings ›
  Training › "Suggestions on your own routines" shows the answer and changes it.
- [ ] **The level-up card** (a Beginner 6+ weeks in with 12 workouts, two lifts short of their
  reps three workouts in a row, or two Intermediate switches on in Training settings): "Ready
  for Intermediate?" on the summary only; Not now hides it for 28 days; Preview & switch opens
  the switch sheet and nothing changes until Switch. Settings › Training's line reads "Ready
  for Intermediate: …" (before that, "Toward Intermediate: …").
- [ ] **Integration tests:** `onboarding_flow_test` and `demo_script_test` still pass on the
  simulator (their summaries now show "Next time"; the demo lifter has said yes to suggestions,
  so the demo's workout shows the chip and Use and its summary doesn't ask; both only tap Done).
- [ ] **Large text:** the summary scrolls, the targets line's Undo sits under its words, and
  nothing is clipped.

## P5b (review fixes)

Device checks (`decisions.md`, "P5b review fixes"), on a 360 dp Android phone and an iPhone:
- [ ] **B3 No-Equipment Starter** after 3 × 15 incline push-ups: the card has a 4th row ("0/4",
  "+1 set"); Undo takes it out, Use puts it back. Log all four: the summary offers "4 sets (was
  3)", ticked. The next workouts add a rep on the 4th, then "Ready for the harder version: Pushups".
- [ ] **A replaced card:** after Replace exercise after sets, the closed card's ⋮ has no Replace.
  At the finish, Keep original (or unticking the replace): "Next time" lists the original
  exercise, and a Beginner's targets line includes it.
- [ ] **The demo** (a build with `--dart-define=DEMO_DATA=true`): Push Day shows "Try … · Use"
  and "Why?"; its summary shows "Next time" and no question.

## Merge: main into p5b

P5b (suggestions, calibration, Replace exercise, form cues, "Next time", the level-up card)
with main at `merged-p7r1` (P8's schema v6 data, P7's lock-screen actions and sounds). The two
P5b items of "Merge: main into p8" above are done (marked). What was integrated is in
`decisions.md`, "Merge: main into p5b", covered by tests on fakes and v6 databases. These need
a phone:

- [ ] **The chip on one line** (an iPhone Pro Max at 440 dp, an iPhone 17 Pro, a 360 dp
  Android; system text at 100% and the next size up): on the demo's Push Day the bench's chip
  reads "Try 95 kg × 7" with Use on the rest row's line (the rest row "1:00"), never "Try 95 kg"
  over "× 7"; Use and Undo stay 48 dp; at the largest text it may take a line of its own, whole.
- [ ] **A Beginner's suggestion from the lock screen** (Android, release build; Barbell Basics
  after a 3 × 5 day): log set 1 at the suggested weight, lock: the countdown names "Set 2 · 5 ×
  <the suggestion>" and Complete set logs it. Unlock, tap Undo on the chip, lock again: the
  countdown names last time's weight, and Complete set logs that.
- [ ] **Calibration and the lock screen** (a Beginner's first program workout, Leg Press): log
  set 1, tap Easy, lock: "Set 2 · 10 × 45 kg", Complete set logs 45. Unlock: the effort row reads
  "Effort · set 2" (the lock screen's set); Easy moves set 3 to 50 and the next countdown names it.
- [ ] **Replace exercise during a rest** (an Intermediate's routine): log Leg Press set 1, then
  ⋮ › Replace exercise › Hack Squat while the rest runs, and lock: the countdown names "Hack Squat
  · Set 1 · …" and Complete set logs it on the Hack Squat card. Kill the app with `adb shell am
  kill` mid-rest and tap Complete set ("Set saved"): opening the workout logs it on Hack Squat.
- [ ] **The abs swaps** (Cable Crunch's ⋮ › Replace exercise): Dead Bug, Crunches and Reverse
  Crunch, no Plank.
- [ ] **Assisted work** (a custom exercise tracked as assisted on a Machine, 3 × 8–12 at 40 kg,
  after a workout of 12, 12, 12; no screen sets a custom exercise's tracking until the tracking
  UI chunk, so edit a debug build's database for the check): the chip reads "Try 35 kg × 8 (−5
  help)", "Why?" says "35 kg of help", and the summary's "Next time" reads "−5 kg help".

## Merge: main into p5b (review fixes)

What two adversarial reviews of the merge found and what was done is in `decisions.md`, "Merge:
main into p5b, review fixes". Covered by tests on fakes and v6 databases; these need a phone:

- [ ] **A kill after Undo** (Android, release build; a Beginner on Barbell Basics after a 3 × 5
  day): log set 1 at the suggested weight, tap Undo on the chip, lock: the countdown names last
  time's weight. `adb shell am kill` mid-rest, tap Complete set ("Set saved"), open the workout:
  set 2 is logged at last time's weight, the chip still offers Use (not Undo), and set 3 shows
  last time's weight. The same for an Intermediate's Use: after the kill the rows still follow
  the suggestion.
- [ ] **A kill after Replace exercise, as a Beginner** (Full Body A, Leg Press with history): log
  Leg Press set 1, ⋮ › Replace exercise › Hack Squat (or Back Squat) during the rest, lock,
  `adb shell am kill`, tap Complete set: opening the workout logs it on the exercise that took
  over, at its suggested weight; the Leg Press card still has only its one set (no rows to do),
  and "All sets done" comes once the replacement's sets are done.
- [ ] **A plan's extra set taken out, then a kill** (B3 No-Equipment Starter after 3 × 15
  incline push-ups: "0/4", "+1 set"): swipe the 4th row away, `adb shell am kill`, open the
  workout: three rows, as left.
- [ ] **Weighted dips or pull-ups** (a routine with Weighted Pull Ups or Parallel Bar Dip, done at
  20 kg × 3 × 5 last time, Intermediate with suggestions on): the chip reads "Try 22.5 kg × 5";
  the same item done at bodyweight (0 kg) reads "Try +1 rep" (never "+2.5 kg").
- [ ] **The builder's Progression row** (an Intermediate, a routine restored from a backup made
  by a build with timed targets or a 5/3/1 plan): the hold's card reads "Progression: none for
  timed sets yet" and the 5/3/1 item's "Progression: follows its set plan", neither tappable;
  every other card still has "Progression: Auto".

For later chunks (from this merge's review):
- **The tracking UI chunk (turns `TimedSets` on):** a reps item switched to cardio is planned at
  `TimedSets.defaultCardioSeconds` (10:00, a placeholder: logging.md leaves a cardio draft empty);
  pick the real default there. The summary words a timed replace "5 km in 25:30" in the lifter's
  distance unit (`formatDistance`). Progression moves no item planned by time
  (`ProgressionService.movesItem`) and the builder says so; a time ladder for holds is that
  chunk's.
- **The set-plan UI chunk:** the finish's replace gives a 5/3/1 item a training max from today's
  heaviest working set on the new exercise as the plan's top percentage
  (`RoutineChangeSet.trainingMaxOn`); with no weight done it keeps the plan's sets, reps and AMRAPs
  without percentages. A plan this build can't read (a newer build's) loses its training max on a
  replace, as before; check what that chunk's format needs.
- **The follow-up merge of main (P7 part 2, `4dd625e`) into p5b:** this merge is against
  `3e28563`; `main` has since moved on. Shared files: `lib/services/routine_share.dart` (P5b's
  `ProgressionRule.fromStored`), `test/services/routine_share_test.dart`,
  `test/support/harness.dart`, `decisions.md` and `manual-steps.md`. This review round touched
  none of the three code files.
- **P7's resume focus** (not changed here): a workout reopened after a kill focuses the first
  exercise with a row to do. A lifter who did a later exercise first (the leg press waiting, the
  bench's set 1 done) and tapped Complete set with the app killed gets a leg press set logged,
  not the bench set the countdown named (a replay isn't checked against its label). Keeping the
  focus with the tables would fix it.

## P8 (part 2, chunk p8c1): Measures, Settings' body weight, progress photo Compare

Widget tests cover the flows; these need a phone (the iPhone simulator and an Android emulator
are enough unless said otherwise).

- [ ] **Log, correct and delete on a phone:** Drawer › Measures › Log measurement: the
  decimal keypad opens on the value (a comma typed on a European keypad is read as a point),
  the date picker stops at today, and Save shows "Body weight logged". Tap the entry, change
  the value and the day, Save changes. Swipe an entry away, then Undo; with TalkBack and
  VoiceOver use the entry's "Delete entry" action instead of the swipe.
- [ ] **Units:** switch Settings › Weight units to lb: Measures, Settings' "Body weight" row
  and Trends' Body weight card show lb and inches; log a waist in inches, switch back to kg:
  it shows in cm (stored cm, logging.md §16.4).
- [ ] **Settings › Body profile:** the row reads "Body weight 82.4 kg · Oct 1" with Log; Log
  opens the sheet on Body weight; the row opens Measures. On a phone upgraded from v5 with a
  profile weight, the row shows that weigh-in (the v6 upgrade copied it); saving the height
  logs no new weigh-in.
- [ ] **A measurement with its photo:** with progress photos on the phone, Log measurement ›
  Add photo, pick the same-day photo, Save: the entry gets a photo button that opens the photo,
  and the photo's page says "Body weight … kg". Back up, erase, restore: the link is back.
- [ ] **Compare with real photos:** Progress photos › Compare (the bar's button, two photos or
  more), pick two, Compare. Side by side: the older on the left, each with its date and
  weigh-in, "N days apart · −X kg body weight" on top. Slider: drag across the picture and use
  the slider; the line follows both. On a tablet held sideways both views fit. Android's Back while
  picking ends the pick, not the screen.
- [ ] **P9 (sync):** `body_measurements` stays in `SyncSchema.localOnlyTables` until P9 syncs
  it behind the body-data consent (money.md §3.9). A photo's links to its measurements live in
  the local-only `progress_photos` box (`measurementIds`); when photo sync arrives (Pro, later)
  they must travel with the photo, and a measurement deleted on another phone leaves a link
  that readers already skip.

## P8 (part 2, chunk p8c2): exercise detail and records, bodyweight volume, hard sets, muscle map

Widget tests cover the flows; these need a phone (the iPhone simulator and an Android emulator
are enough unless said otherwise).

- [ ] **The four ways in:** Routines › Exercises, tap an exercise (Summary); the workout's Add
  exercise picker, ⓘ on a row (Summary, nothing picked); Trends › Lifts, tap a record row
  (Summary; back on Trends the chart shows that lift), and as a Beginner a Best sets row; in a
  workout, tap the card's exercise name (Summary) and its thumbnail (How to, with the notes
  and machine photo). Android's Back and iOS's swipe back return to where it was opened.
- [ ] **Summary on real history:** on the demo data (`DEMO_DATA=true`), Back Squat: the chart's
  chips (Heaviest weight, e1RM, Best set volume, Session volume, Reps) and 3M / 1Y / All; the
  records with their medals and days, the (?) explainer; Set records opens to 20 rows, the
  rows no set reached in grey with "est.". With TalkBack and VoiceOver: the map is read as
  "Muscles worked. Primary: …", each set record as one sentence, each chart as one sentence.
- [ ] **How to on a phone:** a library exercise shows its demo frames (downloaded once, then
  offline), the steps and, for a starter exercise, its form tips; typing notes and leaving at
  once keeps them; Take photo and From library still work, and a denied permission explains
  itself. A dumbbell exercise's "Weight is per dumbbell" doubles its volume in History.
- [ ] **Bodyweight volume:** log a weigh-in and a set of pull-ups (bodyweight, 100%): History's
  tile, Home's week and Trends count the body weight; correct the weigh-in in Measures and the
  totals follow. Settings › Body profile › "Count body weight in volume" off: they drop to the
  added weight only. Back up, erase, restore: the switch comes back as it was.
- [ ] **Trends › Hard sets per muscle:** the map shades the week's muscles (solid at 10 sets or
  more, striped below), This week / Last week / 4-week avg, each bar's "Below range / In range /
  Above range"; Weight shows the old weight by muscle group. A Beginner doesn't see the card
  (Training settings › Strength charts on shows it). Look at the map in all three themes, dark
  and light, and at 200% text.
- [x] **For the P5b merge (session files):** the card's one-line hook is `ExerciseNameLink` in
  `exercise_card.dart`'s `_CardHeader` (the name's `Text`). `ActiveSessionController.totalVolume`
  (the workout header's "kg lifted in total") and `WorkoutSummary`'s volume
  (`workout_summary.dart`, shown by `workout_summary_screen.dart`) still count reps × weight:
  switch both to `VolumeRules` (`context.watchVolumeRules()` / `StatsService.totalVolume(sets,
  rules:, on: session.date)`) after the merge, so a workout with pull-ups shows the same
  volume in the workout, on its summary and in History. *Done at the merge of main into p8ui:
  the hook merged as it was, beside P5b's chip, cue line and ⋮ sheet, and both volumes count by
  the rules (`decisions.md`, "Merge: main into p8ui").*

## P8 (part 2, review fixes): owner decisions and later steps

- [x] **Right after the P5b merge (P8 volume rules, logging.md §17.4):** in
  `active_session_controller.dart` make `totalVolume` count by `VolumeRules` (the screen passes
  `context.watchVolumeRules()`, the day is the session's), and in `workout_summary_screen.dart`
  pass the rules into `WorkoutSummary.build`, which then calls `StatsService.totalVolume(sets,
  rules:, on: session.date)` for `volume` and `previousVolume` (on the last workout's own day).
  Add a widget test: a workout with 10 pull-ups and an 80 kg weigh-in shows 800 kg in the
  workout's header, on its summary and in History. *Done at the merge of main into p8ui:
  `ActiveSessionController.volumeRules`, which the workout screen keeps, and
  `WorkoutSummary.build(rules:)`. `volume_everywhere_test` logs a bodyweight, an assisted and a
  per-dumbbell set through the app and finds one number in the header, the finish dialog, the
  summary, History, Home and Trends.*
- [ ] **Owner: confirm §17.5's deviation.** Records (the workout's PR toast, the detail's records
  and Set records, Trends) stay on the weight logged: the added weight of bodyweight work, per
  dumbbell. Only volume counts the body weight. If effective-load e1RM and weight PRs are
  wanted for bodyweight and assisted work, build them with the tracking UI, in the controller's
  `PrRecords` and the detail at once.
- [ ] **Owner: hard sets at RPE 7.** Trends counts RPE 7 or harder (roadmap E33, levels.md §9.6);
  logging.md §19.1 said 6. Confirm, or say 6 and change `StatsService.hardSetMinRpe`.
- [ ] **P9's v7: move the measurement–photo link out of Hive.** Today a progress photo's Hive
  record lists the measurements logged with it (`measurementIds`), against roadmap §7.4 and
  logging.md §20.5. In v7 add a nullable `body_measurements.photo_id` (a progress photo's id;
  the photo stays local), copy each photo's `measurementIds` into it in the migration's data
  step (a measurement takes its newest photo, as `photoForMeasurement` picks), read the link
  from SQL, and drop `measurementIds` from new records (old ones are skipped once copied).
  Then the link syncs with `body_measurements`, and a photo missing on another phone is a
  link readers already skip.
- [ ] **Owner: the ghost overlay of the last progress photo (H21).** It needs the `camera`
  plugin (a custom camera; `image_picker` opens the system's). Approve the dependency for the
  last P8 slice (with Health and Live Activity, which also add native permissions), or move the
  overlay to roadmap §8's unscheduled list.
- [ ] **With the tracking-UI slice:** add Tracking (`SegmentedButton`, logging.md §13.2) to the
  custom exercise form, so a custom bodyweight or assisted exercise (and its 0 / 50 / 65 / 100%
  share) can be made in the app, not only imported.
- [ ] **On a phone:** New exercise and Edit… show "Main muscle (optional)"; a custom exercise
  with Quads counts under Quads on Trends' hard sets and shows the map on its page. A library
  exercise's Summary leads with its demo frames. Measures' body weight card shows "… in 30
  days" (or "since …") under the range's change. With TalkBack and VoiceOver, focus a Measures
  entry and use its "Delete entry" action. In a workout, tap an exercise's name › History ›
  a past workout: no Repeat workout. On the demo data, Pull Day's pull-ups count the weigh-in
  in History's volume.

## Merge: main into p8ui

P5b (suggestions, calibration, Replace exercise, form cues, "Next time") with P8 part 2
(Measures, the exercise page, bodyweight volume, hard sets). What was integrated is in
`decisions.md`, "Merge: main into p8ui", covered by widget tests; these need a phone (an iPhone
and a 360 dp Android, both themes):

- [ ] **One volume:** log a weigh-in, then a routine with pull-ups (+5 kg), an assisted pull-up
  (a custom exercise tracked as assisted, until the tracking UI lets the form set it) and a
  dumbbell exercise with "Weight is per dumbbell" on: the workout header's "N sets, X kg", the
  finish dialog, the summary's Volume, History's tile, Home's week and Trends' total all read
  the same X. Turn Settings › "Count body weight in volume" off: the next workout's header
  counts the added weight only, as History does.
- [ ] **The card's name beside the chip:** on a 360 dp phone, an Intermediate's "Try … · Use"
  card: tap the exercise name (the page opens on Summary, no "Next time" over a workout), Back,
  then Use and Why? (no page). A Beginner's card: the cue line does nothing when tapped. ⋮ ›
  Replace exercise opens the swap sheet, and after a swap the name opens the new exercise.
  VoiceOver / TalkBack: the name is read as text, and the thumbnail is the "Details for …"
  button.
- [ ] **"Next time" on the exercise page:** on the demo data (`DEMO_DATA=true`), Routines ›
  Exercises › Barbell Bench Press: Summary lists "Push Day" with the next workout's weight and
  why, after Personal records; at the largest text it wraps, nothing clipped.

## Merge: main into p8ui (review fixes)

What two adversarial reviews of the merge found and what was done is in `decisions.md`, "Merge:
main into p8ui, review fixes". Covered by widget tests; this needs a phone:

- [ ] **"Next time" with a workout under way:** on the demo data, start Push Day, log a bench
  set and minimise. Routines › Exercises › Barbell Bench Press: Summary lists no "Push Day"
  (that workout is its next), and any other routine with the bench is still listed. Finish Push
  Day and open the page again: "Push Day" is back with the workout after it. Then read Set
  records to the end and scroll back up: the section is in place at once, nothing jumps.

**Checked at the merge's verification, on the iPhone Air simulator** (`decisions.md`, "Merge:
main into p8ui, verification"; screenshots in `docs/devices/merge-p8ui/`). Every box in this
merge's two lists stays open, since each also needs a 360 dp Android, VoiceOver / TalkBack or
the largest text. What the simulator showed: one volume for bodyweight Pullups (81.1 kg weigh-in)
in the header, the finish dialog, the summary and History; the card's name opening the page
on Summary with no "Next time", and the thumbnail on How to; the bench's "Next time" for Push
Day from the library, gone while Push Day was minimised after a bench set and back once it
was finished. Not walked: an assisted or per-dumbbell workout on a phone, Home's and Trends'
totals, Set records read to the end and back up, and the largest text.

## UX round 1 (chunk ux1a: programs and routines management)

Covered by widget and database tests (`decisions.md`, "UX round 1, chunk
ux1a-programs-routines"). Not run on a phone or a simulator in this chunk. On the owner's
iPhone (release build) and a 360 dp Android phone, both themes:

- [ ] **Make a program:** Routines › "+" › New program (the action sheet on iPhone says
  "Programs rotate on Home; folders just group routines."). The name "My program" is selected
  with the keyboard up; type a name, pick 3 days a week, Add routines (two you have), New
  routine (the builder opens on "Day 3", focused), save it, drag the days into order by the
  handle and by a long press, Start program. The Routines tab shows the program under
  "Programs" with "Your plan · Up next follows it · 3 days a week"; Home's Up next is day 1,
  then day 2 after a workout of it, round again after the last.
- [ ] **Edit days, rename, end, delete:** a program's ⋯ › Edit days: take a day out (Undo in
  the snackbar puts it back), Save; the day is in My routines. ⋯ › Rename. ⋯ › End program,
  then Undo in the snackbar. ⋯ › Delete program, once keeping its routines (they are in My
  routines; Undo) and once deleting them too (History still has their workouts; Undo brings
  the routines back and History's workouts open them again). Do the same with a starter plan.
- [ ] **Routines:** a routine's ⋯ › Rename; open a routine and tap the pencil by its name; New
  routine starts as "Routine N" with the keyboard up. Swipe a routine card left: it goes, with
  "Deleted …" and Undo; Undo puts it back in its folder and place with its rest times. The ⋯
  and the builder's Delete do the same, with no question first. Swiping a card doesn't switch
  to the Exercises page, and a long press still drags it.
- [ ] **VoiceOver and TalkBack:** the "+" reads "New routine, program or folder"; the
  snackbar's Undo stays until dismissed while the screen reader is on; the editor's days move
  with the list's own actions and each Remove names its day.

## UX round 1 (chunk ux1b: builder, sheets, Undo, reordering)

Covered by widget and database tests (`decisions.md`, "UX round 1, chunk
ux1b-builder-sheets-undo-reorder"). Not run on a phone or a simulator in this chunk. On the
owner's iPhone (release build) and a 360 dp Android phone, both themes:

- [ ] **Add exercise at the top:** open a routine of 8+ exercises. The bar's "+" and the
  "+ Add" beside "Exercises (8)" both open the picker without scrolling; what is picked goes at
  the end and the list scrolls to it. A freeform workout shows "+ Add exercise" above its first
  card until the first set; a routine's workout doesn't (every card's ⋮ has Add exercise
  below).
- [ ] **The X on every sheet:** open a few: a workout card's ⋮, the set-type sheet (tap a set
  number), the rest sheet, Workout settings, the Duration sheet, an exercise's details, Rename
  routine, New folder, Delete program, the history workout sheet and its Edit set, a progress
  photo's note, the rest sound picker. Each has an X at the top right (top left in a
  right-to-left language), beside the grabber, that closes it; dragging down and tapping above
  still close it. At the largest text size the X stays 48 dp and the title isn't under it.
  On the iPhone the "+" menu and Add progress photos are sheets with the X too (review fixes,
  below).
- [ ] **Undo for removing:** each says what went, for 5 s, with Undo, which puts it back
  exactly: a set and an exercise in the builder (rows, warm-ups, rest and edits) and in a
  workout (an exercise with logged sets comes back with them, at its place, set numbers and
  log times kept; no question first); a folder (its routines filed back, its place among the
  folders and its collapse state); a progress photo (with its note; the file is only deleted
  once the snackbar goes); a goal; a custom exercise (it is hidden at once and deleted once
  the snackbar goes; kill the app meanwhile and it is still there, hidden); a note emptied in
  the notes sheet, the details sheet or a progress photo's note; a set in a finished workout
  (the Undo shows inside the workout's sheet). Deleting a whole workout still asks and goes to
  Recently deleted, with Undo too.
- [ ] **Moving exercises:** in the builder, a long press on a card's header (or a drag on its
  handle) turns the cards into one line each, the pressed one lifted under the finger with a
  shadow; the others make way with a tick (a light haptic) at each place; near the top and
  bottom edges the list scrolls by itself; let go and the line eases into place and the cards
  come back with the moved one in view. In a workout, a long press on a card's header does the
  same, and the lines end above the set dock. With a 12-exercise routine it should feel smooth:
  run `integration_test/reorder_perf_test.dart` in profile mode (its header has the command);
  it now fails over budget (review fixes, below), and `build/integration_response_data.json`
  ("reorder") has the full summary.
- [ ] **VoiceOver and TalkBack:** a builder card, or a workout card's ⋮, offers Move up, Move
  down, Move to the start and Move to the end, and says "Bench Press moved to 3 of 12"; the
  sheets' X reads "Close"; every Undo snackbar is read as it appears and stays until dismissed.
  With a hardware keyboard (iPad), Tab to a builder card's handle and press Alt+↓ / Alt+↑.

## UX round 1 (chunk ux1c: exercise thumbnails and demo media)

Covered by widget and service tests (`decisions.md`, "UX round 1, chunk
ux1c-thumbnails-demo-media"). Not run on a phone or a simulator in this chunk; a debug Android
APK and an iOS simulator app were built to check the new `video_player` plugin links (on iOS it
comes in as a Swift package, like the other plugins: nothing in `ios/` changed). On the owner's
iPhone (release build) and a 360 dp Android phone, both themes:

- [ ] **Thumbnails:** Routines › Exercises: the starter exercises (Back Squat, Goblet Squat…)
  show their photo, cropped on the lifter, in airplane mode on a fresh install. Online, scroll
  the library: the other rows start as the muscle pictogram and turn into their photo as each
  frame downloads, without the list jumping or stuttering. Airplane mode again and scroll on:
  pictograms, no spinner, no error. The builder's and the workout's cards, the reorder lines (long
  press a card), Switch exercise, History's workout sheet and Trends › Lifts › Personal records
  show the same thumbnail. A machine photo you add still wins.
- [ ] **The pictogram reads:** in both themes and all three palettes the lit muscles (legs in
  yellow, a back exercise seen from behind) and the equipment (a bar, dumbbells, a cable, a
  stack) are clear at the library's size and in the reorder lines.
- [ ] **VoiceOver and TalkBack:** a library row reads its exercise's name once; a builder card's
  thumbnail reads "Details for Back Squat" and opens the details sheet.
- [ ] **Music keeps playing** when a demo opens (this matters once a video pack is in; with
  none, nothing plays a video).

## Adding a licensed demo pack (the white-and-grey 3D exercise animations)

The owner asked for "the white and gray known videos". Those are commercial (Gymvisual sells
them; ExerciseDB's GIFs come with its paid API plans), so the app ships none: it needs a licence
that allows the files inside a published app (check redistribution, the number of installs,
attribution and whether hosting them yourself is allowed). With one, the app plays them with no
code change:

- [ ] **Buy the licence** and keep the licence text. Prefer MP4 (H.264, no sound, about 480 px
  square: a few hundred KB each) or animated WebP over GIF (GIFs of the same clip are several
  times larger). Not WebM: iPhones don't play it.
- [ ] **Bundle or host.** Either put the files in `assets/demo_pack/` (flat: asset folders don't
  include subfolders; every file adds to the app's size, so check the total the script prints),
  or upload them to an `https` host you control and pass `--base-url`: the app downloads each the
  first time it is needed and keeps it for offline use. A mix works: bundle the starter
  programs' exercises, host the rest.
- [ ] **Map the files to exercises** in a CSV, `exercise,file,thumbnail,kind,aspectRatio,focusX,focusY`
  (only the first two are required): `exercise` is the app's id (`seed-back-squat`,
  `fedb-Barbell_Curl`, as in `assets/data/exercises.json` and `lib/db/seed_data.dart`) or its
  name as the app lists it. A `thumbnail` (a still PNG/JPEG) is what lists show; without one an
  animation's first frame is used, and a video falls back to the exercise's photo. `aspectRatio`
  is width ÷ height when the clips aren't square; `focus` moves the list's square crop (−1 to 1).
- [ ] **Write the manifest:** `python3 tool/demos/pack_manifest.py pack.csv --name "<pack name>"
  --credit "<the attribution the licence asks for>" --licence-file <licence.txt>
  [--base-url https://…/]`. It writes `assets/demo_pack/manifest.json` and lists names it can't
  match, missing files and unplayable formats (it exits 1 if there are any). The credit shows
  under each pack demo; the licence text goes on the drawer's About & licences › View licenses.
- [ ] **Check:** `flutter test test/services/demo_pack_test.dart` (the shipped manifest must
  read without a problem), then on a phone open a few mapped exercises' details: the animation
  plays, a tap pauses it, Reduce Motion holds it on its first frame, and the photos still show
  for exercises the pack doesn't cover. In a debug run, `Demo pack:` lines in the log name any
  entry the app skipped and why.
- [ ] **Removing a pack:** put the empty manifest back (`{"format": 1, "exercises": {}}`) and
  delete the files; downloaded copies stay in the app's demo folder until the app is removed.

## UX round 1 (review fixes)

Covered by widget, store and controller tests (`decisions.md`, "UX round 1, review fixes"). Not
run on a phone. On the owner's iPhone (release build) and a 360 dp Android phone:

- [ ] **The iPhone's choosers:** Routines › "+" and Progress photos › "+" rise as sheets with
  the X (top right), a drag down or a tap above closing them too; each option is one 56 dp row.
- [ ] **Add exercise at the top of a workout:** a routine's workout has a "+" in the header
  beside Start rest; it adds at the end and scrolls there. At the largest text size on a small
  phone it is gone (each card's ⋮ › Add exercise below). A freeform workout keeps its "+ Add
  exercise" line over the first card after the first set, and nothing in the list jumps.
- [ ] **Remove photo (an exercise's details):** the photo goes with "Photo removed" and Undo
  inside the sheet; Undo brings the same photo back. Take a new photo over one: "Photo
  replaced", and Undo brings the old one back.
- [ ] **A progress photo deleted, then the app swiped away within 5 s:** relaunch: the photo
  is gone, and a backup made now doesn't have it. The snackbar says "Photo deleted. Backups made
  before now still have it."
- [ ] **Remove exercise mid-workout, then the app swiped away within 5 s:** relaunch and resume:
  the exercise is back (at the end) with its logged sets. Left alone for 5 s, it stays removed,
  and the finished workout doesn't have its sets.
- [ ] **History, a long workout:** open a finished workout with 15+ sets, scroll down, tap a late
  set, Delete set: the Undo shows at the bottom of the sheet, in view.
- [ ] **Smooth moving, measured:** run `integration_test/reorder_perf_test.dart` in profile
  mode on the iPhone (its header has the command). It fails if the 90th-percentile build or
  raster time reaches 16 ms or more than 2% of frames miss 60 Hz; record the numbers it prints
  in `decisions.md`.
- [ ] **P9 merge:** apply the Undo rule in the roadmap's P9 row (an insert drops an unpushed
  tombstone of the same id; tombstones wait 5 s to be pushed), then on a signed-in phone delete
  a routine, Undo, sync: the routine is still there on a second phone.

## Merge: main into ux1

UX round 1 (programs, Undo, the X on every sheet, thumbnails, demo media) with P8 part 2 (Measures,
the exercise page, bodyweight volume, hard sets, the muscle map). What was integrated is in
`decisions.md`, "Merge: main into ux1", covered by widget tests; these need a phone (the owner's
iPhone, release build, and a 360 dp Android, both themes):

- [ ] **The exercise page is where the details sheet's items went.** UX round 1's checks above that
  open "an exercise's details" (the builder card's thumbnail "Details for …", the workout card's
  thumbnail, the notes sheet's "Single side and machine photo") now open the exercise's page on How
  to, a screen with Back, not a sheet with the X. On How to: Remove photo shows "Photo removed"
  with Undo in the app's snackbar (not inside a sheet), and Undo brings the same photo back; leave
  the page with the snackbar up and Undo still works on the screen underneath; take a new photo
  over one ("Photo replaced", Undo brings the old one back). Empty the notes and go Back: "Cleared
  the note for …" with Undo.
- [ ] **Measures' Undo is the app's one:** swipe an entry away: "Body weight entry deleted" for 5 s
  (it used to stay until dismissed), Undo puts it back; with VoiceOver / TalkBack on it is read as
  it appears and stays until dismissed. In light mode the Undo is readable (UX round 1's
  `actionTextColor`). Edit an entry logged with a photo, Remove photo, Save changes: "Body weight
  saved. Its photo was unlinked." with Undo, which links it again.
- [ ] **The X on P8's sheets:** Log measurement (from Measures, Settings' body weight row and
  Trends' Body weight card), its "Add photo" picker over it (each with its own X), and the
  exercise page's "How records are counted" (?) (a sheet now, with "Got it").
- [ ] **Thumbnails on the exercise page:** a custom exercise's Summary leads its name with its
  thumbnail (the pictogram, or its machine photo); a library exercise with a demo shows no second
  copy of the demo's frame beside its name, unless it has a machine photo. Trends › Lifts'
  records and a Beginner's Best sets lead with thumbnails, History's workout sheet too.
- [ ] **Hard sets per muscle:** each muscle row on Trends › Overview leads with a small figure, the
  muscle lit in its group's colour (seen from the side the muscle map draws it on); at the largest
  text the rows stack and the figure stays beside the name. Check it in all three themes, dark and
  light, at 360 dp.
- [ ] **Owner: confirm how a new program's first Up next is chosen.** UX round 1's verification left
  it as a product call; the merge took option (a): Home's Up next for the running program counts only
  workouts finished since the program started, so a program made of routines with history starts on
  its first day, in the order set in the editor, as the start snackbar says. Option (b) was to keep
  counting the routines' earlier workouts (the program starts after the day done most recently) and
  make the snackbar name that day instead. Either is a small code change (`NextWorkout.programDay`'s
  `since`, or the editor's snackbar); say (b) to switch.
- [ ] **A new program starts on its first day:** with routines that have history (the demo's Push
  Day and Leg Day), make a program of them in an order where the last one done is not first, Start
  program: the snackbar's "Up next: <day 1>" and Home's Up next ("… · workout 1 of N") agree. Do day
  1: Up next is day 2. End program, then Undo: it carries on at day 2.
- [ ] **A licensed demo pack on the exercise page** (with a pack, `manual-steps.md` "Adding a
  licensed demo pack"): an exercise the pack covers plays its animation or video at the top of
  Summary and on How to, credited, also one with no dataset photos.

## Merge: main into ux1 (review fixes)

Covered by widget tests (`decisions.md`, "Merge: main into ux1, review fixes"). On the owner's iPhone
(release build) and a 360 dp Android phone:

- [ ] **A new photo after Remove photo:** on an exercise's How to, Remove photo, then within 5 s take
  or pick a new one: "Photo removed" goes, and the new photo stays (with VoiceOver / TalkBack on too,
  where that snackbar doesn't time out). Remove photo, go Back, open the exercise again and add a
  photo while "Photo removed" still shows: its Undo leaves the new photo in place.
- [ ] **Delete after clearing a note:** a custom exercise with a note, How to, empty the notes, ⋮ ›
  Delete: "Deleted …" stays with its Undo (no "Cleared the note" in its place), and Undo brings the
  exercise back.
- [ ] **Change, then a new program:** as an Intermediate, Home › Change › pick a routine that isn't
  the new program's first day, then Routines › New program › Start program: Home's Up next is day 1,
  as the snackbar says.
- [ ] **Trends' hard sets:** the Hips row's figure is the front with the hips lit, not the Glutes
  row's back view.
- [ ] **With a licensed pack** ("Adding a licensed demo pack"): a custom exercise the pack maps shows
  "First time? See how it's done" in a workout (with form cues on). On an exercise page with a pack
  video, open How to: Summary's copy pauses (one plays at a time), and each plays again when its tab
  is back in view or the screen pushed over the page closes.

**Checked at the merge's final verification, on the iPhone 17 Pro simulator** (`decisions.md`,
"Merge: main into ux1, verification"; screenshots `docs/devices/merge-ux1/pro17_*`). Every box in
this merge's two lists stays open, since each also needs the owner's iPhone, a 360 dp Android,
VoiceOver / TalkBack or a licensed pack. What the simulator showed: Measures' swipe with "Body
weight entry deleted" and Undo (readable in light), Log measurement with its X, the records
explainer as a sheet with its X, a custom exercise's header pictogram, How to with its notes, a
cleared note's Undo after Back, Delete after emptying the notes keeping its own Undo, Trends' Hips
row from the front, Lifts' record thumbnails, and a new program's Up next on day 1 as its snackbar
said.

## P7 (rest, part 3, chunk p7a): the same exercise twice, workout notes, a past workout

Covered by widget tests (`decisions.md`, "P7 (rest, part 3), chunk p7a-occurrence-cards-and-notes").
On the owner's iPhone (release build) and a 360 dp Android phone:

- [ ] **Bench twice:** in a workout, Add exercise shows Bench Press "Added"; pick it again: a second
  Bench card, logged on its own (set 1 again). Minimise, force-quit, reopen from Home: both cards
  with their sets. Finish, then History's workout shows two Bench blocks; Settings › Data › Export workouts
  (CSV), the full format, and import that file on a second phone: two cards again.
- [ ] **A routine with Bench twice** (the builder's picker allows it): its second card's PREVIOUS is
  last time's second card; add a set to it only, Finish: the summary offers a change to the second
  Bench item only.
- [ ] **Workout note:** "Add workout note" at the bottom of the list, typed with the keyboard up
  (the dock steps aside), Done; on the summary, Edit, then close with the X: kept. In History's
  workout, clear it: "Workout note cleared" with Undo in the sheet.
- [ ] **Log a past workout:** History › Calendar, tap an empty day last week, Log a past workout,
  add an exercise, log a set, Finish: the summary and the calendar put it on that day. With
  VoiceOver / TalkBack on, a past empty day reads "<day>, no workout" and its hint.

## P7 (rest, part 3, chunk p7b): supersets and circuits

Covered by widget tests (`decisions.md`, "P7 (rest, part 3), chunk p7b-supersets"). On the owner's
iPhone (release build) and a 360 dp Android phone:

- [ ] **Make one in a workout:** a card's ⋮ › Add to superset › "Superset Bench Press with…", pick
  Row: Row moves under Bench, both say "Superset A" with a purple rail. Log Bench: no rest, the list
  scrolls to Row and the dock is on it; log Row: Row's own rest runs; then back to Bench. With Reduce
  Motion on (iOS) / Remove animations (Android), the list jumps instead of scrolling.
- [ ] **A circuit:** a third card's ⋮ › Add to superset, tap Bench: "Circuit A" on all three. ⋮ ›
  Remove from superset on the middle one: it goes below the other two, with Undo; Undo puts it back.
  Hold a member's header and drag it away from the others: "… left Circuit A." with Undo.
- [ ] **The lock screen:** with a superset, Complete set from the lock screen on the first member: no
  countdown follows (the second member is next); on the second: its rest counts down.
- [ ] **Kept:** minimise, force-quit, reopen from Home: the superset is there; Finish, then History's
  workout shows the two in a bracket; Repeat workout starts them as a superset again; Save as routine
  keeps them. A routine workout where a superset was made: the summary offers "Supersets: …" ticked.
- [ ] **The builder:** a card's ⋮ › Add to superset, Save, reopen: still a superset; ⋮ › Remove
  exercise (it took the X's place) with Undo.
- [ ] **VoiceOver / TalkBack:** a card's pill reads "Superset A, 1 of 2"; Move up / Move down on a
  member out of its group announces the move and offers Undo.

## P7 (rest, part 3): review fixes

Covered by widget tests (`decisions.md`, "P7 (rest, part 3), review fixes"). On the owner's iPhone
(release build) and a 360 dp Android phone:

- [ ] **Drag over a superset:** hold a straight card above a superset and drag it down: the two
  members' lines stay together and make way as one once it has passed them; drop: it lands after
  them, no jump. Hold one member and drag it within the group: it stays in it.
- [ ] **TalkBack / VoiceOver:** Move down on that card: "… moved to 3 of 3" and its card scrolls into
  view. In "Superset … with…", a row reads as a button and double-tap picks it.
- [ ] **A1, A2:** the members' pills read "Superset A1" and "Superset A2" ("A1" alone on a narrow
  line or at large text); History's bracket says "Superset A".
- [ ] **Log a past workout:** with History empty, "Log a past workout" under the empty state, pick
  a day; with workouts, the same button above the calendar reaches a day before its first month.
  Logging its sets starts no rest timer (and nothing on the lock screen); Finish asks "How long did
  it take?" with a value from the sets, change it, Finish: the summary's Duration is that.

## Android's lock screen for the whole workout (21 Oct)

- [ ] **Lock the phone mid-set and mid-rest on Android: the card shows both.** Release build on an
  Android 13+ phone, notifications allowed, Settings › Rest timer › Workout on the lock screen on.
  Start a routine workout, lock the phone before logging a set: the lock screen shows the exercise,
  "Set 1 of 3 · 8 × 60 kg" (in lb with lb picked) and the workout's time counting up, with Complete
  set. Unlock, log a set, lock again: the rest counts down with Complete set, +15 and Skip, and the
  notification made no sound, no buzz and didn't peek. Let it run out: "Rest over" counting up, then
  after five minutes the workout's time again. Pause the workout and lock: "Workout paused", no
  clock, no buttons. Finish: it's gone. Also on a phone with "Hide silent notifications" on the
  lock screen (Samsung, Pixel): it still shows.
- [ ] **Updating from a build with the old countdown:** Settings › Apps › AGAIN › Notifications
  lists "Workout in progress" and no "Rest countdown".
- [ ] **Notifications off:** deny the Android 13 prompt (or put the permission card away), open
  Settings › Rest timer: the lock-screen row says the lock screen shows nothing, and Open settings
  opens the app's notification page; allowing there and coming back clears the line.

## P8 (part 4, chunk la-a-card): the iOS Live Activity card

Built and covered by Dart tests (`decisions.md`, "P8 (part 4…), chunk la-a-card"); the native half
was built for the simulator and for release without signing. Left for a signed build and an
iPhone:

- [ ] **Signing (the orchestrator's signed build):** automatic signing with team 7CSS4WLJ7Y must
  register the extension's App ID `com.csen1114.workoutTracker.RestTimerLive` and the App Group
  `group.com.csen1114.workoutTracker` (both from `ios/AppIdentity.xcconfig`) on the developer
  portal: build once with `-allowProvisioningUpdates` (or let Xcode do it). Check that both the
  app's and the extension's profiles list the App Group.
- [ ] **The card appears:** start Push Day with the app in front: the lock screen shows the card
  (its first exercise, "Set 1 of N · reps × weight", the workout's time counting up) and the Dynamic Island (on
  an iPhone with one) its compact timer. Log a set and lock the phone: the rest counts down on the
  card and in the island with the app asleep, and at its end the card says "Rest over" and "Time
  for set 2 · …". Long-press the island: the expanded view.
- [ ] **Follows the workout:** ±15 and Skip in the app move or end the countdown on the card; a
  set logged changes "Set 2 of 3"; switching to lb shows lb; Pause stops the clock; a superset
  shows "Superset A1" / "A2"; warm-ups read "Warm-up 1 of 2".
- [ ] **The lock screen's Complete set** (the rest-over alert's button, app in the background):
  the card shows the next rest counting down, with no second card.
- [ ] **One card:** minimise and reopen the workout from Home: the same card throughout. Finish:
  the card goes at once; Discard: the same. Start another workout with one minimised: one card,
  the new workout's.
- [ ] **A tap on the card** opens the app on the workout (minimised: it opens over the tabs).
- [ ] **Settings › Rest timer › Live Activity** off: the card goes; on: it comes back. In the
  phone's Settings › Workout Tracker › Live Activities off: no card, and the app's row says so with
  Open settings (which opens the app's page there).
- [ ] **Swiped away** on the lock screen: it stays away for that workout; the switch off and on
  brings it back.
- [ ] **Killed mid-rest** (swipe the app away in the app switcher): the card stays and keeps
  counting; reopen the app and the workout from Home: the same card, updated, not a second one.
- [ ] **Readable:** dark and light lock screens (and a bright wallpaper), Larger Text at its biggest
  in Settings › Accessibility, VoiceOver on the card.
- [ ] **iOS 15** (if a device is at hand): the app runs (ActivityKit is weakly linked) and shows no
  card; Settings' row says Live Activities need iOS 16.1.

## P8 (part 4, chunk la-b-buttons): the Live Activity's lock-screen buttons

Built and covered by Dart tests with a fake ActivityKit (`decisions.md`, "P8 (part 4…), chunk
la-b-buttons"). Both iOS builds succeed and the app launches on the simulator, but no button has
been pressed anywhere: a Live Activity's buttons are system UI that the simulator can't press
from a script. Left for the signed build and an iPhone on **iOS 17 or later** (on 16.x the card
has no buttons):

- [ ] **Signed build:** as in la-a-card's steps (the App Group must be on both the app's and the
  extension's profiles: the buttons keep their taps there when the app isn't running).
- [ ] **Live Activities on:** iPhone Settings › Workout Tracker › Live Activities is on. With it
  off: no card, and Settings › Rest timer › Live Activity says so with Open settings.
- [ ] **+15 with the app in the background:** log a set, lock the phone. On the card: +15 adds
  15 s to the countdown at once; the rest-over alert arrives at the new end, not the old one;
  unlock and open the app: the rest bar shows the same time. Tap +15 twice quickly: 30 s.
- [ ] **Skip:** the card shows the workout's clock (between rests) with only Complete set; no
  rest-over alert arrives; the app shows no rest.
- [ ] **Complete set:**
  - during a rest: the next set is logged with the values the dock showed, and the next rest
    counts down on the card;
  - between rests: the same;
  - once the rest is over ("Rest over", Complete set and Done): the same.
  
  Open the app: the set is there once, never twice. Done ends the rest.
- [ ] **The Dynamic Island** (iPhone 14 Pro or later): long-press it during a rest; the expanded
  view has the same buttons and they act the same.
- [ ] **App killed** (swipe it away in the app switcher) mid-rest, then on the card:
  - +15: the countdown and the alert move on;
  - Skip: the card goes between rests and no alert arrives;
  - Complete set: the card says "Set saved · It's logged when you open Workout Tracker, with
    your next rest."
  
  Open the app and the workout from Home: the set is logged at the time it was tapped
  ("Logged 1 set from the lock screen."), the rest is where the card said, and the card shows
  the workout again. Try +15, then Skip, then Complete set, all with the app killed: one set
  logged.
- [ ] **No buttons when there is nothing to do:** the workout paused (Pause in the workout); all
  sets done ("All sets done"); a past workout typed in after the fact (no card at all).
- [ ] **Readable and reachable:** check these on a dark and on a light lock screen (and with a
  bright wallpaper):
  - Complete set is yellow with black text on dark and gold with white text on light; +15 and
    Skip are grey;
  - the buttons are easy to hit (about 44 pt);
  - at Settings › Accessibility › Larger Text, the card's text doesn't push the buttons off the
    card;
  - with VoiceOver on, the buttons read "Complete set", "Add 15 seconds to the rest", "Skip the
    rest" and "End the rest".
- [ ] **The alert and the card agree:** at the end of a rest, tap the rest-over alert's Complete
  set (long-press the alert). The card follows with the next set and its rest. Then tap the
  card's Complete set: it logs the set after that one, never the same set again.
- [ ] **iOS 16.x** (if a device is at hand): the card shows with no buttons.

## P8 (part 4), review fixes: the Live Activity after two adversarial reviews

Covered by Dart tests and, for the first time, by native tests on the simulator: RunnerTests
(13 XCTest cases, `ios/RunnerTests/RunnerTests.swift`) hold the card's rules to Dart's and lay its
views out at every Dynamic Type size. Run them with no signing (after `flutter build ios
--simulator --debug --no-codesign`):

```
cd ios && xcodebuild test -workspace Runner.xcworkspace -scheme Runner \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' CODE_SIGNING_ALLOWED=NO \
  -parallel-testing-enabled NO -only-testing:RunnerTests
```

**Measured on the iPhone 17 Pro simulator (iOS 26.5), SwiftUI's own layout of the card's views
at the narrowest lock-screen width (343 pt), in both appearances and at all 12 text sizes** (the
lock screen gives a Live Activity at most 160 pt):

| Card | Default text | Largest (text stops growing at xLarge with buttons, xxLarge without) |
|---|---|---|
| Resting, four buttons, a superset pill | 148.7 pt | 149.0 pt (no progress bar above the default size) |
| Rest over (Complete set, Done) | 140.7 pt | 149.0 pt |
| Between rests (Complete set) | 140.7 pt | 149.0 pt |
| Resting, no buttons, a long name, two detail lines | 130.3 pt | 149.7 pt |
| Rest paused | 109.3 pt | 143.3 pt |
| All sets done | 122.7 pt | 143.3 pt |

- Every button is 48 pt high at every size (its own frame is the button): Complete set 115 × 48,
  −15, +15 and Skip 56 × 48 at the default size; the four fit side by side in 311 pt.
- The expanded Dynamic Island's bottom (the exercise, its set, the buttons; no progress bar with
  buttons) is 98.3 pt at the default size and 103.7 pt at most.

Left for the signed build and an iPhone on iOS 17 or later (these replace the "about 44 pt" and
"Larger Text" items of la-b-buttons' list):

- [ ] **−15 on the card** (Hevy's ±15): during a rest it takes 15 s off the countdown and the
  rest-over alert arrives 15 s sooner; with 15 s or less left it ends the rest (the card goes
  between rests with Complete set, no alert arrives), as −15 in the app does. With the app killed:
  the same, and opening the workout shows the rest where the card had it.
- [ ] **The workout's time under the rest:** while a rest counts down, the card shows "Workout
  32:10" under the countdown, ticking; between rests the big clock is the workout's.
- [ ] **The sizes on a phone match the table:** at the default text size and at Settings ›
  Accessibility › Larger Text at its biggest, in dark and light: the card is never cut off at the
  bottom (the buttons stay whole), the buttons are a comfortable 48 pt, and above xLarge the text
  stops growing on the card (the system's own limit for it may be lower).
- [ ] **+15 tapped just before the end with the app killed, opened just after it:** e.g. +15 at
  5 s left, open the app 5 s after the old end: the rest still counts down (10 s left, as the card
  says), and the alert arrives at the card's end.
- [ ] **A first set from the card with the app killed:** start a routine workout, log nothing, kill
  the app, tap Complete set on the card ("Set saved"), relaunch: the workout is still on Home, and
  opening it logs set 1 at the time it was tapped.
- [ ] **The switch off with a card kept from before:** kill the app mid-workout (its card stays),
  relaunch, turn Settings › Rest timer › Live Activity off without opening the workout: the card
  goes at once. Open the workout: no card. Turn it on: the card comes back.
- [ ] **Two open workouts:** with a card kept for workout B after a kill, open workout A: B's card
  goes and A's starts; there is never more than one card.

## P8 (part 4), after the simulator verification

Seen on the iPhone 17 Pro simulator (iOS 26.5; `docs/devices/la/`, decisions.md "P8 (part 4),
final verification"): the card in the Dynamic Island, on the lock screen and in the notification
centre, in dark and light, between rests, resting, rest over, minimised, the switch off, and
gone after Finish and Discard; the lock screen's +15, Complete set and Skip, with the app agreeing
on unlock. Still for the owner's iPhone:

- [ ] **The app keeps counting after an unlock:** log a set, lock the phone for 10 s, unlock: the
  rest bar and the workout's clock in the header keep ticking without touching the screen. (On the
  simulator the app stopped redrawing after an unlock until touched; a build from before the Live
  Activity does the same there, so it is expected to be the simulator's.)
- [ ] **The set's line is whole on the lock screen:** at the end of a rest the card reads "Time for
  set 2 · 6 × 95 kg" with the weight and its unit, not cut short, at the default text size.
- [ ] **−15 and Done on the lock screen** (the simulator run pressed +15, Skip and Complete set):
  −15 takes 15 s off the countdown and the app agrees; Done on a card that says "Rest over" ends
  the rest in the app.
- [ ] **Always-On display** (iPhone 14 Pro and later): with the phone dimmed, the card's clocks show
  minutes only ("9:--"), as iOS does for every timer; they show seconds again when it wakes.

## UX round 2 (chunk ux2-a-declutter): one home per action

Covered by widget tests (`decisions.md`, "UX round 2, chunk ux2-a-declutter", with the page-by-page
audit). On the owner's iPhone (release build) and a 360 dp Android phone:

- [ ] **Routines:** the header has one "+" (Android: the floating Create); it opens Create with
  Routine, Program, Starter plan, Folder and Shared routine, each with its line, and an X. No ⋯, no
  folder icon, no yellow "New program" / "New routine", no "Add a shared routine" under the list.
- [ ] **Empty groups:** a fresh install shows Routines ("Create a routine") then Programs ("Create
  a program", "Browse starter plans"); after a routine of your own, its panel goes and Programs'
  comes after your routines; after a program, Programs leads with no panel. At the largest text the
  buttons' labels wrap whole.
- [ ] **Builder:** the bar's "+" is the only Add once the routine has an exercise; a new routine
  has "Add exercises" under its name until it has one.
- [ ] **Workout:** the header's "+" is the only Add (no line above a freeform workout's first card,
  no button at the end of the list); at the largest text on a small phone the header has no "+":
  a freeform workout has "+ Add exercise" above its first card instead (none at the end), a
  routine's workout "Add exercise" at the end of the list.
- [ ] **Names:** Home's freeform button reads "Start freeform workout" (a Beginner's link too), the
  starter card "Browse starter plans", the picker's title "Starter plans", the first run's buttons
  "Start freeform workout", "Create a routine", "Browse starter plans".
- [ ] **Settings:** "Rate each set" is only in Settings › Training (and the workout's sheet).
- [ ] **VoiceOver / TalkBack:** Create's rows read "Program. Routines that take turns on Home, in
  order"; the headings Programs and Routines read as headings.
- [ ] **Owner: confirm** three judgement calls: the workout's one Add is the header's "+" (not the
  end of the list, Hevy's place; at the largest text on a small phone, above a freeform workout's
  first card or at the end of a routine's list); the drawer keeps "Exercise library" for the
  Routines tab's Exercises page (the tab's own label is "Exercises"); and the folder's "Add to …"
  sheet says "Create a routine", its ⋯ "Add a routine", as the empty folder's tile does.

## UX round 2 (chunk ux2-b-workout-bar): the workout-in-progress bar

Covered by widget tests (`test/widgets/workout_bar_test.dart`; `decisions.md`, "UX round 2, chunk
ux2-b-workout-bar"). On the owner's iPhone (release build) and a 360 dp Android phone:

- [ ] **The owner's question:** start a workout from Routines, tap the chevron at the top left with
  nothing logged. The tabs come back with the bar above the tab bar ("Push Day · 0:12 · No sets
  yet", "Resume ⌃", a red bin) and, the first time only, "Your workout keeps going. Tap to return."
  Tapping the bar opens the same workout.
- [ ] **Every tab:** Home, Routines (Routines and Exercises), History, Trends all show it; the
  workout screen and Settings never do; back from Settings it is there again. History has no badge.
- [ ] **Started over another screen:** Routines › Exercises › an exercise › History › a workout ›
  Repeat workout, then the chevron: the tabs come back (not the exercise page) with the bar.
- [ ] **Minimise, then tap at once:** tapping where the bar will be while the workout slides away
  opens nothing twice; the bar appears once the workout has gone and opens it.
- [ ] **Rest:** log a set, minimise: the bar counts the rest down ("Rest 1:24"), then "Rest over";
  the lock-screen countdown and the end alert still come; Resume shows the same rest.
- [ ] **Discard:** the bin opens a sheet with its X ("Discard Push Day?"); Discard workout takes
  the bar away with "Discarded Push Day." and Undo; Undo brings it back with its rest; letting the
  snackbar go deletes it (History shows nothing of it).
- [ ] **After a kill:** minimise a workout with a set, swipe the app away, open it: the bar shows the
  workout ("Started …" on another day; "Paused" after 30 minutes with nothing done). The same for a
  routine's workout with nothing logged, and a freeform one with exercises added but nothing
  logged ("No sets yet"; it opens with its exercises). Only a freeform workout with nothing in it
  at all is gone after a kill. A past workout (History's calendar) reads "Workout on Oct 3" on the
  bar and in its Discard sheet. Owner to confirm.
- [ ] **Keyboard and lists:** in Routines › Exercises, focusing the search hides the bar; every
  tab's list scrolls its last item above the bar; on Android the floating Create sits above it.
- [ ] **Large text and readers:** at the largest text on a small phone the bar is two short lines
  (the name; the time and the rest, or what is saved) with the up arrow, and the first minimise
  says "Your workout keeps going. Tap the bar to return." in a snackbar instead of a line in the
  bar; VoiceOver reads "Workout in progress, Push Day, 12 minutes, 3 sets saved",
  "Double tap to resume"; TalkBack says "Double tap to resume"; the bin reads "Discard workout".
- [ ] **Reduced motion:** with Reduce Motion / Remove animations on, the bar appears and goes
  without sliding.
- [ ] **Tablet:** beside the rail the bar sits alone at the bottom, centred under the content. With
  no workout open (Android with 3-button navigation), each tab's list still scrolls its last item
  clear of the system bar, and a short split-screen window's rail stops above it.
- [ ] **Integration test still to run on a device:** `p7b_folders_files_flow_test` with
  `P7B_SHOTS=true` (its shot-only steps: the backup that waits for a minimised workout, the shared
  routine opened from Files). Run and passing at the final verification (iPhone Air simulator, iOS
  26.5): the new `ux2_flow_test` (`DEMO_DATA=true`, `UX2_SHOTS=true`), `demo_script_test`,
  `p7_rest_flow_test`, `p7ab_flow_test`, `ux1_flow_test` and `p7b_folders_files_flow_test` (each
  with `DEMO_DATA=true`, without their own shots) and `onboarding_flow_test`.

**Checked at the final verification, on the iPhone Air simulator** (`decisions.md`, "UX round 2,
verification"; screenshots `docs/devices/ux2/air_dark_*`, `air_light_*`, and the same screens
before this round in `air_before_*`). Every box in UX round 2's two lists stays open, since each
also needs the owner's iPhone, a 360 dp Android, VoiceOver / TalkBack, large text or a kill. What
the simulator showed: the Routines page's one "+" and Create's five rows (each opening its screen
or sheet, each sheet with its X); the empty Programs panel going once a starter plan runs and back
once it is deleted; the builder's and the workout's one Add; the shared names; "Rate each set" only
in Training; and the owner's case: a Routines workout minimised with nothing logged kept on the bar
on Routines (both pages), Home, History and Trends, not over Settings, resumed by a tap, the rest
counting down on it, Discard's sheet, Undo, the discard made real, and Finish taking it away.

## p8b: timed and cardio sets, the hold timer, the keypad

On a phone (widget tests cover the rest):
- A hold (Leg Day's Plank in the demo): Start 0:45 hold, feel the heavy haptic at 0:45, Done logs the time held.
  Lock the phone mid-hold and come back: the time kept counting. Pause the workout: the hold stops with it.
- The keypad on a 360 dp Android phone and an iPhone SE at the largest text size; Next through two sets.
- A run: KM · TIME with the pace; mi when Settings is lb.
- KG header tap on a machine exercise: its weights in lb on the card, the dock and History.
- **The lock screen going dark while tapping the card's buttons (owner, 12 Oct)** is iOS's own lock-screen
  sleep: no API lets an app or its Live Activity keep the display on while the phone is locked. The tap is not
  lost (the card applies it, or keeps it for the app). Worth noting what the owner sees on 14 Pro and later
  (always-on display keeps the card dimmed).

## p8d: 5/3/1, GZCLP and Apple Health

- **HealthKit on the App ID.** The Runner target now has the `com.apple.developer.healthkit` entitlement. Xcode's
  automatic signing adds HealthKit to the App ID the first time it signs; if a device build says the profile
  lacks the entitlement, open Runner › Signing & Capabilities once (or add HealthKit to the App ID at
  developer.apple.com) and build again. App Store Connect: the privacy answers gain "Health & Fitness, used for
  app functionality, not linked to tracking" only if the switch is on; HealthKit apps need a privacy policy URL.
- On a phone: Settings › Apple Health › on, allow in the system sheet, finish a workout, and see it in the
  Health app (Browse › Activity › Workouts) as Traditional Strength Training with the right start and end.
  Finish a past workout: its time is the length you gave. Turn it off in Health › Sharing › Apps: the app's
  switch stays on but saves fail quietly (worth a look whether the switch should follow).
- **Health Connect (Android)**: add `androidx.health.connect:connect-client`, a `HealthConnectExporter` behind
  `HealthExporter`, the `WRITE_EXERCISE` permission with its rationale activity, and Play Console's health apps
  declaration form.
- 5/3/1 on a phone: start it with real maxes, do W1 Squat, check the 65/75/85% loads against the plates you
  have, and that the "+" set's reps are what you did.

## P9 on main and p9d (12 Oct)

Before a v7 build reaches anyone with an account (Omar runs these; nothing was deployed):
- [ ] **Rules first:** `firebase deploy --only firestore:rules -P workout-tracker-csen1114`
  (the `measurements` and `meta` collections). Then the two-phone checks listed under P9 above.
- [ ] **Legal pages:** replace `CONTACT_EMAIL` in `docs/legal/privacy.md` and
  `docs/legal/delete-account.md`, have them reviewed, run `python3 tool/legal/build_pages.py`,
  then `firebase deploy --only hosting -P workout-tracker-csen1114`. Check
  https://workout-tracker-csen1114.web.app/privacy and /delete-account on a phone, and put both
  addresses in Play Console (privacy policy, account deletion) and App Store Connect.
- [ ] **Deletion backstop (Blaze plan):** `cd functions && npm ci && npm test && cd .. &&
  firebase deploy --only functions -P workout-tracker-csen1114`. Then delete a test user in
  the console and see `users/{uid}` go.
- [ ] **Sync health weekly during the beta:** make a service account with Cloud Datastore
  Viewer only, keep its JSON outside the repo, then
  `cd tool/sync_health && npm ci && SYNC_HEALTH_CREDENTIALS=~/keys/wt-health.json npm run report`.
- [ ] **Owner's phone:** this build is schema v7. The upgrade from v6 keeps everything (tested
  from every earlier version), but take a backup file (Settings › Back up and restore) before
  installing it.

## Connect an AI app: the MCP server (ux3, 12 Oct)

Built and tested locally (functions/src/mcp, 9 server tests, the app's sync engine reading what it
writes); nothing is deployed. Omar runs these when he wants it live (Blaze plan, like the deletion
backstop):
- [ ] `cd functions && npm install && npm test` (there is no lockfile yet, so `npm ci` fails; commit
  the `package-lock.json` this makes). `npm run build` copies the app's exercise library into
  `functions/data/` and compiles.
- [ ] `firebase deploy --only functions:mcp,hosting -P workout-tracker-csen1114`. Hosting carries the
  rewrites that put `/mcp`, `/oauth/…` and `/.well-known/oauth-…` on
  https://workout-tracker-csen1114.web.app (OAuth discovery needs them at the site's root). The
  hosting deploy also publishes the legal pages, so do the `CONTACT_EMAIL` step above first.
- [ ] Check: `curl -i -X POST https://workout-tracker-csen1114.web.app/mcp` answers 401 with a
  `WWW-Authenticate: Bearer resource_metadata=…` header.
- [ ] In the app, set `McpConnect.enabled = true` (lib/services/cloud/mcp_pairing.dart) so Settings ›
  Data shows Connect an AI app, and build.
- [ ] Try it: in Claude (Settings › Connectors › Add custom connector) or ChatGPT (Settings ›
  Connectors, developer mode) add `https://workout-tracker-csen1114.web.app/mcp`; on the page it
  opens, type the code from the app's Connect an AI app › Get a code. Ask it to "plan a 3-day
  push/pull/legs in a folder"; sync the phone and see the routines.
- Locally, before deploying: `cd functions && npm run mcp:dev` serves it in memory on
  http://localhost:8787/mcp and prints a pairing code (for the MCP Inspector or Claude Code).

## Launch on both stores (owner, 12 Oct)

- [ ] **App Store Connect** (Motomart team): My Apps → + → New App, iOS, name
  "AGAIN: Workout Tracker Gym Log", bundle id `com.againgym.app` (register it first under
  Certificates, IDs & Profiles with App Groups `group.com.againgym.app`, HealthKit, Push not
  needed; and `com.againgym.app.RestTimerLive` for the Live Activity). Primary language English,
  Arabic added later. Then the API key in ~/.appstoreconnect can fill the rest.
- [ ] **Google Play Console**: Create app "AGAIN: Workout Tracker Gym Log", package
  `com.againgym.app`, free. Play App Signing on. The first AAB is uploaded by hand (internal or closed
  testing). A personal account created after Nov 2023 needs 12 testers opted in for 14 days before
  production.
- [ ] **Upload key**: `android/key.properties` + a keystore (see key.properties.example). Back the
  keystore up; then add its SHA-1 and Play App Signing's SHA-1 to the Firebase Android app
  (`firebase apps:android:sha:create 1:564199385688:android:ec87b8a89c9446578af82d <sha>`) and
  re-download google-services.json, or Google sign-in fails in store builds.
- [ ] **Your own phone**: the new id installs as a new app next to the old one. Move your workouts
  with Settings › Data › Back up to a file in the old app, then restore it in AGAIN.
- [x] **Store records created (12 Oct):** App Store Connect app id `6822027386` (Motomart/Masareefy
  team, SKU againgym-ios, bundle `com.againgym.app`; bundle ids registered through the API key:
  `26N4GWA245` app, `T5MRA75R8D` RestTimerLive). Google Play app `4972517986851638927` on the personal
  account (Omar Ahmed Fawzy), free; Play confirms a closed test is required before production.

## Launch, 13 Oct: what is left for Omar

- [x] `firebase deploy --only functions,hosting -P workout-tracker-csen1114` (Blaze is on since 13 Oct;
  deployed 13 Oct, both sites 200, /mcp 401 with OAuth metadata, deleteUserData active; Connect an AI
  app is on in the app).
  Publishes againgym.web.app and the old workout-tracker-csen1114.web.app (same pages), the AI
  connector (`mcp`) and `deleteUserData`. Then `curl -i -X POST https://againgym.web.app/mcp` → 401.
- [x] Firebase console → Authentication → Sign-in method → Apple → Enable (13 Oct) (iOS only, no Services ID).
- [x] Firebase → Project settings → General: display name and public-facing name "AGAIN" (13 Oct).
- [ ] **Shorebird (over-the-air updates), postponed by Omar on 13 Oct.** Installed at ~/.shorebird.
  To turn on: `~/.shorebird/bin/shorebird login`, then `shorebird init`, then build store releases
  with `shorebird release android -- --dart-define=PRO_SALES=off` or
  `shorebird release ios -- --dart-define=PRO_SALES=off` instead of `flutter build` (the flags
  after `--` go to Flutter, `shorebird patch` takes the same ones, and the config file of
  `docs/plan/store-setup.md` section 5 replaces `PRO_SALES=off` once Pro sells). Only builds made
  that way can be patched; anything shipped before needs a store update first.
- [ ] Play → App content → Content ratings (accepts IARC's terms).
- [ ] App Store Connect → App Privacy → Publish (filled 13 Oct; the button attests the answers).
- [x] App Review contact (Omar Amin, +201026944889, omaricoo2004@gmail.com, as Masareefy), notes, copyright "2026 Omar Amin" (13 Oct).
- [ ] New icon, then screenshots (Play phone, App Store 6.9") and Play's 1024×500 feature graphic.
- [ ] Play closed test: 12 testers opted in for 14 days, then apply for production.
- [ ] After build 2 replaces build 1 for testers: `firebase hosting:disable --site workout-tracker-csen1114` (build 1 still links there; the default site can't be deleted).

## Arabic (P8 l10n, 13 Oct)

- [ ] **A native speaker reads the Arabic.** `lib/l10n/ar_catalog.dart` (about 2,200 strings,
  written by Claude in Modern Standard Arabic with gym words Egyptians use: سكوات، دمبل، بار) and
  `lib/l10n/ar_exercises.dart`. Fix wording in `tool/l10n/ar/extra.json` (it overrides the
  batches), then `python3 tool/l10n/build_catalog.py`.
- [ ] **Look at it on a phone in Arabic** (Settings › Language › العربية), light and dark: a start
  to finish workout, the routine editor, Trends, Settings. The tests check words and overflow, not
  taste.
- [ ] **Store listings in Arabic** (Play and App Store): name "أجين: سجل تمارين الجيم" is decided;
  the description and screenshots follow once the Arabic is reviewed.
- Later: the exercise library's instructions and form cues in Arabic (876 exercises).

## Onboarding redesign (21 Oct)

- **Fresh install, on a small phone (iPhone SE size) and a large one, English and Arabic:** Welcome,
  the three questions and the plan page each fit without scrolling; both Welcome buttons show.
- **Reinstall with an account:** I already have an account › From your account › sign in: Welcome
  back, then Home with your routines, no questions. An empty account goes on to the questions.
- **Offline sign-in:** Welcome back offers Try again and Continue without it; back online, the
  question pages show "Your workouts are back".
- **Erase all data while signed in:** signed out, a fresh Welcome, nothing downloads back; signing in
  again restores the account.

## Coach foundation (plan 1, 4 Nov)

Nothing here is deployed yet (Omar runs these, in order). All commands use
`-P workout-tracker-csen1114`. Coach is invisible to everyone until the last two switches.

- [ ] **Tests first:** `npm --prefix functions test` and `npm --prefix tool/firestore_rules_test run test:emulator`.
- [ ] **Deploy the `coach` function:**
  `firebase deploy --only functions:coach,functions:deleteUserData -P workout-tracker-csen1114`
  (region europe-west1). `deleteUserData` is in the list because it changed too (it now ends the
  account's coach links); `functions:coach` alone would skip it. The first deploy asks to enable
  APIs; say yes.
- [ ] **Firestore rules and indexes:**
  `firebase deploy --only firestore:rules,firestore:indexes -P workout-tracker-csen1114`. Wait until
  the console (Firestore → Indexes) shows the new indexes as Enabled, not Building.
- [ ] **Storage rules:** `firebase deploy --only storage -P workout-tracker-csen1114`. The CLI asks to
  grant the Storage service agent access to Firestore (the rules read `coachLinks` across services):
  **approve it**, otherwise linked avatars are denied and the coach and client see initials only.
- [ ] **Hosting, both sites:** `firebase deploy --only hosting -P workout-tracker-csen1114` publishes
  `againgym` and `workout-tracker-csen1114` with the `/api/coach/**` rewrite (to `coach`) and the
  `/c/**` rewrite (to `docs/site/c/index.html`, the invite landing page). Check
  `curl -i -X POST https://againgym.web.app/api/coach/invites/preview` answers 401 (the function, not the hosting 404 page) and
  https://againgym.web.app/c/K7Q2MPX4 opens the invite page.
- [ ] **Remote Config:** Firebase console → Remote Config → add parameter `coach_enabled`, type
  Boolean, value `true` → Publish changes. **Publish it at least an hour before the demo:** a
  phone fetches at most every few minutes in a release build, but an older build (or one that is
  offline at launch) keeps its last value, so Coach may not appear at first. If it doesn't,
  reinstall the app or clear its data, then sign in again.
- [ ] **Allow the two demo accounts (both sides need it):** Firestore console → Start
  collection `coach_access` (then Add document) with the document ID set to the **UID** of the coach
  account (Authentication → Users → copy User UID), no fields needed (add `note`: string if you like).
  Add the second document for the client demo account the same way. Without the client's, the
  client never sees Coach. (The same list is the coach permission, so the client demo account also
  shows the Clients row in Settings; that's expected, not a bug.)
- [ ] **Try it on two phones** (coach account on phone A, client account on phone B, both signed in
  with Back up & sync on, both restarted once so Remote Config and the allow-list are read):
  1. A: Settings › Account › Profile: name, WhatsApp, gym, a photo; Save.
  2. A: Settings › Account › Clients › Invite: a code and QR show.
  3. B: Settings › Account › Coach › Scan code (or Enter code): the coach's name and photo show.
  4. B: Accept with body data off. B lands on Coach showing the coach and WhatsApp.
  5. A: the client appears in Clients within a moment.
  6. B: turn on "Body weight and InBody" (consent turns on with it).
  7. A: Clients › the client's menu › Remove. B: Coach flips to Scan code / Enter code, no error.
  8. Also: B ends coaching from Coach; a used or expired code shows its own line; airplane mode
     on Invite shows the offline line with Try again.

## Coach programs and progress (plan 2, 4 Nov)

Nothing here is deployed yet (Omar runs these, in order, after the plan 1 steps above). All
commands use `-P workout-tracker-csen1114`.

- [ ] **Tests first:** `npm --prefix functions test` and `npm --prefix tool/firestore_rules_test run test:emulator`.
- [ ] **Deploy the function** (the new routes and the template cleanup on account delete):
  `firebase deploy --only functions:coach,functions:deleteUserData -P workout-tracker-csen1114`
- [ ] **Optional: `functions:mcp`.** routines.ts and index.ts (`loadLibrary`) changed under it for
  the coach routes, with no behaviour change for the AI app; redeploy it with
  `firebase deploy --only functions:mcp -P workout-tracker-csen1114` when convenient, or leave it.
- [ ] **Rules and indexes:**
  `firebase deploy --only firestore:rules,firestore:indexes -P workout-tracker-csen1114`. Wait until
  the console (Firestore › Indexes) shows the `coachPrograms` index as Enabled, not Building:
  sends don't list until it is. The same deploy exempts the `days` field of `coachPrograms` and
  `templates` from indexing (Indexes › Single field › Exemptions lists both). The Clients row's
  reads (this week's sessions, the newest few sessions and programs, a program's days) use
  Firestore's automatic single-field indexes: no other index to wait for.
- [ ] **Check the route:** `curl -i -X POST https://againgym.web.app/api/coach/templates` answers 401
  (the function, not the hosting 404 page).
- [ ] **Try it on two phones** (coach on phone A, client on phone B, both signed in with Back up &
  sync on and on the allow-list):
  1. A: Clients › the client › Plan › Send a program › New program: add days from your routines,
     Send. A shows "Sent …" and the Plan line says it is waiting.
  2. B: Home shows "{coach} sent you …". Open, Start this program: "… is your plan." and the folder
     "From Coach {name}" holds the days.
  3. B: do day 1 (log a set, finish). A: Clients shows the week line ("1/3 workouts this week ·
     Last workout Today"); the client's page lists the workout with its set, and a second workout
     appears while the page is open. Plan says "Started on …".
  4. A: send a second version of the same program (Plan › Send a new version). B: the card offers
     the new version; Start: "Coach updated …".
  5. B: a new send, then Not now: the card goes away and the program doesn't start.
  6. B: with a workout in progress, Start is off ("Finish your workout first."); finish it and
     start works.
  7. B: Settings › Account › Coach: turn body data off. A: the Body tab stays and says "{name}
     hasn't shared body data."; turn it back on and the body data shows again.
  8. A: airplane mode on the client's page shows the offline line with Try again, no endless
     spinner; sending fails with "You're offline.". Reconnect: the page comes back by itself once
     a listener gets through, or at once with Try again, without the client doing anything.
  9. B: End coaching while A has the client's page open: A goes back to Clients with "You no longer
     coach this client.".
  10. Both phones in Arabic (Settings › Language): repeat steps 1–3 and 7. The Clients row, the
      client's page and its four tabs, the send sheet and the program card read in Arabic, right
      to left, with nothing cut off.
  11. B: Settings › Back up & sync off (erase the cloud copy). Then, in the Firebase console
      (Firestore › users › B's uid), no collection is left under it, `coachPrograms` included
      (only the head's `consent` record, which says backup was turned off).

**Owner STOP:** deploy the function, rules and index, then try the flow on two phones before plan 3.

## Coach notifications and invite links (plan 3, 5 Nov)

Nothing here is deployed yet (Omar runs these, in order, after the plan 1 and plan 2 steps above).
All commands use `-P workout-tracker-csen1114`. Steps 1 to 5 are owner-only STOPs (the Apple,
Firebase and Play consoles, and the deploy): pushes and invite links do nothing on a phone until they
are done.

- [ ] **1. STOP, Apple Developer:** on App ID `com.againgym.app` (team `7CSS4WLJ7Y`) turn on **Push
  Notifications** and **Associated Domains**; let Xcode's automatic signing regenerate the profiles
  (or regenerate them by hand), for Runner only.
- [ ] **2. STOP, APNs key:** Apple Developer › Keys › new key with Apple Push Notifications service
  (.p8); Firebase console › Project settings › Cloud Messaging › Apple app configuration › upload
  it with its Key ID and Team ID `7CSS4WLJ7Y` (development and production share it).
- [ ] **3. STOP, Android fingerprints:** Play Console › Test and release › App integrity › App signing:
  copy the **app signing key** SHA-256 and the **upload key** SHA-256 into
  `docs/site/app-links/assetlinks.json` (`AA:BB:…` upper case), run
  `flutter test test/cloud/app_links_config_test.dart`, commit. For a debug build on a test
  phone, also add the SHA-256 of
  `keytool -list -v -keystore ~/.android/debug.keystore -alias androiddebugkey -storepass android`
  (remove it before release).
- [ ] **4. Firebase Cloud Messaging API (V1):** check it is enabled (Google Cloud console › APIs ›
  Firebase Cloud Messaging API) for `workout-tracker-csen1114`.
- [ ] **5. STOP, Deploy:**
  `firebase deploy --only functions:coach,functions:deleteUserData,functions:coachLinkPush,functions:coachProgramPush,functions:coachWorkoutPush -P workout-tracker-csen1114`,
  then `firebase deploy --only firestore:rules,firestore:indexes,hosting -P workout-tracker-csen1114`.
  `firestore:indexes` also turns on the two TTL policies declared in `firestore.indexes.json`
  (no console click): `coach_pushes.expireAt` (each trigger send writes one small claim, no names,
  only the link id, so a retried trigger never pushes twice; deleted 30 days on) and
  `coachEvents.at` (the phone's finished-workout events, deleted a day or so after they are
  written). Check Firestore › Time-to-live lists both as Active (it can take a few minutes).
  Account deletion already removes a deleted account's claims and events.
- [ ] **6. Check hosting:** `curl -sI https://againgym.web.app/.well-known/apple-app-site-association`
  answers 200 with `content-type: application/json` and no redirect; the same for
  `/.well-known/assetlinks.json`; Apple's CDN copy
  `https://app-site-association.cdn-apple.com/a/v1/againgym.web.app` shows `/c/*` (it can take a
  day); `https://digitalassetlinks.googleapis.com/v1/statements:list?source.web.site=https://againgym.web.app&relation=delegate_permission/common.handle_all_urls`
  lists `com.againgym.app`.
- [ ] **7. Two phones** (coach A, client B, both on `coach_access`), each in foreground, background and
  closed (swiped away): B accepts → A's push; A sends a program → B's push opens the preview;
  A turns on PR pushes, B finishes a workout with a PR → one push on A that opens the workout;
  B ends coaching → A's push opens Clients. Also: the permission prompt shows after accept (B)
  and on the first invite (A), not at launch; B's phone in Arabic gets Arabic copy; airplane mode
  on B during the workout, then online: one push, after the sync.
  Then, on a phone with Coach **off** (never turned on): the rest-timer alert still shows and
  sounds with the app open, and with the app closed its **Complete set** button from the
  notification still logs the set (`firebase_messaging` now sits in front of the notification
  delegate, `AppDelegate.swift`). And on iOS, with the app swiped away, tap a coach push: it cold
  starts on the right screen (the preview, the workout, Clients).
- [ ] **8. Invite links:** on Android `adb shell pm get-app-links com.againgym.app` shows
  `againgym.web.app: verified`; a link tapped in WhatsApp or Notes opens the accept screen with
  the code on both platforms (installed), and the web page (not installed).

**Owner STOP:** steps 1 to 6, then the two-phone check (7 and 8), before plan 4.

## Coach check-ins, shared photos and PDF import (plan 4, 6 Nov)

Nothing here is deployed yet (Omar runs these, in order, after the plan 1 to plan 3 steps above).
All commands use `-P workout-tracker-csen1114`. Steps 1 to 4 are owner-only STOPs: check-ins,
shared photos and imports do nothing on a phone until they are done.

- [ ] **1. STOP, Gemini key:** Google AI Studio (or Google Cloud console › APIs › Generative Language
  API) in a project with billing: create an API key restricted to the Generative Language API, then
  `firebase functions:secrets:set GEMINI_API_KEY -P workout-tracker-csen1114`. Without it the
  `coachImport` deploy fails.
- [ ] **2. STOP, model:** put `IMPORT_MODEL=<the Gemini Flash model id from AI Studio's model list>` in
  `functions/.env` (the spec's Gemini 3.8 Flash; a `models/` prefix is accepted); empty keeps
  imports off (the app shows its server-error line).
- [ ] **3. STOP, PDF test (spec "Decided later"):** 3–5 real coach PDFs, one Arabic, one scanned, one
  near 14 MB: each imports in under 50 s of model time with the right days and exercises. Send the
  near-14 MB one from a phone on mobile data, **through the app** (it posts to
  `https://againgym.web.app/api/coach/import`, Hosting's rewrite to `coachImport`, not to the
  function's own URL; the PDF goes base64 in JSON, so a 14 MB file is a request of about 19 MB):
  Hosting's request-body limit for a rewrite is not verified, and neither is
  whether its 60 s counts the upload (the app waits `importTimeoutFor(bytes)`: 65 s plus 1 s per
  256 KB). If it is refused or times out at Hosting, note the size that works. Write the result,
  and any provider change, in `docs/plan/decisions.md`.
- [ ] **4. STOP, Deploy:**
  `firebase deploy --only functions:coach,functions:coachImport,functions:deleteUserData,functions:coachLinkPush,functions:coachProgramPush,functions:coachWorkoutPush,functions:coachCheckinRequestPush,functions:coachCheckinPush,functions:coachCheckinSchedule -P workout-tracker-csen1114`
  (every coach export in `functions/src/index.ts`; `coachProgramPush` and `coachWorkoutPush` share
  the changed `triggers.ts`), then
  `firebase deploy --only firestore:rules,firestore:indexes,storage,hosting -P workout-tracker-csen1114`
  (hosting carries the `/api/coach/import` rewrite, ahead of `/api/coach/**`). Check: Cloud
  Scheduler lists the `coachCheckinSchedule` job, every 15 minutes, in `europe-west1` (the deploy
  enables the Cloud Scheduler API on Blaze); `coachLinkPush` shows "Retry on failure" in the
  Functions console; Firestore › Indexes shows the `checkinRequests (linkId, createdAt desc)` and
  `checkins (linkId, submittedAt desc)` indexes as Enabled. The phone's photos-shared events are
  `coachEvents` documents, so the existing `coachEvents.at` TTL policy deletes them too.
- [ ] **5. Two phones** (coach A, client B, both on `coach_access`): A asks now for photos and
  weight → B's push opens the Check-in screen; B answers with the app closed midway (the draft comes
  back) → A's push opens the review; A sets a repeat a few minutes ahead in B's zone → B's push at
  that local time; no answer → a reminder 2 days later (or move the request's `dueAt` and the
  link's `checkinRemindAt` back in the console); B shares and unshares a gallery photo with photo
  backup off, then on; B ends coaching → A's grid is empty. B's phone in Arabic gets Arabic copy.
- [ ] **6. Import:** A imports one of step 3's PDFs on B's client page (Plan › Send a program ›
  Import a PDF), checks it, opens it in the editor and sends it; B starts it.

Known gaps, not blockers: the coach's `coach.sent.*`, `coach.import.*` and `coach.import.pending.*`
preferences stay on the coach's phone after a link ends; imports running at the same time can pass
the 100-a-month allowance by up to `coachImport`'s `maxInstances` (5). Both are in
`docs/plan/coach.md` §1.4.

**Owner STOP:** steps 1 to 4, then the two-phone check (5 and 6), before plan 5.

## Coach: everything left for Omar, plans 1–4 in one list (6 Nov)

Plans 1–4 are built and reviewed on `coach-client` (last commit `bb73662`; flutter 5417, functions
252, rules emulator 107, analyze clean). **Nothing is pushed, deployed or merged.** Plan 5 (comments,
form-check videos, nutrition targets, paid-until, flags: spec §14 steps 8–9) is written
(`docs/superpowers/plans/2026-11-06-coach-5-comments-nutrition.md`) but **not built**; it is inside
the 15 December cut line. Since nothing has been deployed, the deploys of the four sections above
collapse into one pass (step D). The plan sections above keep the detailed two-phone checks; this
list is the order to do it all in. All commands use `-P workout-tracker-csen1114`.

**A. Git**
- [ ] Push `coach-client` (it is local only), and open a PR into `main` when you want the review there.

**B. Accounts and consoles (no code)**
- [ ] **Apple Developer:** App ID `com.againgym.app` → turn on Push Notifications and Associated Domains; regenerate the Runner profiles (plan 3 step 1).
- [ ] **APNs key:** new .p8 with APNs → upload to Firebase › Cloud Messaging with its Key ID and team `7CSS4WLJ7Y` (plan 3 step 2).
- [ ] **Android fingerprints:** Play Console app-signing and upload SHA-256 into `docs/site/app-links/assetlinks.json`, run `flutter test test/cloud/app_links_config_test.dart`, commit (plan 3 step 3).
- [ ] **FCM API (V1)** enabled for the project (plan 3 step 4).
- [ ] **Gemini key:** AI Studio key restricted to the Generative Language API → `firebase functions:secrets:set GEMINI_API_KEY -P workout-tracker-csen1114` (plan 4 step 1). Without it the `coachImport` deploy fails.
- [ ] **Import model:** `IMPORT_MODEL=<Gemini Flash id>` in `functions/.env`; empty keeps imports off (plan 4 step 2).

**C. Tests before deploying**
- [ ] `npm --prefix functions test` and `npm --prefix tool/firestore_rules_test run test:emulator`.

**D. One deploy pass (covers plans 1–4)**
- [ ] Functions:
  `firebase deploy --only functions:coach,functions:coachImport,functions:deleteUserData,functions:coachLinkPush,functions:coachProgramPush,functions:coachWorkoutPush,functions:coachCheckinRequestPush,functions:coachCheckinPush,functions:coachCheckinSchedule -P workout-tracker-csen1114`
  (say yes to enabling APIs, Cloud Scheduler included). Optional: `functions:mcp` (plan 2; no behaviour change).
- [ ] Rules, indexes, storage, hosting:
  `firebase deploy --only firestore:rules,firestore:indexes,storage,hosting -P workout-tracker-csen1114`.
  **Approve** the prompt granting the Storage service agent access to Firestore (plan 1), or linked avatars and shared photos are denied.
- [ ] Check after deploy:
  - Firestore › Indexes: every new index Enabled (`coachPrograms`, `checkinRequests (linkId, createdAt desc)`, `checkins (linkId, submittedAt desc)`).
  - Firestore › Time-to-live: `coach_pushes.expireAt` and `coachEvents.at` Active.
  - Cloud Scheduler: `coachCheckinSchedule` every 15 min in `europe-west1`.
  - Functions console: `coachLinkPush` shows "Retry on failure".
  - `curl -i -X POST https://againgym.web.app/api/coach/invites/preview` → 401; `https://againgym.web.app/c/K7Q2MPX4` opens the invite page.
  - `.well-known/apple-app-site-association` and `assetlinks.json` answer 200 JSON, no redirect (plan 3 step 6).

**E. Turn Coach on for the demo accounts**
- [ ] Remote Config `coach_enabled` = true, published at least an hour before any demo.
- [ ] Firestore `coach_access/{uid}` for the coach account **and** the client account.

**F. Real-world checks (two phones, coach A and client B)**
- [ ] Plan 1 flow: profile, invite, scan/enter code, accept, body data, remove, end (plan 1 section).
- [ ] Plan 2 flow: send a program, start it, live progress, versions, offline, end, Arabic (plan 2 section, steps 1–11).
- [ ] Plan 3 flow: pushes in foreground, background and closed; cold-start taps on iOS; invite links verified on Android; **with Coach off, the rest-timer alert and its Complete set button still work** (plan 3 steps 7–8).
- [ ] Plan 4 PDF test: 3–5 real coach PDFs (one Arabic, one scanned, one near 14 MB sent **through the app** on mobile data, via the againgym.web.app rewrite); write the result in `docs/plan/decisions.md` (plan 4 step 3).
- [ ] Plan 4 flow: check-in asked, answered with the app closed midway, reviewed; a repeat in B's zone; a reminder; share and unshare a photo with photo backup off then on; end coaching empties A's grid; Arabic (plan 4 steps 5–6).
- [ ] New in the plan 4 final fixes, worth one look each:
  - Sign in on a second phone while the account has body data on: it stays on and check-in weights stay.
  - On a free account, Send on a phone that isn't the backed-up one is refused with its line and the draft kept.

**G. Wording and docs (owner decisions)**
- [ ] Check the Arabic word "متابعات" for check-ins.
- [ ] Gemini prompt rules speak as the lifter ("from my history"): keep, or reword on both sides (`AiRoutinePrompt.formatRules()` and `functions/src/coach/import_prompt.ts`, kept equal by a test).
- [ ] Arabic catalog drift (~1413 keys, older than the coach work): run `tool/l10n/build_catalog.py` and its check as a separate cleanup, then review the diff.

**H. Before a closed beta with real trainers (not needed for the demo)**
- [ ] `docs/legal/privacy.md`: a coaching section. It still says photos upload "only" with their switch on, but shared and check-in photos upload (shrunk, no location) with it off; and name Google's Gemini API as the processor of imported PDFs after checking its retention and training terms (`docs/plan/coach.md` §1.4).
- [ ] Known gaps, accepted (`docs/plan/coach.md` §1.4): the coach's `coach.sent.*` / `coach.import.*` prefs stay on the phone after a link ends; parallel imports can pass 100 a month by at most 5.
- [ ] Workouts logged on a phone that isn't the backed-up one (free accounts, no live sync) still don't reach the coach (plan 3 behaviour).
- [ ] Spec step 10 (the Coach plan in RevenueCat, promotional Pro, limits) comes after the demo.

**I. Plan 5, when there is usage for it**
- [ ] Run its pre-flight and build it (subagent-driven, as plans 1–4). Rule first on the five points the plan's author raised: videos written straight to Firestore (not synced); retention extras (60 days unopened, 7 days after unpin, cleared on link end); `coaches/{uid}.videoBytes`; "By Friday" on a Saturday-start week; comment rules that don't check the author.

## AI Exercise Form Critique (Slice 1, 9 Dec)

Source: `functions/src/form/check.ts`, `functions/src/form/gemini.ts`, `functions/src/form/prompt.ts`, `firebase.json`, `functions/.env.workout-tracker-csen1114`.

**What changes in Firebase (`workout-tracker-csen1114`):**
- [ ] **Cloud Function (`functions:formCheck`):** New 2nd-gen `onRequest` function in `europe-west1` (Node 22, `1GiB` memory, `timeoutSeconds: 120`, `concurrency: 1`, `maxInstances: 5`), using existing secret `GEMINI_API_KEY` and `FORM_CHECK_MODEL=gemini-2.5-flash,gemini-3.5-flash` from `functions/.env.workout-tracker-csen1114`.
- [ ] **Firebase Hosting (`hosting`):** Adds `/api/form/check` → `formCheck` (`europe-west1`) rewrite to both `againgym` and `workout-tracker-csen1114` sites in `firebase.json`.
- [ ] **Untouched:** Firestore rules/indexes, Cloud Storage, and existing functions (`mcp`, `coach`, `coachImport`, `deleteUserData`, triggers) are not modified when deploying `--only functions:formCheck,hosting`.

**Limits & guardrails to avoid charges:**
- **Spark vs. Blaze:** Firebase Cloud Functions require the **Blaze** plan (Spark rejects all function deploys).
- **Code-enforced caps (Slice 1):**
  - `maxInstances: 5` and `concurrency: 1` (at most 5 concurrent requests across all users).
  - `timeoutSeconds: 120`, `modelDeadlineMs: 50_000`, `tryMs: 25_000`.
  - Pre-Gemini request validation: Firebase ID token required (`401 signedOut`), valid MP4 `ftyp` header (`400 notAVideo`), `<= 12 MB` (`413 videoTooLarge`), `<= 30 s` (`400 videoTooLong`).
  - Instant kill switch: set `FORM_CHECK_MODEL=` (empty) in `functions/.env.workout-tracker-csen1114` and redeploy (`503 formCheckOff`).
- **Gemini Free Tier (`GEMINI_API_KEY`):** Calls Google AI Studio (`generativelanguage.googleapis.com`) directly via `fetch` (zero Vertex AI billing). Keep `GEMINI_API_KEY` on an unbilled Google AI Studio project so rate limits return `429` rather than charges.
- **Blaze free monthly allowances & hidden-cost check:**
  - Cloud Functions free tier: `2,000,000` invocations/mo, `400,000` GB-s/mo, `200,000` CPU-s/mo, `5 GB` egress/mo. Hosting free tier: `10 GB` storage, `360 MB/day` transfer.
  - **Artifact Registry (`0.5 GB` free/mo):** Cloud Functions v2 deploys store Docker build images in Artifact Registry (`europe-west1`, `gcf-artifacts`). Delete old image versions in Google Cloud Console → Artifact Registry (or set a cleanup policy) so storage stays under `0.5 GB` (excess is ~\$0.10/GB/mo).
  - **Billing safety:** Set a \$1 budget alert in Google Cloud Console → Billing → Budgets & alerts before testing.
- **Slice 2 planned per-user quota (not active yet in Slice 1):** `5/day` and `30/month` (UTC) per `uid` in `form_check_usage/{uid}`.

**Deploy & verify (without global Firebase CLI install, `npx` works via Node 22):**
- [ ] `npx firebase-tools login`
- [ ] Ensure `GEMINI_API_KEY` exists in Firebase Secrets (`npx firebase-tools functions:secrets:access GEMINI_API_KEY -P workout-tracker-csen1114`, or `secrets:set` if missing).
- [ ] `npx firebase-tools deploy --only functions:formCheck,hosting -P workout-tracker-csen1114`
- [ ] Verify rewrite: `curl -i -X POST https://againgym.web.app/api/form/check` → `401 {"error":"signedOut"}`.

**Local testing without pushing to Firebase (\$0, no Blaze plan or IAM permissions needed):**
- **How it works:** `functions/src/form/dev.ts` runs `handleFormCheck` locally on `0.0.0.0:8788` using your own Google AI Studio Free Tier `GEMINI_API_KEY` and `FORM_CHECK_MODEL` from `functions/.env.workout-tracker-csen1114`. In the Flutter app, `--dart-define=FORM_CHECK_ORIGIN=...` overrides `FormCheckApi.defaultOrigin` (omitting it falls back to `https://againgym.web.app` with real Firebase Auth required). Debug Android builds allow local `http://` via `android/app/src/debug/AndroidManifest.xml` (`usesCleartextTraffic="true"`).
- **1. Start the local server (Terminal 1, PowerShell):**
  ```powershell
  $env:GEMINI_API_KEY="<your-ai-studio-key>"
  npm.cmd --prefix functions run form:dev
  ```
  (Note: if `npm` is blocked by PowerShell script policy, use `npm.cmd` or `node --experimental-strip-types functions/src/form/dev.ts`.)
- **2. Launch the app against the local server (Terminal 2):**
  - **Android emulator:**
    ```powershell
    flutter run --dart-define=FORM_CHECK_ORIGIN=http://10.0.2.2:8788
    ```
  - **Android physical phone over USB (`adb reverse`):**
    ```powershell
    adb reverse tcp:8788 tcp:8788
    flutter run --dart-define=FORM_CHECK_ORIGIN=http://localhost:8788
    ```
  - **Physical phone on the same Wi-Fi:** use the LAN URL printed by `form:dev`:
    ```powershell
    flutter run --dart-define=FORM_CHECK_ORIGIN=http://<YOUR_PC_LAN_IP>:8788
    ```
- **3. Test in the app:** Drag-and-drop or copy a 5–25s `.mp4` clip onto the emulator/phone, open any exercise → **How to** → **Check my form** → **Pick video from library**.
- **4. Stop when done:** Press `q` in the `flutter run` terminal and `Ctrl+C` in the `form:dev` terminal. Never commit your `GEMINI_API_KEY` into any file.
