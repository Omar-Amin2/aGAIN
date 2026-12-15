# Publishing AGAIN: what's left for 1.0.0 and 1.0.1 (updated 17 Oct)

**Status:** 1.0.0 (build 6) **submitted to App Review on 15 Oct**, waiting for review.
It releases automatically once approved. Google Play still needs its closed test.
1.0.1 puts Pro on sale: the products are saved in both stores and RevenueCat, nothing sells
yet, and what is left is below in order ("1.0.1: Pro on sale, in order").

The one list for getting the app public on both stores. Tick items here as they're done;
the long development checklists stay in `docs/plan/manual-steps.md`, the listing text in
`docs/plan/store-listing.md`.

**Who:** *Claude* = done from here. *Omar* = Omar does it (attestations, terms, anything that
signs or submits, archives and production steps the permission check refuses).

**For a Claude Code session on Omar's Mac** (driving Brave through the Claude in Chrome
extension, with Omar there): this file is enough to carry on. Take the open boxes top to bottom;
each 1.0.1 step says where its clicks are (`docs/plan/store-setup.md` §, `docs/plan/manual-steps.md`)
and gives the commands. At every **STOP**, say what is on screen and hand over to Omar: legal
agreements, sign-ins and 2FA, tax or banking, anything that costs money, saves an id for good,
activates, publishes an attestation or submits for review. Never paste a secret into chat or
into the repo. Tick boxes here as they're done and commit this file.

## Already done

