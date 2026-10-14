# Publishing aGAIN 1.0.0: what's left (15 Oct)

The one list for getting the app public on both stores. Tick items here as they're done;
the long development checklists stay in `docs/plan/manual-steps.md`, the listing text in
`docs/plan/store-listing.md`.

**Who:** *Claude* = done from here. *Omar* = Omar does it (attestations, terms, anything that
signs or submits, archives and production steps the permission check refuses).

## Already done

- [x] App Store: name, subtitle, description, keywords, promotional text, category, age
      rating 4+, copyright, price free, all countries, privacy and support URLs.
- [x] App Store review contact and notes (no login needed; where backup, Health and account
      deletion are; nothing to buy). Settings paths fixed to Account & backup › Back up & sync.
- [x] App Store version renamed 1.0 → **1.0.0** to match the builds.
- [x] In the app: Sign in with Apple (required since Google sign-in is offered), account
      deletion, Health usage text, `ITSAppUsesNonExemptEncryption = false`.
- [x] TestFlight: build 4 in the Public testers group, public link
      https://testflight.apple.com/join/8M6Qvyw4.
- [x] Play: app, App content, Data safety, declarations, store listing text, new icon;
      build 4 on internal testing; Play App Signing SHA-1 on Firebase.
- [x] Default look black, matching the icon; launch screens black.

## Build 6 (the one to submit)

Build 6 carries the nutrition targets, Up next Change, the faster lock-screen card, the
4-month free charts and Pro looks, and the black look. Builds 4 and 5 don't.

- [ ] *Omar*: archive and export 1.0.0 (6) (Claude has run `flutter build ios --release` in
      aGAIN-main first, as for build 5):

  ```bash
  cd ~/Developer/aGAIN-main/ios && set -a && source ~/.appstoreconnect/motomart.env && set +a && xcodebuild -workspace Runner.xcworkspace -scheme Runner -configuration Release -destination 'generic/platform=iOS' -archivePath /tmp/aGAIN-6.xcarchive archive -allowProvisioningUpdates -authenticationKeyPath ~/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8 -authenticationKeyID $ASC_KEY_ID -authenticationKeyIssuerID $ASC_ISSUER_ID
  ```

  ```bash
  cd ~/Developer/aGAIN-main/ios && set -a && source ~/.appstoreconnect/motomart.env && set +a && xcodebuild -exportArchive -archivePath /tmp/aGAIN-6.xcarchive -exportOptionsPlist ExportOptions.plist -exportPath /tmp/aGAIN-export-6 -allowProvisioningUpdates -authenticationKeyPath ~/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8 -authenticationKeyID $ASC_KEY_ID -authenticationKeyIssuerID $ASC_ISSUER_ID
  ```

- [ ] *Claude*: once processed, add build 6 to Public testers with `docs/release/testflight-6.txt`
      and submit it for beta review (prepare `tool/store/testflight-go.mjs` with build 6's id;
      *Omar* runs it).
- [ ] *Omar*: Play AAB, `cd ~/Developer/aGAIN-main && flutter build appbundle --release`,
      then drag `build/app/outputs/bundle/release/app-release.aab` into the internal-testing
      release in Play Console. *Claude* fills the release notes; *Omar* clicks Save and publish.

## App Store, before Submit

- [ ] *Claude*: **screenshots** on the black look, calm and dark, phone close to the words:
  - iPhone 6.9" (1320 × 2868 or 1290 × 2796), 3 to 10. Required.
  - iPad 13" (2064 × 2752), 3 to 10. Required, because the app runs on iPad.
- [ ] *Claude*: attach build 6 to version 1.0.0.
- [ ] *Omar*: **App Privacy** (App Store Connect › App Privacy; only the website takes it).
      Matches Play's Data safety and the privacy policy:
  - Data is collected: yes. Used for tracking: **no** for every item.
  - Name, Email Address, User ID: linked to the user, App Functionality (optional account).
  - Fitness (workouts) and Health (body measurements, only with "Include body
    measurements"): linked to the user, App Functionality (optional backup).
  - Crash Data and Device ID: not linked to the user, Analytics (Crashlytics).
- [ ] *Omar*: **Content rights** (App Information): "contains third-party content and I have
      the rights to use it". The exercise library is from a public-domain dataset.
- [ ] *Omar*: Add for Review, then Submit (version 1.0.0, build 6, release manually or
      automatically after approval).

## Google Play, before production

- [ ] *Omar* approves, *Claude* uploads: **feature graphic** 1024 × 500
      (`docs/release/feature_graphic_draft.png`).
- [ ] *Claude*: **phone screenshots**, 2 to 8 at 9:16 (the same set as the iPhone ones, reframed).
- [ ] *Claude*: reword the **short description**: Play flags "No ads" as promotional. Keep
      `docs/plan/store-listing.md` in step.
- [ ] *Claude*: finish Play's last setup task ("Set up your store listing") once the above are in.
- [ ] *Omar*: **closed test**: a closed-testing release with build 6, **12 testers opted in
      for 14 days** (a personal developer account's rule), then apply for production and
      answer Play's questions about the test.
- [ ] *Omar*: content rating questionnaire, if Play still lists it (accepts IARC's terms).

## Not needed for 1.0.0

- RevenueCat, products and purchase QA: nothing is for sale. Pro features are labelled
  "free for now" until sales open (`docs/plan/manual-steps.md`, Billing and Pro).
- Arabic for the other 781 library exercises (core 95 done): later, per Omar.

## After launch

- [ ] Disable the old hosting site (not the live `againgym.web.app`); *Omar* runs it.
- [ ] Never move a free feature behind Pro now that the app is public.
