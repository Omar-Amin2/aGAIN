# Onboarding redesign: one calm Welcome, lighter questions, a short plan

**Date:** 21 October 2026. **Owner:** Omar. **Status:** design, waiting for Omar's OK.

## Why

On first use, Omar found the onboarding hard to follow and not very welcoming:

- He didn't know what to do.
- The Welcome screen scrolls. On an iPhone 17 Pro, "Restore from a backup" sits below the fold.
- With an account, the app treated him like a new person and gave him no clear way back to his Home.
- The screens after Welcome "didn't look the best".

Successful loggers (Strong, Hevy) open on one screen that doesn't scroll. It has a clear "Get started" and an equally clear "I already have an account", and a returning user lands back in their own data.

The aim is that a new lifter understands what AGAIN is and what to tap in a few seconds, and that a returning lifter gets back to their Home without being asked anything.

## Goals

1. **Welcome is one calm screen** (direction B, chosen by Omar over a swipe carousel and a pick-your-path screen). It has, top to bottom:
   - the language link at the top end;
   - the animated wordmark (`AppWordmark`, as today);
   - one short line;
   - four strong points, each with a plate-coloured bar like today's `_Feature`, as single lines with no box around them;
   - a primary **Get started** button;
   - a secondary button of the same size, **I already have an account**;
   - a small link, "Coming from Strong or Hevy? Bring your history", which opens the existing import.
2. **It fits without scrolling** at the default text size on a 375×667 pt phone (iPhone SE size) and larger, in English and Arabic. At large text (`isLargeText`, scale above 1.3) or on smaller screens, it may scroll, but the two buttons stay reachable. They are pinned at the bottom whenever the screen is tall enough, as the plan page does today with `_pinFrom`.
3. **The question pages are lighter.**
   - A thin segmented progress bar replaces the "Step N of 4" title. The page keeps that text as the bar's semantics label.
   - The question comes first, with its answers right under it.
   - The big picture at the top of each question is removed: the barbell on Q1, and the icon circles on Q2 and Q3.
   - Hints are short. "You can change this later in Settings." goes at the bottom, instead of a Settings path in the detail line.
4. **Days (Q2) is one row of five round number buttons** (2–6). The selected one is filled plate yellow. A short note sits under the row. The Beginner note at 5–6 days (`kBeginnerRotationNote`) shows in that note's place. The orphaned "days a week" caption goes away.
5. **The plan page is short.**
   - The title is "Your plan is ready". Under it goes one line: the program name · days a week · about N min.
   - The program's days are a short list (day name and exercise count), each opening to show its exercises.
   - "Your working weight" is no longer repeated on every row. One line says the lifter picks their weights on the first set.
   - There is one primary button, **Start {first day} now**. Under it is a secondary **Go to my home**, which replaces "I'll start at the gym" and keeps its behaviour, including the one-time nutrition offer.
   - The units and the rest-alert switch stay, as one compact row each.
   - "Other plans", "Change answers" and "Restore from a backup" stay as small text links under the buttons.
   - The page fits without scrolling under the same rule as Welcome, and on any screen the two buttons stay pinned as today.
6. **An account brings you home.** From **I already have an account**:
   - The lifter signs in (the existing `AccountScreen`, sign-in mode). The restore sheet's "from a backup file" option moves to a small link on the sign-in screen, or under the button. That placement is left to the builder.
   - Once signed in, a "Welcome back" screen shows while the first download runs: a spinner, plus the routines and workouts as they arrive (the existing `syncStatusLine`).
   - When the download is done and has brought routines or workouts, onboarding ends as `completeOnboardingFromAccount` does today. Every pushed page (account, sheet) is closed, and the lifter is on Home.
   - If the account is empty, the screen says so and goes on to Q1.
   - If the download fails or the phone is offline, it says so, with **Try again** and **Continue without it**. The second starts the questions, and the download keeps going in the background as sync does today.
   - **Bug to find and fix:** today a sign-in from Welcome can leave the lifter on Welcome, or on the account page over it, as though new.
     - Suspect one: `_sawSignedOut` in `welcome_screen.dart` is only set after Welcome has seen the account signed out. An account that is already signed in when Welcome first builds never sets it, for example after a reinstall on iOS, where the Keychain can keep the Firebase user. Welcome then never finishes onboarding.
     - Suspect two: `AccountScreen` stays pushed over the tabs.
     - Write a failing test for the reinstall case first.

### Erase all data (Omar, 21 Oct, revised the same day)

Today's erase is a loop: it clears the phone, and if the lifter is still signed in the backup downloads straight back ("To keep it empty, sign out first"). Wiping the backup too lives elsewhere, under Delete account. Signed in, the erase dialog now offers two choices:

1. **Erase this phone:** deletes everything on the phone, as today, **and signs out**, so nothing downloads back. The account and its backup stay, and signing in again later restores them. The app lands on a fresh Welcome.
2. **Erase everything, backup too:** opens the existing Delete account flow (the `deleteUserData` function), which deletes the account's backup as well.

Signed out, the dialog is as today, with no second choice.

Because an erase always signs out, nothing has to remember that it was on purpose. The rule is: an account that is signed in when Welcome opens is a reinstall, and goes through Welcome back to Home. Signed out means a fresh Welcome.

