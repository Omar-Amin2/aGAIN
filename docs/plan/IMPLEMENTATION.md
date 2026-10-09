# Implementation rules (read before every phase)

The roadmap in `docs/plan/roadmap.md` is the source of truth, with the overrides below.
Design details live in `docs/plan/design/*.md`, research in `docs/plan/research/` and
`docs/plan/research.md`. Hevy's UX patterns are in `docs/plan/hevy-reference.md`.

## Overrides from the owner (they win over the roadmap)

1. **Lecture concepts: best fit, not all.** Use a lecture concept only where it genuinely
   improves the app. Skip anything that would look bolted on. Record each skip, with a
   one-line reason, in `docs/plan/decisions.md`.
2. **Hevy is the primary UX reference** for interaction patterns (`hevy-reference.md`).
   Strong is still the competitor to beat. Keep our own visual identity (glass and plate
   colours) and our signature features (left/right logging, free charts, plate math).
3. **Pricing:** lifetime is **EGP 2,499.99** in Egypt (Tier C) and **$49.99** in the US.
   The other prices are as in roadmap §5.2. Prices live in one config file.
4. **Flutter was upgraded** to the latest stable. Use package versions that resolve on it
   and ignore the roadmap's Dart 3.8 / Flutter 3.32 pins (e.g. share_plus 12.0.2).
5. **Firebase is real.** Project `workout-tracker-csen1114` (account omaricoo2004@gmail.com).
   - Android app `com.csen1114.workout_tracker`: `1:564199385688:android:8f873870b6c14ad58af82d`
   - iOS app `com.csen1114.workoutTracker`: `1:564199385688:ios:8bc17a53a811ffe68af82d`
   - Email/Password and Google sign-in are enabled. Firestore is Native mode in `eur3`.
   - Never deploy anything destructive and never delete data. Security rules must deny by
     default and allow only `request.auth.uid == userId` under `users/{userId}/...`.
6. **App name and ids stay as they are** for now. Keep the display name in one place so a
   rename is a single-line change.
7. **Every phase P0–P9 is in scope**, including the post-course ones. Anything that needs
   an account we don't have (Apple Developer, Play Console, RevenueCat, store products,
   legal review, closed testers) is built behind an interface with a fake/test
   implementation. List the remaining manual step in `docs/plan/manual-steps.md`.

8. **Free at launch (owner decision, 9 Oct 2026).** The app launches fully free with no caps
   on lifters; billing code stays dormant behind its interface (no paywall, no ProGate placed).
   Focus is a usable product first. The Pro extras (periodized blocks, Insights+, gym
   profiles, extra themes), an AI part, and a new final **P10 Coach** phase (coaches pay,
   clients use the free app) are built LAST, after P5b, P7, P8 and the P9 sync work. Never
   put an existing free feature behind Pro.

## Working rules

- Repo: `/Users/omaric/Developer/workout_tracker` (git, branch `main`). **Do not commit,
  push, tag or rewrite history**; the orchestrator commits after verification.
- Before handing back: `flutter analyze` reports no issues and `flutter test` passes.
  Report the exact counts.
- The app must keep working fully offline. Network features degrade gracefully.
- Match the surrounding code: naming, comment density, file layout, Provider +
  ChangeNotifier stores, repositories over raw SQL in widgets.
- Every new behaviour gets tests: unit tests for pure logic, DB tests with
  `sqflite_common_ffi` in memory, and widget tests for key flows.
- Migrations follow roadmap rules: one migration per phase that owns one, parity test
  against a fresh install, and no data loss from any earlier version.
- Accessibility: tap targets ≥ 48 dp, contrast ≥ 4.5:1 for text, semantics labels on
  icon-only controls, and layouts that survive text scale 1.3.
- Keep `DemoSeeder` and `test/layout_test.dart` working.
- Don't add dependencies casually; each new package needs a reason in `decisions.md`.
- Record notable judgement calls in `docs/plan/decisions.md` (append, newest last).
