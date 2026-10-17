# Publishing aGAIN 1.0.0: what's left (updated 17 Oct)

**Status:** 1.0.0 (build 6) **submitted to App Review on 15 Oct**, waiting for review.
It releases automatically once approved. Google Play still needs its closed test.

The one list for getting the app public on both stores. Tick items here as they're done;
the long development checklists stay in `docs/plan/manual-steps.md`, the listing text in
`docs/plan/store-listing.md`.

**Who:** *Claude* = done from here. *Omar* = Omar does it (attestations, terms, anything that
signs or submits, archives and production steps the permission check refuses).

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
  cd ~/Developer/aGAIN-main/ios && set -a && source ~/.appstoreconnect/motomart.env && set +a && xcodebuild -workspace Runner.xcworkspace -scheme Runner -configuration Release -destination 'generic/platform=iOS' -archivePath /tmp/aGAIN-6.xcarchive archive -allowProvisioningUpdates -authenticationKeyPath ~/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8 -authenticationKeyID $ASC_KEY_ID -authenticationKeyIssuerID $ASC_ISSUER_ID
  ```

  ```bash
  cd ~/Developer/aGAIN-main/ios && set -a && source ~/.appstoreconnect/motomart.env && set +a && xcodebuild -exportArchive -archivePath /tmp/aGAIN-6.xcarchive -exportOptionsPlist ExportOptions.plist -exportPath /tmp/aGAIN-export-6 -allowProvisioningUpdates -authenticationKeyPath ~/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8 -authenticationKeyID $ASC_KEY_ID -authenticationKeyIssuerID $ASC_ISSUER_ID
  ```

- [x] Build 6 in Public testers with its What to Test (15 Oct). Build 4 passed beta review on
      15 Oct (external testers can install it); build 6 sent for beta review the same day.
      Testers get build 6 automatically once it passes.
- [ ] *Omar*: Play AAB, `cd ~/Developer/aGAIN-main && flutter build appbundle --release`,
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
      in a new build or reply there.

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
- [x] *Claude* (18 Oct): testers on the closed track: email lists **R6 Group** (16) and
      **aGAIN internal** (1); feedback to againapp.support@gmail.com. Join link:
      https://play.google.com/apps/testing/com.againgym.app
- [x] *Claude*, at Omar's word (18 Oct): Play's quick checks said the privacy, account-deletion
      and data-deletion pages (againgym.web.app) returned "page not found". They don't: the live
      Hosting release has all three and they load from outside. All three marked fixed. (They
      don't load from Omar's network in Egypt, a connection reset on `*.web.app`; if Egyptian
      users can't open them either, move the pages to a custom domain.)
- [ ] *Omar*: **Submit 15 changes for review** in Publishing overview (the closed release and
      the 17 Oct listing changes), once the quick checks finish.
- [ ] *Omar*: **closed test**: once Play approves it, get **12 testers opted in for 14 days**
      (a personal developer account's rule) through the join link, then apply for production and
      answer Play's questions about the test.
- [ ] *Omar*: content rating questionnaire, if Play still lists it (accepts IARC's terms).

## Not needed for 1.0.0

- RevenueCat, products and purchase QA: nothing is for sale. Pro features are labelled
  "free for now" until sales open. The setup for 1.0.1 is below.
- Arabic for the other 781 library exercises (core 95 done): later, per Omar.

## Billing for 1.0.1 (products saved 17 Oct, nothing on sale)

Play and App Store products, prices and the RevenueCat project are set up and inactive; details
and IDs are in `docs/plan/manual-steps.md` (Billing and Pro). Build 6 is untouched: no new
binary, no RevenueCat key. What is left, and who does it:

- [ ] *Omar*: add Play license testers. Service account, real-time notifications (test
  received 17 Oct) and the 15% tier are done.
- [ ] *Omar*: App Store sandbox testers. The newer Paid Apps agreement is accepted, the
  Small Business Program covers the account (from Masareefy, resubmitted 17 Oct) and the
  grace period is on (3 days), all 17 Oct.
- [x] *Omar* (17 Oct): the "Free for now, then Pro" gates (decisions.md, 13 Oct) go live in
  1.0.1 as planned: advanced programs, extra measurements and new progress photos become Pro
  once sales open. What a lifter already has stays (a started program keeps running, logged
  measurements and taken photos stay visible).
- [ ] *Claude* (code): progress-photo backup and one-phone sync for free lifters (decisions.md,
  13 Oct). Both must exist before the Pro screen promises them, or the lines come off it.
- [ ] *Claude* (code): In-App Purchase capability on the Runner target; a review screenshot of
  the Pro screen for each App Store product; Arabic store names if wanted.
- [ ] *Claude* drafts, *Omar* submits: Play Data safety and App Store privacy label gain
  "purchase history" (RevenueCat). The privacy policy already lists RevenueCat.
- [ ] *Claude* runs, *Omar* signs in as tester: billing QA from manual-steps (every plan,
  restore, grace period, prepaid, pending, refund, offline), on a build with the public SDK
  keys from RevenueCat › API keys passed as `--dart-define` (never committed).
- [ ] *Omar*: Add for Review the subscription group, both subscriptions and `pro_lifetime`
  **with** version 1.0.1 (Apple requires the first ones to ride on a new version); activate
  the Play base plans and `pro_lifetime`. Then build with `FOUNDERS_OPENS=<that day>`.

## App Review note for 1.0.1: background audio (18 Oct)

The rest tone that plays on silent mode (Settings › Workout › Rest timer › Play on silent mode)
adds `UIBackgroundModes: audio`. Apple rejects apps that use background audio for anything but
audible content (guideline 2.5.4), so the first build with it needs this in App Store Connect ›
App Review Information › Notes. Build 6 doesn't have it.

- [ ] *Omar*: paste this into the review notes when submitting the first build with the tone:

  > Background audio (UIBackgroundModes: audio) is used only by the rest timer between
  > sets. When a rest starts, aGAIN keeps a mixable audio session so it can play the
  > rest-over tone the user picked (Settings › Workout › Rest timer › Sound) when the rest
  > ends, including with the ring/silent switch on silent. The session mixes with other
  > audio: the user's music keeps playing and is only lowered briefly while the tone plays.
  > aGAIN sets no Now Playing info and releases the session once the tone has played or the
  > rest is skipped. Users can turn it off in Settings › Workout › Rest timer › Play on
  > silent mode. To see it: start any workout, log a set, lock the phone and wait for the
  > rest to end.

## Ideas for 1.0.1: say what the name means (15 Oct, waiting on Omar's pick)

Nothing in the app or the listings explains the name yet. The idea: progress comes from doing
the same lifts **again**, and each time you **gain** a little; the red GAIN inside aGAIN shows
it. Omar to choose the places and approve the wording; then build with tests and Arabic, and
record it in `docs/plan/decisions.md`. Drafts, best first:

1. **Welcome screen**, one line under the logo: *"Lift again. Gain every time."*
2. **New personal record** message: *"Again, and heavier: +2.5 kg on Bench."*
3. **About & licences**, a short paragraph: *"Why aGAIN? Strength comes from showing up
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