Tests:
- Erase while signed in signs out and lands on Welcome, with nothing downloading.
- The second choice opens Delete account.
- A reinstall that is already signed in goes to Home.

### The account path in detail (from the builder check; Claude's calls)

- **Data means the account's data.** "The download brought routines or workouts" counts what came down from the account. It compares counts from before sign-in with after, or uses a signal from sync. Data the phone already had doesn't count. A lifter who imported from Strong, then signs in to an empty account, still goes to Q1.
- **Before anything can download,** Welcome back asks for what the account needs:
  - **Consent:** the existing consent step.
  - **Another phone backs up this account** (`SyncOutcome.otherPhoneBacksUp`, which once Pro is on sale includes every reinstall): one plain choice, "Restore to this phone". It moves the backup here as "Back up this phone" does. Nothing on this screen names Live sync or Pro, which keeps the no-Pro-in-onboarding rule.
  - **This phone's data belongs to another account** (`BackupStatus.needsChoice`): the existing choice.
  - Each of these ends in one of the three outcomes above.
- **After "Continue without it",** the lifter goes on to the questions and nothing pulls them away mid-question. If the account's data arrives while they are still in onboarding, a bar at the top says "Your workouts are back" with **Go to my home**, which ends onboarding as an account sign-in does. No starter program is installed in that case. If they have already finished onboarding, the account's data merges as sync does today.

### The plan page in detail (from the builder check; Claude's calls)

- **Dropped from the page:**
  - The program blurb is shortened to the one-line summary.
  - "How it progresses" moves into each day's detail. A small "How it progresses" link opens it in a sheet.
  - "Free, always" goes away, since Welcome already says it.
  - The how-to pictures download line becomes a single small line under the buttons, shown only while downloading.
- **The weight line:** "You'll pick your weights on the first set." For plans that ask training maxes first (`askTrainingMaxes`), it says "It asks your best lifts before the first workout."
- **The own-routines page** (after an import) gets the same look: one primary **Start {next} now** and **Go to my home**.
- **The Advanced page** gets the new look, but its four choices stay. It and the own-routines page are left out of the no-scroll test, though their primary buttons stay pinned.

## Non-goals

- No new questions, no change to which program the answers pick (`starter_programs.dart`), and no change to the Advanced path's choices (an empty workout, their own routine, or a program) beyond the new look.
- No price, Pro pitch or paywall anywhere in onboarding. This rule stands (roadmap §5.3 item 6). The Pro sheet after onboarding stays as it is.
- No video, carousel or screenshots of the app on Welcome. Omar chose the calm screen.
- No change to the import flow or the backup file format.

## Anti-goals (a failure even if it works)

- Welcome or a question page that scrolls on a normal phone at the default text size.
- A returning lifter with data in the account who is asked the questions, or who ends anywhere but Home.
- A button whose label doesn't say what happens. "I'll start at the gym" was one.
- Losing what today's flow guarantees:
  - Skip keeps the answers given so far (`skipOnboarding`).
  - Start installs the program in one transaction.
  - The rest-alert permission is asked only from the switch.
  - The unit defaults to the phone's.
  - A screen reader gets every answer and button.
  - Arabic is right to left (`PositionedDirectional` only; `rtl_source_test`).

## Constraints

- Flutter, Provider, the existing widgets (`GlassScaffold`, `GlassPanel`, `PrimaryButton`, `GlassButton`, `AppWordmark`) and the `AppType`, `AppSpacing`, `PlateColors` and palette tokens. There are no new packages.
- Every string goes through `tr()`, with Arabic in `lib/l10n/ar_catalog.dart` / `tool/l10n/ar/extra.json`. The catalog test must pass.
- Never run `dart format` on whole files. Match the files' comment density and style, including doc comments that say why.
- Reduce Motion: the wordmark animation is already skipped. Nothing new moves.
- Tests:
  - Update `test/screens/onboarding_flow_test.dart` and any Welcome tests.
  - Add a no-scroll test that pumps Welcome, Q1–Q3 and the plan at 375×667, English and Arabic, at text scale 1.0, and asserts no `Scrollable` has extent to scroll.
  - Add tests for the account path: data comes down and Home shows; empty account goes to Q1; offline offers both choices; already signed in at first build goes to Home.
  - `flutter analyze` must be clean and `flutter test` must pass.
- Record the change in `docs/plan/decisions.md`, plus a device check in `docs/plan/manual-steps.md`: "Fresh install: Welcome fits. Reinstall with an account: Welcome back, then Home."

## Decided by Omar

- Direction B, one calm screen.
- Both ways in are visible on Welcome.
- The question screens and the plan page get the lighter look shown in the 21 Oct mockup: progress bar, no big picture, days in one row, short plan with one main button.
- Signing in with an account goes to Home.
- Erase all data signs out (no loop), with a second choice that also deletes the backup through Delete account; signed in at Welcome means a reinstall and goes Home.

## Left to the builder (Claude's calls, flagged for Omar's review)

- The words:
  - Welcome's line, "Lift. Log it. Come back stronger.";
  - the four strong points: one-tap sets with last time's numbers, the lock-screen rest timer, every lift getting stronger, free with no ads and offline;
  - "Your plan is ready" and "Go to my home".
- The exact spacing and sizes, within the tokens.
- Where "from a backup file" lives once Restore isn't on Welcome.
- Whether the plan's day list opens in place or in a sheet.
