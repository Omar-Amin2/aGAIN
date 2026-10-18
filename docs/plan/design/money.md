# Monetization, Accounts and Sync: Design Doc

**Scope:** the Free/Pro split, pricing, billing, the move from a forced local account to an optional one, cloud sync, privacy, Arabic/RTL, Android-first launch, and the order of work.
**Status:** design only. Nothing in `/Users/omaric/Developer/workout_tracker` or the course folder was changed.
**Version numbering:** the database is at schema **v3** today (`lib/db/database_helper.dart:24`). The planned per-set rest (`set_rest_seconds`, arch.json) is assumed to take **v4**, so this doc's migration is written as **v5**. If this work lands first, renumber it.

---

## 0. Decisions in one screen

1. **Public promise:** everything the app does today stays free, and so do logging, history, export/import, the rest timer, unlimited routines and custom exercises, **account, backup and sync**. No ads, ever.
2. **Pro is one optional tier** for things that think for you or add depth: the adaptive coach, adaptive programs, Insights+, warm-up calculator, gym equipment profiles, extra themes and icons. Most of it runs on the device, so a lifetime plan stays sustainable.
3. **Proposed prices:** US $2.99/mo, $19.99/yr, $49.99 lifetime. Egypt EGP 39.99/mo, EGP 299.99/yr, EGP 999.99 lifetime, plus a 12-month **prepaid** plan with no auto-renew on Google Play.
4. **Trial:** a 14-day **Pro preview that needs no card**. It starts only when the user taps it and can never turn into a charge. There is no store trial at launch.
5. **Billing:** **RevenueCat** (`purchases_flutter`) behind our own `Billing` interface, with a local entitlement cache. Lifetime is a store non-consumable and is honored even if RevenueCat goes away.
6. **Accounts:** guest-first. The mandatory local sign-up goes away. An optional account in Settings uses **Firebase Auth** (Google, Apple on iOS, email with reset).
7. **Data scoping:** **one owner per device database** (`sync_state.owner_uid`) instead of `user_id` on every table. Firestore paths (`users/{uid}/…`) carry the user.
8. **Sync:** SQLite stays the source of truth. A custom outbox engine syncs to **Firestore**: SQLite triggers capture changes, conflicts resolve last-writer-wins with a hybrid clock, deletes are final, and sets are append-only documents with unique ids. Only one device writes to an in-progress workout.
9. **No watch app** until sync has run in production without losing a set. Lock-screen and notification controls come first.
10. **Order of work:** trust (guest-first, export) → sync → privacy and release hygiene → Arabic → Pro features → billing → closed beta → charge.

### Facts checked in the code that this design depends on

| Fact | Where |
|---|---|
| Schema v3; migrations are SQL lists keyed by version; `onUpgrade` runs them in order | `database_helper.dart:24, 62-97` |
| No `user_id`, `updated_at` or soft delete on any table | `database_helper.dart:99-185` |
| `users` table is a local auth stand-in, with comments saying Firebase Auth replaces it in "Phase 4" | `database_helper.dart:174-184`, `auth_controller.dart:18-19`, README "Not in Phase 2" |
| Ids are UUID strings and timestamps are epoch ms, both chosen to match Firestore | `database_helper.dart:10-11` |
| Routine save deletes and re-inserts every item with new UUIDs, and uses UPDATE-then-INSERT because REPLACE would cascade | `routine_repository.dart:40-61`, `routine_builder_screen.dart:170` |
| Deleting sets renumbers the later sets (`set_number` changes) | `session_repository.dart:52-66` |
| `pruneEmptySessions` runs on every launch | `main.dart:48`, `session_repository.dart:70-73` |
| Library ids are `seed-*` / `fedb-*`; custom exercises use UUID v4 | `seed_data.dart`, `exercises.json`, `library_store.dart:48` |
| `ProfileRepository.save` uses `ConflictAlgorithm.replace` on a single row (`id = 1`) | `profile_repository.dart:17-21` |
| Settings has a dead Language row and a "Cloud sync & AI coach — Phase 4" teaser | `settings_screen.dart:216-228, 236-250` |
| Android: `applicationId com.csen1114.workout_tracker`, release builds signed with debug keys, `SCHEDULE_EXACT_ALARM` declared | `android/app/build.gradle.kts`, `AndroidManifest.xml:5` |
| Flutter 3.32.8 defaults: compileSdk 35, targetSdk 35, minSdk 21; AGP 8.7.3 | Flutter SDK `FlutterExtension.kt:23-34`, `android/settings.gradle.kts:21` |
| About 278 capitalised string literals in screens, widgets and state (the localization workload) | grep over `lib/screens lib/widgets lib/state` |

---

## 1. Free vs Pro

### 1.1 The free promise (published in the app at `/promise`, on the web, and in the store description)

> Logging, your full history, export and import, the rest timer, unlimited routines and custom exercises, every chart in the app today, and account backup and sync are free, forever. There are no ads. If Pro ends, nothing you created is locked or deleted. Lifetime means lifetime. If we ever shut down, a final update unlocks every Pro feature offline for everyone.

