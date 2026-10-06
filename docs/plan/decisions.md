# Decisions log

Judgement calls made while implementing the roadmap. Append, newest last.

---

## P9 groundwork, chunk cloud-a-firebase: wiring the real Firebase project

Built on branch `cloud-groundwork` (worktree `workout_tracker-cloud`), in parallel with
P0-P1 on `main`. Shared files were touched as little as possible: `main.dart` (an import,
three lines and one provider), `pubspec.yaml` (four dependencies) and `.gitignore`.

**Packages** (each one is needed for P9 accounts and sync; versions are the latest that
resolve on Flutter 3.47.6 / Dart 3.13.5, and `flutter pub outdated` shows every direct
dependency up to date):

| Package | Version | Why |
|---|---|---|
| `firebase_core` | ^4.15.0 | Required by every Firebase plugin |
| `firebase_auth` | ^6.7.0 | Optional account: Google and email/password (money.md §3.3) |
| `cloud_firestore` | ^6.10.0 | The cloud copy that the outbox sync pushes to and pulls from (§3.5-3.6) |
| `google_sign_in` | ^7.2.0 | Google is the main sign-in provider (most users in Egypt are on Android) |

`sign_in_with_apple`, `connectivity_plus` and `url_launcher` (also in §3.3) were not added
yet. Each one comes with the chunk that first uses it, and Apple sign-in needs an Apple
Developer account (see manual-steps.md).

**Generated config.** `flutterfire configure` (CLI 1.4.1) for project
`workout-tracker-csen1114` created `lib/firebase_options.dart`,
`android/app/google-services.json`, `ios/Runner/GoogleService-Info.plist` and the
`flutter` section of `firebase.json`. It also added the plist to the Runner target in
`project.pbxproj` and the `com.google.gms.google-services` 4.4.4 Gradle plugin in
`android/settings.gradle.kts` and `android/app/build.gradle.kts`. Nothing else in Gradle
had to change: Flutter's default minSdk is 24 (Firebase needs 23), and the iOS target is
already 15.0. iOS plugins come in through Swift Package Manager, so the Podfile is
unchanged.

**Google sign-in on Android.** The debug keystore's SHA-1 and SHA-256 are registered on
the Android app (`1:564199385688:android:8f873870b6c14ad58af82d`). The
`google-services.json` downloaded afterwards has the Android OAuth client
(`client_type 1`), and the Gradle plugin generates `default_web_client_id`, which
`google_sign_in` 7 passes to Credential Manager. `GoogleService-Info.plist` was downloaded
again too (it gained `ANDROID_CLIENT_ID`). Release keys are a manual step.

**Google sign-in on iOS.** `Info.plist` has `GIDClientID` (the iOS `CLIENT_ID`) and a
`CFBundleURLTypes` entry with `REVERSED_CLIENT_ID`. With `GIDClientID` in the plist,
`GoogleSignIn.instance.initialize()` works without a client id in Dart.

**Starting Firebase without blocking launch** (`lib/cloud/cloud_bootstrap.dart`).
- `CloudBootstrap.start()` runs at the top of `main()` and is not awaited, so it overlaps
  with opening SQLite and costs launch nothing.
- It never throws. A missing platform config, a broken plist or a missing native plugin
  sets `status = unavailable` and keeps the error for diagnostics. The app then runs as
  it does today, with no cloud.
- A 10 s timeout reports unavailable. If the start finishes later, the status flips to
  ready, so later callers still get the cloud.
- Code that uses Firebase (the account and sync chunks) reads `CloudBootstrap` through
  Provider and awaits `cloud.ready` before its first call.
- Firestore's own offline cache is switched off (`persistenceEnabled: false`) right after
  `initializeApp`, because it must be set before the first Firestore call. SQLite is the
  source of truth and the outbox already makes writes durable (money.md §3.5), so the
  cache would only hold a second copy of the user's data.

**Security rules (`firestore.rules`, deployed).** They follow the money.md §3.5 sketch,
with these changes:
- **Deny by default.** Only `users/{uid}` and `users/{uid}/{collection}/{docId}` match.
  Every `allow` starts with `request.auth.uid == userId`.
- **Owned paths are one level deep, with a fixed list of collections:** `routines`,
  `sessions`, `sets`, `exercises`, `goals`, `programs` and `meta`. The task brief called
  for `users/{userId}/{document=**}`; this is stricter on purpose, and deeper paths are
  denied.
  - `programs` is added because of critic issue E8.
  - A new collection has to be added to `syncedCollection()` and redeployed.
- **Hard deletes are allowed** anywhere under the user's tree, for account deletion
  (§3.3). Sync itself writes tombstones.
- **Every entity write is stamped:**
  - `updatedAt` is an int ≥ 0 and at most one day ahead of the server clock. That is the
    same clamp the pull applies (§3.6 step 7). Without it, a phone with its clock set to
    2030 would win every last-writer-wins comparison for good.
  - `serverUpdatedAt == request.time`.
  - `deviceId` is a string of 1-64 characters, and `deleted` is a bool.
  - The id is at most 128 characters, and a document has at most 64 fields.
- **Updates must be newer or equal** (`notStale`); an equal value keeps retries
  idempotent. **Tombstones are final**, and a tombstone may carry only the four
  bookkeeping fields, so deleted workout data doesn't stay in the cloud.
- **The head document `users/{uid}` is type-checked:**
  - `displayName` ≤ 100 characters; `createdAt` is an int;
  - `consent` has only `cloudAt`, `bodyDataAt` and `version`;
  - `proPreviewStartedAt` is an int that can be set once;
  - `lastWriteDevice` ≤ 64 characters;
  - `lastWriteAt` must equal the server time whenever it changes. E7's pull-skip check
    compares it with the locally stored `lastPulledHeadAt`, so it can't be a client value.
- **Contract for the sync chunk:**
  - Write entity documents with `set()` and no merge.
  - Times from the client are epoch-ms ints; server times use
    `FieldValue.serverTimestamp()`.
  - A clock more than a day ahead gets `permission-denied`, which has to be shown, not
    dropped silently.

**Indexes.** None are needed. The pull's cursor query
(`where serverUpdatedAt > c orderBy serverUpdatedAt`) uses a single field, and Firestore
indexes single fields automatically. `firestore.indexes.json` is deployed empty, which
matches the live project (it had no indexes, so the deploy removed nothing).

**Rules tests** (`tool/firestore_rules_test/`, 17 tests). They use `node:test`,
`@firebase/rules-unit-testing` 5.0.2 and `firebase` 12.19.0, all dev-only and never
shipped, against the Firestore emulator on a `demo-` project. Run them with
`npm --prefix tool/firestore_rules_test run test:emulator`, which needs Java 21 or later.
They sit outside `flutter test` because they are JavaScript (money.md §3.12). Flutter-side
guards:
- `test/cloud/firebase_config_test.dart` fails if the options, `google-services.json`,
  the plists, the bundle and application ids, or `firebase.json` drift apart, or if any
  rule loses its owner check.
