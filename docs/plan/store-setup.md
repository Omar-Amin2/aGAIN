# Store setup: selling Pro on the App Store and Google Play through RevenueCat

_Written 17 October 2026 against the code at that date. Store dashboards change; where a label
on screen differs from this page, use the matching control and write the new label down for the
hand-back (section 9)._

_Status (17 Oct, evening): much of sections 2 to 4 was saved the same day; the record is
`docs/plan/manual-steps.md` (Billing and Pro), and what is left, in order, is
`docs/release/publish-checklist.md` (1.0.1). Where what was saved differs from this page (the
grace periods, Play's lifetime purchase option `lifetime`), the checklist says what to do._

## 0. Read this first

### Who this is for

A Claude Code session on the owner's computer that drives the owner's Brave browser through the
Claude in Chrome extension, **with the owner sitting next to it**. A person can follow it too.
Work top to bottom: the sections are in the order things depend on each other. Tick each box
(`[x]`) in your own notes as you go, and at every **STOP** hand the keyboard to the owner and wait.

### When to run what

The app's Pro code is on branch `claude/cool-wright-v47o0m`: the store trial and its reminder,
progress-photo backup and the one-backed-up-phone sync rule have all landed there (17 Oct). A
release build of it refuses to compile unless it carries the store keys and the founders date,
or says it sells nothing (section 5). So:

- **Now:** sections 1–4 (App Store Connect, Play Console, RevenueCat; for 3.3 a build made with
  `--dart-define=PRO_SALES=off`), 8.1 (turn on Cloud Storage) and 8.4 (hosting, for the terms
  page).
- **After the owner says the branch is the build to ship:** run `git pull` on the branch first,
  then 8.2 and 8.3 (Firestore rules, Storage rules) before the first build, then sections 5–7
  (the owner picks the founders date at the start of 5; then builds, submitting, device
  testing) and 8.5 (functions). Deploying rules from an older checkout would leave out the
  rules the photo backup and the device registry need.
- **No build of the branch reaches testers or App Review before 8.3.** 8.1 leaves the bucket
  refusing everything until 8.3 deploys the real rules, and until then, for every signed-in
  user of a build of the branch, photo backup on or not, Delete account fails and turning off
  Back up & sync leaves the cloud copy unerased ("Backup is off, but the cloud copy isn't erased
  yet"): the erase lists the account's photos first, and the refusal stops it before anything
  is deleted. App Review checks that an account can be deleted in the app (Guideline
  5.1.1(v)). A 3.3 bundle built from the branch has the same gap: run 8.3 before it goes to
  internal testers.

### Accounts and ids

| What | Value |
|---|---|
| App Store Connect app | id `6822027386`, team **Motomart/Masareefy**, SKU `againgym-ios`, bundle id `com.againgym.app`, name "aGAIN: Workout Tracker Gym Log" |
| Google Play app | id `4972517986851638927`, the owner's **personal** developer account (Omar Ahmed Fawzy), package `com.againgym.app`, free app |
| Firebase | project `workout-tracker-csen1114` (Blaze since 13 Oct), hosting sites `againgym` and `workout-tracker-csen1114`, Storage bucket `workout-tracker-csen1114.firebasestorage.app` |
| Web pages | `https://againgym.web.app/terms`, `https://againgym.web.app/privacy`, `https://againgym.web.app/support` |
| RevenueCat | a new project (made in section 4) |
| The repo | the owner's checkout of this repository (for sections 5 and 8) |

More context: `docs/plan/manual-steps.md`, "Launch on both stores (owner, 12 Oct)" (about line 2390).

### Hard stops: hand over to the owner

Stop, say what is on screen, and wait for the owner whenever a step:

- accepts a **legal agreement** or terms (Apple's Paid Apps agreement, Google's payments or
  15% terms, RevenueCat's terms, IARC);
- asks for **tax**, **banking**, **identity** or **business verification** details;
- asks for **2FA**, a password, a passkey or a security code;
- would **charge money** or change billing (any upgrade or plan change, Firebase or Google
  Cloud billing, a Storage bucket outside the US no-cost regions);
- **submits anything for review** ("Add for Review", "Submit for Review", sending a release to
  review on Play);
- is **irreversible**: saving an App Store or Play **product id** (never reusable, even after
  deleting the product), **activating** a Play base plan or offer (its id is then fixed),
  creating an App Store **introductory offer** (can't be edited, only deleted and recreated),
  choosing a **Storage location**, a RevenueCat **offering identifier**, revoking a key,
  deleting anything.

Before you save any id or price, read it back aloud against the tables in section 1 and wait for
the owner's "yes".

### Rules for the agent

- Never paste a secret into chat or into a file in the repo. The App Store `.p8` key and the
  Google service-account `.json` are downloaded to `~/Downloads`, uploaded **only** to the
  matching RevenueCat field, then the owner moves them somewhere safe.
- RevenueCat has **public SDK keys** (`goog_…`, `appl_…`) and **secret keys** (`sk_…`). Only the
  public SDK keys are used, and only in `config/billing.json` (git-ignored). Never copy a secret
  key anywhere.
- Don't commit or push. Section 5 and section 8 run commands in the repo; nothing else touches it.

### Already done in code (nothing to do here)

- RevenueCat is wired in (`lib/services/billing/revenuecat_billing.dart`, `purchases_flutter`
  10.14.0): configure once with the Firebase uid or anonymous, `logIn`/`logOut` on account
  changes, entitlement `pro`, offerings mapped to plans (including the custom `yearly_prepaid`
  package), pending purchases, restore, Manage subscription.
- The Pro screen shows each plan's name, length, the store's own price and the renewal terms;
  the yearly plan's 7-day free trial (only when the store says this customer gets it), with the
  price after it and how to cancel in time; Terms of use and Privacy policy links right under
  the buy button.
- `docs/site/terms.html` (source `docs/legal/terms.md`): a **draft** of the terms, to be reviewed
  by a lawyer. It is not live until section 8 deploys it.
- Keys from a git-ignored file: `--dart-define-from-file=config/billing.json`
  (`config/billing.example.json` shows the shape).
- `ios/Runner/Products.storekit`: the three App Store products (with the yearly free week) for
  the simulator before App Store Connect is ready (section 7.1).
- A release build must say what it is (`BillingConfig.releaseSetupChecked`): built with
  `--dart-define-from-file=config/billing.json` (a store key and `FOUNDERS_OPENS`) it sells;
  built with `--dart-define=PRO_SALES=off` and none of those it sells nothing; anything else
  fails to compile. Debug and profile builds need neither: without a key they use the test
  store, which simulates sales.

### Only the owner can do (and roughly how long)

| Part | Who | Time |
|---|---|---|
| Apple Paid Apps agreement, tax, banking (2.1) | owner | 30 to 60 min, then Apple's processing (hours to a few days) |
| Small Business Program (2.2) | owner | 10 min; approval takes days |
| Apple products, offer, prices, grace period, keys (2.3 to 2.10) | agent, owner approves | 1.5 to 2 h |
| Play payments profile, 15% tier (3.1, 3.2) | owner | 30 min, then Google's verification (days) |
| Play upload, products, offer, testers (3.3 to 3.8) | agent, owner approves | 1 to 1.5 h |
| Google Cloud service account (3.9) | agent, owner approves | 20 min; RevenueCat may need **up to 36 h** before it works |
| RevenueCat (section 4) | agent, owner accepts terms | 45 min |
| Builds and device tests (sections 5, 7) | owner with the agent | half a day |
| Lawyer review of the terms | owner | outside this runbook |
| First subscription's review, with an app version | owner submits | 1 to 3 days at Apple |

### How this page marks its sources

✓ = checked against the vendor's page on 17 Oct 2026. ≈ = only from search results quoting the
vendor's page (RevenueCat's and Google's help sites couldn't be opened from the machine that
wrote this). Steps marked ≈ need a careful look at the screen.

## 1. The values (every step uses these)

These match `lib/services/billing/billing_config.dart` and `lib/config/pricing.dart` exactly. If
the code changes, this table changes with it.

### Products

| Plan | App Store product id | App Store type | Play product | Play base plan / option | Length | Free trial | RevenueCat package |
|---|---|---|---|---|---|---|---|
| Monthly | `again_pro_monthly` | auto-renewable, group "Pro" | subscription `pro` | base plan `monthly`, auto-renewing | 1 month | none | `$rc_monthly` |
| Yearly | `pro_yearly` | auto-renewable, group "Pro" | subscription `pro` | base plan `yearly`, auto-renewing | 1 year | **7 days**, new customers only | `$rc_annual` |
| 12 months prepaid | none | none | subscription `pro` | base plan `yearly-prepaid`, **prepaid**, EG and IN only | 1 year | none | `yearly_prepaid` (custom) |
| Lifetime | `pro_lifetime` | non-consumable | one-time product `pro_lifetime` | purchase option `buy`, Buy | forever | none | `$rc_lifetime` |

RevenueCat: entitlement `pro` (every product above unlocks it); offering `default` (packages
`$rc_monthly`, `$rc_annual`, `$rc_lifetime`); offering `prepaid_markets` (the same three plus
`yearly_prepaid`), shown in EG and IN. In RevenueCat the Play subscriptions appear as
`pro:monthly`, `pro:yearly` and `pro:yearly-prepaid` (subscription:base plan).

### Names and descriptions shown to buyers

App Store limits: display name 2 to 30 characters, description up to 45 (✓
[In-App Purchase information](https://developer.apple.com/help/app-store-connect/reference/in-app-purchases-and-subscriptions/in-app-purchase-information)).
The Arabic follows the app's own terms (`tool/l10n/ar/extra.json`: Pro، شهري، سنوي، مدى الحياة).

| Product | English name | English description | Arabic name | Arabic description |
|---|---|---|---|---|
| group "Pro" | `aGAIN Pro` | (none) | `aGAIN Pro` | (none) |
| `again_pro_monthly` | `Pro Monthly` | `Every Pro feature, renews monthly` | `Pro شهري` | `كل ميزات Pro، يتجدد كل شهر` |
| `pro_yearly` | `Pro Yearly` | `Every Pro feature, renews yearly` | `Pro سنوي` | `كل ميزات Pro، يتجدد كل سنة` |
| `pro_lifetime` | `Pro Lifetime` | `Every Pro feature, one payment` | `Pro مدى الحياة` | `كل ميزات Pro بدفعة واحدة` |
| Play `pro` | `aGAIN Pro` | `Periodized blocks, Insights+, gym profiles and extra looks.` | `aGAIN Pro` | `مراحل تدريبية مخططة وInsights+ وملفات الجيم ومظاهر إضافية.` |
| Play `pro_lifetime` | `Pro Lifetime` | `Every Pro feature, now and later. One payment, nothing renews.` | `Pro مدى الحياة` | `كل ميزات Pro الآن ولاحقًا. دفعة واحدة، بلا تجديد.` |

### Prices (set by hand; never accept the stores' converted defaults for tiers B and C or Egypt)

| Market | Monthly | Yearly | 12 months prepaid (Play only) | Lifetime |
|---|---|---|---|---|
| **US** (base) | $2.99 | $23.99 (was $19.99, owner 19 Oct) | not sold | $49.99 |
| Other Tier A: CA, GB, AU, AE, SA, QA, KW, and the EEA (AT BE BG HR CY CZ DK EE FI FR DE GR HU IE IT LV LT LU MT NL PL PT RO SK SI ES SE IS LI NO), and any country not listed below | local equivalent of the US price; in the UAE about AED 10.99 | about AED 74.99 | not sold | about AED 184.99 |
| **Tier B**: TR, BR, MX, ZA, MA, JO | local price nearest $1.49 | nearest $11.99 | not sold | nearest $29.99 |
| **Egypt** (EG) | EGP 39.99 | EGP 299.99 | EGP 299.99 | EGP 2,999.99 (founders price) |
| **Tier C**: IN, PK, NG, BD | local price nearest $0.79 | nearest $5.99 | IN only: same as yearly | nearest $19.99 |

- `pricing.dart` names exact amounts only for the US, Egypt and (as an example) the UAE. For
  every other row, propose the store's nearest local price point to the dollar figure, show the
  owner the list, and save after the owner approves.
- On the App Store, if the Egypt storefront prices in USD rather than EGP, pick the USD price
  point nearest the EGP amount at today's rate and tell the owner (≈ not verified which currency
  Apple uses for Egypt today).
- The lifetime in Egypt is the founders price. Three months after the founders date, the owner
  raises lifetime to about $69.99 (Tier A) and EGP 3,999.99, by hand, never back down. The
  date is `FOUNDERS_OPENS`, which every release build carries and the owner picks at the
  start of section 5 (`Founders` in `pricing.dart`).

## 2. App Store Connect

Sign in at `https://appstoreconnect.apple.com` as the owner (**STOP** for 2FA) and open
**Apps → aGAIN: Workout Tracker Gym Log** (id `6822027386`; the URL contains `/apps/6822027386/`).

### 2.1 Paid Apps agreement, tax and banking (**STOP**, owner only)

- [ ] **Business** (top of the page) → **Agreements** tab → **Paid Apps** row → **View and Agree
  to Terms**. Only the Account Holder can do this, it may ask for a 2FA code, and it can't be
  undone (✓ [Sign and update agreements](https://developer.apple.com/help/app-store-connect/manage-agreements/sign-and-update-agreements)).
- [ ] Still under **Business**: add the bank account and the tax forms (the agreement page links
  to "Provide tax information" and "Enter banking information").
- Check: the Paid Apps row shows **Active**. Nothing in 2.3 can be submitted, and sandbox
  purchases may fail, until it does.

### 2.2 Small Business Program (**STOP**, owner only)

- [ ] As Account Holder, enrol at `https://developer.apple.com/app-store/small-business-program/enroll/`
  after the Paid Apps agreement is accepted. List every **Associated Developer Account** (accounts
  the owner controls or that control this one), each with name, Team ID, Account Holder email and
  the relationship (✓ [Small Business Program](https://developer.apple.com/app-store/small-business-program/)).
- Why: 15% commission instead of 30% while proceeds stay under $1M a year. The reduced rate
  starts 15 days after the end of the fiscal month in which Apple approves.
- Check: Apple's approval email; the program page in the developer account shows enrolled.

### 2.3 App details the review needs

- [ ] **App Information** (sidebar, under General) → **License Agreement**: leave **Apple's
  standard License Agreement**. Don't paste the terms URL into a custom EULA field: that isn't a
  compliant EULA (Masareefy, section 10).
- [ ] **App Information** → **Privacy Policy URL**: `https://againgym.web.app/privacy`.
- [ ] On the app version being prepared (sidebar, **iOS App**, the version in "Prepare for
  Submission"), append this block to the end of the **Description** (it belongs in
  `docs/plan/store-listing.md` too; that file is updated separately):

  ```
  PRO (OPTIONAL)
  Everything above stays free. Pro adds periodized blocks, Insights+, gym profiles and extra looks.
  • Pro Monthly and Pro Yearly renew automatically until you cancel. Cancel anytime in your App Store account settings, at least 24 hours before the period ends.
  • Pro Yearly starts with a 7-day free trial for new subscribers.
  • Pro Lifetime is one payment and never renews.

  Terms of Use (EULA): https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
  aGAIN terms: https://againgym.web.app/terms
  Privacy policy: https://againgym.web.app/privacy
  ```
- [ ] **App Privacy**: check that **Purchases → Purchase History** is declared, used for **App
  Functionality**, and **linked to the user** (a signed-in user's RevenueCat id is their account
  id). If it is missing, add it; publishing the answers is **STOP** (it attests them).
- Check: each URL opens in a private window without signing in (the terms page goes live in
  section 8; until then `/terms` gives 404).

### 2.4 The subscription group and the two subscriptions

✓ [Offer auto-renewable subscriptions](https://developer.apple.com/help/app-store-connect/manage-subscriptions/offer-auto-renewable-subscriptions)

- [ ] Sidebar, under **Monetization** → **Subscriptions** → **+** → reference name `Pro` →
  **Create**.
- [ ] In the group: **Create** → reference name `Pro Yearly`, product id `pro_yearly` → **STOP**
  (read the id back; it can never be reused) → **Create**.
  - **Subscription Duration**: `1 year` → **Save**.
  - **Availability**: all countries and regions (check that Egypt and India are ticked).
  - **Family Sharing**: leave off (turning it on can't be undone).
  - **App Store Localization** (Display Name and Description) → **Add**: English (U.S.) and
    Arabic, from the table in section 1.
- [ ] Again for `Pro Monthly`, product id `again_pro_monthly`, duration `1 month`, same settings.
  (Not `pro_monthly`: App Store product ids are unique across the whole developer account, and
  another app of the account already has it; `BillingConfig.appStoreMonthly`.)
- [ ] Group → **Edit Order**: level 1 `Pro Yearly`, level 2 `Pro Monthly` → **Save**. (Monthly
  to yearly is then an upgrade that starts at once; yearly to monthly waits for the renewal.)
- [ ] Group → **Display Name and Description** → **Add**: English (U.S.) and Arabic, display
  name `aGAIN Pro`.
- Check: the group lists both subscriptions with the right ids and levels.

### 2.5 Prices for the subscriptions

✓ [Manage pricing for auto-renewable subscriptions](https://developer.apple.com/help/app-store-connect/manage-subscriptions/manage-pricing-for-auto-renewable-subscriptions)

- [ ] Open `Pro Yearly` → **Subscription Prices** → **Add Subscription Price** → country
  **United States**, price **$19.99** → **Next**. On the list of comparable prices for all
  storefronts, change Egypt, Tier B, Tier C and the UAE to the section 1 values (**See Additional
  Prices** shows more price points) → **Next** → **STOP** (owner reads the list) → **Confirm**.
- [ ] The same for `Pro Monthly` with **$2.99**.
- Check: each subscription's price list shows EGP 299.99 / 39.99 in Egypt (or the agreed USD
  points) and $19.99 / $2.99 in the US.

### 2.6 The free week on Pro Yearly (introductory offer)

✓ [Set up introductory offers](https://developer.apple.com/help/app-store-connect/manage-subscriptions/set-up-introductory-offers-for-auto-renewable-subscriptions)

- [ ] `Pro Yearly` → **Subscription Prices** → **View all Subscription pricing** → **Set up
  Introductory Offer** → all countries and regions → **Next** → start date today, **no end
  date** → **Next** → type **Free**, duration **1 Week** → **Next** → **STOP** (it can't be
  edited once made) → **Confirm**.
- [ ] Don't add one to `Pro Monthly`.
- Why it is safe: each person can take one introductory offer per subscription group, ever, and
  the app shows the trial line only when the App Store says this customer is eligible.
- Check: `Pro Yearly`'s pricing page lists the introductory offer "Free, 1 week".

### 2.7 The lifetime product

✓ [Create a non-consumable](https://developer.apple.com/help/app-store-connect/manage-in-app-purchases/create-consumable-or-non-consumable-in-app-purchases)

- [ ] Sidebar, under **Monetization** → **In-App Purchases** → **+** → type **Non-Consumable**,
  reference name `Pro Lifetime`, product id `pro_lifetime` → **STOP** (read it back) →
  **Create**.
- [ ] Price: base **United States $49.99**, with Egypt EGP 2,999.99 and the Tier B, Tier C and
  UAE values from section 1. Availability: all countries. Family Sharing off.
- [ ] Localizations: English (U.S.) and Arabic from section 1.
- Check: the product shows type Non-Consumable and the id `pro_lifetime`.

### 2.8 Review information for each product

For `pro_yearly`, `again_pro_monthly` and `pro_lifetime`:

- [ ] **Review Information** → **Screenshot**: a screenshot of the Pro screen with the plans
  visible (from the simulator with the StoreKit file, section 7.1, or a TestFlight build), at
  the app's iPhone screenshot size (6.9": 1320 × 2868). Once uploaded it can be replaced but not
  removed.
- [ ] **Review Notes** (up to 4,000 characters):

  ```
  Pro is optional; everything else in the app is free. To reach it: Settings > Pro, or tap any "Pro" badge. No sign-in is needed: purchases work as a guest.
  The plans load from the App Store. Pro Yearly starts with a free week for new subscribers; Pro Monthly has none; Pro Lifetime is one payment.
  If the sandbox account already owns a plan from an earlier review, tap "Restore purchases" under the plans: Pro comes back without a new purchase.
  Terms of use and the privacy policy are linked right under the buy button.
  ```
- Check: each product's status moves to **Ready to Submit** once price, localization and
  screenshot are in.

### 2.9 Billing Grace Period

✓ [Enable Billing Grace Period](https://developer.apple.com/help/app-store-connect/manage-subscriptions/enable-billing-grace-period-for-auto-renewable-subscriptions)

- [ ] Sidebar → **Subscriptions** → **Billing Grace Period** → **Set Up Billing Grace Period** →
  **16 days** → **All Renewals** → **Production and Sandbox Environment** → **Confirm**.
- Why 16 days: it keeps Pro while Apple retries a declined card, which matters in Egypt, where
  cards often fail recurring payments. 3 days is too short to fix a card or top up; 28 days
  would give a monthly subscriber most of a month free. "All Renewals" also covers the yearly
  trial's first charge. Masareefy lost a subscriber's Pro to a declined card because this was
  off (section 10).
- Check: the section shows 16 days, all renewals, both environments. Changes take up to 24 h.

### 2.10 The In-App Purchase key (for RevenueCat)

✓ [Generate keys for In-App Purchases](https://developer.apple.com/help/app-store-connect/configure-in-app-purchase-settings/generate-keys-for-in-app-purchases)

- [ ] **Users and Access** (top) → **Integrations** tab → sidebar, under **Keys** → **In-App
  Purchase** → **Generate In-App Purchase Key** (or **+**) → name `RevenueCat` → **Generate**.
  Account Holder or Admin only.
- [ ] **Download Key** → **Download**. It downloads **once**: tell the owner the file name
  (`SubscriptionKey_<KEYID>.p8`) and where it went.
- [ ] Note the **Key ID** (in the list) and the **Issuer ID** (shown at the top of that page;
  if there is none, an App Store Connect API key has to exist first, and the owner already has
  one in `~/.appstoreconnect`) (≈ RevenueCat's
  [In-App Purchase key configuration](https://www.revenuecat.com/docs/service-credentials/itunesconnect-app-specific-shared-secret/in-app-purchase-key-configuration)).
- Check: the key is listed under **Active**.

### 2.11 Sandbox testers

✓ [Create a Sandbox Apple Account](https://developer.apple.com/help/app-store-connect/test-in-app-purchases/create-a-sandbox-apple-account)

- [ ] **Users and Access** → **Sandbox** → **+** (first time: **Create Test Accounts**). Make
  two: one with App Store country **United States**, one **Egypt**. Each needs an email that has
  never been an Apple Account (plus addressing works, for example `<owner>+agus@gmail.com`,
  `<owner>+ageg@gmail.com`), a strong password and a name. Names, emails and passwords can't be
  edited later: the owner types the passwords (**STOP**) and keeps them.
- Check: both accounts are listed.

Section 4.6 comes back to App Store Connect for the server notification URL.

## 3. Google Play Console

Sign in at `https://play.google.com/console` as the owner (**STOP** for 2FA) on the personal
account and open the app `4972517986851638927` (aGAIN: Workout Tracker Gym Log).

### 3.1 Payments profile (**STOP**, owner only)

- [ ] **Setup → Payments profile** (from the developer account, not the app): create or link the
  payments profile with the legal name, a street address (no PO box), a bank account in the same
  country, a primary contact, a support email and the name shown on card statements
  (≈ [Create a payments profile](https://support.google.com/googleplay/android-developer/answer/7161426)).
- Check: the Products pages (3.4) no longer ask for a payments profile. Masareefy couldn't set up
  subscriptions early in its closed test: do this as soon as Play allows (section 10).

### 3.2 The 15% service-fee tier (**STOP**, owner only)

- [ ] **Associated developer accounts** page → set up the account group (this account and any
  others the owner controls) → the banner's **Review and enrol** → accept the 15% tier terms
  (≈ [Service fee tier](https://support.google.com/googleplay/android-developer/answer/10632485)).
- Why: one-time purchases (lifetime) pay 15% instead of 30% on the first $1M a year once
  enrolled; auto-renewing subscriptions pay 15% anyway. The rate starts on the day enrolment
  completes.

### 3.3 A build in internal testing (needed before any product can be made)

Play only offers in-app products once an app bundle with the billing permission is uploaded to a
track (✓ [Getting ready](https://developer.android.com/google/play/billing/getting-ready)). The
app's bundle has it (it comes with `purchases_flutter`).

- [ ] If no bundle is uploaded yet: the owner builds one with
  `flutter build appbundle --release --dart-define=PRO_SALES=off` and the agent uploads it in
  **Test and release → Testing → Internal testing → Create new release** → upload the `.aab` →
  release name as suggested → **Save**. Rolling it out to internal testers is **STOP** (owner
  confirms). Spend limits apply to purchases in internal-test apps.
- Why `PRO_SALES=off` and not section 5: the keys don't exist until section 4, and a release
  build with neither keys nor `PRO_SALES=off` refuses to compile. This bundle sells nothing (its
  Pro screen says "Pro isn't on sale yet"), so it only unlocks the product pages. Testers who
  must buy need a section 5 bundle on the internal track later, with a higher `--build-number`
  (Play refuses a version code it already has).
- Check: **Monetize with Play → Products → Subscriptions** shows **Create subscription** instead
  of a note about the billing permission.

### 3.4 The subscription `pro` and its three base plans

≈ [Create and manage subscriptions](https://support.google.com/googleplay/android-developer/answer/140504);
✓ [Subscription lifecycle](https://developer.android.com/google/play/billing/lifecycle/subscriptions)

- [ ] **Monetize with Play → Products → Subscriptions → Create subscription** → product id `pro`
  → **STOP** (read it back; never reusable) → name `aGAIN Pro` → **Create**. Add the description
  and the Arabic translation from section 1 under the subscription's details.
- [ ] **Add base plan** → id `monthly` → renewal type **Auto-renewing** → billing period
  **1 month** → grace period **14 days** (or the nearest option) → account hold **on**, with
  Play's automatic length (60 days minus the grace period) → resubscribe **Allow** → **Set
  prices**: default **USD 2.99**, then every country from section 1 by hand → **Save**.
- [ ] **Add base plan** → id `yearly` → **Auto-renewing**, **1 year**, grace **14 days**, account
  hold on (automatic length), resubscribe Allow → prices from USD **19.99** and section 1 →
  **Save**.
- [ ] **Add base plan** → id `yearly-prepaid` → renewal type **Prepaid** → **1 year** → regions:
  **only Egypt and India** → price **EGP 299.99** in Egypt, India the same as its yearly price →
  **Save**.
- [ ] **STOP**, then **Activate** each base plan (an active base plan's id is fixed).
- Why 14 days of grace plus account hold: Play keeps the subscriber Pro during grace while it
  retries the card, then holds the subscription (Pro off, nothing lost) for the rest of the
  60-day recovery window, so a declined card doesn't drop Pro at once and fixing the card brings
  it back. 14 days is close to Apple's 16. Both are on by default for new auto-renewing base
  plans; check they weren't switched off.
- Check: the subscription lists three active base plans; `yearly-prepaid` lists only EG and IN.

### 3.5 The free week on the yearly base plan

≈ RevenueCat's [Google Play offers](https://www.revenuecat.com/docs/subscription-guidance/subscription-offers/google-play-offers)
and third-party guides; Google's own offer page couldn't be opened.

- [ ] Subscription `pro` → base plan `yearly` → **Add offer** → offer id `free-week` → eligibility
  **New customer acquisition**, **Never had this subscription** → **Add phase** → **Free trial**,
  **7 days** → regions: the same as the base plan → no tags (never `rc-ignore-offer`) → **Save**
  → **STOP** → **Activate**.
- [ ] No offer on `monthly` or `yearly-prepaid`.
- Why it is safe: Play hands the app only the offers this customer can still take, and the app
  buys the yearly package with that offer and shows the trial line only then.
- Check: `yearly` lists the active offer `free-week`. New offers can take a few hours to reach
  phones.

### 3.6 The one-time product `pro_lifetime`

≈ [One-time products](https://support.google.com/googleplay/android-developer/answer/16430488)

- [ ] **Monetize with Play → Products → One-time products → Create one-time product** → product
  id `pro_lifetime` → **STOP** (never reusable) → name and description from section 1 (and
  Arabic) → purchase option id `buy`, type **Buy** (if a "backwards compatible" box is offered,
  tick it) → prices from USD **49.99**, Egypt **EGP 2,999.99**, the rest from section 1 → **Save**
  → **STOP** → **Activate**.
- It is never consumed: the app never calls consume, and RevenueCat treats it as
  non-consumable (4.3).
- Check: the product is **Active** with one purchase option.

### 3.7 License testers

✓ [Test Google Play Billing](https://developer.android.com/google/play/billing/test)

- [ ] **Settings → License testing** (developer account level) → add the owner's test Google
  accounts → **Save**. Add the same accounts as testers of the internal test (3.3) and send them
  the opt-in link. They can buy only in a section 5 build, not in the 3.3 one.
- Check: on a tester's phone, the Play sheet shows test cards ("Test card, always approves",
  "Slow test card, approves after a few minutes", …). Test subscriptions renew fast: 1 month in
  5 minutes, 1 year in 30 minutes, at most six renewals.

### 3.8 Google Cloud service account for RevenueCat

≈ RevenueCat's [Play service credentials](https://www.revenuecat.com/docs/service-credentials/creating-play-service-credentials)
and [Google Play checklists](https://www.revenuecat.com/docs/service-credentials/creating-play-service-credentials/google-play-checklists).

- [ ] `https://console.cloud.google.com` → project `workout-tracker-csen1114` (the same project is
  simplest) → **APIs & Services → Library** → enable **Google Play Android Developer API**,
  **Google Play Developer Reporting API** and **Cloud Pub/Sub API**. Ignore any wizard that offers
  to create an API key or OAuth client.
- [ ] **IAM & Admin → Service Accounts → Create service account** → name `revenuecat` → roles
  **Pub/Sub Editor** (RevenueCat's checklist accepts Editor or Admin) and **Monitoring Viewer**
  → **Done**.
- [ ] The service account → **Keys → Add key → Create new key → JSON** → it downloads once.
  Tell the owner where. If key creation is blocked by an organisation policy
  (`iam.managed.disableServiceAccountKeyCreation`), **STOP**: the owner changes the policy.
- [ ] Play Console → **Users and permissions → Invite new users** → the service account's email
  (`revenuecat@workout-tracker-csen1114.iam.gserviceaccount.com` if it was named as above) →
  **Account permissions**:
  **View app information and download bulk reports (read-only)**, **View financial data, orders,
  and cancellation survey responses**, **Manage orders and subscriptions** → **Invite user** →
  **STOP** (owner confirms the invitation).
- Check: the service account is listed under Users and permissions with those three permissions.
  RevenueCat may report "Invalid Play Store credentials" for **up to 36 hours**; that is normal.

Section 4.7 comes back to Play for Real-time developer notifications.

## 4. RevenueCat

Sign in at `https://app.revenuecat.com` (the owner creates the account and accepts the terms:
**STOP**). RevenueCat is free until $2.5K of monthly tracked revenue, then 1% (≈
[Account management](https://www.revenuecat.com/docs/welcome/set-up-revenuecat/account-management)).

### 4.1 Project and the two apps

- [ ] **Create new project** → name `aGAIN`.
- [ ] Add an **App Store** app: bundle id `com.againgym.app`; under **In-app purchase key
  configuration**, upload the `.p8` from 2.10, then enter the **Issuer ID** (and the Key ID if
  asked) → **Save**.
- [ ] Add a **Google Play** app: package `com.againgym.app`; under **Service account
  credentials**, upload the JSON from 3.8 → **Save**.
- Check: both apps show their credentials as valid (Play may take up to 36 hours).

### 4.2 Restore behaviour

≈ [Restore behavior](https://www.revenuecat.com/docs/projects/restore-behavior)

- [ ] **Project settings → General → Restore behavior**: **Transfer to new App User ID** (the
  default; owner decision, money.md §2.5). Leave "Use a different restore behavior for sandbox"
  off.
- What it does: when a restore (or a purchase) happens on an App User ID other than the one that
  owns the store purchase, RevenueCat moves the purchase to the new id, and the old one loses it.
  In aGAIN, a guest who taps Restore on a phone whose Apple ID or Google account bought Pro while
  signed in to an aGAIN account **moves Pro off that account** onto this phone's guest id; the
  account's other phones lose Pro until someone restores there. That is why the app restores only
  when asked and tells a signed-out user "Subscribed while signed in? Sign in to get Pro back."
  (Masareefy, section 10).

### 4.3 Products and the entitlement

≈ [Configuring products](https://www.revenuecat.com/docs/projects/configuring-products),
[Google Play product setup](https://www.revenuecat.com/docs/getting-started/entitlements/android-products)

- [ ] **Product catalog → Products**: App Store tab: import or add `again_pro_monthly`, `pro_yearly`,
  `pro_lifetime`. Google Play tab: `pro:monthly`, `pro:yearly`, `pro:yearly-prepaid`, and
  `pro_lifetime` (add it by hand if import doesn't list it, as **non-consumable**).
- [ ] **Product catalog → Entitlements → New** → identifier `pro` → attach all seven products.
- Check: the entitlement `pro` lists seven products.

### 4.4 Offerings and packages

- [ ] **Product catalog → Offerings → + New** → identifier `default` (**STOP**: can't be
  changed later) → packages: **Monthly** (`$rc_monthly`) → `again_pro_monthly` and `pro:monthly`;
  **Annual** (`$rc_annual`) → `pro_yearly` and `pro:yearly`; **Lifetime** (`$rc_lifetime`) →
  `pro_lifetime` (both stores). Make it the **default** offering.
- [ ] **+ New** → identifier `prepaid_markets` → the same three packages and products, plus a
  **Custom** package with identifier `yearly_prepaid` → `pro:yearly-prepaid` (Play only).
- Check: package identifiers read exactly `$rc_monthly`, `$rc_annual`, `$rc_lifetime`,
  `yearly_prepaid` (the app recognises the prepaid plan by that identifier and the others by
  their type).

### 4.5 Country targeting for Egypt and India

≈ [Targeting](https://www.revenuecat.com/docs/tools/targeting) (available on the Pro plan, which is
the free-until-$2.5K plan; check on screen that the project can create a rule).

- [ ] **Targeting** (under Offerings) → new rule → condition **Country** is any of `EG`, `IN` →
  offering `prepaid_markets` → **Activate**. Everyone else gets the default offering `default`.
- If targeting isn't available on the account: **STOP** and tell the owner. Without it, Egypt and
  India don't see the prepaid plan (the app keeps working with `default`).
- Check: the rule is active and lists the two countries.

### 4.6 Apple's server notifications into RevenueCat

≈ RevenueCat's [Apple server notifications](https://www.revenuecat.com/docs/platform-resources/server-notifications/apple-server-notifications);
✓ [Enter server URLs](https://developer.apple.com/help/app-store-connect/configure-in-app-purchase-settings/enter-server-urls-for-app-store-server-notifications)

These make renewals, failed renewals (grace period), refunds and cancellations reach RevenueCat in
seconds instead of at the app's next launch.

- [ ] RevenueCat → **Project settings → Apps** → the App Store app → **Apple Server to Server
  notification settings** → copy the **Apple Server Notification URL** (or use **Apply in App
  Store Connect** if offered).
- [ ] App Store Connect → the app → **App Information** → **App Store Server Notifications** →
  **Production Server URL → Set Up URL** → paste → **Version 2** → **Save**; then **Sandbox
  Server URL → Set Up URL** → the same URL → **Version 2** → **Save**.
- Check: after a sandbox purchase (section 7), RevenueCat shows a recent "last received" time for
  Apple notifications.

### 4.7 Google's Real-time developer notifications into RevenueCat

≈ RevenueCat's [Google RTDN](https://www.revenuecat.com/docs/platform-resources/server-notifications/google-server-notifications);
✓ [Getting ready](https://developer.android.com/google/play/billing/getting-ready) (Play side)

Wait until the Play credentials work (up to 36 hours after 3.8).

- [ ] RevenueCat → the Google Play app → **Google developer notifications** → choose or create a
  topic → **Connect to Google**. Copy the topic name it shows
  (`projects/workout-tracker-csen1114/topics/…`).
- [ ] Google Cloud → **Pub/Sub** → that topic → permissions → add
  `google-play-developer-notifications@system.gserviceaccount.com` as **Pub/Sub Publisher**, if
  RevenueCat didn't already.
- [ ] Play Console → the app → **Monetize with Play → Monetization setup** → **Real-time developer
  notifications** → tick **Enable real-time notifications** → **Topic name**: the topic → choose
  **Get all notifications for subscriptions and one-time products** (lifetime refunds need it) →
  **Send test message** → **Save changes**.
- Check: RevenueCat shows "Last received" with a recent time.

### 4.8 The public SDK keys

≈ [API keys](https://www.revenuecat.com/docs/projects/authentication)

- [ ] **Project settings → API keys**: copy the **public** app-specific key of the Google Play app
  (`goog_…`) and of the App Store app (`appl_…`). Never a secret key (`sk_…`).
- [ ] In the owner's repo checkout: `cp config/billing.example.json config/billing.json`, then
  put the two keys in it (`git status` must not list it: it is git-ignored):

  ```json
  {
    "REVENUECAT_ANDROID_KEY": "goog_…",
    "REVENUECAT_IOS_KEY": "appl_…",
    "FOUNDERS_OPENS": ""
  }
  ```
  `FOUNDERS_OPENS` stays empty until the owner picks the date at the start of section 5; a
  release build with an empty one refuses to compile.
- Check: `git check-ignore config/billing.json` prints the path.

## 5. Builds with the keys

A release build (`flutter build apk|appbundle|ipa --release`, `flutter run --release`,
`shorebird release`) refuses to compile unless it says what it is
(`BillingConfig.releaseSetupChecked`):

- **It sells:** at least one RevenueCat key **and** `FOUNDERS_OPENS`, from
  `--dart-define-from-file=config/billing.json`. An empty value counts as missing.
- **It sells nothing:** `--dart-define=PRO_SALES=off`, with no key and no `FOUNDERS_OPENS`
  (3.3's bundle). Combined with a key or the date it fails too.

Anything else stops the compile with "This release build has no Pro store setup. Build it with
--dart-define-from-file=config/billing.json (REVENUECAT_ANDROID_KEY, REVENUECAT_IOS_KEY and
FOUNDERS_OPENS; …), or with --dart-define=PRO_SALES=off and none of them for a build that sells
nothing." Debug and profile builds aren't checked. What a compile can't see shows on the Pro
screen instead, and nothing is sold: a build lacking this platform's own key, or with a date
that doesn't parse, says "This build can't sell Pro: it was built without
REVENUECAT_IOS_KEY, FOUNDERS_OPENS." (the names it lacks).

- [ ] **STOP: the owner picks the founders date (`yyyy-mm-dd`) before the first build below.**
  Read the owner what follows, then wait for a date.
  - Every build that has to sell is a release build: App Review's, TestFlight's, the internal
    and closed Play tracks', and the store releases. A release build opens sales only when it
    carries `FOUNDERS_OPENS` (`ProController.salesOpen`), so the date is needed before the
    first of them, and every later build carries the same one.
  - It is not a switch. A build whose date is still ahead sells at once: the code checks that
    a date is set, not that it has come. What holds customers back until the owner is ready is
    releasing the version, so release both stores on the date (App Store Connect's
    **Manually release this version** ≈, and Play's production release the same day).
  - From the date, the Lifetime row says "Founders price until <last day>" and a lifetime
    bought on or after it is a Founder ("Pro for life · Founder" on the Pro screen and the
    profile). The window is three calendar months: 2026-11-01 ends after 31 Jan 2027. Pick a
    day from 1 to 28 (a later day can roll past the end of a short month). The owner then
    raises lifetime in both stores by hand (section 1).
  - A lifetime bought **before** the date is still sold at the store's lifetime price, which
    is the founders price, but gets no Founder label, which founders were promised
    (`decisions.md`, "Founders lifetime"). A sandbox buy doesn't matter; a real customer's does.
  - So too late costs real buyers their label, and too early only shortens the window (it ends
    three months after the date, whenever the stores really open). If unsure, pick the earlier
    day.
  - The date is baked into the build: moving it means new builds on both stores. To see the
    Founder label while testing, the date has to be today or earlier, so use a throwaway build
    with today's date and don't ship it.
- [ ] Put the date in `config/billing.json` (`"FOUNDERS_OPENS": "<that day>"`, next to the two
  keys from 4.8) and keep it in every build.
- [ ] 8.2 and 8.3 are deployed from this checkout; if not, run them now. Without the Storage
  rules no build below can delete an account or erase the cloud copy (section 0).
- [ ] Android: `flutter build appbundle --release --dart-define-from-file=config/billing.json`
  (and `flutter build apk --release --dart-define-from-file=config/billing.json` for sideloading
  to a license tester).
- [ ] iOS: `flutter build ipa --release --dart-define-from-file=config/billing.json`. A build
  started from Xcode (an Archive is a release build) uses the defines of the last `flutter build
  ios` or `flutter run`, so run one of those with the file first.
- [ ] Xcode, once: **Runner** target → **Signing & Capabilities** → **+ Capability** → **In-App
  Purchase** (needs the owner's Mac with Xcode).
- Check: a build that sells passes the compile; its Pro screen never says "Test store", "Pro
  isn't on sale yet" or "This build can't sell Pro: it was built without …", and from the
  founders date the Lifetime row says "Founders price until …".

## 6. Submitting (**STOP**, owner only)

- [ ] The **first** subscription and the first subscription group must go to review **with a new
  app version** (✓ Apple). On the version page, in **In-App Purchases and Subscriptions**, add
  `pro_yearly`, `again_pro_monthly` and `pro_lifetime`, then **Add for Review** and **Submit for
  Review**. Later products can go on their own.
- [ ] Before submitting: the terms page is live and final (section 8, lawyer-reviewed, the draft
  line removed), the description has the Legal block (2.3), the Storage rules are live (8.3; App
  Review checks deleting an account in the app), and the build attached is a section 5 build
  (keys and founders date). App Review buys in that build; a `PRO_SALES=off` one would show
  "Pro isn't on sale yet" and the products couldn't be tried.
- [ ] Play: the products are active (3.4 to 3.6); the release goes out through the usual testing
  tracks.

## 7. Testing on devices

### 7.1 iOS simulator with the StoreKit file (before App Store Connect is ready)

- [ ] Xcode: drag `ios/Runner/Products.storekit` into the Runner group in the project navigator,
  **untick** "Add to targets" (it must not ship).
- [ ] **Product → Scheme → Edit Scheme… → Run → Options → StoreKit Configuration** →
  `Products.storekit`. Don't commit this scheme change.
- [ ] For RevenueCat to accept these local purchases: open `Products.storekit` → **Editor → Save
  Public Certificate**, and upload it in RevenueCat under the App Store app's **StoreKit testing**
  settings (≈ RevenueCat's [App Store sandbox testing](https://www.revenuecat.com/docs/test-and-launch/sandbox/apple-app-store)).
- [ ] Run **from Xcode** (Product → Run). `flutter run` doesn't use the scheme's StoreKit file.
- Afterwards set the scheme's StoreKit Configuration back to **None** before testing with the
  sandbox.

### 7.2 Sandbox (iPhone) and license testers (Android)

- iPhone: Developer Mode on, a development or TestFlight build made as in section 5, and the
  sandbox account from 2.11 signed in under **Settings → Developer → Sandbox Apple Account**
  (≈; older iOS: Settings → App Store → Sandbox Account). Sandbox renewals are fast (about 5
  minutes for a month, an hour for a year; ≈).
- Android: a license tester (3.7) with a section 5 build on the internal track (the 3.3 build
  can't buy), or a sideloaded release APK from section 5 with the same package name.

### 7.3 QA list (from `manual-steps.md`, plus the new trial, grace, one-phone, photo and reminder checks)

- [ ] Every plan: monthly, yearly, lifetime; in Egypt (Play) the prepaid plan too.
- [ ] The yearly trial: a new test account sees "7 days free, then <price> a year" and the
  fine print about cancelling a day early; an account that already had Pro Yearly doesn't.
- [ ] Restore; and restore with a sandbox account that already owns a plan (the case App Review
  hits): Pro comes back.
- [ ] Manage subscription opens the store's page.
- [ ] Lifetime on a second device after restore.
- [ ] Lifetime bought while a subscription renews: the app asks the user to cancel the
  subscription.
- [ ] Monthly to yearly on Play (a license tester): note whether Play replaces the plan or
  reports "already own"; report it (it isn't handled specially in code yet).
- [ ] Grace period: on Play, switch the license tester's subscription to "Test card, always
  declines" before a renewal; on iOS, the StoreKit file's billing-issue and grace-period settings
  in Xcode (Editor menu, ≈). Pro stays and the payment-problem line shows; then account hold (Play):
  Pro ends, nothing is lost, and fixing the card brings it back.
- [ ] A prepaid top-up (Egypt license tester).
- [ ] A pending purchase ("Slow test card, approves after a few minutes"): "Payment pending",
  then Pro.
- [ ] A refund (Play Console order → refund; App Store sandbox refund request): Pro ends, no data
  is touched.
- [ ] Guest restore after buying signed in (section 4.2): the account's other phone loses Pro;
  the signed-out hint shows.
- [ ] Terms of use and Privacy policy links under the buy button open the pages.
- [ ] Airplane mode for a week with lifetime and with a subscription: Pro stays; the plans say
  "Connect to the internet to see prices".
- [ ] One backed-up phone, on two phones signed in to one test account. Both need a section 5
  build: where sales aren't open (a `PRO_SALES=off` build) every phone syncs live and none of
  this shows. The second phone is a fresh install (a phone that never synced is the one that is
  asked).
  - Free: the first phone signs in with Back up & sync on and has a workout. The second phone
    signs in and asks once "Back up this phone?" ("Your free account backs up one phone. Right
    now that's <the first phone>."). «Not now» leaves it unbacked up, with "Back up this phone"
    in Back up & sync to ask again. «Back up this phone» says "This phone backs up now. Your
    workouts are downloading." and the workouts arrive.
  - The first phone, at its next sync (open the app): "Backup moved to <the second phone>.
    Everything stays on this phone.", all its workouts still there, and Back up & sync says the
    backup moved. Moving it back from there ("Back up this phone again?") works the same way.
  - Pro: buy Pro on the account on one phone (sandbox). Both phones then sync live (Back up &
    sync says "Phones syncing live: 2") and a workout logged on one shows on the other.
- [ ] Progress-photo backup, watched in the Firebase console (**Build → Storage → Files →
  `users` → `<uid>` → `photos`**; the uid is under **Authentication → Users**). It needs Pro and
  Back up & sync on; without Pro the switch reads "Back up progress photos · Pro" and opens Pro.
  - Off by default: a new account's switch is off, saying "Off. Body photos stay on this phone
    unless you turn this on.", and Storage holds nothing for the uid.
  - On: the confirmation, then a new photo appears in Storage as `users/<uid>/photos/<photo
    id>` and the line reads "On. Kept in your account in the EU; only you can see them."
  - Airplane mode, add a photo: "On. 1 photo waiting for the network."; network back: it
    uploads and the object appears.
  - Delete a photo and tap Undo before the snackbar closes: its object stays. Delete another
    and let the snackbar close: its object goes at the next backup pass.
  - A second phone on the same account (Pro): the photos appear and their images download ("On.
    Downloading N photos from your account.").
  - Switch off («Turn off and delete»): the folder empties, and the photos stay on both phones.
  - Switch on again, then delete the account in the app (Back up & sync → Delete account): the
    folder is empty. (`deleteUserData`, 8.5, does the same for a user deleted from the console's
    Authentication tab.)
- [ ] The trial reminder (`lib/services/billing/trial_reminder.dart`): one local notification,
  "Your Pro free trial ends on <weekday>", two days before a trial that will renew ends,
  between 10:00 and 21:59 on the phone's clock, only if notifications are allowed (the app asks
  for nothing for it).
  - A sandbox trial can't show it, so don't wait for it. Sandbox time runs fast: Play's test
    free trial is 3 minutes (✓ [Test Google Play Billing](https://developer.android.com/google/play/billing/test)),
    Apple's week about 3 (≈), so "two days before the end" is already past when the app learns
    of the trial, and the app by design sets nothing for a moment that has passed. In the
    sandbox, check the quiet case: with notifications allowed, start the yearly trial. No
    reminder arrives, the Pro screen shows the trial, and at its end the first payment goes
    through.
  - The timing is the tests' job: `flutter test test/billing/trial_reminder_test.dart` passes
    (two days before, in the daytime window, taken down when the trial is cancelled, moved with
    the end date).
  - The notification itself needs a trial that really lasts 7 days: the owner's first real
    trial after launch, on their own phone with notifications allowed. Note the end date the
    store shows; the reminder arrives two days before it, from 10:00. Cancel in the store
    after it arrives (no charge) and not before: opening the app after a cancellation takes
    the reminder down.
- [ ] RevenueCat's customer page shows each test purchase, and Apple and Google notifications
  arrive (4.6, 4.7).

## 8. Firebase: Cloud Storage and the deploys

Run from the repo checkout, on the branch that will ship, with a clean `git status`. Install the
CLI if `firebase --version` fails (`npm install -g firebase-tools`), then `firebase login`
(**STOP**: the owner signs in) and `firebase use workout-tracker-csen1114`.

### 8.1 Cloud Storage for Firebase (for progress-photo backup)

≈ [Storage changes FAQ](https://firebase.google.com/docs/storage/faqs-storage-changes-announced-sept-2024)

- A new default bucket needs the Blaze plan (on since 13 Oct). Only `US-CENTRAL1`, `US-EAST1` and
  `US-WEST1` get the no-cost tier; any other location is billed from the first byte, and the
  location can't be changed later.
- [ ] Firebase console → the project → **Build → Storage → Get started**. **STOP**: the owner
  chooses the location. Suggested: `europe-west1` (where the functions run; Firestore is
  `eur3`); the cost is small but not zero. The privacy policy (`docs/legal/privacy.md`) and the
  app's photo switch say backed-up photos are in the EU (`europe-west1`): a US location needs
  both changed first. Choose **production mode** rules (deny all); 8.3 deploys the real rules.
- Check: Storage shows the bucket `gs://workout-tracker-csen1114.firebasestorage.app`, matching
  `storageBucket` in `lib/firebase_options.dart`.

### 8.2 Firestore rules

- [ ] Run the rules tests first: `npm --prefix tool/firestore_rules_test ci`, then
  `npm --prefix tool/firestore_rules_test run test:emulator` (needs Java 21+). All must pass
  (29 on 17 Oct, the device registry's 4 included).
- [ ] `firebase deploy --only firestore:rules -P workout-tracker-csen1114`, before or with the
  first build that has the one-phone rule. A build ahead of the rules still syncs: the old rules
  refuse only its list of phones (`users/{uid}/devices`), which Back up & sync then leaves empty,
  and they already accept the backed-up phone's fields in `users/{uid}`.
- Check: Firestore → **Rules** shows today's publish time, a `match /users/{userId}/devices/{deviceId}`
  block (`validDevice`), and `backupDevice`, `backupDeviceName` and `backupMovedAt` in `validUser`.
  Nothing else to set up: no index (the app reads the whole small list) and no function.

### 8.3 Storage rules

- [ ] Only once the photo-backup change has merged: `storage.rules` exists and `firebase.json` has
  a `"storage"` block. If either is missing, skip this step and say so.
- [ ] The rules tests of 8.2 cover these too (`storage.test.mjs`, on the Storage emulator, which
  the same `test:emulator` starts). All must pass.
- [ ] `firebase deploy --only storage -P workout-tracker-csen1114`
- Check: Storage → **Rules** shows today's publish time and the repo's text. Until this is
  deployed, the bucket's production-mode rules refuse everything. Uploads wait, and the app's
  photo switch says photos are waiting (nothing is lost; they go once the rules are live). And
  for every signed-in user, photo backup on or not, Delete account fails and turning off Back up
  & sync leaves the cloud copy unerased, because the erase can't list the account's photos;
  that is why 8.3 comes before any build reaches testers or App Review (section 0).
- [ ] Deploy the functions too (8.5): `deleteUserData` now also deletes `users/{uid}/` in the
  bucket for an account deleted outside the app.

### 8.4 Hosting (the terms page)

- [ ] `python3 tool/legal/build_pages.py`, then `git status` shows no change (the pages are
  current).
- [ ] **STOP**: the owner says whether the terms are final (lawyer-reviewed, the "Draft" line
  removed from `docs/legal/terms.md` and the page rebuilt). App Review must see the final page.
- [ ] `firebase deploy --only hosting -P workout-tracker-csen1114` (both sites).
- Check: `curl -sI https://againgym.web.app/terms` and `…/privacy` answer `200`; the terms page
  opens in a private window.

### 8.5 Functions

- [ ] `npm --prefix functions ci`, then `npm --prefix functions run build`.
- [ ] `firebase deploy --only functions -P workout-tracker-csen1114`. `deleteUserData` must be
  redeployed: it now also deletes the account's photo files, `users/{uid}/` in the bucket. If
  the deploy asks to **delete** functions that aren't in the source: **STOP**.
- Check: `firebase functions:list -P workout-tracker-csen1114` lists `deleteUserData` and `mcp`
  (the device registry needs no function, only the Firestore rules of 8.2);
  `curl -i -X POST https://againgym.web.app/mcp` answers `401`.

## 9. What the agent hands back

- `config/billing.json` filled with the two **public** SDK keys and the founders date the owner
  chose (5), on the owner's computer only (never committed; never a secret key).
- A short report: each section's boxes, done or skipped and why; every id and price as saved
  (a table per store); the RevenueCat project name; UI labels that differed from this page; what
  is waiting on Apple or Google (agreement processing, the 36-hour credential delay, offer
  propagation); and the STOPs still open for the owner.
- The results of the QA list (7.3), one line each.

## 10. Lessons from Masareefy

From the owner's other app (store, dashboard and review points only), each tied to the step it
changes:

- **2.9, 3.4:** A declined card cut a Masareefy subscriber off while the store kept retrying,
  because Apple's Billing Grace Period was off. Turn it on (16 days, all renewals, production and
  sandbox), and keep Play's grace period and account hold on.
- **2.3, app:** Masareefy 1.0(6) was rejected for a missing Terms of Use (EULA) link. The App
  Store description gets the Legal block with Apple's standard EULA link, the License Agreement
  field stays Apple's standard one (a terms URL pasted there isn't a compliant EULA), and the app
  shows Terms and Privacy right under the buy button (done in code).
- **2.8, 7.3:** A reviewer's sandbox account already owned the subscription from an earlier build
  and got a red error on Subscribe. The review notes say to tap Restore purchases, and restore
  with an account that already owns a plan is on the QA list.
- **4.2:** "Transfer to new App User ID" moves a purchase to whichever id restores it, so a guest
  restore can take Pro off an aGAIN account. Keep restore user-initiated and explain it to the
  owner before choosing the setting.
- **3.1:** Masareefy couldn't set up Play subscriptions early in its closed test. Create the
  payments profile and the products as soon as Play allows.
- **5:** A build without the keys silently became the test store. The code now refuses to
  compile a release build with neither the keys and the date nor `PRO_SALES=off`; still check
  every release candidate's Pro screen, for what a compile can't see (this platform's own key,
  a date that doesn't parse).
- TODO (owner): more lessons.

## Sources

Apple (✓ read 17 Oct 2026):
[agreements](https://developer.apple.com/help/app-store-connect/manage-agreements/sign-and-update-agreements),
[Small Business Program](https://developer.apple.com/app-store/small-business-program/),
[subscriptions](https://developer.apple.com/help/app-store-connect/manage-subscriptions/offer-auto-renewable-subscriptions),
[non-consumables](https://developer.apple.com/help/app-store-connect/manage-in-app-purchases/create-consumable-or-non-consumable-in-app-purchases),
[product fields](https://developer.apple.com/help/app-store-connect/reference/in-app-purchases-and-subscriptions/in-app-purchase-information),
[introductory offers](https://developer.apple.com/help/app-store-connect/manage-subscriptions/set-up-introductory-offers-for-auto-renewable-subscriptions),
[subscription pricing](https://developer.apple.com/help/app-store-connect/manage-subscriptions/manage-pricing-for-auto-renewable-subscriptions),
[Billing Grace Period](https://developer.apple.com/help/app-store-connect/manage-subscriptions/enable-billing-grace-period-for-auto-renewable-subscriptions),
[In-App Purchase keys](https://developer.apple.com/help/app-store-connect/configure-in-app-purchase-settings/generate-keys-for-in-app-purchases),
[server notification URLs](https://developer.apple.com/help/app-store-connect/configure-in-app-purchase-settings/enter-server-urls-for-app-store-server-notifications),
[sandbox accounts](https://developer.apple.com/help/app-store-connect/test-in-app-purchases/create-a-sandbox-apple-account),
[App Review Guidelines 3.1.2 and 5.1.1](https://developer.apple.com/app-store/review/guidelines/).

Google: ✓ [getting ready](https://developer.android.com/google/play/billing/getting-ready),
✓ [testing](https://developer.android.com/google/play/billing/test),
✓ [subscription lifecycle](https://developer.android.com/google/play/billing/lifecycle/subscriptions);
≈ [payments profile](https://support.google.com/googleplay/android-developer/answer/7161426),
≈ [subscriptions](https://support.google.com/googleplay/android-developer/answer/140504),
≈ [one-time products](https://support.google.com/googleplay/android-developer/answer/16430488),
≈ [15% tier](https://support.google.com/googleplay/android-developer/answer/10632485),
≈ [payment recovery changes](https://support.google.com/googleplay/android-developer/answer/16631229),
≈ [subscriptions policy](https://support.google.com/googleplay/android-developer/answer/9900533).

RevenueCat (all ≈): the pages linked in section 4 and 3.8.

Firebase (≈): [Storage FAQ](https://firebase.google.com/docs/storage/faqs-storage-changes-announced-sept-2024),
[deploy targets](https://firebase.google.com/docs/cli/targets).