Why sync is free: every competitor with accounts already syncs (synthesis.md, table stake #6). Strong and Hevy don't charge for it. Data loss is the category's biggest trust problem (synthesis.md gap #1). The cost per user is tiny (see the unit economics in 1.5).

### 1.2 The split

| Area | Free (forever) | Pro |
|---|---|---|
| Logging | Unlimited sets, RPE, left/right, set types, supersets, timed sets (when built), notes, machine photos stored on the device | — |
| Routines | **Unlimited** routines and custom exercises; starter routines for each level | **Adaptive programs**: multi-week plans such as GZCLP, 5/3/1 with a training max, and PPL hypertrophy blocks with deloads, which progress on their own; also "Build my plan" from the onboarding answers |
| Progression | Previous values on each set, PR flags during the workout, and a simple linear hint ("hit every rep at RPE ≤ 8 → +2.5 kg upper / +5 kg lower", the starter rule in synthesis.md gap #8) | **Adaptive coach**: double progression across rep ranges, RPE/RIR-based load targets, stall detection with automatic deload, rounding to your gym's real plates, and a "Why this weight?" explanation. Off by default for advanced users. |
| Analytics | Everything in Trends today (8-week volume, volume by muscle, e1RM, PRs, goals) with **no time-window caps**, plus weekly hard sets per muscle, a rep-max table up to 20 reps, a per-exercise drill-down and bodyweight rep PRs (gap #7 asks for these to be free) | **Insights+**: custom charts (any metric × exercise × range, year over year), RPE-adjusted e1RM, plateau alerts, personal weekly set targets per muscle, left/right imbalance trend, and a monthly shareable report |
| Tools | Rest timer including per-set rest and the lock-screen notification, plate calculator | Warm-up set calculator (Strong, Hevy and Alpha all charge for it, per competitors.json); **gym equipment profiles** (plates, bars, dumbbell steps per gym) |
| Data | CSV export and import (including Strong/Hevy CSV), JSON backup file, account, backup, sync, account deletion | — |
| Look | 3 themes × 5 backdrops (today's set) | Extra themes and alternative app icons |
| Later, needs a server | — | Photo sync across devices; an AI chat coach with a monthly allowance; API/MCP access; Strava/Garmin |

**When Pro ends** (cancel, refund, or preview ends):
- Programs stay as ordinary routines that can still be logged. Only the automatic progression stops.
- Insights+ cards show a lock over a blurred preview. No data is deleted.
- Gym profiles stay readable. The coach stops using them.
- Extra themes fall back to the default. The chosen theme id is kept, so it comes back if Pro is renewed.

### 1.3 Pricing (proposed)

| | Monthly | Yearly | Lifetime | Lifetime ÷ yearly |
|---|---|---|---|---|
| **Ours, US** | $2.99 | **$19.99** | **$49.99** | 2.5× |
| Hevy, US | $2.99 | $23.99 | $74.99 | 3.1× |
| Strong, US | $4.99 | $29.99 | $99.99 | 3.3× |
| **Ours, Egypt** | **EGP 39.99** (≈ $0.77) | **EGP 299.99** (≈ $5.78) | **EGP 999.99** (≈ $19.27) | 3.3× |
| Hevy, Egypt | EGP 47.99 | EGP 389.99 | EGP 3,999.99 | 10.3× |
| Strong, Egypt | EGP 97.99-104.99 | EGP 479.99-619.99 | EGP 3,999.99-4,999.99 | — |

Dollar equivalents use EGP 51.9 per USD (synthesis.md).

**Justification**
- **US:** monthly matches Hevy, and since monthly is mostly a "try it" plan, there is no point undercutting it. Yearly is $4 below Hevy and $10 below Strong, at the bottom of the "pure logger" band ($24-30/yr per synthesis.md, so slightly under it). Lifetime at $49.99 sits in the "$40-50 once" range reviewers name for Strong (synthesis.md, marked weak) and is $25 below Hevy. A low lifetime price is affordable because Pro features run on the device and sync is free for everyone anyway, so a lifetime buyer costs no more to serve than a free user.
- **Egypt:** all three prices fall inside the researcher's "reads as affordable" band (EGP 30-60/mo, 300-450/yr, ~1,000-1,500 lifetime; that band is the researcher's own unsourced estimate). Yearly is 4.3% of the EGP 7,000 minimum monthly wage; Hevy's is 5.6%. Lifetime costs about one month at a budget Cairo gym (EGP 500-1,500/mo) and a quarter of Hevy's undiscounted EGP 3,999.99. That gives a clean store line: "Pro for life costs less than one month at most gyms".
- **Egypt prepaid plan (Google Play only):** Google Play's Egypt payment page warns that Egypt-issued cards "may be declined for new purchases or recurring payments for existing subscriptions". It also lists carrier billing through Vodafone and e&. So in Egypt we add a **prepaid 12-month plan** (EGP 299.99, no auto-renew, can be topped up). RevenueCat supports prepaid base plans (`pendingTransactionsForPrepaidPlansEnabled`). The paywall shows it as a text link under Yearly ("Card doesn't work for subscriptions? Pay for a year up front") rather than a fourth card.

**Regional tiers.** Prices are set by hand per country in Play Console and App Store Connect. Never ship the auto-converted defaults. Always display the store's own price string.

| Tier | Markets (initial) | Monthly / Yearly / Lifetime |
|---|---|---|
| A | US, CA, UK, EEA, AU, Gulf (AE, SA, QA, KW) | $2.99 / $19.99 / $49.99 equivalents (e.g. Gulf about AED 10.99 / 74.99 / 184.99) |
| B | TR, BR, MX, ZA, MA, JO and similar middle-income markets | ≈ $1.49 / $11.99 / $29.99 equivalents |
| C | **EG**, IN, PK, NG, BD and similar | ≈ $0.79 / $5.99 / $19.99 equivalents (EG as listed above, plus prepaid in EG and IN) |

The middle-income tier cut-offs are a judgment call. Revisit them after 90 days of conversion data per country.

**Optional launch offer:** a "Founding lifetime" for the first 60 days (US $39.99, EG 799.99), with a written rule that lifetime will never be sold cheaper within the following 12 months.

### 1.4 Trial, no nagging, billing hygiene

**Pro preview (instead of a store trial)**
- 14 days with no store purchase. It starts only when the user taps "Try Pro free for 14 days" on a Pro feature or on the Pro screen, never automatically.
- Allowed once per account (`users/{uid}.proPreviewStartedAt`, set-once in the security rules) or once per device for guests (prefs key `pro.previewStartedAt`). A guest could reinstall to get another; that is accepted, because the features run on the device.
- Two days before the end, an in-app banner on Trends: "Your Pro preview ends Friday. Nothing you made will be locked." No push notification.
- At the end, no charge is possible because no card was ever given.
- Why: auto-renewing trials are the main source of billing anger in the research (Fitbod, Liftoff), and Egyptian card restrictions make card-on-file trials fail anyway. A store trial on the yearly plan can be A/B tested later.

**`UpsellPolicy` (lib/billing/upsell_policy.dart), enforced in code and unit-tested**
- Never show a paywall or Pro card: at app start, at workout start, in `ActiveSessionScreen`, on the finish summary, at the end of onboarding, or on the first 3 launches.
- Allowed entry points:
  - the user taps a Pro-badged control (`ProGate`);
  - Settings → Pro;
  - **one** dismissible Insights+ tile in Trends, only after 10 or more finished workouts, hidden for 90 days once dismissed (`upsell.trendsTileDismissedAt`).
- Rating prompt (`in_app_review`): only after the 3rd finished workout that set a PR, at most once every 120 days, never mid-workout (`review.lastPromptAt`).

**Billing hygiene**
- Purchases go through the stores only (no web checkout), so the user cancels where they bought.
- The Pro screen shows the price, the period, "Renews on {date} · Cancel anytime in Google Play / App Store", and a **Restore purchases** button. Apple requires restore for non-consumables.
- Settings → Pro → **Manage subscription** opens `customerInfo.managementURL` or RevenueCat's Customer Center (`purchases_ui_flutter`).
- Turn on the **grace period** and **account hold** in Play Console, and Billing Grace Period in App Store Connect. During grace the user keeps Pro and sees a quiet banner: "Payment problem: update it in Google Play".
- If someone buys lifetime while a subscription is active, show: "You still have an active subscription. Cancel it in Google Play so you aren't charged again", with the link. The stores don't cancel it automatically.
- Refunds go through the store's refund flow. A refund revokes the entitlement, and data is never touched.
- Leave `shouldShowInAppMessagesAutomatically` at its default (true) so the stores' own billing-issue messages appear, but never during an active workout. Defer them while `ActiveSessionScreen` is on top.

### 1.5 Unit economics (a model; the inputs are assumptions)

- **Store fee is effectively 15%.** In the US, EEA and UK, Google charges "10% + 5% billing fee" on the first $1M since 30 Jun 2026. Other markets, Egypt included, keep the legacy 15% tier, which requires enrolling (Play Console help, service fees). Apple's Small Business Program is 15% [not re-verified this session].
- **RevenueCat** is free up to $2,500 monthly tracked revenue, then 1% (revenuecat.com/pricing).
- **Firestore load per active user**, assuming 3 workouts/week × 20 sets, routine edits, and 10 sync checks a day: about 300 writes and about 300 reads a month.
- **Spark free tier** (firebase.google.com/pricing): 20K writes/day and 50K reads/day. That covers roughly 2,000 such users on writes before Blaze billing starts. Per-operation prices on Blaze depend on the location [UNVERIFIED — check firebase.google.com/pricing for the chosen region]. At any published rate, 300 operations a month cost a small fraction of a cent, so free sync is sustainable.
- **Before public launch, move to Blaze with a budget alert.** On Spark, once the project hits the daily write quota, writes fail for **every** user until the quota resets. A single large CSV import could do that.

---

## 2. Billing implementation

### 2.1 `in_app_purchase` vs RevenueCat → **RevenueCat (`purchases_flutter`)**

| | `in_app_purchase` (Flutter team) | RevenueCat `purchases_flutter` |
|---|---|---|
| Receipt validation | Needs our own server (Play Developer API, App Store Server API) or we trust the client | Done by RevenueCat's servers |
| Renewals, grace, refunds, cancellations | We consume Play RTDN via Pub/Sub plus App Store notifications in Cloud Functions, which needs the Blaze plan | `CustomerInfo` and webhooks, already handled |
| Cross-platform entitlement (buy on Android, use on iOS) | Build our own mapping | `Purchases.logIn(firebaseUid)` |
| Works offline | Build our own | `CustomerInfo` is cached and "returned while offline forever" (RevenueCat caching FAQ). Offerings are **not** kept between launches. |
| Prepaid plans, pending purchases | Do it ourselves | Supported |
| Play Billing Library 8 (required for app updates from 31 Aug 2026; extension to 1 Nov 2026) | Depends on the plugin version | Handled in SDK releases; pin one that bundles PBL 8 [verify on `pub add`] |
| Cost | $0 | Free under $2.5K/month, then 1% |
| Lock-in and privacy | None | A US-based processor that must be listed in the privacy policy |
| Effort | About 3-4 weeks including the server | About 4-6 days |

Recommendation: RevenueCat, kept behind our own interface so it can be swapped out and faked in tests, in the same way `RestAlerts` is already abstracted.

### 2.2 Store and RevenueCat configuration

- **Entitlement:** `pro`.
- **Google Play:**
  - subscription `pro` with base plans `monthly` (auto-renew, P1M), `yearly` (auto-renew, P1Y) and `yearly-prepaid` (prepaid, P1Y, in EG and IN only);
  - one-time product `pro_lifetime`, which RevenueCat acknowledges for us (Play refunds unacknowledged purchases).
- **App Store:** subscription group "Pro" with `again_pro_monthly` (`pro_monthly` is taken elsewhere in the developer account) and `pro_yearly`, plus the non-consumable `pro_lifetime`.
- **RevenueCat offerings:**
  - `default`: `$rc_monthly`, `$rc_annual`, `$rc_lifetime`;
  - `prepaid_markets` (EG, IN): the same three plus the custom package `yearly_prepaid`, chosen by RevenueCat country targeting [check that targeting is included in the free plan; the pricing page says "all features"].
- **Restore behavior** in the dashboard: set it explicitly to *Transfer to new App User ID* (see 2.5).

### 2.3 Code layout

```
lib/billing/
  billing.dart               abstract class Billing {
                               Future<void> configure();             // RevenueCat API key per platform
                               Future<void> identify(String? uid);   // logIn(uid) / logOut()
                               Future<Entitlement> refresh();        // getCustomerInfo
                               Stream<Entitlement> get changes;      // addCustomerInfoUpdateListener
                               Future<List<PlanOffer>> offers();     // getOfferings().current
                               Future<PurchaseOutcome> buy(PlanOffer o); // purchase(PurchaseParams.package(...))
                               Future<Entitlement> restore();        // restorePurchases
                               Future<Uri?> manageUrl(); }
  revenuecat_billing.dart    RevenueCatBilling implements Billing
  fake_billing.dart          FakeBilling (tests and DEMO_DATA builds)
  entitlement.dart           class Entitlement { bool isPro; ProSource source /* none|subscription|lifetime|preview */;
                               DateTime? expiresAt; bool willRenew; bool billingIssue; DateTime verifiedAt; }
  entitlement_cache.dart     SharedPreferences key 'pro.cache' (JSON); read synchronously at startup
  pro_controller.dart        ProController extends ChangeNotifier: isPro, source, canStartPreview,
                             startPreview(), restore(), buy(); merges billing + preview + cache
  pro_features.dart          enum ProFeature { coach, programs, insightsPlus, warmups, gymProfiles, themes }
  upsell_policy.dart         UpsellPolicy (pure; takes clock, counters, route state)
lib/widgets/pro_gate.dart    ProGate(feature:, child:, locked:) → lock badge; tap → pushNamed('/pro', arguments: {'feature': f.name})
lib/screens/pro_screen.dart  route '/pro' (CupertinoPageScaffold on iOS, Scaffold+AppBar on Android)
lib/screens/free_promise_screen.dart  route '/promise'
```

Wiring in `main.dart`:
- Read `EntitlementCache` before `runApp`, so there is no Pro/Free flicker.
- Call `Billing.configure()` **after** the first frame and don't await it at startup, so launch never waits on the network.
- Provide `ChangeNotifierProvider.value(value: proController)`.

### 2.4 Entitlement rules when offline (in `ProController`)

```
isPro =
     cache.source == lifetime                                  // never expires on the device
  || (cache.source == subscription && now < cache.expiresAt + 7d offline grace)
  || (preview active && now < previewStartedAt + 14d)
```

- **Only downgrade** on a *successful* `CustomerInfo` that says `pro` is inactive. Network errors, `PlatformException`s and an unconfigured SDK never downgrade.
- On every `CustomerInfo` update, write it to the cache: `source`, `expiresAt` (the entitlement's expiration date), `willRenew`, `billingIssue`, `verifiedAt`.
- Clamp time: if `now < cache.verifiedAt − 1 day` (the clock was moved back), treat `now = verifiedAt`. Don't fight clock tampering beyond that.
- **Offerings while offline:** the Pro screen shows "Connect to the internet to see prices", never cached prices. RevenueCat doesn't keep offerings between launches, and stale prices would be misleading.

### 2.5 Identity and restore flows

| Situation | Action |
|---|---|
| Guest buys | Allowed; no account is required to buy, and requiring one would also conflict with App Store rules. The purchase belongs to RevenueCat's anonymous id and the store account. |
| Guest signs in | `Purchases.logIn(uid)`, which aliases the anonymous id into `uid`, so the purchase follows the account to iOS. |
| Sign out | `Purchases.logOut()` gives a new anonymous id. The cached entitlement is cleared **unless** `source == lifetime` and the store account on the device still owns it. **Do not** auto-restore after sign-out. Restore is always user-initiated, so a guest restore doesn't move a purchase off the account without the user knowing. |
| Restore | Settings → Pro → Restore purchases (visible to guests too). If nothing is found: "No purchases found for this Google account." |
| Pending purchase (carrier billing, prepaid) | `paymentPendingError` → "Payment pending. Pro unlocks when Google confirms it." No entitlement until it is paid. |
| User cancels the purchase sheet | `purchaseCancelledError` → do nothing, no snackbar. |
| Device without Google Play (e.g. Huawei) | `configure` fails. Hide the buy buttons ("Purchases need Google Play"). The rest of the app is unaffected. |

### 2.6 Lifetime honored forever

1. `pro_lifetime` is a non-consumable (iOS) or a one-time product that is never consumed (Play), so the stores themselves always report it as owned.
2. Locally, the cache treats `source == lifetime` as permanent.
3. If RevenueCat is ever dropped, `in_app_purchase` restore can verify ownership straight from the store with no server. Write this fallback down now.
4. The terms say: "Lifetime includes every Pro feature that runs on your device, now and in the future. Features that cost us per use (e.g. AI chat) include a generous monthly allowance for lifetime owners." The shutdown clause from 1.1 also goes in the terms.
5. Never invent a "Pro Plus" tier to pull features away from lifetime owners.

### 2.7 Billing tests (`test/billing/`)

- `entitlement_test.dart`, using `FakeBilling` and a fake clock:
  - lifetime stays Pro offline for 10 years;
  - an expired subscription offline stays Pro within 7 days and drops after;
  - a network error never downgrades;
  - a successful inactive `CustomerInfo` downgrades;
  - the preview lasts 14 days and cannot start twice;
  - refund (inactive) → Free and the data is untouched.
- `upsell_policy_test.dart`: false during an active session, on the finish screen, on the first 3 launches, and within 90 days of dismissal; true only after the 10-workout threshold.
- `pro_screen_test.dart` (widget): shows the price strings from the fake store, the Restore button, the manage link and the free-promise link. With no offers it shows "Connect to the internet".
- `pro_gate_test.dart`: a locked tap pushes `/pro` with `{'feature': 'coach'}`.
- **Manual QA:** Play license testers for each base plan, prepaid top-up, the grace-period simulation, refunds, and App Store sandbox with a non-consumable restore on a second device.

---

## 3. Accounts and sync

### 3.1 Guest-first, and how data is scoped

**Today:** Welcome → mandatory 4-field sign-up for an account that lives only on the device. All local accounts share the same data, and there is no password recovery (uxOther.json; `database_helper.dart:99`).

**New flow:**
- **AppGate** replaces AuthGate in `app.dart`: first launch → the short onboarding (level, units, days; from the levels design) → `MainShell`.
- **Account becomes optional:** Settings → "Back up & sync (free)".
- **Scoping: one owner per database.**
  - The device database belongs to at most one account at a time (`sync_state.owner_uid`).
  - Firestore paths `users/{uid}/…` carry the owner, so **no table gets a `user_id`**. That means no rewrite of about 30 queries, and no possible leak between local accounts.
  - Several accounts on one device is unsupported by design. Signing into a different account always goes through the merge or erase choice in 3.8.

### 3.2 Choosing the backend → **Firebase Auth + Cloud Firestore**

| | Firebase Auth + Firestore | Supabase (Postgres + RLS) | File backup (Drive appData / iCloud) |
|---|---|---|---|
| Fit with the code | The code was written for it: UUID ids, epoch ms, one table per query (`database_helper.dart:10-17`, `routine_repository.dart:19`) | Relational and close to our SQLite schema | No server |
| Fit with the course | README plans "Firebase and AI features (Phase 4)" | Not in the course | Not in the course |
| Offline sync | We build an outbox engine (3.6) on a mature Flutter SDK | No built-in Flutter offline sync; would need PowerSync or similar (another vendor) | Not sync: whole-file snapshots, and two devices drift apart |
| Free tier | Firestore: 1 GiB, 50K reads/day, 20K writes/day; Auth free to 50K MAU | 500 MB DB, 50K MAU, **projects pause after 1 week of inactivity** | Free |
| Sign-in on 84%-Android Egypt | Google sign-in is native | Google via OAuth | Needs a Google account anyway |
| Risks | Pay-per-operation, lock-in, NoSQL | The pause is risky for a small student app; Pro plan "from $25/month" | Drive scope consent review [verify that `drive.appdata` is non-sensitive]; restoring replaces local data |

**Decision:** Firebase.
- **Free baseline before accounts exist:** an explicit **JSON backup file** (export to the share sheet, so it can go to Drive) and CSV export.
- **Leave Android Auto Backup on** (no `allowBackup` attribute today, so it is on by default). Add `data_extraction_rules.xml` to exclude the demo-image cache. Don't advertise it as a feature.

### 3.3 Auth

- **Packages:** `firebase_core`, `firebase_auth`, `cloud_firestore`, `google_sign_in`, `sign_in_with_apple`, `connectivity_plus`, `url_launcher`.
  - Run `flutterfire configure` to generate `lib/firebase_options.dart`.
  - Let `pub` choose versions compatible with Flutter 3.32 / Dart 3.8, or upgrade Flutter (see 4.2).
  - Android `minSdk` will likely need to rise to 23 for current Firebase SDKs [verify on build].
  - The `google_sign_in` 7.x API changed (`GoogleSignIn.instance.initialize()` / `authenticate()`) [verify on `pub add`].
- **Providers:**
  - **Google** (primary on Android and iOS).
  - **Apple** (iOS only, `Platform.isIOS`). App Store guideline 4.8 requires an equivalent privacy-preserving login when Google login is offered.
  - **Email + password:** minimum 8 characters, a verification email on sign-up (sync is not blocked while unverified), and "Forgot password?" → `FirebaseAuth.instance.sendPasswordResetEmail(email:)`. Use Firebase's email templates in English and Arabic.
  - **No phone/SMS:** it is billed per SMS and invites SMS-pumping fraud.
- **Linking:** `account-exists-with-different-credential` → "You signed up with Google before. Continue with Google", then `linkWithCredential`.
- **Auth failures never touch local data.** An expired or revoked token pauses sync and shows "Sign in again to resume backup". Strong's mass logouts in Mar 2025 (synthesis.md) are exactly what this rule prevents.
- **Account deletion** (Google Play policy and App Store 5.1.1(v)):
  1. Settings → Privacy → Delete account → confirm dialog → reauthenticate.
  2. Delete every document under `users/{uid}` in client-side batches, with a progress bar. The step can resume if interrupted.
  3. `currentUser.delete()` → `Purchases.logOut()`.
  4. Ask: "Also erase workouts from this phone?"
  5. Tell the user that deleting the account doesn't cancel a store subscription, and link to manage it.
- **Web deletion page:** a static page (e.g. GitHub Pages) with deletion instructions and an email contact. Play requires such a link.
- **Remove:** `PasswordHasher`, `UserRepository`, the `users` table (after the migration in 3.8), and the README's local test accounts.
- **New code:**

```
lib/account/
  account_service.dart          abstract AccountService { Stream<AccountUser?> changes; signInWithGoogle(); signInWithApple();
                                  signInWithEmail(e,p); createAccount(name,e,p); sendPasswordReset(e); signOut(); deleteAccount(); }
  firebase_account_service.dart
  account_controller.dart       replaces AuthController: status {guest, signedIn, needsReauth}, user, displayName
lib/screens/account_screen.dart route '/account'
lib/widgets/sign_in_sheet.dart  showGlassSheet with the provider buttons; the email form is an AlertDialog with a Form
lib/widgets/merge_data_sheet.dart
lib/screens/privacy_consent_screen.dart  route '/privacy-consent'
```

### 3.4 Local schema changes (migration **v5**)

Add to `DatabaseHelper.migrations[5]`. Mirror every column into the `CREATE TABLE` list, and generate the trigger SQL from one `SyncSchema` list so creates and migrations can't drift apart (arch.json flags that today they are kept in sync by hand). `NOW` stands for `CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)`.

```sql
-- change-tracking columns
ALTER TABLE routines         ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0;
ALTER TABLE workout_sessions ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0;
ALTER TABLE workout_sessions ADD COLUMN device_id  TEXT;            -- writer of the in-progress session
ALTER TABLE set_entries      ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0;
ALTER TABLE set_entries      ADD COLUMN logged_at  INTEGER;         -- also enables honest durations and order
ALTER TABLE exercises        ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0;
ALTER TABLE exercises        ADD COLUMN is_custom  INTEGER NOT NULL DEFAULT 0 CHECK (is_custom IN (0, 1));
ALTER TABLE goals            ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0;
ALTER TABLE user_profile     ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0;

-- backfills
UPDATE exercises SET is_custom = 1 WHERE id NOT LIKE 'seed-%' AND id NOT LIKE 'fedb-%';
UPDATE routines SET updated_at = created_at;
UPDATE workout_sessions SET updated_at = COALESCE(finished_at, date);
UPDATE set_entries SET logged_at = (SELECT w.date FROM workout_sessions w WHERE w.id = set_entries.session_id);
UPDATE set_entries SET updated_at = logged_at;
UPDATE exercises SET updated_at = NOW WHERE is_custom = 1 OR notes IS NOT NULL OR is_unilateral = 1;
UPDATE goals SET updated_at = NOW;
UPDATE user_profile SET updated_at = NOW;

-- sync bookkeeping (no FKs, so REPLACE is safe here)
CREATE TABLE sync_state (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  device_id TEXT NOT NULL,
  owner_uid TEXT,                                   -- NULL = guest
  applying_remote INTEGER NOT NULL DEFAULT 0 CHECK (applying_remote IN (0, 1)),
  hlc INTEGER NOT NULL DEFAULT 0                    -- max(updated_at) written or seen
);
INSERT INTO sync_state (id, device_id) VALUES (1, lower(hex(randomblob(16))));
CREATE TABLE sync_outbox (
  entity TEXT NOT NULL CHECK (entity IN ('routine','session','set','exercise','goal','profile')),
  entity_id TEXT NOT NULL, queued_at INTEGER NOT NULL,
  attempts INTEGER NOT NULL DEFAULT 0, last_error TEXT,
  PRIMARY KEY (entity, entity_id));
CREATE TABLE sync_tombstones (
  entity TEXT NOT NULL, entity_id TEXT NOT NULL, deleted_at INTEGER NOT NULL,
  PRIMARY KEY (entity, entity_id));
CREATE TABLE sync_cursors (collection TEXT PRIMARY KEY, server_ms INTEGER NOT NULL);
CREATE INDEX idx_set_entries_logged ON set_entries(session_id, logged_at);
```

**Triggers capture changes, so every write path is covered**, including cascades, `DemoSeeder` and future importers. The pattern, shown for `set_entries`; repeat it for each synced table:

```sql
CREATE TRIGGER trg_set_ins AFTER INSERT ON set_entries
WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0
BEGIN
  UPDATE sync_state SET hlc = MAX(hlc + 1, NOW) WHERE id = 1;
  UPDATE set_entries SET updated_at = (SELECT hlc FROM sync_state WHERE id = 1) WHERE id = NEW.id;
  INSERT OR REPLACE INTO sync_outbox (entity, entity_id, queued_at)
    SELECT 'set', NEW.id, NOW WHERE (SELECT owner_uid IS NOT NULL FROM sync_state WHERE id = 1);
END;
CREATE TRIGGER trg_set_upd AFTER UPDATE OF actual_reps, actual_weight, rpe, set_number, side ON set_entries
WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0
BEGIN  /* same three statements */  END;
CREATE TRIGGER trg_set_del AFTER DELETE ON set_entries
WHEN (SELECT applying_remote FROM sync_state WHERE id = 1) = 0
BEGIN
  UPDATE sync_state SET hlc = MAX(hlc + 1, NOW) WHERE id = 1;
  INSERT OR REPLACE INTO sync_tombstones VALUES ('set', OLD.id, (SELECT hlc FROM sync_state WHERE id = 1));
  INSERT OR REPLACE INTO sync_outbox (entity, entity_id, queued_at)
    SELECT 'set', OLD.id, NOW WHERE (SELECT owner_uid IS NOT NULL FROM sync_state WHERE id = 1);
END;
```

Rules for each table:
- **Stamping always runs, even for guests**, so a later merge compares real timestamps. The outbox fills **only when signed in**. Tombstones are **always** recorded, so deletes made while signed out are not undone when the user signs back in.
- **`UPDATE OF <data columns>`** means the inner `UPDATE … SET updated_at` never re-fires the trigger.
- **`routine_exercises`:** insert, update and delete triggers stamp **the parent routine** and enqueue `('routine', routine_id)`. Items are not separate sync entities, because they get new UUIDs on every save.
- **`exercises`:** the insert trigger only fires `WHEN NEW.is_custom = 1`, so `LibrarySeed.applyTo` never enqueues 866 rows. The update trigger covers `name, muscle_group, equipment_type, notes, is_unilateral, weaker_side`. `machine_photo_url` and `instructions`/`demo_images` are not synced in v1.
- **`workout_sessions`:** the update trigger covers `date, duration_seconds, routine_id, finished_at, device_id`. A routine delete sets `routine_id` to NULL on its sessions; that fires the trigger, so the change syncs.
- **`user_profile`:** `ProfileRepository.save` uses REPLACE. SQLite fires delete triggers for REPLACE only when `recursive_triggers` is on (it's off by default), so only the insert trigger runs. That is what we want: stamp and enqueue, no tombstone.
- **Models:** `SetEntry` gains `loggedAt`, set in `ActiveSessionController.logSet`. `WorkoutSession` gains `deviceId`, set in `start()`. No other repository changes.
- **`pruneEmptySessions`** becomes `WHERE (device_id IS NULL OR device_id = <this device>) AND date < now − 1h AND id NOT IN (…)`. Without this, a session started on another device that arrives before its sets would be pruned, and the tombstone would delete it remotely.

### 3.5 Firestore data model and security rules

Location: choose `europe-west1` or `eur3` when the project is created; it can't be changed later (privacy reasoning in 3.9). Turn off Firestore's local cache with `Settings(persistenceEnabled: false)`: SQLite is the source of truth and the outbox already makes writes durable.

Every document carries `updatedAt` (int, the client's hybrid clock), `serverUpdatedAt` (`FieldValue.serverTimestamp()`), `deviceId` and `deleted` (bool).

| Path | Fields |
|---|---|
| `users/{uid}` | `displayName, createdAt, consent{cloudAt, bodyDataAt, version}, proPreviewStartedAt?, lastWriteAt, lastWriteDevice` |
| `users/{uid}/routines/{id}` | `name, createdAt, items:[{exerciseId, targetSets, targetReps, targetWeightKg, order, restSeconds, setRestSeconds?}]` |
| `users/{uid}/sessions/{id}` | `date, durationSeconds, routineId?, finishedAt?, deviceId` (`deviceId` = the device that writes this session) |
| `users/{uid}/sets/{id}` | `sessionId, exerciseId, exerciseName, muscleGroup, reps, weightKg, rpe?, setNumber, side?, loggedAt` |
| `users/{uid}/exercises/{id}` | `isCustom; if custom: name, muscleGroup, equipmentType; always: notes?, isUnilateral, weakerSide?` |
| `users/{uid}/goals/{id}` | `type, targetValue, targetExerciseId?` |
| `users/{uid}/meta/profile` | `heightCm?, weightKg?` (only with body-data consent) |
| `users/{uid}/meta/settings` | `unit, defaultRestSeconds, experienceLevel` (appearance stays per device) |
| `users/{uid}/meta/device_{deviceId}` | `lastSyncAt, appVersion, pendingCount, oldestPendingAgeSec` (sync health, see 3.11) |

`sets` is a flat collection, not a subcollection, so one cursor query covers it. A tombstone document keeps only `deleted: true` and the bookkeeping fields.

```
rules_version = '2';
service cloud.firestore {
  match /databases/{database}/documents {
    function owner(uid) { return request.auth != null && request.auth.uid == uid; }
    function stamped()  { return request.resource.data.serverUpdatedAt == request.time
                              && request.resource.data.updatedAt is int; }
    function notStale() { return request.resource.data.updatedAt >= resource.data.updatedAt; }
    function tombFinal(){ return resource.data.get('deleted', false) == false
                              || request.resource.data.get('deleted', false) == true; }
    match /users/{uid} {
      allow read, delete: if owner(uid);
      allow create: if owner(uid);
      allow update: if owner(uid)
        && (!('proPreviewStartedAt' in resource.data)
            || request.resource.data.proPreviewStartedAt == resource.data.proPreviewStartedAt);
      match /{col}/{id} {
        allow read, delete: if owner(uid);
        allow create: if owner(uid) && stamped()
          && col in ['routines','sessions','sets','exercises','goals','meta'];
        allow update: if owner(uid) && stamped() && notStale() && tombFinal();
      }
    }
  }
}
```

### 3.6 Sync engine

```
lib/sync/
  sync_schema.dart        SyncSchema: synced tables, data columns, trigger SQL generator (used by onCreate and migrations[5])
  sync_mappers.dart       one mapper per entity: localRow ↔ document (routine embeds items; set denormalizes exerciseName)
  remote_store.dart       abstract RemoteStore { Future<void> commit(List<RemoteWrite> w);
                            Future<List<RemoteDoc>> changedSince(String col, int serverMs, {int limit = 500});
                            Future<RemoteHead> head(); }   // reads users/{uid}
  firestore_remote_store.dart
  fake_remote_store.dart  in memory, for unit tests
  sync_engine.dart        SyncEngine(db, remote): Future<SyncReport> syncOnce()  = pull() then push()
  sync_controller.dart    ChangeNotifier + WidgetsBindingObserver: status, lastSyncedAt, pendingCount, error
```

**`pull()`**
1. `head()` reads `users/{uid}` (1 read). If `lastWriteAt` ≤ our largest cursor, or the last writer is this device, skip.
2. Pull collections in dependency order: `exercises → routines → sessions → sets → goals → meta`. Query `where serverUpdatedAt > cursor − 5 s, orderBy serverUpdatedAt, limit 500`, page by page. The 5 s overlap guards against timestamp edges; applying a document twice is harmless.
3. Apply each page in **one transaction**:
   - `UPDATE sync_state SET applying_remote = 1` at the start and `0` at the end, in the same transaction. A crash rolls back to 0.
   - `PRAGMA defer_foreign_keys = ON`, available since SQLite 3.8.0.
4. Per document:
   - A local tombstone exists → skip. Deletes are final; the local delete will be pushed.
   - `doc.deleted` → delete the local row (SQLite cascades) and record a tombstone.
   - No local row → insert.
   - The row is in the outbox and local `updated_at` > `doc.updatedAt` → skip (ours wins and will be pushed).
   - Otherwise, if `doc.updatedAt` ≥ local → update.
   - **Always UPDATE-then-INSERT, never `INSERT OR REPLACE`.** REPLACE deletes the parent row first, so a session's sets would cascade away (the same reason as `routine_repository.dart:42-43`). UPSERT is also unavailable on Android's built-in SQLite before 3.24 (API 28 ships 3.22 [per Android's SQLite version table; not re-checked]).
   - A routine document replaces its items (delete and re-insert with fresh local ids). This mirrors `RoutineRepository.save`.
5. **Set with an unknown session:**
   - session tombstoned → drop the set;
   - session simply not here yet → don't move the `sets` cursor past it, and retry next cycle.
6. **Set with an unknown library exercise** (the other device has a newer library) → insert a placeholder exercise from `exerciseName`/`muscleGroup` with `instructions` NULL. Extend `LibrarySeed.applyTo` to fill in rows where `instructions IS NULL`, because today it inserts with `ConflictAlgorithm.ignore`.
7. Raise `sync_state.hlc` to `max(hlc, doc.updatedAt)`, clamped to `now + 1 day` so a device with a clock far in the future can't take over.
8. After applying, call `load()` on the affected stores (Library, Routine, History, Goal).

**`push()`**
1. Snapshot `SELECT * FROM sync_outbox ORDER BY queued_at LIMIT 400`.
2. Build each document from the **current** local row (or its tombstone) and add it to one batch, together with `users/{uid}{lastWriteAt: serverTimestamp, lastWriteDevice}` (merge).
3. On a successful commit, run `DELETE FROM sync_outbox WHERE entity = ? AND entity_id = ? AND queued_at = <snapshot value>`. A change made *while* the push was running has a newer `queued_at` and stays queued.
4. `permission-denied` (a stale write rejected by `notStale`, or `tombFinal`) → retry the batch one document at a time. Drop the entries that were stale and pull that collection again.
5. Network error → `attempts++`, back off for `min(2^attempts s, 15 min)`.
6. A session with zero sets is not pushed until it has one. Prune can then remove it without a remote delete.

**Conflict rules**

| Entity | Rule | Why it's safe |
|---|---|---|
| Set | Append-only document with a unique UUID. Edits are last-writer-wins on `updatedAt`. Deletes are final. | Two devices can never create the same set, so concurrent logging can't conflict. This is the "append log" where it matters, without building a general op log or CRDT. |
| Session | One writer (`deviceId`). Last-writer-wins otherwise; `finishedAt`, once set, is never cleared. | Another device sees the session as **read-only "In progress on Pixel 7"**. "Continue here" takes it over (sets `device_id`). If the first device then gets a remote change of writer while its screen is open: "This workout continued on another device" → close it. |
| Set numbers | Display order is `(set_number, logged_at)`. The finishing device renumbers each exercise 1..n by `logged_at`. | Tolerates two devices that logged the same session while offline. |
| Routine | Last-writer-wins on the whole document (items embedded). If a pull overwrites a routine you had edited locally, show the snackbar "'Push Day' was updated from your other device". | Routines are rarely edited on two devices at once. A conflict copy is deferred. |
| Exercise overlay (notes, single-side) and custom exercises | Last-writer-wins per document. | |
| Goal | Insert and delete only. | No conflicts possible. |
| Profile, settings | Last-writer-wins per document. | |

This is not general multi-writer replication on purpose. The research shows sync losing sets is the category's worst failure (Strong: 43% of written 1-3★ reviews, synthesis.md). The design removes that failure by keeping sets append-only and allowing one writer per live workout.

### 3.7 When sync runs, and status

**`SyncController`** (a `WidgetsBindingObserver`):
- `resumed` → `syncOnce()`;
- `paused` → push only;
- connectivity back online (`connectivity_plus`) → `syncOnce()`;
- every 10 minutes while in the foreground;
- 2 s after a set is logged (debounced push), so every set is backed up as it happens;
- immediately on Finish.

It never blocks the UI. Logging never waits on the network.

**Status text** (Settings → Account card subtitle):
- "Backed up · just now"
- "12 changes waiting, will back up when online"
- "Backup paused: sign in again"

Home shows a small cloud-off icon only after more than 24 h of errors.

**First full pull** for a large history: show a `LinearProgressIndicator` sheet, and apply in chunks of 500 with `await Future<void>.delayed(Duration.zero)` between chunks to avoid jank.

### 3.8 Migrating existing data and the sign-in/sign-out flows

**Existing local accounts** (one-time, in `LegacyAuthMigration.run(db, prefs)` in `main.dart` right after `DatabaseHelper.open`):
1. Read the `users` row whose id is in `auth.currentUserId` (or the only row) and copy `display_name` to the prefs key `profile.displayName`.
2. Set `onboarding.done = true` for upgraded installs, then remove `auth.currentUserId`.
3. All existing data, including data several local accounts created together, becomes the guest data set. It can't be split, because it was never separated (arch.json). Show a one-time snackbar: "Your workouts are now on this device without a login. Turn on free backup in Settings."
4. Drop the `users` table in the *next* schema version, not in v5, as a safety margin.

**Sign-in cases**

| Case | Flow |
|---|---|
| Guest with local data signs into a **new** account | Consent screen (3.9) → `owner_uid = uid` → bulk-enqueue everything: `INSERT OR REPLACE INTO sync_outbox SELECT 'set', id, NOW, 0, NULL FROM set_entries` (and the same for every entity and every tombstone) → a normal push empties it, with a progress bar ("Backing up 1,234 sets… 40%"). It resumes after a crash because the outbox lives in SQLite. |
| Fresh install signs into an **existing** account | Cursors at 0 → full pull. |
| Guest **with** local data signs into an **existing** account with data | `merge_data_sheet`: **Merge** (UUIDs make the union duplicate-free; the same library exercise's notes resolve by last writer; account settings win; afterwards, offer "Remove N duplicate routines?" for identical name+items) · **Erase this phone's guest data and sign in** · **Cancel**. There is no "keep separate", because one owner per database. |
| Sign out | If the outbox is empty: **Remove workouts from this phone** (recommended; they're safe in the account) or **Keep a copy here** (becomes guest data, sync stops). If the outbox isn't empty: "12 changes haven't backed up yet" and "Remove" is disabled until the push finishes or the user confirms. |
| Account deleted elsewhere / user disabled | `needsReauth` → sync paused and local data kept. |

### 3.9 Privacy (Egypt PDPL and GDPR basics; get a lawyer's confirmation before commercial launch)

**What the law requires (as reported):**
- The executive regulations of PDPL Law 151/2020 (Ministerial Decree 816 of 2025) took effect on 2 Nov 2025.
- A transfer of personal data outside Egypt needs **data-subject consent and a PDPC cross-border license**.
- Health data is **sensitive** and needs explicit written consent.
- Breaches must be reported to the PDPC within 72 h, and affected users told within three working days.
- Controllers must provide access, correction and objection.
- Holders of 1-100,000 records are exempt from license *fees*, but not, as reported, from licensing itself.
- Sources: Chambers and DataGuidance summaries. One summary gives a compliance deadline of 1 Nov 2026; another states none [verify].

**Design consequences:**
- **Data minimization.** The cloud gets training data, display name, and the email inside Firebase Auth. No date of birth, gender, location or advertising ids. No ads or attribution SDKs, and `automaticDeviceIdentifierCollectionEnabled: false` in RevenueCat.
- **Consent screen before the first upload** (`/privacy-consent`):
  - plain-language summary, data location (EU region), list of processors (Google Firebase, RevenueCat);
  - an explicit checkbox for training data (treat workout data conservatively, as possibly health-related);
  - a **separate `SwitchListTile.adaptive`, off by default**, for body measurements (height and weight; later, body-weight history).
  - Store `consent{cloudAt, bodyDataAt, version}` in `users/{uid}` and in prefs.
- **Crash reporting (Crashlytics) is opt-in** from onboarding ("Help fix crashes"), off until the user switches it on.
- **Rights:** export (CSV + JSON, free), edit in the app (correction), delete account (3.3), withdraw consent (stop sync and delete cloud data).
- **Store paperwork:**
  - Play Data safety: Personal info (name, email), Health & fitness (fitness info), Financial info (purchase history, via the stores and RevenueCat); encrypted in transit; deletion available.
  - Apple privacy labels: the same.
  - Privacy policy URL; target audience 13+ and not aimed at children.
- **Location:** there is no Egypt region to keep data in-country. An EU region is GDPR-native and the most likely to be judged adequate. Note in the privacy policy that data is stored in the EU.
- **Breach runbook** (a one-page doc): who checks Firebase logs, the PDPC 72-hour notice, the email to users.

### 3.10 Sync edge cases (each has a test in 3.12)

- A push is in flight while a set is logged → it stays queued (`queued_at` check).
- Two devices log the same session offline → both sets are kept, and numbers are fixed on Finish.
- A remote deletion of the session the user has open → handled like a takeover.
- Prune vs a session from another device → `device_id` guard.
- A library exercise missing on this device → placeholder.
- Clock skew → the hybrid clock plus clamping.
- Spark quota exhausted → writes stay in the outbox and are retried. Move to Blaze before public launch.
- Very large import (16K sets) → the outbox drains over several cycles, with a progress bar.
- Old Android SQLite → no UPSERT, no window functions, no JSON functions in sync SQL.
- Sign-out during a push → cancel the engine first, then clear `owner_uid`.

### 3.11 Why no watch app yet

1. **A watch is a second live writer to the in-progress workout.** That is exactly the case 3.6 rules out, and the source of Strong's ghost workouts and lost sets (43% of its written 1-3★ reviews; sentiment.json).
2. Flutter can't build the watch UI. It would mean a native Wear OS (Compose) or watchOS (SwiftUI) codebase, plus Data Layer / WatchConnectivity queues on both ends.
3. It isn't required to rate well: Boostcamp and Alpha have no watch app and still rate 4.8-4.9 (synthesis.md).
4. **First:** a free Android ongoing notification with a countdown and a "Log set" action, and an iOS Live Activity. These cover most of what people want from a watch.
5. **Gate for starting a watch app:** at least 3 months of production sync with zero confirmed set loss, measured with `meta/device_*` (`oldestPendingAgeSec` < 24 h for 99% of devices; no unresolved orphan sets).
6. **When it comes:** Wear OS first, built as a **remote control of the phone's session**. The phone stays the only writer and the watch sends commands. It is not an independent copy of the data.

### 3.12 Accounts and sync tests

- `test/db/migration_v5_test.dart`:
  - a v3 fixture (extend `migration_test.dart`'s pattern) → v5: columns exist; `is_custom` backfilled for UUID ids only; `updated_at`/`logged_at` backfilled; one `sync_state` row with a device id;
  - a fresh create has the same schema as a migrated database (compare normalized `sqlite_master`).
- `test/sync/triggers_test.dart`:
  - guest: stamps and tombstones, but no outbox;
  - signed in: insert, update and delete enqueue;
  - `applying_remote = 1` → nothing recorded;
  - **deleting a session creates tombstones for its cascaded sets** (verifies that foreign-key cascades fire triggers on our SQLite);
  - a routine save enqueues one `routine` entry, not one per item;
  - `LibrarySeed.applyTo` enqueues nothing;
  - REPLACE on the profile enqueues once and leaves no tombstone.
- `test/sync/hlc_test.dart`: with the device clock behind, `updated_at` = `hlc + 1`; remote values in the future are clamped.
- `test/sync/sync_engine_test.dart` (with `FakeRemoteStore`):
  - push empties the outbox, and a failure keeps it with `attempts++`;
  - an older remote doesn't overwrite a newer local change; a newer remote does;
  - tombstones are final both ways;
  - a set before its session in the same page applies (deferred FKs);
  - an orphan set holds the cursor back;
  - applying the same page twice is a no-op;
  - **pulling a session update keeps its sets** (catches REPLACE regressions);
  - an unknown `fedb-*` exercise → placeholder.
- `test/sync/merge_test.dart`: guest ∪ remote with no duplicates; notes resolved by last writer; duplicate-routine detection.
- `test/sync/prune_test.dart`: an empty session from another device survives `pruneEmptySessions`.
- `test/account/legacy_auth_migration_test.dart`: `SharedPreferences.setMockInitialValues` → the display name moves; the session key is removed.
- `test/widget/app_gate_test.dart`: first launch → onboarding → Home with no account. The current `widget_test.dart` (Welcome → Sign Up validation) is replaced.
- Security rules: run `@firebase/rules-unit-testing` against the emulator, covering owner-only access, stale-update rejection, final tombstones and set-once preview. Run them in CI; this is a separate JS test.

---

## 4. Growth

### 4.1 Arabic and RTL

**Infrastructure**
- Add `flutter_localizations` (SDK) and `generate: true` to `pubspec.yaml`.
- `l10n.yaml`: `arb-dir: lib/l10n`, `template-arb-file: app_en.arb`, `untranslated-messages-file: build/untranslated.json`. CI fails if it is non-empty.
- `MaterialApp(localizationsDelegates: AppLocalizations.localizationsDelegates, supportedLocales: AppLocalizations.supportedLocales, locale: settings.localeOverride)`.
- The Settings Language row (`settings_screen.dart:216-228`) becomes real: System / English / العربية (prefs key `settings.locale`).

**Strings**
- About 278 literals in `lib/screens`, `lib/widgets` and `lib/state`, plus interpolated ones.
- Use ICU plurals ("{count, plural, =1{1 set} other{{count} sets}}"). Arabic has six plural forms.
- Dates use `DateFormat(…, locale)`; there are 8 `DateFormat(` call sites.
- Have a native speaker review the gym vocabulary.

**RTL fixes found by grep:**
- `EdgeInsets.only(right:)` → `EdgeInsetsDirectional.only(end:)` in `routine_builder_screen.dart:419`, `active_session_screen.dart:787` and `exercise_details_sheet.dart:296`.
- `Alignment.centerLeft/Right` → `AlignmentDirectional.centerStart/End` in `routine_builder_screen.dart:513`, `active_session_screen.dart:629, 786` and `common.dart:256`. Line 786 is the swipe-to-delete background, which must follow the swipe direction.
- `charts.dart:123` `TextAlign.right` → `TextAlign.end`.
- `common.dart:327` `right: -4` → `PositionedDirectional(end:)`.
- **`glass_nav_bar.dart:212-213, 366-367`:** the draggable lens is placed with absolute `left`. In RTL its index-to-x mapping must be mirrored.
- `common.dart:44`: `Icons.arrow_back_ios_new_rounded` → `Icons.adaptive.arrow_back` (it flips automatically).

**Do not mirror:**
- The physical **Left/Right** side labels for single-side sets.
- The barbell plate graphic (it's symmetric).
- Digits inside numbers.

**Charts:** time runs right-to-left per Material's bidirectional guidance [verify with Arabic-speaking testers].

**Numerals:** a setting with Western digits (123) as the default for weights and reps, because plates and machines are labelled that way, and Arabic-Indic (١٢٣) as an option (`settings.digits`). Format through `NumberFormat` with an explicit numbering system.

**Fonts:** Barlow and Big Shoulders have no Arabic glyphs. Bundle an OFL Arabic font, for example IBM Plex Sans Arabic or Cairo, in two weights, offline like the existing fonts. Add it as `fontFamilyFallback` in `buildAppTheme`. Numerals stay in Big Shoulders.

**Exercise library**
- Arabic names for the ~150 most common exercises in `assets/data/exercises_ar.json` (id → name). Keep the English name as the subtitle; Egyptian gyms use English names a lot.
- Search matches both languages, with normalization in `LibraryStore._words`: strip diacritics; أ/إ/آ → ا; ة → ه; ى → ي.
- Instructions stay in English in v1.
- Content asks from Egyptian reviewers: more home, band and bodyweight routines, as free starter routines (sentiment.json).

### 4.2 Android-first: what blocks a Play release

1. **Final `applicationId`** before the first upload; it can't change afterwards. `com.csen1114.workout_tracker` is a course id.
2. **Release signing:** today it uses the debug keys (`build.gradle.kts`). Create an upload keystore and use Play App Signing.
3. **targetSdk 36:** required for new apps and updates from 31 Aug 2026 (extension to 1 Nov 2026). Flutter 3.32 defaults to 35, and AGP 8.7.3 may need an upgrade for compileSdk 36 [verify]. This probably means **upgrading Flutter**, which also lets you drop the hand-written UIScene workaround (README). Allow 1-3 days.
4. **Play Billing Library 8,** through `purchases_flutter`.
5. **`SCHEDULE_EXACT_ALARM`:** Play restricts it to alarm and clock apps (synthesis.md). Switch rest alerts to an ongoing notification with a chronometer countdown plus an inexact alarm, which is the rest-timer design's job.
6. **Closed test:** personal developer accounts created after 13 Nov 2023 need **12 testers opted in for 14 consecutive days** before getting production access (Play Console help). Recruit gym friends and GUC classmates early.
7. Privacy policy URL, Data safety form, account-deletion URL, content rating, "Contains ads: No".

### 4.3 Store listing positioning (against Strong without naming it)

- **Name:** "Workout Tracker" is generic and invisible in search. Suggested: **"Plateroom: Gym Workout Log"** (26 of 30 characters), from the app's "Plate room" design identity (README). Check the trademark first.
- **Short description** (69 of 80): "Free gym log with unlimited routines & charts. No ads. Works offline."
- **Screenshot order:**
  1. one-tap set logging, even offline;
  2. **unlimited routines, free** (aimed at Strong's 3-template cap);
  3. **charts free, no time limit** (aimed at Strong's paywalled graphs and Hevy's 3-month window);
  4. left/right logging for single-arm and single-leg work (gap #5; Strong lacks it);
  5. free backup and sync, no account needed to start;
  6. Arabic interface.
- **Description:** "Import your history from other apps (CSV)". Name Strong and Hevy only inside the app's import screen, not in store text; Play's metadata policy restricts references to other apps [verify the current policy text].
- **Arabic listing** for Egypt and the Gulf, with Arabic screenshots, e.g. «سجّل تمرينك بدون إنترنت — روتينات ورسوم بيانية بلا حدود، مجانًا». Have a native speaker review it.

### 4.4 Ads, referrals, growth loops

- **Never any ads, and no data sales.** Say so in the listing and on `/promise`. Ads are tolerated less than a cheap subscription (synthesis.md, weak).
- **v1 growth loop, no server needed:**
  - **Share a routine** as a QR code or a small `.json` file through the share sheet; importing it is free;
  - gym posters in Cairo with starter-routine QR codes;
  - coaches handing out programs.
- **v2 referrals,** once Cloud Functions exist (Blaze): an invited friend who logs 3 workouts gives both people a 30-day Pro preview, capped at 3 per year, checked on the server. Store referral credits would need Play promo codes or Apple offer codes, which are awkward for automatic referrals, so the reward is a preview rather than store credit.

---

## 5. Sequence and effort

Estimates are focused dev-days for one developer who knows this codebase. They are judgment calls, not measurements.

| # | Milestone | Days | Notes |
|---|---|---|---|
| M0 | `git init`, CI (`flutter analyze` + `flutter test`, currently 36 green) | 0.5 | arch.json: the project has no version control |
| M1 | Guest-first: AppGate, onboarding hook, legacy-auth migration, remove the dead Settings rows and "Phase N" text; the data-integrity fixes from arch.json (builder save crash, double-tap set log, goal save crash, duration inflation) | 3 + 3 | Course Phase 3 |
| M2 | **Data ownership:** CSV export, JSON backup export/import (reusing the sync apply code), Strong/Hevy CSV import | 6 | Free forever, and needed for trust before charging |
| M3 | Sync schema v5 (columns, triggers, outbox, tombstones, hybrid clock) + tests | 4 | |
| M4 | Firebase project, Auth (Google, Apple, email, reset, linking), Account screen, delete account | 5 | Course Phase 4 |
| M5 | SyncEngine, FirestoreRemoteStore, rules + emulator tests, merge and sign-out flows, status UI | 11 | Course Phase 4 |
| M6 | Privacy and release hygiene: consent, policy, deletion page, Data safety, applicationId, signing, targetSdk 36 (+ Flutter upgrade), exact-alarm fix | 5 | |
| M7 | Arabic and RTL: l10n setup, ~300 strings, RTL fixes, Arabic font, 150 exercise names, search normalization | 10 | Can run alongside M3-M5 |
| M8 | **Pro features v1:** adaptive coach (shared with the levels/progression design), Insights+, warm-up calculator, gym profiles | 16-20 | |
| M9 | Billing: RevenueCat, store products, `Billing`/`ProController`/`EntitlementCache`, Pro screen, preview, `UpsellPolicy`, restore/manage, prepaid, tests, license-tester QA | 7 | |
| M10 | Closed beta: 12 testers for 14 days (calendar time), sync soak running 4 weeks (overlaps) | — | |
| | **Total before charging** | **about 70-75 days** | |

**Don't charge until all of these are true:**
1. Sync has run in beta for at least 4 weeks with zero confirmed set loss, and the oldest pending outbox entry is under 24 h for 99% of devices.
2. Export, import and account deletion work.
3. The integrity bugs (M1) are fixed.
4. The free promise is published.
5. At least two substantial Pro features are tested, and the preview works.
6. Restore, manage, lifetime, grace period and prepaid have been tested with license testers on Play and in the App Store sandbox.
7. The Play closed-test requirement is met; targetSdk 36 and Billing Library 8 are in place.
8. There is a support email with a stated response time.

**Course fit:** M1 and M7 match "Phase 3" (languages, settings). M3-M5 and the coach in M8 match "Phase 4" (Firebase and AI), per README. Billing (M9) can come after the course is submitted, since nothing in the course needs it.

---

## 6. Course concepts this work makes visible

The "no" and "partially" statuses come from lectures.json.

| Concept | Status in lectures.json | Where it appears |
|---|---|---|
| App lifecycle `WidgetsBindingObserver` (L4) | no | `SyncController`: sync on `resumed`, push on `paused` |
| Named routes + `arguments` + `ModalRoute` (L5) | no | `/account`, `/pro` with `{'feature': …}`, `/promise`, `/privacy-consent` |
| `CupertinoPageScaffold`/`CupertinoNavigationBar` by platform (L4) | no | Pro and Account screens on iOS |
| `Platform.isIOS` (L4) | partially | Apple sign-in only on iOS; "Manage in Google Play / App Store" text |
| `Card` (L3), `ElevatedButton`/`FilledButton` (L2) | no | Plan cards and Buy/Restore buttons on `/pro` |
| `SegmentedButton` (M3) | no | Language choice (System / EN / AR) |
| `AlertDialog` with a `Form` (L5) | partially | Email sign-in and password-reset dialog |
| `showModalBottomSheet` (L3), `SwitchListTile.adaptive` (L4), `LinearProgressIndicator` | yes | Merge sheet, consent toggles, backup progress |
| `SharedPreferences` (L5) | yes | `pro.cache`, `settings.locale`, consent flags, upsell counters |
| `intl` `DateFormat` (L3) | yes | Localized dates (`ar`) |
| `Image.asset` (L5) | no | Google and Apple sign-in brand marks; Pro feature illustrations |
| sqflite migrations and transactions (L3) | yes | v5 migration, triggers, transactional remote apply |

---

## 7. Open questions for the student

1. App name and final `applicationId`. Both are permanent on Play.
2. Do you accept that several accounts on one device are not supported (one owner per database)?
3. Should body measurements be synced at all in v1? The design has them off by default and behind separate consent.
4. Should the Founding lifetime offer run?
5. Upgrade Flutter now (needed for targetSdk 36), or after the course is submitted, accepting the Play deadline extension to 1 Nov 2026?

---

## 8. Verification ledger

| Claim | Source | Confidence |
|---|---|---|
| Schema v3; migration map; no user_id/updated_at; users table; "Phase 4" comments | `database_helper.dart:24, 62-97, 99-185`; `auth_controller.dart:18-19`; README | High (read) |
| Routine save re-inserts items with new UUIDs; UPDATE-then-INSERT to avoid cascades | `routine_builder_screen.dart:170`; `routine_repository.dart:40-61` | High |
| Set renumbering; prune on launch; profile REPLACE | `session_repository.dart:52-73`; `main.dart:48`; `profile_repository.dart:17-21` | High |
| Library id prefixes; custom exercises use UUID v4 | `exercises.json` (866 entries); `seed_data.dart`; `library_store.dart:48` | High |
| Android ids, debug signing, exact-alarm permission; AGP 8.7.3; Flutter 3.32.8 defaults compile/target 35, min 21 | `build.gradle.kts`; `AndroidManifest.xml`; `settings.gradle.kts:21`; Flutter SDK `FlutterExtension.kt:23-34` | High |
| About 278 string literals; RTL-sensitive lines | grep over `lib/` (this session) | High (approximate count) |
| Competitor prices US/EG; Egypt minimum wage EGP 7,000; gym prices; EGP 51.9/USD; "never paywall" list; affordability band | synthesis.md §4, sentiment.json `pricingSentiment` (the affordability band is the researcher's unsourced estimate) | As sourced; band is weak |
| Strong 43% sync complaints; Boostcamp/Alpha 4.8-4.9 with no watch | synthesis.md §1, §3 | As sourced |
| RevenueCat free to $2.5K MTR then 1% | revenuecat.com/pricing (fetched) | High |
| RevenueCat CustomerInfo cached offline forever; offerings not kept between launches | RevenueCat caching FAQ (context7) | High |
| RevenueCat prepaid plans and `pendingTransactionsForPrepaidPlansEnabled` | RevenueCat docs; pub.dev `PurchasesConfiguration` (context7) | High |
| Egypt Play payment methods: cards, Vodafone and e& carrier billing; warning about Egyptian cards and recurring payments | support.google.com/googleplay/answer/2651410 (country EG, fetched) | High |
| Play fee: US/EEA/UK "10% + 5% billing fee" from 30 Jun 2026; legacy 15% elsewhere | Play Console help, service fees (answer 112622, fetched) | High |
| Apple Small Business Program 15% | Not re-verified this session | Medium |
| Firestore Spark 1 GiB / 50K reads / 20K writes per day; Auth free to 50K MAU | firebase.google.com/pricing (fetched) | High |
| Firestore per-operation prices on Blaze | UNVERIFIED — needs firebase.google.com/pricing for the chosen location | — |
| Supabase free: 500 MB, 50K MAU, pauses after 1 week; Pro from $25/mo | supabase.com/pricing (fetched) | High |
| Play target API 36 from 31 Aug 2026, extension to 1 Nov 2026 | Play Console help (answer 11926878) via search results | High |
| Play Billing Library 8 required from 31 Aug 2026 | developer.android.com deprecation FAQ via search results | High |
| Closed test: 12 testers for 14 days, personal accounts created after 13 Nov 2023 | Play Console help (answer 14151465) via search results | High |
| PDPL executive regulations (Decree 816/2025, in force 2 Nov 2025); transfer license and consent; health data sensitive; 72 h breach notice; fee exemption up to 100K records | Chambers summary (fetched), DataGuidance/Tamimi search results; one summary gives a 1 Nov 2026 deadline, another states none | Medium — needs a lawyer |
| UPSERT needs SQLite 3.24; API 28 ships 3.22; `defer_foreign_keys` from 3.8.0; REPLACE fires delete triggers only with recursive_triggers; FK cascades fire triggers | sqlite.org and Android SQLite version table, from memory | Medium — covered by tests in 3.12 |
| Firebase needs minSdk 23; google_sign_in 7.x API; `drive.appdata` non-sensitive; AGP version needed for SDK 36; Play metadata rule on naming competitors; Material guidance on mirroring charts | Not verified this session | Low — marked [verify] in the text |
| Proposed prices, tiers, preview length, upsell thresholds, effort days, Firestore usage per user | Design decisions and models by this doc | n/a (proposals) |

Sources:
- [RevenueCat pricing](https://www.revenuecat.com/pricing/)
- [Google Play payment methods, Egypt](https://support.google.com/googleplay/answer/2651410?hl=en&co=GENIE.CountryCode%3DEG)
- [Play service fees](https://support.google.com/googleplay/android-developer/answer/112622?hl=en)
- [Play target API requirements](https://support.google.com/googleplay/android-developer/answer/11926878?hl=en)
- [Play Billing Library deprecation FAQ](https://developer.android.com/google/play/billing/deprecation-faq)
- [Play testing requirements for new personal accounts](https://support.google.com/googleplay/android-developer/answer/14151465?hl=en)
- [Firebase pricing](https://firebase.google.com/pricing)
- [Supabase pricing](https://supabase.com/pricing)
- [Chambers: Egypt PDPL executive regulations](https://chambers.com/articles/a-first-look-at-egypt-s-personal-data-protection-executive-regulations)
- [Al Tamimi: Egypt executive regulations](https://www.tamimi.com/law_update_articles/from-policy-to-practice-egypt-issues-executive-regulations-of-the-personal-data-protection-law/)
- [DataGuidance: Egypt](https://www.dataguidance.com/jurisdictions/egypt)
- [TPAY/Vodafone Egypt carrier billing](https://communicationsafrica.com/mobile/tpay-mobile-vodafone-egypt-launch-digital-payment-on-google-play)

Evidence files read: `/private/tmp/claude-501/-Users-omaric-Desktop-Semester-9-Mobile-Application-Development/c59669f9-7283-4aa1-91af-2ce165b1047b/scratchpad/research/{synthesis.md, competitors.json, sentiment.json, arch.json, uxOther.json, lectures.json}`. `uxLog.json` was not read; this design didn't depend on it. Code verified under `/Users/omaric/Developer/workout_tracker/lib/{db,state,models,screens}`, `android/`, `ios/Runner/Info.plist`, `test/db/migration_test.dart`.