- `test/cloud/cloud_bootstrap_test.dart` covers the never-blocking start.

**Other choices**
- `.firebaserc` makes `workout-tracker-csen1114` the default project. The CLI is also
  signed in to other projects, and this keeps a bare `firebase deploy` from going to one
  of them.
- The Firebase API keys in the generated files are project identifiers, not secrets.
  Access is controlled by the rules. Restricting the keys is a manual console step.
- The iOS build resolved `firebase-ios-sdk` 12.19.0 through Swift Package Manager. Xcode
  wrote matching `Package.resolved` files under `ios/Runner.xcworkspace/xcshareddata/swiftpm/`
  and `ios/Runner.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/`. Commit them, so
  every build uses the same native SDK versions.
- `firebase_core` and `firebase_auth` still apply the Kotlin Gradle Plugin. Flutter warns
  that a future version will refuse this. The debug APK builds today; upgrade the plugins
  when FlutterFire moves to built-in Kotlin.
- `docs/plan/hevy-reference.md` has uncommitted changes that this chunk did not make. The
  same edit is in the `main` worktree, so it came from outside this chunk. It was left
  alone.

---

## P9 groundwork, chunk cloud-b-auth: the optional account

Built on `cloud-groundwork`. No shared file was touched: `main.dart`, `app.dart`,
`pubspec.yaml` and `settings_screen.dart` are unchanged, and no package was added.
Everything is in new files:

| File | What it holds |
|---|---|
| `lib/services/cloud/auth_service.dart` | `AuthService` interface, `AccountUser`, `AuthErrorCode`, `AuthFailure` |
| `lib/services/cloud/firebase_auth_service.dart` | `FirebaseAuthService` (Firebase Auth + `google_sign_in` 7) |
| `lib/services/cloud/fake_auth_service.dart` | `FakeAuthService`, `FakeCloudDataEraser` (tests, builds without Firebase) |
| `lib/services/cloud/cloud_data_eraser.dart` | `CloudDataEraser`, `FirestoreDataEraser` (deletion erases the cloud copy) |
| `lib/services/cloud/cloud_consent.dart` | `CloudConsent` and its prefs store |
| `lib/state/account_controller.dart` | `AccountController` (ChangeNotifier): status, busy task, friendly errors, consent, deletion |
| `lib/screens/account_screen.dart` | `/account`: sign in, create account, forgot password, Google, signed-in view, delete |
| `lib/widgets/cloud_consent_panel.dart`, `lib/widgets/google_mark.dart` | Consent text and the Google "G", reusable by the later consent screen |

**Paths.** The brief named `lib/services/cloud/` for the service, so the account code lives
there even though chunk A put `CloudBootstrap` in `lib/cloud/`. Moving either is a rename
only; nothing else depends on the folder.