- [x] App Store: name, subtitle, description, keywords, promotional text, category, age
      rating (questionnaire answered for 4+; App Store Connect shows 9+ in most countries
      under Apple's newer ratings), copyright, price free, all countries, privacy and support URLs.
- [x] App Store review contact and notes (no login needed; where backup, Health and account
      deletion are; nothing to buy). Settings paths fixed to Account & backup › Back up & sync.
- [x] App Store version renamed 1.0 → **1.0.0** to match the builds.
- [x] In the app: Sign in with Apple (required since Google sign-in is offered), account
      deletion, Health usage text, `ITSAppUsesNonExemptEncryption = false`.
- [x] TestFlight: build 4 in the Public testers group, public link
      https://testflight.apple.com/join/8M6Qvyw4. **Still waiting for Apple's beta review**
      (submitted 13 Oct; external testers can't install until it passes).
- [x] Play: app, App content, Data safety, declarations, store listing text, new icon;
      build 4 on internal testing; Play App Signing SHA-1 on Firebase.
- [x] Default look black, matching the icon; launch screens black.

## Build 6 (the one to submit)

Build 6 carries the nutrition targets, Up next Change, the faster lock-screen card, the
4-month free charts and Pro looks, and the black look. Builds 4 and 5 don't.

- [x] *Omar*: archive and export 1.0.0 (6), uploaded 15 Oct (Claude has run `flutter build ios --release` in
      aGAIN-main first, as for build 5):

  ```bash
  cd ~/Developer/aGAIN-main/ios && set -a && source ~/.appstoreconnect/motomart.env && set +a && xcodebuild -workspace Runner.xcworkspace -scheme Runner -configuration Release -destination 'generic/platform=iOS' -archivePath /tmp/AGAIN-6.xcarchive archive -allowProvisioningUpdates -authenticationKeyPath ~/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8 -authenticationKeyID $ASC_KEY_ID -authenticationKeyIssuerID $ASC_ISSUER_ID
  ```

  ```bash
  cd ~/Developer/aGAIN-main/ios && set -a && source ~/.appstoreconnect/motomart.env && set +a && xcodebuild -exportArchive -archivePath /tmp/AGAIN-6.xcarchive -exportOptionsPlist ExportOptions.plist -exportPath /tmp/AGAIN-export-6 -allowProvisioningUpdates -authenticationKeyPath ~/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8 -authenticationKeyID $ASC_KEY_ID -authenticationKeyIssuerID $ASC_ISSUER_ID
  ```

- [x] Build 6 in Public testers with its What to Test (15 Oct). Build 4 passed beta review on
      15 Oct (external testers can install it); build 6 sent for beta review the same day.
      Testers get build 6 automatically once it passes.
- [x] *Omar*: Play AAB, `cd ~/Developer/aGAIN-main && flutter build appbundle --release`,
      then drag `build/app/outputs/bundle/release/app-release.aab` into the internal-testing
      release in Play Console. *Claude* fills the release notes; *Omar* clicks Save and publish.

## App Store, before Submit

- [x] *Claude*: **screenshots** uploaded (15 Oct): 8 iPhone 6.9" and 7 iPad 13", made by
      `tool/store/screenshots_test.dart` and `tool/store/frame_screenshots.py`:
  - iPhone 6.9" (1320 × 2868 or 1290 × 2796), 3 to 10. Required.
  - iPad 13" (2064 × 2752), 3 to 10. Required, because the app runs on iPad.
- [x] Build 6 attached to version 1.0.0 (15 Oct). Release is set to automatic after approval.
- [x] *Omar*: **App Privacy**: published 13 Oct (Name, Email, User ID, Fitness, Health linked;
      Device ID, Crash Data not linked; no tracking). For the record, the answers:
      Matches Play's Data safety and the privacy policy:
  - Data is collected: yes. Used for tracking: **no** for every item.
  - Name, Email Address, User ID: linked to the user, App Functionality (optional account).
  - Fitness (workouts) and Health (body measurements, only with "Include body
    measurements"): linked to the user, App Functionality (optional backup).
  - Crash Data and Device ID: not linked to the user, Analytics (Crashlytics).
- [x] **Content rights** set 15 Oct, at Omar's word (App Information): "contains third-party content and I have
      the rights to use it". The exercise library is from a public-domain dataset.
- [x] **Product page header and search image** (iOS 27 creative asset, 15 Oct): one 16:9
      5244 × 2950 image (`appstore_universal` from `frame_screenshots.py`; the 21:9 upload
      stalled twice in App Store Connect), set in the version's own Header slot with "Use
      header asset in search results". It must not also sit in a separate draft submission:
      that blocks Add for Review ("already included in another submission").
- [x] *Omar*: **Regulated medical device declaration** (App Information): **No**. Required
      for Health & Fitness apps in the EU/EEA, UK and US; Add for Review is blocked without it.
- [x] *Omar*: Add for Review, then Submit (15 Oct). Release: automatic after approval.
- [ ] Apple's review. If rejected, read the message in App Store Connect › App Review and fix
      in a new build or reply there. 21 Oct: 1.0.0 (build 6) is still **Waiting for Review**.
      TestFlight: build 6 is Testing in Public testers (2 testers, 51 sessions).
      26 Oct: still Waiting for Review after 11 days; agreements, bank, tax and DSA all Active, no
      message from Apple. *Claude* (Omar's go-ahead) sent an **expedited review request**; Apple
      confirmed it ("We'll expedite review"). A rejection's resubmission goes back to that queue.
      28 Oct: **rejected, Guideline 5 (China)**: the description names ChatGPT, and generative-AI
      services need an MIIT licence in China mainland. *Claude* (Omar's go-ahead) took the app
      **out of the China mainland storefront** (Hong Kong, Taiwan and Macau stay) and said so in
      the review notes. 1.0.0 (6) is not resubmitted: 1.0.1 (12) replaces it (section 9).
      28 Oct: **1.0.1 (12) submitted** with `pro_yearly`, `again_pro_monthly`, `pro_lifetime` and
      the group Pro (5 items; the rejected 1.0.0 submission cancelled, its version renamed 1.0.1).
      Release: **manual** (founders date, section 9). Build 12 is a Shorebird release (iOS signed
      archive, uploaded with `xcrun altool`), also in Public testers, beta review waiting.

## Google Play, before production

- [x] **Feature graphic** 1024 × 500, approved by Omar and saved on Play as a draft (15 Oct;
      `docs/release/feature_graphic_draft.png`).
- [x] *Claude*: **phone screenshots**: the same 8 at 9:16 (1080 × 1920), saved as a draft (15 Oct).
- [x] *Claude*: **short description** reworded without "No ads" (15 Oct), saved as a draft.
- [x] *Claude*: Play's last setup task ("Set up your store listing") done 17 Oct. The 15 Oct
      drafts had dropped off (no feature graphic, no screenshots, short description still
      ending "No ads."), so they were re-attached from Play's asset library (screenshots in
      order 1–8) and the short description reworded again. AI asset declaration: "Don't label
      assets", at Omar's word (no generative AI in the icon, feature graphic or screenshots).
      Saved; the dashboard's setup list is gone. The change sits in Publishing overview, where
      "Send app for review" stays locked until the closed-testing release below exists.
- [x] *Omar*: build 6 (1.0.0) uploaded to **Closed testing - Alpha** (18 Oct), 178
      countries, release notes in English and Arabic.
- [x] *Claude* (18 Oct): testers on the closed track are the Google Group
      **againgym-testers@googlegroups.com** (anyone can join; only Omar posts; members can't see
      each other), replacing the email lists, so no one's email is collected. Feedback to
      againapp.support@gmail.com. A tester, with the Google account they use on Play:
      1. joins the group: https://groups.google.com/g/againgym-testers
      2. opts in once the release is live: https://play.google.com/apps/testing/com.againgym.app
      3. installs from the Play Store and keeps it for 14 days.
- [x] *Omar*: **Submit 1 change for review** (the testers change) in Publishing overview.
- [x] *Claude*, at Omar's word (18 Oct): Play's quick checks said the privacy, account-deletion
      and data-deletion pages (againgym.web.app) returned "page not found". They don't: the live
      Hosting release has all three and they load from outside. All three marked fixed. (They
      don't load from Omar's network in Egypt, a connection reset on `*.web.app`; if Egyptian
      users can't open them either, move the pages to a custom domain.)
- [x] *Omar*: **Submit 15 changes for review** in Publishing overview (the closed release and
      the 17 Oct listing changes), once the quick checks finish. Checked 21 Oct: submission 2
      (18 Oct, Closed testing - Alpha, store listing, app content, store settings) is
      **Published**; nothing waits in Publishing overview; Alpha's release 6 (1.0.0) is active in
      178 countries.
- [ ] *Omar*: **closed test**: once Play approves it, get **12 testers opted in for 14 days**
      (a personal developer account's rule) through the join link, then apply for production and
      answer Play's questions about the test. 21 Oct: the dashboard says **5 testers opted in**,
      and the group has 5 members; **7 more** are needed, and the 14 days count from 12.
- [x] *Omar*: content rating questionnaire, if Play still lists it (accepts IARC's terms). Done:
      App content › Actioned lists Content ratings and Data safety; nothing needs attention (21 Oct).

## Not needed for 1.0.0

- RevenueCat, products and purchase QA: nothing is for sale. Pro features are labelled
  "free for now" until sales open. The setup for 1.0.1 is below.
- Arabic for the other 781 library exercises (core 95 done): later, per Omar.

## 1.0.1: Pro on sale, in order (updated 17 Oct)

The products, prices and the RevenueCat project are saved and inactive (17 Oct; ids in
`docs/plan/manual-steps.md`, Billing and Pro). The Pro code (the store trial and its reminder,
progress-photo backup, one backed-up phone, the paywall) is on `claude/cool-wright-v47o0m`
with main merged in (17 Oct); it reaches main when Omar merges that branch. Build 6 is
untouched: no new binary, no RevenueCat key. Work top to bottom; each step needs the ones
above it. The runbook with every click is `docs/plan/store-setup.md` (§ numbers below).

Done for 1.0.1 already:

- [x] *Omar* (17 Oct): the "Free for now, then Pro" gates (decisions.md, 13 Oct) go live in
  1.0.1 as planned: advanced programs, extra measurements and new progress photos become Pro
  once sales open. What a lifter already has stays (a started program keeps running, logged
  measurements and taken photos stay visible). The 4-month chart window and the Pro looks
  (decisions.md, 14 Oct) work the same way.
- [x] *Claude* (code, 17 Oct): progress-photo backup and one backed-up phone for free lifters,
  so the Pro screen's lines are real (decisions.md, "What the Pro build settled").
- [x] Play: service account, real-time notifications (test received 17 Oct), the 15% tier.
  App Store: the newer Paid Apps agreement, the Small Business Program (from Masareefy,
  resubmitted 17 Oct), the in-app purchase key. RevenueCat: apps, entitlement `pro`, offerings
  `default` and `prepaid_markets` with Egypt and India targeting, restore behaviour.

### 1. The checkout on the Mac

- [ ] Pull main once this merge is on it, then the iOS pods (`firebase_storage` is new for
  photo backup; `ios/Podfile.lock` wasn't regenerated here):

  ```bash
  cd ~/Developer/aGAIN-main && git status --short && git checkout main && git pull
  flutter pub get
  cd ios && pod install && cd ..
  git status --short ios/Podfile.lock   # changed: commit it ("iOS: pods for firebase_storage")
  ```
- [ ] Xcode, once: open `ios/Runner.xcworkspace` → **Runner** target → **Signing &
  Capabilities** → **+ Capability** → **In-App Purchase** (store-setup.md §5). Commit the
  project change.

### 2. The keys file and the founders date

- [ ] RevenueCat → project "AGAIN" (`a1a48ed9`) → **Project settings → API keys** → the
  **public** app-specific keys of the Play app (`goog_…`) and the App Store app (`appl_…`).
  Never a secret key (`sk_…`), never into chat or git (store-setup.md §4.8).
- [x] `cp config/billing.example.json config/billing.json` (done 21 Oct, with the founders date;
  Omar pasted both keys 21 Oct: `goog_` and `appl_`, 32 characters each), put the two keys in, and check
  `git check-ignore config/billing.json` prints the path.
- [x] **STOP: Omar picks the founders date** (21 Oct: **2026-11-01**, in `config/billing.json` on
  the Mac and as `PRO_SALES_OPENS` in the functions, deployed 21 Oct), the day Pro goes on sale on both stores, a day from
  1 to 28 (`yyyy-mm-dd`), into `"FOUNDERS_OPENS"` (store-setup.md §5 says why: it is baked into
  every build that sells and can't move without new builds; a lifetime bought before it gets no
  Founder label, which founders were promised; the window is three calendar months, and day 29
  to 31 can roll past a short month; the stores are released by hand on that day). If unsure,
  the earlier day.
- Every release build from now on needs the file, or says it sells nothing:

  ```bash
  flutter build ipa --release --dart-define-from-file=config/billing.json        # sells
  flutter build appbundle --release --dart-define-from-file=config/billing.json  # sells
  flutter build appbundle --release --dart-define=PRO_SALES=off                  # sells nothing
  ```

  Anything else fails to compile (`BillingConfig.releaseSetupChecked`). Debug and profile builds
  need neither (the test store).

### 3. Firebase (store-setup.md §8), before any 1.0.1 build reaches a tester

From the checkout, on main, with a clean `git status`: `firebase login` (**STOP**: Omar signs
in), then `firebase use workout-tracker-csen1114`.

- [x] §8.1 Cloud Storage (21 Oct, at Omar's word: `gs://workout-tracker-csen1114.firebasestorage.app`,
  EUROPE-WEST1, Standard, production mode): console → **Build → Storage → Get started**. **STOP**: Omar picks the
  location, `europe-west1` (the privacy policy and the app say photos are kept in the EU; the
  location is permanent and billed from the first byte outside the US no-cost regions).
  Production-mode rules.
- [x] §8.2 and §8.3 (21 Oct: rules tests 34/34, Firestore and Storage rules released), right after the bucket: the rules tests, then both rule sets. Until the
  Storage rules are live, Delete account fails for every signed-in user of a 1.0.1 build (the
  erase lists the account's photos first) and App Review checks account deletion.

  ```bash
  npm --prefix tool/firestore_rules_test ci
  npm --prefix tool/firestore_rules_test run test:emulator     # Java 21+; all pass (29 on 17 Oct)
  firebase deploy --only firestore:rules -P workout-tracker-csen1114
  firebase deploy --only storage -P workout-tracker-csen1114
  ```
- [x] **STOP, Omar: the AI connection's Pro check** (the key: set 20 Oct, version 1; the
  `PRO_SALES_OPENS` date waits for the real founders date) (owner, 18 Oct: Plan with AI's Connect an app
  is Pro; `functions/src/mcp/pro.ts`). Before the functions deploy below, which fails without
  the key: in RevenueCat, Project settings › API keys › **+ New secret API key** (v1, read
  only), then paste it at the prompt. And put the founders date (the same `yyyy-mm-dd` as
  `FOUNDERS_OPENS`) in `functions/.env.workout-tracker-csen1114` as `PRO_SALES_OPENS=…`, commit it and deploy the functions: from that day a
  connection needs Pro, one made while it was free too (owner, 20 Oct). Left empty,
  connecting stays free for everyone.

  ```bash
  firebase functions:secrets:set REVENUECAT_SECRET_KEY -P workout-tracker-csen1114
  ```
- [x] §8.5 Functions (deployed 20 Oct by Omar: `deleteUserData` and `mcp` updated, nothing
  deleted; `/mcp` answers 401 signed out; `PRO_SALES_OPENS` left empty in
  `functions/.env.workout-tracker-csen1114`, so connecting stays free until the founders date): `deleteUserData` now also deletes `users/{uid}/` in the bucket, and the
  earlier changes in `functions/` go out with it (a deleted account's AI apps lose their access
  even when a delete fails; the connector's reworded Settings paths). **STOP** if the deploy
  offers to delete a function that isn't in the source.

  ```bash
  npm --prefix functions ci && npm --prefix functions run build
  firebase deploy --only functions -P workout-tracker-csen1114
  firebase functions:list -P workout-tracker-csen1114     # deleteUserData and mcp
  curl -i -X POST https://againgym.web.app/mcp            # 401
  ```
- [x] §8.4 Hosting: the privacy policy (photo backup in the EU, RevenueCat, the trial
  reminder), the delete-account page and the terms. Deployed 20 Oct by Omar, with the AGAIN
  name; /terms and /privacy answer 200.

  ```bash
  python3 tool/legal/build_pages.py && git status --short docs/site   # nothing changes
  firebase deploy --only hosting -P workout-tracker-csen1114
  curl -sI https://againgym.web.app/terms https://againgym.web.app/privacy   # 200 each
  ```

### 4. The 1.0.1 builds

- [x] Version `1.0.1+7` (build numbers above 6) in `pubspec.yaml` and `AppInfo.version`
  (`lib/config/app_info.dart`; `test/app_identity_test.dart` keeps them equal). Write
  `docs/release/testflight-7.txt` (What to Test) and commit. *Claude*, 21 Oct: done, with
  `docs/release/play-notes-7.txt` for Play. Build 7 is a **tester build that sells nothing**
  (`--dart-define=PRO_SALES=off`, as 1.0.0): `config/billing.json` isn't on this Mac. Both
  release builds are made (`build/ios/iphoneos/Runner.app`, `app-release.aab`), so the archive
  below picks up the PRO_SALES=off defines; the uploads are Omar's.
- [x] iOS, *Omar*, 21 Oct: build 7 archived and uploaded (Upload succeeded; the dSYM warnings
  for Firebase's prebuilt frameworks are harmless). (The archive steps of build 6 with the keys file; an Xcode archive uses the
  defines of the last `flutter build ios`):

  ```bash
  cd ~/Developer/aGAIN-main && flutter build ios --release --dart-define-from-file=config/billing.json
  cd ios && set -a && source ~/.appstoreconnect/motomart.env && set +a && xcodebuild -workspace Runner.xcworkspace -scheme Runner -configuration Release -destination 'generic/platform=iOS' -archivePath /tmp/AGAIN-7.xcarchive archive -allowProvisioningUpdates -authenticationKeyPath ~/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8 -authenticationKeyID $ASC_KEY_ID -authenticationKeyIssuerID $ASC_ISSUER_ID
  xcodebuild -exportArchive -archivePath /tmp/AGAIN-7.xcarchive -exportOptionsPlist ExportOptions.plist -exportPath /tmp/AGAIN-export-7 -allowProvisioningUpdates -authenticationKeyPath ~/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8 -authenticationKeyID $ASC_KEY_ID -authenticationKeyIssuerID $ASC_ISSUER_ID
  ```

  Once App Store Connect has processed it, internal testers get it in TestFlight. After step
  5 passes, `node tool/store/testflight-build.mjs 7` gives it `docs/release/testflight-7.txt`,
  puts it in Public testers and sends it to beta review. 21 Oct: **done** for build 7: processed,
  in Public testers with its What to Test, **Waiting for Review** (beta).
  22 Oct: build 7 predates the iOS crash fix (Pro/Home with a real store), so *Claude* built
  **1.0.1 (8)** with the keys file (`docs/release/testflight-8.txt`), archived and uploaded it,
  **expired build 7** (the API can't withdraw a beta review) and sent build 8 to beta review:
  **Waiting for Review**, in Public testers. Testers keep 1.0.0 (6) until Apple approves 8.
  22 Oct: build 8 approved and in Public testers. *Claude* built **1.0.1 (9)** (Settings
  regrouped, lighter Routines and Progress; `docs/release/testflight-9.txt`), uploaded it and sent
  it to beta review: **approved at once** (a later build of 1.0.1) and **in Public testers**. Android:
  `app-release.aab` (1.0.1, 9) built with the keys file; **Omar** uploads it to the closed track
  with `docs/release/play-notes-9.txt`.
  23 Oct: **1.0.1 (10)** (the Xiaomi notification buttons, the Body & health icon;
  `docs/release/testflight-10.txt`, `docs/release/play-notes-10.txt`): iOS uploaded by *Claude*, added to Public testers, in beta review;
  Android `app-release.aab` (1.0.1, 10) built with the keys file, **Omar** uploads it to the
  closed track (it replaces 9 there if 9 wasn't sent). Ahmed's Poco X7 Pro is the check that
  Complete set, +15 and Skip show on HyperOS.
  25 Oct: **1.0.1 (11)** (the update modal, the summary fixes; `docs/release/testflight-11.txt`,
  `docs/release/play-notes-11.txt`): iOS uploaded by *Claude*, added to Public testers, in beta
  review; Android `app-release.aab` (1.0.1, 11) built with the keys file, **Omar** uploads it to
  the closed track (it replaces 10 there if 10 wasn't sent).
- [ ] Android, *Omar*: `flutter build appbundle --release --dart-define-from-file=config/billing.json`,
  then `build/app/outputs/bundle/release/app-release.aab` into a new **internal testing**
  release; *Claude* writes the notes, *Omar* saves and publishes.
- [ ] Play's **closed test** (12 testers opted in for 14 days, then apply for production), if
  1.0.0's isn't done yet (Google Play, before production, above): 1.0.1 can be the closed
  test's build.
- Check on each build: the Pro screen never says "Test store", "Pro isn't on sale yet" or "This
  build can't sell Pro: it was built without …"; from the founders date the Lifetime row says
  "Founders price until …".
  13 Dec: **1.0.1 (17)** (AI form check, programs, new Home and workout screens;
  `docs/release/testflight-17.txt`): iOS Shorebird release uploaded by *Claude* on Omar's
  go-ahead, approved by beta review and **in Public testers**. Android 17 not built.

### 5. The store side still open, then device QA

- [x] **The grace periods** (owner, 19 Oct): short, since the yearly plan already has a free
  week. Apple **3 days** (all renewals, unchanged). Play **3 days** on `monthly` and `yearly`, then
  Play's automatic account hold (57 days: Pro off, Google keeps retrying the card, Pro back when it
  goes through).
- [x] **STOP, Omar: Apple's Small Business Program** (Omar, 21 Oct: done) (developer.apple.com/app-store/small-business-program):
  Apple then takes 15% instead of 30%. It's an application Omar signs (it attests to revenue and
  associated accounts). Play already takes 15% on subscriptions and on the first $1M a year.
  21 Oct: not verifiable from App Store Connect (Business shows the Free and Paid Apps
  agreements, bank account and tax forms all **Active**, but no programme status).
- [x] The 7-day free trial on yearly, 19 Oct: App Store's introductory offer confirmed (Free,
  1 week, 175 countries, from 19 Oct, no end date); Play's `free-week` offer **active** (new
  customers who never had `pro`, 7-day free trial). The original steps: App Store §2.6 (introductory offer
  Free, 1 week, on `pro_yearly` only; **STOP**, it can't be edited) and Play §3.5 (offer
  `free-week` on base plan `yearly`; **STOP** before Activate). The app shows the trial only
  when the store says it applies.
- [ ] Pro offers per moment (decisions.md, "Pro offers"), optional, *Omar* in RevenueCat: a
  **placement** for each of `onboarding`, `chart_edge`, `block`, `plateau`, `milestone`, `badge`
  and `settings`, each on the default offering, so Charts split trial starts by placement (the
  app falls back to the current offering without them, and tags every purchase with the
  `pro_source` attribute either way). To switch moments off without a build: the current
  offering's metadata `{"pro_offers_off": ["plateau"]}` (or `["all"]`), read at the next launch.
- [x] Apple's server notifications into RevenueCat (21 Oct: RevenueCat's "Apply in App Store
  Connect"; App Information shows RevenueCat's URL for Production and Sandbox), §4.6 (Production and Sandbox URL, Version
  2). Google's are done. 21 Oct: **not set**: App Information › App Store Server Notifications
  shows "Set Up URL" for both; RevenueCat's App Store app says "No notifications received".
- [ ] Arabic display names for the three App Store products and Play's two (§1's table), if
  Omar wants them now.
- [x] Testers (21 Oct: Play license testers = the "aGAIN internal" list, only
  omaricoo2004@gmail.com, ticked and saved, for all of Omar's apps; App Store sandbox accounts exist): *Omar* adds Play license testers (§3.7; their emails) and App Store sandbox
  testers (§2.11). 21 Oct: Play's Licence testing has two email lists ("aGAIN internal", 1;
  "R6 Group", 16) but **neither is ticked**, so no one is a license tester yet; tick "aGAIN
  internal" (add the testers' emails) and Save. App Store sandbox: **done**, two sandbox
  accounts (Egypt) under Users and Access › Sandbox (21 Oct).
- [x] 19 Oct: `monthly`, `yearly`, `yearly-prepaid` and `pro_lifetime`'s purchase option
  `lifetime` are **active** (Omar activated lifetime). Activate the Play base plans `monthly`, `yearly`, `yearly-prepaid` and
  `pro_lifetime` (§3.4, §3.6; ids are fixed once active; license testers can only buy active
  products). Nothing sells to the public: 1.0.0 has no store key.
- [ ] Device QA, store-setup.md §7.3, on step 4's builds (§7.2: sandbox account on the iPhone,
  license tester on Android); *Claude* runs, *Omar* signs in as the tester. One line each in the
  hand-back:
  - every plan (monthly, yearly, lifetime; prepaid in Egypt) and Restore, including a sandbox
    account that already owns a plan (App Review's case);
  - the trial: a new account sees "7 days free, then …"; one that had Pro Yearly doesn't;
  - grace and hold: a declining test card keeps Pro with the payment-problem line, then
    account hold ends it with nothing lost, and fixing the card brings it back;
  - the guest restore question: "already owned" while signed out asks "Restore as a guest?",
    signed in it restores by itself; a guest restore after buying signed in (§4.2);
  - the two-phone backup handover (free account: "Back up this phone?", "Backup moved to …";
    then Pro: both phones sync live);
  - progress-photo backup, watched in the Firebase console (off by default, on, offline, Undo,
    a second phone, off deletes the cloud copies, account deletion empties the folder);
  - the trial reminder: a sandbox trial can't show it (Play's test trial is 3 minutes, Apple's
    week about 3), so check the quiet case and leave the real one to Omar's first real trial
    (§7.3 says how); `flutter test test/billing/trial_reminder_test.dart` covers the timing;
  - lifetime over a renewing subscription, Manage subscription, pending, refund, a week offline,
    the Terms and Privacy links under the buy button, RevenueCat's customer page.

### 6. What only a sandbox shows (FakeBilling models RevenueCat's SDK as assumed)

The app's tests run on `FakeBilling` and RevenueCat objects built by hand
(`test/billing/revenuecat_billing_test.dart`); these readings of the SDK were never seen on a
real store. During step 5, look at the RevenueCat customer page and the app for each:

- [ ] **A lifetime beside a subscription still billed**: which product the `pro` entitlement
  names (the code takes a non-expiring entitlement as lifetime and reads the subscription from
  `subscriptionsByProductIdentifier`, `RevenueCatBilling.renewingBeside`). Look: the Pro screen
  says lifetime and asks to cancel the subscription.
- [ ] **The trial's period type**: `periodType == PeriodType.trial` on the entitlement and on
  the subscription (`entitlementFrom`, `renewingBeside`). Look: the Pro screen shows the trial
  and its end date.
- [ ] **`willRenew` during a billing issue**: assumed false while `billingIssueDetectedAt` is set
  and the store retries in grace (`StoreEntitlement.stillBilling` counts the billing issue as
  still billing; `FakeBilling` answers the same), and account hold assumed to take the
  entitlement away. Look: in grace Pro stays with the payment-problem line, and Delete account
  opens on the "your subscription isn't cancelled" warning; in hold Pro ends.
- [ ] **Play's one-time product id**: Play's purchase option (saved as `lifetime` on 17 Oct;
  store-setup.md §3.6 says `buy`) may come back from RevenueCat as `pro_lifetime:lifetime`.
  `BillingConfig.planForProduct` now reads the part before the colon, so either form maps to
  Lifetime. Look: RevenueCat's product id on a lifetime purchase, and the Pro screen's "Your plan".
- [ ] **Play plan switches**: monthly to yearly passes `productChangeInfo` with the old
  subscription's id (`RevenueCatBilling._replacing`). Look: Play replaces the plan rather than
  saying "already owned" or selling a second subscription; one active subscription afterwards.
- [ ] **`logIn` after a guest purchase**: buying as a guest, then signing in, should alias the
  anonymous customer to the account (`FakeBilling` models it; `ProController` checks the store
  customer matches the account before buying or restoring). Look: RevenueCat shows one
  customer with the account id and the purchase; a second phone signed in to the account gets
  Pro.

### 7. Native code never run on a device

Built here without Xcode or a phone; each needs a device run on the Mac.

- [ ] `ios/Runner/Runner.entitlements`: Push Notifications (`aps-environment`) and Associated Domains
  (coach pushes and invite links). **Before any iOS store build**, do `docs/plan/manual-steps.md`
  "Coach notifications and invite links" STOPs 1 to 3 (both capabilities on App ID
  `com.againgym.app`, the profiles regenerated, the APNs key in Firebase); the Shorebird/altool
  path won't add them for you. Check the archive before upload:
  `codesign -d --entitlements :- Runner.app` shows `aps-environment = production` (not
  `development`) and the `applinks:` domain.
- [ ] `ios/Runner/Runner.entitlements`: Time Sensitive notifications (the rest-over alert
  breaks through a Focus). Check the App ID gets the capability on signing, and that a rest
  alert sounds with a Focus on.
- [ ] The lock-screen card: `ios/RestTimerLive/*.swift` (its ±15, Skip and Complete set, the
  next rest counted ahead, "Rest over · X") and `ios/Runner/LiveActivityChannel.swift`.
- [ ] `ios/RunnerTests`: `xcodebuild test -workspace ios/Runner.xcworkspace -scheme Runner
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'`.
- [ ] `ios/Runner/AppDelegate.swift`'s HealthChannel: canWrite, a save that is idempotent (the
  retry at launch writes once), delete, and replace (a date change).
- [ ] `ios/Runner/Info.plist`'s CSV document type, and Android's CSV intent filters
  (`AndroidManifest.xml`) with `OpenFileActivity.kt`: Share a Strong and a Hevy export to
  AGAIN from Files / the share sheet on both phones, then import them (real export files, not
  the test fixtures).
- [ ] `MainActivity.kt`'s `deviceModel` (the phone's name in "Backup moved to …" and the
  backed-up phone line).

### 8. Integration tests edited without a device run

Each was changed for the 17 Oct work (three tabs, the audit fixes) and only compiled here. Run
each on the iPhone simulator, then an Android emulator (`-d <device>`; add the defines each
file's header names, e.g. `--dart-define=DEMO_DATA=true`):

```bash
for t in onboarding_flow p7ab_flow p8ui_flow demo_script tips_flow ux2_flow p8d_flow rest_flow reps_flow p5b_flow \
         la_flow p7_rest_flow p7b_folders_files_flow ux1_flow; do
  flutter test integration_test/${t}_test.dart -d <device> || echo "FAILED $t"
done
```

- [ ] All pass (a run uninstalls the app at its end).
- [ ] The screenshots they write (`docs/devices/`, git-ignored since 15 Oct) for Trends,
  History, Measures and the Pro screen look right: Trends and History are now pages of Progress,
  charts open on 4M, and Settings' looks carry PRO badges.
- [ ] The store screenshots: `flutter test tool/store/screenshots_test.dart`, then
  `python3 tool/store/frame_screenshots.py`. The tool runs on the merged app (checked 17 Oct),
  but every frame changed: the tab bar is Home · Routines · Progress, and Trends opens under
  Progress's header. Upload the new set with 1.0.1 if Omar wants it.

### 9. Store paperwork for 1.0.1, then submitting

- [ ] **The name is AGAIN** (owner, 20 Oct; it was aGAIN). 21 Oct: App Store App Information
  name saved as "AGAIN: Workout Tracker Gym Log" (goes out with 1.0.1); Play's default listing
  changed and **saved, not sent**: sending it would restart build 7's closed-test review, so
  send it from Publishing overview once build 7 is approved. Arabic names wait for the Arabic
  listing. The app name on the App Store's
  1.0.1 version page and Play's main store listing, in English and Arabic, as
  `docs/plan/store-listing.md` and `store-listing-ar.md` now write it. The phone's name under
  the icon changes with the 1.0.1 build itself. The website and the AI connector say AGAIN (both deployed
  20 Oct).
- [ ] The Arabic store listing (`docs/plan/store-listing-ar.md`, owner 19 Oct: aimed at the
  Gulf): *Omar* reads it, then it goes in on both stores (Play: Manage translations → Arabic;
  App Store: the 1.0.1 version page → Add Arabic).
- [ ] *Claude* drafts, *Omar* publishes (**STOP**, it attests): **Play Data safety** and the
  **App Store App Privacy** answers (App Store: **published 28 Oct** on Omar's go-ahead: Photos or
  Videos and Purchase History, App Functionality, linked; Other Diagnostic Data, App
  Functionality, not linked; none for tracking. Play Data safety still to do) gain purchase history (RevenueCat; linked to the account
  when signed in), photos (cloud progress-photo backup, optional, App Functionality, linked)
  and diagnostics (Crashlytics now also gets billing error codes, a step and a code, nothing
  about the lifter). Keep `docs/plan/store-listing.md`'s Data safety notes in step.
- [x] 28 Oct, *Claude*: the App Store description gains the **Legal block** with Apple's standard EULA link
  (store-setup.md §2.3; keep Apple's standard licence agreement, not a custom EULA), and
  `docs/plan/store-listing.md` the same.
- [x] 28 Oct, *Claude*: each App Store product's review screenshot (the Pro screen with the plans,
  1320 × 2868, `flutter test tool/store/pro_review_shot_test.dart`) and the **App Review notes**
  (§2.8); names AGAIN Pro / Pro Monthly / Pro Yearly / Pro Lifetime with Arabic. All three
  **Ready to Submit**.
- [x] 28 Oct, on Omar's go-ahead (*Claude*, each product's Add for Review): add `pro_yearly`, `again_pro_monthly` and
  `pro_lifetime` under In-App Purchases and Subscriptions, then Add for Review and Submit
  (§6; the first subscriptions must ride on a new version, never 1.0.0). Before it: the terms
  page is final (step 3), the Storage rules are live, and the build is a step 4 one.
- [ ] **STOP, Omar**: release both stores on the founders date (App Store: Manually release
  this version; Play: production the same day). Three months later raise lifetime by hand in
  both stores, never back down (manual-steps.md, founders date).

### 10. Still open from earlier

- [ ] A native Arabic speaker reads the app (manual-steps.md, "Arabic (P8 l10n, 13 Oct)"):
  `lib/l10n/ar_catalog.dart` and `lib/l10n/ar_exercises.dart`, fixes in
  `tool/l10n/ar/extra.json`, then `python3 tool/l10n/build_catalog.py`; and the app in Arabic on
  a phone, light and dark. The Arabic store listings follow.
- [x] The AI connector: `McpConnect.enabled` is true in the code and `mcp` was deployed 13 Oct
  (manual-steps.md, "Launch, 13 Oct"). Its later changes go out with step 3's functions deploy.
- [ ] Try the AI connector from Claude and ChatGPT (manual-steps.md, "Connect an AI app").
  22 Oct, *Omar*: **Claude works**; ChatGPT not tried yet.
- [x] Shorebird (over-the-air updates): set up 28 Oct (`shorebird.yaml`, app id in it). Store
  builds from 1.0.1 (12) on are `shorebird release ios|android --flutter-version=3.47.6 --
  --dart-define-from-file=config/billing.json`. iOS signed, never `--no-codesign` (its archive
  fails Apple's check on the Firebase gRPC/abseil frameworks): add
  `--export-options-plist=<ExportOptions.plist with destination export>`, then
  `xcrun altool --upload-app --type ios -f build/ios/ipa/workout_tracker.ipa --apiKey … --apiIssuer …`
  (`API_PRIVATE_KEYS_DIR=~/.appstoreconnect/private_keys`). Fixes
  to Dart code then go out with `shorebird patch ios|android --release-version=<the store build,
  e.g. 1.0.1+13> -- --dart-define-from-file=config/billing.json`. **Not** the release's flags:
  `patch` has no `--flutter-version` (it reuses the release's Flutter and refuses the flag), and
  iOS adds `--export-options-plist=…` as above. Release first, always: a plain `flutter build`
  can never be patched.

### 11. The update modal (23 Oct, decisions.md)

The app asks for an update from Remote Config (Firebase console → **Remote Config**,
project `workout-tracker-csen1114`). Nothing is set yet, so nothing asks.

- [ ] *Omar*, each time a version is **live** in a store (not on upload, not while it is in
  review): set `ios_latest_version` or `android_latest_version` to it (for example `1.0.2`), and
  optionally `update_notes` / `update_notes_ar` (a line or two), then **Publish changes**. Older
  apps show "A new version is ready" (once a week until updated).
- [ ] Only for a version that must not be used any more (a data bug, a broken sync): set
  `ios_minimum_version` / `android_minimum_version`. Older apps then show only Update and can't
  be closed, so set it to a version that is already live in that store.
- [ ] On a phone: set the latest above the installed version, open the app (Home, no workout
  going), see the modal, then set it back.

### 12. The app's own dumbbell exercises (25 Oct, decisions.md)

- [ ] `firebase deploy --only functions` (the AI connector's copy of the library) only once the
  build with library asset 3 (build 12 on) is what testers have: before it, an AI could put an
  `again-` exercise in a routine of a phone that doesn't have it.

## App Review note for 1.0.1: background audio (18 Oct)

The rest tone that plays on silent mode (Settings › Workout › Rest timer › Play on silent mode)
adds `UIBackgroundModes: audio`. Apple rejects apps that use background audio for anything but
audible content (guideline 2.5.4), so the first build with it needs this in App Store Connect ›
App Review Information › Notes. Build 6 doesn't have it.

- [ ] *Omar*: paste this into the review notes when submitting the first build with the tone:

  > Background audio (UIBackgroundModes: audio) is used only by the rest timer between
  > sets. When a rest starts, AGAIN keeps a mixable audio session so it can play the
  > rest-over tone the user picked (Settings › Workout › Rest timer › Sound) when the rest
  > ends, including with the ring/silent switch on silent. The session mixes with other
  > audio: the user's music keeps playing and is only lowered briefly while the tone plays.
  > AGAIN sets no Now Playing info and releases the session once the tone has played or the
  > rest is skipped. Users can turn it off in Settings › Workout › Rest timer › Play on
  > silent mode. To see it: start any workout, log a set, lock the phone and wait for the
  > rest to end.

## Ideas for 1.0.1: say what the name means (15 Oct, waiting on Omar's pick)

Nothing in the app or the listings explains the name yet. The idea: progress comes from doing
the same lifts **again**, and each time you **gain** a little; the red GAIN inside AGAIN shows
it. Omar to choose the places and approve the wording; then build with tests and Arabic, and
record it in `docs/plan/decisions.md`. Drafts, best first:

1. **Welcome screen**, one line under the logo: *"Lift again. Gain every time."*
2. **New personal record** message: *"Again, and heavier: +2.5 kg on Bench."*
3. **About & licences**, a short paragraph: *"Why AGAIN? Strength comes from showing up
   again, and every session is a chance to gain a little. The red GAIN is the point: it's
   inside every again."*
4. **Store and website**: open the description with it; promotional text such as *"Every rep
   again is a gain."*

Timing: promotional text can change any time without review. The description is locked while
1.0.0 is in review (next update). Items 1–3 need a new build, after 1.0.0 is approved, since
changing the build now would pull the submission out of review.

## After launch

- [ ] Disable the old hosting site (not the live `againgym.web.app`); *Omar* runs it.
- [ ] Never move a free feature behind Pro now that the app is public.
