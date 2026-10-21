# Onboarding Redesign Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** One calm Welcome screen, lighter question pages, a short plan page, and an account path that ends on Home (and an erase that signs out instead of downloading everything back).

**Architecture:** The four onboarding screens keep their routes and state (`AppGate`, `startOnboarding`, `skipOnboarding`, `PlanPreviewPage`'s install logic); only their layout changes. One new screen, `WelcomeBackScreen`, owns everything between "I already have an account" (or an already signed-in reinstall) and Home, backed by a small `AccountReturn` ChangeNotifier that remembers what the phone had before the sign-in. Erase all data signs out when signed in, and offers Delete account for the backup too.

**Tech Stack:** Flutter, Provider, flutter_test with `test/support/harness.dart`.

**Spec:** `docs/superpowers/specs/2026-10-21-onboarding-redesign-design.md`

## Global Constraints

- Every user-visible string goes through `tr()`; add Arabic to `lib/l10n/ar_catalog.dart` / `tool/l10n/ar/extra.json` in the same task; the catalog test must pass.
- Never run `dart format` on whole files; match the file's comment density and doc-comment style (comments say why).
- `PositionedDirectional` only, never `Positioned` with left/right (`rtl_source_test`).
- No price, Pro or Live sync wording anywhere in onboarding or Welcome back.
- Reduce Motion: nothing new animates.
- No new packages.
- "Fits without scrolling" = at 375×667 logical px, text scale 1.0, English and Arabic, no `Scrollable` in the page has `maxScrollExtent > 0`.
- Keep: Skip keeps answers; Start installs in one transaction; the rest-alert permission is asked only from the switch; the unit defaults to the phone's.
- Run `flutter analyze` and the task's tests after each task; the whole suite (`flutter test`) at the end.

## Review Focus

1. Large text (scale 2.0) on a 320×568 phone: Welcome and the questions scroll, and Get started / I already have an account stay reachable (pinned when height ≥ the plan page's `_pinFrom`, otherwise at the end of the scroll). Test in Task 1.
2. Signing in while offline: Welcome back shows Try again / Continue without it instead of spinning forever. Test in Task 4.
3. Back from the sign-in page without signing in: the lifter is on Welcome, nothing changed. Test in Task 4.
4. A Strong import on Welcome, then sign-in to an empty account: goes to Q1, not Home (account data counted, not local). Test in Task 4.
5. App killed on Welcome back and reopened, still signed in, no erase flag: Welcome back shows again and ends on Home once the download lands. Test in Task 4.

---

### Task 1: One calm Welcome

**Files:**
- Modify: `lib/screens/welcome_screen.dart` (the `build` layout; `_Feature` becomes a one-line row)
- Modify: `lib/l10n/ar_catalog.dart`, `tool/l10n/ar/extra.json`
- Test: `test/screens/welcome_screen_test.dart` (new), and fix finders in `test/screens/onboarding_flow_test.dart`, `test/widget_test.dart` that look for "Start training" / "Restore from a backup"

**Interfaces:**
- Consumes: `startOnboarding(BuildContext)` (onboarding_frame.dart), `openWorkoutImport(BuildContext)`.
- Produces: `const kHaveAccountLabel = 'I already have an account';` and `const kGetStartedLabel = 'Get started';` exported from `welcome_screen.dart`; the account button calls `openAccountReturn(context)` from Task 4 — until Task 4 lands, call `AccountScreen.push(context, signIn: true)`.

- [ ] **Step 1: Write the failing tests** in `welcome_screen_test.dart`:
  - `welcome fits without scrolling` — for `en` and `ar`, `tester.view.physicalSize = Size(375, 667)` × dpr 1, pump the app at Welcome; expect `find.text(tr('Get started'))`, `find.text(tr('I already have an account'))` and the four point lines on screen (`tester.getRect(...).bottom <= 667`), and every `ScrollableState` in the tree has `position.maxScrollExtent == 0`.
  - `welcome at large text keeps both buttons reachable` — 320×568, `textScaler: TextScaler.linear(2.0)`; `scrollUntilVisible` reaches both buttons and tapping each works.
  - `get started opens question 1`, `bring your history opens the import`.
  - Copy: the line `'Lift. Log it. Come back stronger.'`; the points `'Every set in one tap, last time\'s numbers ready'`, `'A rest timer on your lock screen'`, `'See every lift get stronger'`, `'Free, no ads, works offline'`; the link `'Coming from Strong or Hevy? Bring your history'`.
- [ ] **Step 2: Run** `flutter test test/screens/welcome_screen_test.dart` — expect FAIL (old copy, scrolls).
- [ ] **Step 3: Implement.** Drop `BarbellHero` and the `GlassPanel` box. Column: language link (top end) · `Spacer` · `AppWordmark(size: 64, animate: true)` in `FittedBox` · line · four point rows (6×24 plate bar, 12 gap, text) · `Spacer` · `PrimaryButton(Get started)` · 8 · `GlassButton(I already have an account, expand: true)` · small `TextButton` link. Use `LayoutBuilder`: when it fits, a non-scrolling `Column`; otherwise `SingleChildScrollView` with the two buttons pinned via `GlassScaffold.bottom` if height ≥ 600, else inline at the end. Keep the import status line (`imported > 0`) and the signed-in `syncStatusLine` line above the buttons. Remove the Restore button from Welcome (it moves to Task 4's sign-in path).
- [ ] **Step 4: Run** the new test and `flutter test test/screens/onboarding_flow_test.dart test/widget_test.dart` — PASS after updating finders.
- [ ] **Step 5: Commit** — `Welcome is one calm screen with both ways in (owner, 21 Oct)`.

### Task 2: Lighter question pages

**Files:**
- Modify: `lib/screens/onboarding/onboarding_frame.dart` (`OnboardingFrame.build`: the app bar)
- Modify: `lib/screens/onboarding/onboarding_question_page.dart` (remove `_Hero`; the chips become a day row)
- Modify: `lib/data/onboarding_questions.dart` (shorter `'detail'` strings), Arabic catalog
- Test: `test/screens/onboarding_flow_test.dart`, `test/screens/welcome_screen_test.dart` (add the no-scroll cases)

**Interfaces:**
- Produces: `class OnboardingProgress extends StatelessWidget { const OnboardingProgress({required int step}); }` in `onboarding_frame.dart` — `kOnboardingSteps` segments (4 px tall, 4 px gaps, `PlateColors.yellow` done/current, `p.controlBorder` ahead), wrapped in `Semantics(label: tr('Step {0} of {1}', …))`.

- [ ] **Step 1: Write the failing tests:**
  - `questions fit without scrolling` — Q1, Q2, Q3 at 375×667, `en` and `ar`, same assertion as Task 1.
  - `the step is read out but not shown as a title` — `find.bySemanticsLabel('Step 1 of 4')` finds one, `find.text('Step 1 of 4')` finds none.
  - `no picture above the question` — `find.byType(BarbellHero)` none on Q1; no `Icons.event_repeat_rounded` / `Icons.place_outlined`.
  - `days are one row` — the five day buttons share one `dy` (`tester.getCenter`), each ≥ 48×48; selecting 3 marks it selected in semantics; Beginner + 5 shows `kBeginnerRotationNote`.
  - Hint: `'You can change this later in Settings.'` on Q1, at the bottom.
- [ ] **Step 2: Run** — FAIL.
- [ ] **Step 3: Implement.** App bar: back · `Expanded(OnboardingProgress)` · Skip; no title text. Q1 `'detail'`: `'So the app shows you the right amount.'`; Q2: `'This becomes your weekly goal.'`; Q3 unchanged. Day row: `Row` of five 48 dp circles (`spaceBetween`), selected filled `PlateColors.yellow` with `PlateColors.rubber` text, each in `Semantics(button, selected, label: tr('{0} days a week', [n]))`; a note card under it (`'3 days is a great start. Your plan rotates its workouts across them.'`, or `kBeginnerRotationNote` when it applies). Keep the existing tap-to-advance and Continue behaviour.
- [ ] **Step 4: Run** the onboarding tests — PASS.
- [ ] **Step 5: Commit** — `Onboarding questions: a progress bar, no picture, days in one row`.

### Task 3: A short plan page

**Files:**
- Modify: `lib/screens/onboarding/plan_preview_page.dart` (`build`, `_ProgramCard`, `_programPair`, `_routinePair`, `_RoutinesPanel`)
- Arabic catalog
- Test: `test/screens/onboarding_flow_test.dart`, `test/screens/welcome_screen_test.dart`

**Interfaces:**
- Produces: `const kGoHomeLabel = 'Go to my home';` (replaces `'I\'ll start at the gym'`, same handler `_startAtGym`).

- [ ] **Step 1: Write the failing tests:**
  - `plan fits without scrolling` — Beginner/3 days/gym and Intermediate/4 days/gym at 375×667, `en` and `ar`.
  - `plan shows a short summary` — title `'Your plan is ready'`; one line `'{name} · {n} days a week · about {m} min'`; a row per day with `plural(count, 'exercise')`; `find.textContaining('Your working weight')` none.
  - `a day opens its exercises` — tap the Push row; the exercise names show (in place, `ExpansionTile`-style, or a sheet — builder's choice).
  - `one main button` — exactly one `PrimaryButton` (`'Start {0} now'`), and a `GlassButton` `'Go to my home'` that ends on Home (the nutrition offer still shows once, as the old gym button did).
  - Weight line: `'You\'ll pick your weights on the first set.'`; a training-max program shows `'It asks your best lifts before the first workout.'`.
  - Units and the rest-alert switch still present and working (existing tests keep passing).
  - Own-routines and Advanced pages: same button pair / new look; they are NOT in the no-scroll test.
- [ ] **Step 2: Run** — FAIL.
- [ ] **Step 3: Implement.** Drop the blurb (keep one summary line), "Free, always", and the per-row weight. "How it progresses" becomes a small link opening a glass sheet with today's text. Units and the alert switch become one compact row each. The downloading line shows only while downloading, under the buttons. Links under the buttons: Other plans · Change answers · Restore from a backup.
- [ ] **Step 4: Run** — PASS.
- [ ] **Step 5: Commit** — `Plan page: a short summary, one main button, Go to my home`.

### Task 4: Welcome back, and an erase that signs out

**Files:**
- Create: `lib/state/account_return.dart`
- Create: `lib/screens/onboarding/welcome_back_screen.dart`
- Modify: `lib/screens/data_settings.dart` (`_EraseConfirmDialog` / `eraseAllData`: the two choices; erase signs out), `lib/screens/welcome_screen.dart` (replace `_sawSignedOut` / `_finishFromAccount` with Welcome back), `lib/main.dart` (provide `AccountReturn`), `lib/screens/account_screen.dart` (a small "Restore from a backup file instead" link in sign-in mode, calling `openBackupScreen(context, restoreFirst: true)`)
- Arabic catalog
- Test: `test/screens/welcome_back_test.dart` (new)

**Interfaces:**
- `_EraseChoice` gains `deleteAccount`. Signed in (`accountUid != null`), the dialog shows `'Erase this phone'` (the typed-confirm button, replacing `'Erase everything'`) with the text `'You\'ll be signed out, so nothing downloads back. Your account keeps its backup; sign in again to restore it.'` (replacing the two "isn't touched" / "downloads again" lines), and a text button `'Erase my account\'s backup too'` → pops `deleteAccount` → `AccountScreen.push(context)` opened on its existing Delete account flow. `eraseAllData` signs out (`AccountController.signOut()`) before `eraser.eraseAll()` when signed in, so sync never downloads mid-erase. Signed out: the dialog as today.
- `class AccountReturn extends ChangeNotifier` — `void begin({required int routines, required int workouts})` (the phone's counts before sign-in), `bool accountBrought({required int routines, required int workouts})` (true when either count grew), `bool continuedWithout`, `void continueWithout()`, `void clear()`.
- `Future<void> openAccountReturn(BuildContext context)` in `welcome_back_screen.dart`: calls `AccountReturn.begin` with today's non-deleted routine and session counts, pushes `AccountScreen(signIn: true)`; on return signed in, replaces it with `WelcomeBackScreen`; on return not signed in, does nothing.
- `class WelcomeBackScreen extends StatelessWidget` — derives its state from `SyncController` / `AccountController`:
  - consent missing → the existing consent step (as `AccountScreen` shows it);
  - `BackupStatus.needsChoice` → the existing merge-or-erase choice;
  - `BackupStatus.otherPhone` → one button `'Restore to this phone'` → `sync.backUpThisPhone()`;
  - downloading (`firstSyncPending` or `isSyncing`) → spinner, `'Welcome back'`, `syncStatusLine(sync)`;
  - `BackupStatus.waiting` or `!sync.online` → `'Couldn\'t reach your account.'` with `'Try again'` (`sync.syncNow()`) and `'Continue without it'` (`AccountReturn.continueWithout()`, then `startOnboarding`);
  - done and `accountBrought` → `training.completeOnboardingFromAccount()`, unit default as `_finishFromAccount` did, `Navigator.popUntil(isFirst)` → Home;
  - done and nothing brought → `'Your account is empty, so let\'s set you up.'` and push Q1.
- Welcome's auto path: in `WelcomeScreen`, if the account is signed in at first build, show `WelcomeBackScreen` (push once, post-frame).
- Onboarding banner: `OnboardingFrame` shows, when `accountReturn.continuedWithout && accountBrought(...)`, a bar `'Your workouts are back'` with `'Go to my home'` (same finish as done-and-brought, no program installed).

- [ ] **Step 1: Write the failing tests** (fake `SyncController`/`AccountController` as the existing sync widget tests do):
  - `reinstall already signed in goes to Home` — signed in at launch, no flag, download brings 2 routines → MainShell, no question page ever pushed.
  - `erase while signed in signs out` — confirm Erase this phone → signed out, `WelcomeScreen`, no sync runs, no Welcome back pushed; `erase my account's backup too opens delete account`; signed out, the dialog has no second choice (in `test/screens/data_settings_test.dart` or wherever the erase dialog is tested).
  - `empty account goes to question 1`; `a Strong import then an empty account goes to question 1` (Review Focus 4).
  - `offline offers try again and continue without it`; continue → Q1; data arriving later shows `'Your workouts are back'`, its button → Home with no program installed.
  - `other phone backs up offers restore to this phone` (calls `backUpThisPhone`); `needs choice shows the merge choice`.
  - `back from sign-in without signing in leaves Welcome as it was` (Review Focus 3).
  - `killed on Welcome back, reopened signed in` → Welcome back again, then Home (Review Focus 5).
  - No text containing `Pro`, `Live sync` or a price on Welcome back.
- [ ] **Step 2: Run** `flutter test test/screens/welcome_back_test.dart` — FAIL.
- [ ] **Step 3: Implement** the interfaces above; delete `_sawSignedOut`, `_finishFromAccount` and the post-frame finish from `welcome_screen.dart`; keep the import line.
- [ ] **Step 4: Run** the new tests plus `onboarding_flow_test.dart`, the data settings tests and the sync widget tests — PASS.
- [ ] **Step 5: Commit** — `Welcome back: an account brings you home; erasing the phone signs out (owner, 21 Oct)`.

### Task 5: Records and the full check

**Files:**
- Modify: `docs/plan/decisions.md` (an entry "Onboarding redesign (owner, 21 Oct)": direction B, the question/plan changes, Welcome back, the erase that signs out, Claude's calls on wording)
- Modify: `docs/plan/manual-steps.md` (device check: "Fresh install: Welcome fits, no scroll, English and Arabic. Reinstall with an account: Welcome back, then Home. Erase all data while signed in: signed out, fresh Welcome, nothing downloads back.")

- [ ] **Step 1:** Write both entries.
- [ ] **Step 2: Run** `flutter analyze` (clean) and `flutter test` (all pass).
- [ ] **Step 3:** Build for the simulator, fresh install, screenshot Welcome, Q1–Q3 and the plan in English and Arabic; check by eye against the 21 Oct mockup.
- [ ] **Step 4: Commit** — `Onboarding redesign: decisions and the device check`.