**One error type.** Every `AuthService` method throws only `AuthFailure` with an
`AuthErrorCode`. `FirebaseAuthService` maps Firebase codes (kebab-case and the REST
layer's `INVALID_LOGIN_CREDENTIALS` form), `GoogleSignInException` codes and
`PlatformException`s onto it. `AccountController.messageFor` turns each code into one
sentence with no provider jargon; a test checks every code has text. Closing the Google
sheet is `cancelled` and shows nothing.

**Email enumeration protection is assumed on** (Firebase's default for new projects):
wrong password and unknown email give the same message, and "Forgot password?" always
says "If {email} has an account, a reset link is on its way." The fake behaves the same
way, so tests can't depend on revealing accounts.

**Passwords.** New accounts need 8 characters (money.md §3.3); sign-in accepts any
non-empty password, because Firebase's own minimum is 6 and older accounts may be
shorter. There is no "confirm password" field: the show/hide toggle covers typos and
"Forgot password?" covers the rest. The name on sign-up is optional (data minimisation).
Password fields now use autofill hints (`password` / `newPassword`), since the account
is real; the old local-only screen avoided them.

**Verification** is sent on sign-up and never blocks backup. The signed-in view offers
"Resend email" and "I've verified" (a reload), as money.md asks.

**Google linking** (money.md §3.3). A Google sign-in for an email that already has a
password account fails with `account-exists-with-different-credential`. The service
keeps the Google credential; the screen switches to "Sign in" with the email filled in
and says Google will be linked; after the password sign-in the credential is linked with
`linkWithCredential`. A failed link is logged and does not fail the sign-in.

**Consent before any sign-in** (PDPL/GDPR basics, money.md §3.9). An account exists only
to back up, so every way in (Google, create account, sign in) needs the tick first:
- the text says what is stored, that Google Firebase keeps it on servers in the EU, that
  it is never sold or used for ads, and how to erase it;
- an explicit checkbox for workout data, worded as possibly health data;
- a separate body-data switch (height, weight), off by default and disabled until the
  main box is ticked.
The panel does not say where Firebase Authentication itself processes data, because that
was not verified; the privacy policy (manual step) has to.

It is stored on the device as `consent.version`, `consent.cloudAt` and
`consent.bodyDataAt` (epoch ms), with `CloudConsent.currentVersion = 1`; bumping the
version asks everyone again. `toFirestore()` returns exactly the
`{cloudAt, bodyDataAt, version}` map that `firestore.rules` accepts (tested against the
rules file). **This chunk writes nothing to Firestore**: the sync chunk mirrors the
consent into `users/{uid}.consent` before its first upload and must upload nothing
without it. Sign-out keeps the consent on the phone; account deletion withdraws it.

**Account deletion** (Play and App Store rules, money.md §3.3):
1. Typed confirmation: a sheet explains what happens (account and cloud copy erased,
   phone data kept, a store subscription is not cancelled) and the button is enabled only
   once "DELETE" is typed (case-insensitive, so it's quick on a phone keyboard).
2. Recent-login check **before** anything is erased. Firebase refuses `delete()` when
   the last sign-in is older than about five minutes. If the deletion asked only after
   erasing, a user who then gave up would be left with an account and no backup. So the
   controller compares `AuthService.lastAuthenticatedAt` (sign-in, sign-up or
   re-authentication on this install; Firebase's `lastSignInTime` otherwise) against a
   4-minute window and asks first: the password for email accounts, Google for
   Google-only accounts. If Firebase still answers `requires-recent-login`, the same
   prompt runs and the delete is retried; the erase is idempotent, so running it twice
   is safe.
3. `FirestoreDataEraser` deletes every document in each synced collection under
   `users/{uid}` in batches of 400, server reads only (so an offline cache can't look
   empty), then the head document. Its collection list must match `syncedCollection()`
   in `firestore.rules`; a test parses the rules file to keep them equal.
4. `currentUser.delete()`, then the Google grant is revoked with `disconnect()` for
   Google accounts.
5. Local workouts are kept; the snackbar says so. If the erase fails (for example
   offline), the account is kept and the error starts "Your account wasn't deleted."

**Sign-out** always keeps the phone's workouts (roadmap U18: sign-out defaults to Keep).
The "Remove workouts from this phone" choice and the unsynced-changes warning need the
sync outbox, so they come with the sync chunk. Sign-out also signs out of
`google_sign_in`, so the next Google tap shows the account chooser.

**Not wired in yet, on purpose.** Settings still shows the old local account and the
"Cloud sync" teaser; the merge with P0-P1 replaces them. `AccountScreen.push(context)`
(route name `/account`) uses an `AccountController` provided above the navigator if
there is one, and otherwise creates a Firebase-backed one for the route's lifetime from
the `CloudBootstrap` provider. At merge, `main.dart` should provide one app-wide
`AccountController.firebase(cloud: cloud, prefs: prefs)` (the sync engine needs the same
instance) and Settings should call `AccountScreen.push(context)`. `AccountController`
awaits `cloud.ready`, so it shows "Backup isn't available right now" with "Try again"
when Firebase didn't start, and the rest of the app is unaffected.

**Google "G".** Google's branding rules ask for the mark on Google sign-in buttons. It is
drawn in code (`GoogleMark`) rather than bundled, because downloading the official asset
needs approval. Swapping in the official asset is a manual step.

**Glass and Hevy patterns.** The screen uses the existing pieces (`GlassScaffold`,
`ScreenHeader`, `GlassPanel`, `GlassSegmented`, `PrimaryButton`, `GlassButton`,
`showGlassSheet`, `confirmDialog`). As in Hevy, secondary actions are glass pills, the one
solid fill is the primary submit, and red is used only for the destructive "Delete account"
text. Errors show next to the action that caused them and are live regions for screen
readers. The list tiles on glass get a transparent `Material` so their ink shows (without
it Flutter asserts in debug).

**Not used, with reasons** (override 1):
- `CupertinoPageScaffold` on iOS (money.md §6): every screen uses `GlassScaffold`, and one
  Cupertino screen would look bolted on.
- `Image.asset` for brand marks: there's no asset yet (see the Google "G" above).
- Sign in with Apple: needs the Apple Developer Program (manual-steps.md).

---

## P9 groundwork, chunk cloud-c-billing: Pro, prices and billing

Built on `cloud-groundwork`. Nothing can be sold yet: there is no RevenueCat project, no
store product and no shipped Pro feature. Everything sits behind the `Billing` interface,
with a test store standing in for the real one.

| File | What it holds |
|---|---|
| `lib/config/pricing.dart` | `ProPlan`, `PriceTier`, `Money`, `Pricing` (every price, in one file) |
| `lib/config/pro_features.dart` | `ProFeature` (what Pro adds, and which features have shipped) and `FreePromise` |
| `lib/services/billing/billing.dart` | `Billing` interface, `PlanOffer`, `PurchaseOutcome`, `BillingFailure` |
| `lib/services/billing/entitlements.dart` | `StoreEntitlement`, `Entitlements` (all the rules for who has Pro) |
| `lib/services/billing/entitlement_cache.dart` | `EntitlementCache` (prefs `pro.cache`, `pro.previewStartedAt`) |
| `lib/services/billing/fake_billing.dart` | `FakeBilling`, the test store |
| `lib/services/billing/revenuecat_billing.dart` | `RevenueCatBilling` and `RevenueCatClient` (`purchases_flutter`) |
| `lib/services/billing/billing_config.dart` | API keys from `--dart-define`, store and RevenueCat ids, links for managing a subscription |
| `lib/services/billing/preview_ledger.dart` | `PreviewLedger`, `FirestorePreviewLedger`, `FakePreviewLedger` |
| `lib/services/upsell_policy.dart` | `UpsellPlace`, `UpsellPolicy` (the no-nagging rules) |
| `lib/state/pro_controller.dart` | `ProController` (ChangeNotifier): Pro status, plans, buy, restore, preview |
| `lib/widgets/pro_gate.dart` | `ProGate`, `ProBadge`, `ProLockedPanel`, `ProTrendsTile`, `ProPreviewBanner` |
| `lib/screens/pro_screen.dart` | `/pro`: what Pro adds, the plans, the preview, the free promise, restore and manage |

**Paths.** The brief puts billing code under `lib/services/billing/` and the policy under
`lib/services/`, not money.md's `lib/billing/`. `ProController` sits in `lib/state/` next to
the other ChangeNotifier stores. The feature list and the free promise are app copy, so
they live in `lib/config/`, like the prices.

**Packages** (both resolve on Flutter 3.47.6 / Dart 3.13.5):

| Package | Version | Why |
|---|---|---|
| `purchases_flutter` | ^10.14.0 | RevenueCat (roadmap §5.2, money.md §2.1). It bundles Play Billing Library 8.3.0, which Play requires (§5.3 item 7), and installs through Swift Package Manager on iOS, so there is still no Podfile change. Native SDKs: iOS 5.92.0, Android 10.24.0. |
| `url_launcher` | ^6.3.3 | "Manage subscription" opens the store's subscription page, and both stores require it to be easy to reach. P7 needs it later for the dontkillmyapp link and the privacy and deletion pages. |

`purchases_ui_flutter` (RevenueCat's paywall and Customer Center) was not added. It would
need `FlutterFragmentActivity` and a second package. Managing a subscription goes through
the store's link: `managementURL`, or the Play or App Store subscriptions page when that
is missing.

**Prices (`pricing.dart`).**
- US: $2.99 a month, $19.99 a year, $49.99 lifetime.
- Tier B: about $1.49, $11.99 and $29.99.
- Egypt: EGP 39.99 a month, EGP 299.99 a year, EGP 299.99 prepaid, and EGP 2,499.99
  lifetime (owner override 3).
- Countries not listed get Tier A.
- Prepaid is sold in EG and IN only, at the yearly price. The roadmap's table gives it only
  in the Egypt/Tier C column; the EG and IN list comes from money.md.
- The other Tier C markets (IN, PK, NG, BD) keep money.md's dollar equivalents, about
  $0.79, $5.99 and $19.99. The override names only Egypt's lifetime.
- **Open question for the owner.** At EGP 51.9 per dollar, EGP 2,499.99 is about $48. That
  is above Tier B's $29.99 lifetime and 8.3× the Egyptian yearly price. money.md's store
  line "Pro for life costs less than one month at most gyms" no longer holds.
- No Founding lifetime offer (roadmap §7 decision 5): lifetime is never sold cheaper in a
  country within 12 months (`Pricing.lifetimeNeverCheaperMonths`).
- Revisit the tiers after 90 days of conversion data.
- **The store's price string is always shown as it is.** `Pricing.display` prefers it. A
  list price is shown only by the test store, which has no store string. Offline, the Pro
  screen says "Connect to the internet to see prices" and never shows a cached price
  (RevenueCat doesn't keep offerings between launches; money.md §2.4).

**Who has Pro (`Entitlements`).** This is money.md §2.4, made exact:
- **Lifetime never expires on the phone.** Being offline, errors, an unconfigured SDK
  and stale answers never touch it; a test covers 10 years offline. Only a fresh answer
  for the same store customer ends it, which means a refund (money.md §2.7 lists "refund
  → Free").
- **Only a fresh answer downgrades.** Each answer carries RevenueCat's `requestDate` as
  `verifiedAt`. The SDK's offline copy of CustomerInfo keeps the old date, so an
  "inactive" answer no newer than the cache is ignored, and an older one is ignored
  completely. Without this, RevenueCat's cached copy would downgrade a subscriber the
  moment the paid period ended offline, before the 7-day grace could apply.
- **Subscriptions:** Pro until `expiresAt`, plus 7 days offline grace when the
  subscription renews. A cancelled or prepaid subscription is known to end, so it gets no
  grace.
- **Lifetime belongs to the phone's store account.** If an answer comes from a different
  store customer (RevenueCat's `originalAppUserId`, for example after sign-out or in
  another account), it can't revoke a cached lifetime or replace it with something
  weaker. This is money.md §2.5's "unless lifetime and the store account still owns it".
  Sign-out clears a cached subscription and keeps lifetime. Restore is never automatic.
- **Clock moved back** more than a day before the last verification: the verification time
  is used instead, so a paying user is never locked out. The preview fails closed instead,
  because it costs nothing.
- **A broken cache reads as free** and logs. Only an app bug can write one, and the next
  store answer replaces it.

**Starting without blocking.** The cache is read synchronously in the constructor, so Pro
shows from the first frame. `ProController.start()` runs after the first frame, from a
post-frame callback in `main.dart`. It counts the launch, configures the store and asks
for a refresh. Every store failure is kept as a typed code for the screen and never
changes `isPro`. `main.dart` gets one import, three lines, one provider and the post-frame
start.

**The test store (`FakeBilling`).**
- Used whenever no RevenueCat key was passed at build time
  (`REVENUECAT_ANDROID_KEY` / `REVENUECAT_IOS_KEY`).
- It models a store account: purchases are attached to one store customer. Signing in
  moves an anonymous customer's purchases to the account. Signing out starts a new
  anonymous customer. Restore moves purchases to the current customer.
- Offline, it either fails or returns the last answer, like RevenueCat's cache.
- In app runs it remembers test purchases in prefs (`billing.fake.state`).
- **It sells nothing in release builds** (`purchasesEnabled: !kReleaseMode`), so a
  shipped build without a key can't give Pro away. It opens no preview there either
  (`Billing.simulatesSales`, added in the review round below).
- The Pro screen labels it: "Test store: purchases here are simulated and nothing is
  charged." `BILLING_TEST_COUNTRY=EG` lets you try regional prices in debug.

**RevenueCat setup.**
- `pendingTransactionsForPrepaidPlansEnabled`: prepaid plans in Egypt and India report a
  pending top-up instead of failing.
- `shouldShowInAppMessagesAutomatically = false`: billing-problem messages are shown only by
  `ProController.showStoreMessages`. That refuses the never-places and any workout in
  progress (§5.3: nothing in the session). The Pro screen calls it.
- `automaticDeviceIdentifierCollectionEnabled = false`: data minimisation.
- RevenueCat error codes map to typed `BillingErrorCode`s. Cancelling is an outcome that
  shows nothing; a pending payment is an outcome too, with no Pro until the store confirms
  it.
- The adapter calls the SDK through `RevenueCatClient`, so tests can replace the native
  side.

**Sales stay closed until a Pro feature ships.** `ProFeature.shipped` is empty, because no
Pro feature exists yet (they come with the rest of P9). With a real store this means no
purchase and no preview. The screen says "Pro isn't on sale yet", and every feature is
marked "Coming soon". Selling features that don't exist, or using up someone's one free
preview on nothing, would not be honest. The test store stays open in debug and profile
builds so the flows can be tested.

**The 14-day preview.**
- No card. The user starts it with a tap, and it can't turn into a charge.
- Once per phone: prefs `pro.previewStartedAt`.
- Once per account: `users/{uid}.proPreviewStartedAt`, through `FirestorePreviewLedger`.
  It writes with a merge, so it never overwrites what the sync engine keeps in the head
  document, and the rules let that field be set once.
- If the account already used it on another phone, that start is adopted and the screen
  says so.
- Offline, it starts on the phone. At the next sign-in or launch the phone and the account
  are reconciled, and the earliest start wins. A guest preview used on a phone is recorded
  on the account the user then signs in to.
- It is written only for a signed-in user, who agreed to the cloud consent to get there.
  It is account bookkeeping, not workout data.
- A new rules test covers the merge write (18 rules tests now, all passing against the
  emulator).

**No nagging (`UpsellPolicy`, roadmap §5.3 items 1 and 6).**
- **Never** at app start, in onboarding, at workout start, in the active session, on the
  finish summary, in the routine builder or in History. Not even a badge.
- **User-initiated** (a Pro badge, Settings › Pro): always allowed elsewhere, from the
  first launch.
- **Unsolicited:** nothing in the first 3 launches, never to Pro users or mid-workout, and
  at most one a day. The one already shown may stay on screen.
- **The only unsolicited upsell** is the Insights+ tile for Trends (`ProTrendsTile`). It
  needs 10 finished workouts and hides for 90 days after "Not now".
- The counters live in prefs (`upsell.*`).
- The rating prompt rules (money.md §1.4) were not built: `in_app_review` isn't in the
  app.

**`ProGate` can't land in a forbidden place.**
- It needs an `UpsellPlace`. In debug builds it asserts on a never-place, and on any
  ancestor screen named `ActiveSessionScreen`, `RoutineBuilderScreen`, `HistoryScreen`,
  `SessionTile`, `SessionDetailScreen`, `WorkoutSummaryScreen`, `FinishSummaryScreen` or
  `Onboarding…`. The ancestor check is debug-only because release builds may obfuscate
  type names.
- In a release build, a gate in a forbidden place shows nothing to a free user.
- `pro_gate_test.dart` also scans every workout, builder, History, summary, launcher,
  welcome and onboarding file in `lib/` and fails if any of them mentions a Pro widget
  (roadmap §5.3 item 1).

**What a free user sees.** A PRO badge on the control, with a tap opening `/pro` with
`{'feature': name}`; or `ProGate.panel`, which lists what the feature does. Never a blurred
copy of the user's own data. Roadmap §5.1 and U32 win over money.md §1.2's "lock over a
blurred preview".

**The Pro screen** follows the account screen and Hevy:
- **Buttons:** the one solid button is the purchase. The preview is a glass button, and
  restore is a text button.
- **Plans** are selectable glass cards with radio semantics. Each shows the store's price
  as it is and says plainly how it renews.
- **Prepaid** is a text link under Yearly, as money.md says.
- **Fine print** names the store and how to cancel.
- **Status, for Pro users:**
  - lifetime, with a thank-you;
  - a subscription, with its renewal date or "Waiting for Google Play to confirm your
    renewal" during the grace, plus Manage;
  - the preview, with its end date;
  - a payment-problem line during a store grace period.
- **The free promise** is listed in full.
- **Buying lifetime while a subscription still renews** opens a dialog that sends the user
  to cancel it.
- **Route arguments** are read through `ModalRoute`.
- **Not used** (override 1): `CupertinoPageScaffold`, for the same reason as the account
  chunk.

**Known limits.** The time-based ends (the preview, the offline grace) take effect on the
next rebuild or store answer; no timer runs. The merge should call `pro.refresh()` when the
app resumes and no workout is open.

**For the merge with P0–P1 (not done here; shared files):**
- Settings: a "Pro" row that calls `ProScreen.push(context)`. Restore is on the Pro screen,
  which guests can reach too.
- `AccountController` user changes call `pro.setUser(uid)` (null on sign-out and
  deletion). That runs RevenueCat `logIn` / `logOut` and the preview reconcile.
- Trends: `ProPreviewBanner`, and `ProTrendsTile(finishedWorkouts: …)` counted through
  `NudgeQueue`'s one nudge a day once that exists.
- On app resume, when no workout is open: `pro.refresh()` and
  `pro.showStoreMessages(place: UpsellPlace.home)`.

---

## P9 groundwork, chunk cloud-d-sync-core: the sync engine core

Built on `cloud-groundwork`. Pure Dart, no package added, no shared file touched. The
engine doesn't know SQLite: it talks to a `SyncStore` that the v7 migration on `main`
implements (money.md §3.4 numbers it v5; the roadmap's registry order makes it v7).

| File | What it holds |
|---|---|
| `lib/services/cloud/sync_schema.dart` | `SyncSchema`: every synced entity, its table, collection, fields and conflict rule; `SyncCodec` (SQLite row ↔ document) |
| `lib/services/cloud/sync_models.dart` | `HybridClock`, `OutboxEntry`, `LocalRecord`, `RemoteDoc`/`RemoteWrite`/`RemoteHead`, `SyncState`, `SyncLimits`, `SyncReport` |
| `lib/services/cloud/sync_store.dart` | `SyncStore` + `SyncTxn` (the contract the v7 store implements), `InstallIdStore` |
| `lib/services/cloud/sync_remote.dart` | `SyncRemote`, `SyncRemoteException`, `SyncErrorKind` |
| `lib/services/cloud/sync_engine.dart` | `SyncEngine`: attach/detach, `syncOnce` (pull, then push), restore/import hooks, body-data purge |
| `lib/services/cloud/firestore_sync_remote.dart` | `FirestoreSyncRemote` (`users/{uid}/{collection}/{id}`) and `FirestoreSyncFormat` (the document format, testable without Firestore) |
| `lib/services/cloud/memory_sync_store.dart` | `MemorySyncStore`: the reference store. It also does what the v7 triggers and SQLite's foreign keys will do, so tests act like the app |
| `lib/services/cloud/fake_sync_remote.dart` | `FakeSyncRemote`: an in-memory Firestore that enforces `firestore.rules` |

**The store contract** (`sync_store.dart`, shown by `MemorySyncStore`). What the v7
migration has to provide:
- Tables `sync_state` (device id, owner uid, clock, last pulled head, write budget, last
  health time), `sync_outbox` (entity, id, **seq**, queued_at, attempts, last_error,
  retry_at), `sync_tombstones`, `sync_cursors` and `sync_parked` (a pulled document kept
  as JSON text, plus what it waits for).
- Triggers stamp every write with `HybridClock.stamp`. In SQL:
  `MAX(MAX(MIN(hlc + 1, NOW + 43200000), NOW), OLD.updated_at + 1)`.
  They record a tombstone on every delete, guest or not, and fill the outbox only while
  an account is attached.
- `SyncTxn` writes are the engine's own and fire no trigger (`applying_remote = 1`).
  Foreign keys are deferred to commit. Writes are UPDATE-then-INSERT; routine items are
  matched by id.
- `test/cloud/sync/memory_sync_store_test.dart` lists the expected behaviour. The SQLite
  store should pass the same cases.

**The registry (critic E8).**
- `SyncSchema` describes every synced column through v7: the v4 columns from roadmap P1,
  the v5/v6 ones named in the post-course table, and `workout_sessions.device_id` (v7).
  Each field has a `since` version.
- `sync_schema_test.dart` opens a real database and fails if any table or column is
  neither synced nor listed as local-only with a reason. It also checks each field up to
  the current version against its column and type.
- The test runs every field of every entity through row → document → row, the app's own
  model rows included.
- `trackedColumns()` gives the triggers' `UPDATE OF` lists, so `set_type`, `exercise_id`,
  `duration_seconds` and the rest can't be forgotten.
- `programs` is an entity, pulled before routines.
- Routine items are embedded with their own ids and updated by id.
- Local-only on purpose: `machine_photo_url` (photo sync is later),
  `instructions`/`demo_images` (bundled library content) and `last_active_at`. That last
  one is a heartbeat; syncing it would push the session on every touch.
- **Not in the registry yet:**
  - `body_measurements` (P8): its columns aren't designed. It will be a body-data entity
    in a `measurements` collection, which needs a rules update.
  - `exercise_aliases` (P7): an import helper, likely local-only.
  - `meta/settings`: its keys move into `TrainingProfile` in P1/P5.

  The coverage test makes each one a decision when its table appears.

**Document format** (refines cloud-a's contract):
- Sets and routine items carry `exerciseName`, `muscleGroup` and `equipmentType`, copied
  from the exercise. A device without that exercise (an older bundled library) builds a
  placeholder row from them (money.md §3.6 step 6). Placeholders are never uploaded and
  a real document replaces them.
- The session's writer is `writerDeviceId`. Every document already has a bookkeeping
  `deviceId` (who wrote this version), and they differ once a finished workout is edited
  on another phone.
- The profile is `meta/profile`. Per-device health is `meta/device_{id}`: pending count,
  age of the oldest pending change, parked count, app version. It is written at most
  hourly in a normal batch (money.md §3.11, roadmap §5.3 item 3) and ignored by pulls.
- **Live documents are written with `mergeFields`**, listing every field the app knows.
  This changes cloud-a's "set() with no merge". Fields from a newer app version survive an
  older app's edit, and each listed field is still replaced whole.
- **Tombstones are `set()` without merge**, so they replace the document and keep no data,
  as the rules require.
- Six new emulator rules tests write exactly these shapes. All 24 pass.

**Conflict rules** (money.md §3.6, made exact):
- **Last writer wins** on `updatedAt`.
  - A tie goes to the copy the server kept: the rules allow an equal write, and a pull
    treats an equal remote as winning. Every device ends with the server's copy.
  - A local copy newer than the remote is queued if it isn't already. Guest-era rows
    therefore always reach the cloud.
- **Sets are append-only:** UUIDs, so two devices never create the same document.
- **Deletes are final.** A local tombstone beats any pulled copy, and a pulled tombstone
  deletes the row and its cascade.
  - The randomized test found that a delete could be refused forever. If an edit stamped
    after the delete reaches the cloud first, the tombstone is older and `notStale`
    rejects it. The engine now re-stamps the tombstone past the edit it beats.
- **`finishedAt` is never cleared.** A pulled null keeps the local value, and the result
  is pushed as a new version.
- **Missing parents:**
  - a set whose session hasn't arrived is **parked**;
  - a set whose session was deleted here goes too, and its tombstone is pushed, so the
    cloud doesn't keep orphans;
  - a reference to a routine or program deleted here is cleared, and the cleared copy is
    pushed.
- **Parking replaces "hold the cursor back"** (money.md §3.6 step 5). Holding the cursor
  re-reads every later set on every pull until the parent arrives, forever if it never
  does. A parked document is retried after each pull, keeps its newest version, and goes
  away if its record is deleted. The cursor always moves on.
- **Reported for the UI:**
  - `sessionsTakenOver`: "This workout continued on another device";
  - `openSessionsDeleted`;
  - `routinesOverwritten`: "'Push Day' was updated from your other device";
  - `changed`: the stores to reload.
- **A library exercise keeps its bundled name and muscle.** Only the user's changes sync:
  notes, single side, step and unit.

**Pull (critic E7).**
- The pull is skipped only when the head's `lastWriteAt` is no newer than
  `lastPulledHeadMicros`. That value is the head read at the start of the last *complete*
  pull. The device id plays no part.
- A test runs the exact critic sequence: B writes, A pushes only, then A must still pull
  B's write.
- Collections are pulled in dependency order: exercises → programs → routines → sessions
  → sets → goals → meta.
- Paging is by `(serverUpdatedAt, document id)`, because all documents of a batch share
  one server time. Paging by time alone would skip some at a page edge.
- Each page of 500 is applied in one transaction with its cursor.
- The 5 s overlap from money.md is kept. It re-reads what changed in the 5 s before the
  cursor: at a normal upload pace, at most one batch.
- If a page fails, its documents are applied one at a time. A document the database
  refuses (a CHECK) is skipped and counted. If the database itself fails (a probe
  transaction also fails), the pull stops with the cursor unmoved.

**Push.**
- Batches are 200 documents plus the head. Each document also carries a server-timestamp
  transform, which used to count as a second write against Firestore's 500.
- The ack guard compares a **sequence number** rather than `queued_at`: two writes in the
  same millisecond would otherwise let an ack remove a newer change. A change made while
  its upload is in flight goes up in a later batch of the same run.
- A workout started here with no sets yet waits, so prune can remove it quietly. It waits
  only on the device that writes it. The randomized test found that a session emptied on
  another phone otherwise stayed queued forever, because only its writer prunes.
- A refused batch is retried one document at a time.
  - For each refused document the engine reads the cloud copy and applies it (a newer
    copy or a tombstone resolves it).
  - Anything else is a real refusal, such as a clock more than a day ahead or an oversized
    document. It is counted in `rejected`, kept, and retried with per-entry backoff
    (2^n s, at most 15 minutes). It is never dropped silently, as cloud-a asked.
- A record stamped while the device clock was more than the server's one-day window
  ahead is re-stamped once the clock is right. A value inside the window is left alone:
  it may be another device's accepted value plus one, and lowering it would lose the
  edit (a test caught the first version doing that).
- Network failures count attempts but don't block entries. The report's `retryAfter`
  drives the caller's schedule instead, so coming back online retries at once.
- Every Firestore call has a 30 s timeout. With the offline cache off, a commit made
  offline would otherwise wait for the network forever.

**Hybrid clock.**
- Local ticks and pulled values are both capped at 12 h past the device clock. That is
  half the rules' one-day window, leaving room for this device's own drift.
- A local edit is always stamped above the version it replaces (`previous + 1`), even
  past the cap. A phone whose clock is wrong can't make another phone's later edit lose.

**Device identity (critic E9).**
- The install id lives in an `InstallIdStore`, outside the database, and is checked on
  every run. A database restored from another install takes this install's id, and the
  report says `deviceIdChanged`.
- **The outbox and cursors are kept**, which goes against the critic's "reset the outbox
  and cursors". Re-sending is harmless: the newer copy wins and tombstones are final. A
  reset would lose changes the old phone never uploaded, and the cursors still describe
  what the restored data contains. Only the last pulled head and the retry times are
  reset.
- ~~`PrefsInstallIdStore` is interim~~ (replaced in the review round below):
  `FileInstallIdStore.noBackup()` keeps the id in Android's `no_backup` folder and in
  iOS `Library/Caches`, which backups and device transfers leave out.

**Restore and import (critic E10).**
- Restore and import write with tracking off, then call `adoptLocalDataset()`. It queues
  every record and re-reads the whole account.
- A test replace-restores an old backup while signed in. Deletes made after the backup
  stay deleted, a newer edit beats the restored copy, sets logged after the backup come
  back from the cloud, and the restore creates no tombstone.
- A second test shows that the same restore with the triggers on would delete the
  workouts everywhere.
- A **daily write budget of 10,000 documents per device** spreads a bulk upload over
  days. A 16K-set import takes two days, and normal use never gets near it. It also caps
  the bill if a bug ever re-queued records forever.
- Blaze with a budget alert is still required before import ships (manual-steps.md).

**Accounts and consent.**
- `attach(uid, mode)` covers money.md §3.8:
  - `merge`: guest data joins a new or existing account, everything is queued, and the
    account is pulled;
  - `replaceLocal`: erase this phone's data and sign in.
- A database bound to another account reports `ownerMismatch` and never syncs into the
  wrong account.
- `detach()` cancels a running sync at its next step, then clears the account and keeps
  the data (roadmap U18). Before offering "Remove workouts from this phone", check
  `pendingCount()`.
- Consent:
  - nothing is read or written without a current `CloudConsent`;
  - every push merges the consent into `users/{uid}` (cloud-b's contract);
  - the profile uploads only with the body-data consent, and `enqueueBodyData()` queues
    it when that consent is given;
  - `purgeBodyData()` hard-deletes `meta/profile` when it is withdrawn.
- Not decided here: reconciling different consents given on two phones of one account.

**Not added: `fake_cloud_firestore`.** It resolves, but it downgrades `equatable`, which
`purchases_flutter` uses at runtime, from 3.0.0 to 2.1.0, for a dev-only helper. Instead:
- the adapter is kept thin;
- its document format, its error mapping and the Firestore `Timestamp` round trip are
  tested as pure functions;
- the exact write shapes and the paged query are tested against the real rules on the
  emulator.

**Tests** (`test/cloud/sync/`): the clock, the registry, the store contract, the fake's
rule enforcement and the document format, uploads, pulls, and multi-device convergence.
- A seeded randomized test runs three phones over random actions, 40 seeds by default.
  The phones have different clocks (one minutes slow, one hours fast). The actions:
  - log, edit, delete, finish, routines and library notes;
  - sign out and back in;
  - full, push-only, pull-only and concurrent syncs;
  - offline calls, lost acknowledgements, quota errors;
  - edits while an upload is in flight.

  Afterwards every phone must equal the cloud, nothing may be left queued or parked, and
  every set that was logged and not deleted (itself or with its session) must be on every
  phone. Nothing deleted may come back. Larger runs:
  `flutter test test/cloud/sync/sync_convergence_test.dart --dart-define=SYNC_FUZZ_SEEDS=4000 --dart-define=SYNC_FUZZ_STEPS=400`.
  That run (4,000 seeds of 400 steps) passed. Earlier runs found the two engine bugs
  described above.
- The test harness settles devices until a whole round moves nothing, instead of a fixed
  number of rounds, and prunes each device's own empty workouts between rounds, as the
  app's next launch would.

**For P9 proper on `main` (not done here):**
- The v7 migration (tables, triggers generated from `SyncSchema`, the backfills from
  money.md §3.4) and the SQLite `SyncStore`. It should pass `memory_sync_store_test.dart`'s
  cases.
- `LibrarySeed.applyTo` fills placeholder rows (`instructions IS NULL`).
- `pruneEmptySessions` gets the device guard, and `startSession` writes `device_id`.
- `SyncController` (an app-level lifecycle observer): sync on resume, push on pause,
  push 2 s after a set, sync on finish and every 10 minutes, `connectivity_plus`, and the
  status text. It reloads the stores in `report.changed` and shows the takeover,
  deleted-workout and routine-overwritten messages.
- Sign-in calls `engine.attach` (with the merge-or-erase sheet on `ownerMismatch`).
  Sign-out calls `engine.detach`, with "Remove workouts from this phone" offered only
  when `pendingCount()` is 0. ~~Account deletion detaches after the erase.~~ Corrected in
  the review round: deletion and consent withdrawal **detach first** (through
  `AccountController`'s `stopSync`), then erase, then delete.
- The "Remove N duplicate routines?" offer after a merge (money.md §3.8).
- ~~P7: the Auto Backup exclusion for the install id.~~ Done in the review round
  (`FileInstallIdStore.noBackup()`). The rest of the review round's handoff is listed
  there.

---

## P9 groundwork, review round: fixes after two adversarial reviews

Built on `cloud-groundwork`. Every finding was checked against the code first; all 24
were real (two pairs were the same bug reported twice) and are fixed below. No package
was added. Shared files: `main.dart` (two imports, the account, its link to Pro, its
provider and its post-frame start) and `settings_screen.dart` (the "Coming soon" teaser
replaced by one `CloudSettingsCard`: 3 lines in, 15 out).

**Release builds without a store key give nothing away.** `FakeBilling.isTestStore` is
true even with purchases off, and `salesOpen` used it, so a release build without a
RevenueCat key opened the 14-day preview before any Pro feature existed and wrote the
set-once `proPreviewStartedAt` to production. `Billing.simulatesSales` (true only for the
test store with purchases on, i.e. debug and profile) now opens sales and the preview;
otherwise only `featuresReady` does. The "Test store" note follows `simulatesSales`, so
a release build shows "Pro isn't on sale yet".

**Install id outside every backup (critic E9, finished).** The prefs store was backed up
with the database, so a real restore cloned the id and the mismatch check never fired.
`FileInstallIdStore.noBackup()` (`lib/services/cloud/install_id_store.dart`) writes a
small file instead:
- Android: `<data dir>/no_backup/` (`Context.getNoBackupFilesDir()`), the sibling of the
  `files` folder path_provider returns. Auto Backup and device-to-device transfer always
  skip it, whatever the rules say, so no manifest or `data_extraction_rules.xml` change
  is needed, and "Clear cache" doesn't touch it.
- iOS: `Library/Caches`, which iCloud and computer backups never include. The Keychain
  (this device only) would survive a full disk too, but needs a package or native code.
  If iOS empties Caches, the id is made again and the engine treats it like a restore: the
  queue is kept, and a workout in progress under the old id counts as another phone's
  until the user continues it here. Rare, visible, and nothing is lost.
- `PrefsInstallIdStore` is deleted. The E9 test now restores the database **and** the
  prefs onto a phone with an empty no-backup folder, which is what Android and iOS do.

**Phones whose clock is behind (two engine bugs).** `HybridClock.isFromTheFuture`
judged values by the device clock. On a phone two days slow, another phone's accepted
value plus one looked like the future and was lowered, so an edit was silently replaced
by the older cloud copy, and a delete that beat a newer edit was re-stamped and refused
forever inside one `syncOnce`. Now:
- "From the future" is judged against the newest server time the device has seen: the
  pull cursors, the last pulled head, and the head and documents read in the run. The
  server has certainly reached that time, whatever the phone's clock says.
- `SyncLimits.maxSendsPerRun` (3) caps how often one record goes up in one run. A
  refusal that keeps re-queuing itself is then recorded with backoff and counted in
  `rejected`, so a run always ends.
- The randomized test now runs four phones, one of them two days slow; without the fix
  it fails on 10 of the first 25 seeds. A run of 2,000 seeds × 300 steps passed.

**Sessions from before v7 have no writer.** A session with `writerDeviceId == null`
counts as this phone's (money.md's prune rule, `device_id IS NULL OR device_id = me`).
A legacy session pulled onto a fresh phone, whose download stopped before the sets,
could be pruned there and deleted everywhere with its sets. Fixed with one invariant:
**the cloud never holds a session without a writer.** `SyncEngine` fills in the
uploading device before a session's first upload (on the phone, and in the document), so
a null writer always means "made here and not uploaded", and the prune rule stays right.
`SyncSchema.isWrittenHere` is the one rule for the engine, `pruneEmptySessions` and the
"In progress on another phone" check. A v7 backfill was the alternative, but the
migration can't know the install id (it lives outside the database). The randomized test
now also makes writer-less sessions, drops the signal mid-download, prunes on "relaunch"
and fails if a phone ever prunes a workout it didn't start; without the claim it fails.

**Registry (critic E8).** Routine items gain `target_duration_seconds` and
`target_distance_m` (v6, P8's rebuild of `routine_exercises`), and `superset_group` is an
integer in both tables, as logging.md §2 defines it. The round-trip test covers them.

**Accounts.**
- `AccountStatus.needsReauth` (money.md §3.3, §3.8): the prefs key `account.uid` remembers
  the account this phone backs up to. It is set at sign-in and cleared only by sign-out,
  deletion or "Use without an account". A user stream that turns null while it is set is
  a lost sign-in (revoked or expired token, the account deleted or disabled elsewhere),
  not a sign-out: backup pauses, nothing local changes, and the account screen says
  "Sign in again to resume backup". `syncAccessDenied()` is for the sync controller: it
  reloads the user and flips to `needsReauth` when Firebase says the sign-in is gone.
- **Withdrawing consent** (money.md §3.9): "Turn off backup and erase the cloud copy"
  on the signed-in view, with a confirmation. The consent is cleared first (nothing
  uploads from that moment), sync stops, then the cloud copy is erased; the sign-in and
  the phone's workouts stay. If the erase is interrupted, `cloudErasePending` survives a
  restart and the screen offers "Erase now"; agreeing again cancels the pending erase.
- **Deletion order** (and the cloud-d handoff, corrected above): stop this phone's sync
  (`stopSync`, the merge passes `engine.detach`, which cancels a running sync through the
  epoch and clears the owner), erase the cloud copy, delete the account, then, only if
  asked and only once the account is gone, erase the phone's workouts. A test runs it
  against the real engine and the in-memory Firestore with a batch in flight and a sync
  started during the deletion: nothing is left. A second test shows the old order leaving
  documents that nobody can delete.
- **Other phones** still signed in to the account can write for up to an hour after the
  deletion, because ID tokens stay valid until they expire. No client-side flag can close
  that window once the head document is gone, so the choice is a server-side cleanup on
  Auth user deletion (manual-steps.md). The rules are unchanged.
- **Erased but not deleted** (money.md §3.3 "can resume"): if the account can't be
  deleted after the erase, `deletePending` survives a restart, backup stays off (nothing
  uploads into the erased account), the error says "Your cloud backup was erased, but your
  account still exists", and the screen offers "Finish deleting" or "Keep my account"
  (backup turns back on and the sync controller uploads everything again).
- The delete sheet links to **Manage subscription** (the Pro controller's management URL,
  or the store's page) and has **"Also erase workouts from this phone"**, off by default
  (money.md §3.3 steps 4-5). The switch shows only once the merge passes `eraseLocalData`
  (`AccountController.canEraseLocalData`): on this branch nothing could erase the phone, and
  the sheet must never say it did.
- The consent is cleared in memory before Firebase deletes the user, and the signed-out
  form follows the consent on file when it changes, so the box is never shown ticked after
  a deletion (Google's `disconnect()` runs after the user stream has already turned null).
- Every eraser call has a 30 s timeout, mapped to "No connection", and any other error
  becomes `unknown` instead of escaping `deleteAccount`.
- Password reset reads as success when Firebase answers `user-not-found` (enumeration
  protection off), so it never says "email and password don't match" or reveals accounts.
- "Try again" on the account screen calls `CloudBootstrap.retry()`, which runs a failed
  Firebase start again (or waits for one still running); `ready` alone never retries.

**Testable adapters.** `FirestoreDataEraser` runs its loop over `AccountDocuments` (page
of ids, delete a batch, delete the head) and `FirestorePreviewLedger` over
`PreviewRecords` (read, merge-write). The Firestore classes are now a few lines each, and
the loops are tested with fakes: several pages, an exact multiple of 400, a failure half-
way then a re-run, a commit that never answers, error mapping, the read-then-write race and
timeouts. `FakeSyncRemote` also serves `AccountDocuments`, for the deletion-with-sync test.

**The free promise at `/promise`** (roadmap §5.1, money.md §2.3): `FreePromiseScreen`
with the panel moved out of the Pro screen as `FreePromisePanel`. The Pro screen still
lists it in full and links to the page; Settings can link to it at the merge.

**Consent names every processor** (money.md §3.9): a line says that if the user buys Pro,
Google Play or the App Store and RevenueCat (in the US) handle the purchase and see an
account number, never workouts. The lawyer-review step covers it.

**Wired into the app.** `main.dart` provides one `AccountController.firebase` and starts it
after the first frame; `linkProToAccount` calls `pro.setUser(uid)` on sign-in, sign-out and
deletion (not on a lost sign-in, so a subscriber stays Pro meanwhile). Settings shows
"Back up & sync" and "Pro" rows (`CloudSettingsCard`). The old local account card and
"Log out" stay until the merge removes local auth.

**Set numbers on Finish** (money.md §3.6): `renumberSets` (`lib/services/cloud/set_order.dart`)
gives each exercise card 1..n in logging order (`logged_at`, then the old number, then the
id), the same answer on every phone. Main calls it on Finish.

**Deferred to P9 proper on `main`, with reasons:**
- Deleting `users`, `PasswordHasher`, `UserRepository`, the README's local test accounts
  and the password-hashing test. They belong to P1's `LegacyAuthMigration` on `main`
  (roadmap P1 keeps them "until P9"), and money.md §3.8 step 4 drops the table in the
  schema version after that migration, so v7 drops `users`. This branch has neither the
  migration nor v7; `SyncSchema.localOnlyTables` lists `users` until then.
- The read-only "In progress on another phone" view and "Continue here" (below).

**For P9 proper on `main` (added to the cloud-d list):**
- `SyncEngine(installIds: FileInstallIdStore.noBackup(), …)`.
- `AccountController.firebase(cloud:, prefs:, stopSync: engine.detach,
  eraseLocalData: () => engine.detach(eraseLocal: true))`; it is already provided in
  `main.dart`.
- `SyncController` follows `account.backupEnabled`: attach (merge) and sync while it is
  true, pause otherwise. On `SyncOutcome.accessDenied`, call `account.syncAccessDenied()`.
  Status text: "Backup paused: sign in again" while `account.needsReauth`.
- The body-data switch: off calls `engine.purgeBodyData(uid)`, retried until it succeeds;
  on calls `engine.enqueueBodyData()`.
- `pruneEmptySessions`: `(device_id IS NULL OR device_id = <this install>)` (the same as
  `SyncSchema.isWrittenHere`), `finished_at IS NULL`, `date < now − 1 h`, no sets.
- On Finish: `renumberSets` over the session's sets, written through the repository.
- A session in progress whose writer isn't this phone (`!SyncSchema.isWrittenHere`)
  opens read-only, "In progress on another phone" (a device name can come from the
  health document later), with "Continue here", which writes `device_id` = this install
  as an ordinary tracked edit. The first phone then gets `sessionsTakenOver`.
- Settings: link `FreePromiseScreen.push` next to the Pro row, and replace the local
  account card and "Log out" when local auth goes.

