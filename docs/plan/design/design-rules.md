# AGAIN design rules

These rules came out of the Home and workout redesign (branch `workout-ui`,
December 2026). Use them for every new screen and every change to an old
one, so the app looks and behaves like one product.

Where they come from:
- Apple's Human Interface Guidelines for workouts: nothing unrelated to the
  workout while it runs; the big controls together in one place
  ([HIG: Workouts](https://developer.apple.com/design/human-interface-guidelines/workouts)).
- Apple's design principles: simplicity is not minimalism; show the common
  path first and keep everything else one level deeper.
- The trackers lifters praise most. Strong takes you through the plan one
  exercise at a time and logs a set in about three taps. StrengthLog and
  Boostcamp explain gym terms the first time you meet them, not up front.

## 1. One primary action per screen

Each screen has exactly one solid red button (`PrimaryButton`): the thing
most people came to do.

| Screen | The one solid button |
|---|---|
| Home | Start workout (opens the Start sheet) |
| Workout overview | Continue: *exercise* (or Finish workout once every set is in) |
| Exercise screen | Log set *n* |

Everything else is quieter:
- **Secondary actions** are text links (`AdaptiveTextButton`), e.g. "Add
  exercise" and "Log a workout for this day".
- **Header actions** are round glass icon buttons (`GlassIconButton`) with a
  tooltip.
- **Finish** in the workout header is tonal, never solid red.

If two buttons on a screen look equally important, one of them is wrong.

## 2. Put the main action first, and in the same place

- **Home**, top to bottom:
  1. **The week as bubbles.** Today is ringed, trained days are filled,
     and future days can't be tapped.
  2. **The picked day's card.** For today, it shows Up next (with Change),
     or Done once trained. For a past day, it shows what was done, with PRs,
     or "Rest day" with "Log a workout for this day".
  3. **Start workout**, the one solid button. It opens the Start sheet (Up
     next first and highlighted, then another routine, Freeform, Repeat a
     past workout, Log a past workout, Starter plans), because there are
     many ways into a workout but only one button.
  4. **Three numbers:** the week streak, this week (against the goal, as
     "2/3"), and the weight lifted.
  5. **Muscles this week:** the body map and the top muscles by hard sets,
     plus the big muscles not trained for 7+ days. It answers "what should
     I train today?".

  Cards that come and go (nudges, coach cards, Pro, an unsaved routine) go
  *under* all of these, never above, so however many show they can't push
  them away. Big numbers, few words: there's no Recent activity list,
  because the week's bubbles show any past day and History has the rest.
- **A card that opens something shows a ›.** The day card opens its
  routine or workout; only Start starts.
- **Workout:** the main button always sits at the bottom of the screen in
  the glass bar, where the thumb is. Log, Continue and Finish workout swap
  in that same spot, so the thumb never has to look for it.

## 3. Split the workout into levels

| Level | What it shows | How you get there |
|---|---|---|
| Overview | Every exercise as one full-width row: its photo at the start fading into the background, then the name, target and progress dots (`1/3`) or ✓. No set tables. Add exercise is a full-width tonal button under the rows. | ‹ from an exercise, or Back |
| Exercise screen | One exercise: its demo large at the top, playing the movement and blurring into the set table under it, with the name, target and rest over the blur; the dock at the bottom. (A superset shows its members' cards.) | Tap a row or Continue. The workout opens here. |
| ⋯ menu | Rest, Add exercise, Workout note, Show all exercises, Workout settings, Discard | ⋯ in the header |

Rules:
- **Lead with the picture.** People recognise an exercise by its photo
  faster than by its name: the overview rows and the exercise screen open
  with it, edge to edge.
- **Mid-set, the screen shows only what that set needs.** Anything else goes
  in the ⋯ menu or the overview.
- **Never put Discard next to something used mid-set.** It goes last in the
  menu, in red.
- **Always show the way out.** Every screen answers "where am I, and how do
  I get out?": ‹ goes to the overview, ⌄ minimises the workout, and the
  system Back does the same as the visible button. On the exercise screen a
  swipe from the screen's edge goes back too, following the finger.
- **One glyph, one meaning.** ⌄ only ever minimises the workout; the dock
  folds with the grabber at the top of the bottom panel, never a chevron. Two ⋯ menus on one screen each say whose they
  are ("Workout options", "Options for Back Squat").
- **Don't show empty columns.** With no history, the set table drops
  PREVIOUS's dashes rather than showing a column of "–".
- **Mid-rest, the rest is one line** on the exercise screen: a large
  countdown with a line draining under it, and Skip beside it, centred in
  the line. No −15 / +15 there: a tap on the time opens the rest sheet.
- **The bottom panel folds with a grabber.** Drag down anywhere on the
  panel to hide the steppers and the effort row, up (or tap the handle) to
  bring them back (`DockGrabber`), so the handle needs no aim. Log and the
  rest never fold.

## 4. Explain terms where they're used

- Jargon (RPE, RIR, TM, AMRAP) always comes with an ⓘ next to it that opens
  a short guide (`showEffortGuide`).
- **Say what the pick means.** Effort is a slider (6 · 7 · 8 · 9 · 10, in
  half points): drag along it or tap a number, and it rates on release.
  The question sits above it, and once picked, what the pick means ("2
  reps left") at the line's end. The ⓘ at the slider's end opens the
  guide until a pick puts Confirm there; Confirm puts the row away for
  that set.
- **Ask questions at the right moment.** "How hard was set 1? RPE" shows
  after a set is logged, not before, and the question names the set it is
  about: the next set's Log sits right under it.
- **Don't fill screens with explanations.** One short line, with the rest
  behind ⓘ or in a first-time tip (`TipSlot`, shown once).

## 5. Text

- **Keep the context lines** (the date under the greeting, "Last done Mon",
  the exercise name under Log). People read them at a glance in the gym.
- **Cut text that only repeats** what's already on screen in a bigger way,
  e.g. a section title that says the same as the card under it.
- **One name per action, everywhere:** "Start freeform workout", "Add
  exercise", "Finish workout". Reuse the constants (`kStartFreeformLabel`,
  `SetDock.finishLabel`).
- **Every string goes through `tr()`** with its Arabic in
  `tool/l10n/ar/extra.json` and `lib/l10n/ar_catalog.dart`;
  `test/l10n/catalog_test.dart` fails on a missing one.
- **Say what a number is.** A bare sum like "20 + 2×20" reads as nothing;
  "Plates: 20 + 2×20" doesn't.

## 6. Spacing

Use only the `AppSpacing` scale (4, 8, 12, 16, 24, 32). Never type a number
that isn't on it.

| Where | Space |
|---|---|
| Screen edge to cards (`gutter`) | 16 |
| Card edge to its text (`cardInset`) | 16 |
| Between sections (`SectionLabel` top) | 24 (`xl`) |
| Section title to its content | 8 (`sm`) |
| Between cards in a group | 12 (`md`) |
| Between rows inside a card | 0, with a 1 px divider |
| Above the bottom bar's main button | 12 (`md`) |

What belongs together sits closer together. If you need a divider *and*
extra space, one of them is wrong.

## 7. Touch targets and the gym

- **Secondary actions beside the primary, not in a corner.** Undo sits
  beside Log. A sheet's corner keeps only its ✕.

- **Size:** every target is at least 48×48 dp, even if the visible shape is
  smaller (`GlassIconButton.minTarget`). List rows are at least 72 dp tall.
- **Accidents:** a tap that changes data must be undoable, or must be hard
  to hit by accident. Logging has Undo; Discard is two levels deep; removing
  an exercise or a set has Undo in a snackbar.
- **Fast changes:** − / + on the dock step one at a time, and repeat,
  faster and faster, while held; tapping the value opens the keypad for a
  big jump.
- **Every press shows at once.** On the finger landing, not on release: the
  steppers' − / + light a disc and dip; Log, Undo, Skip and Confirm
  shrink a little and spring back (`PressScale`); the slider's thumb lifts
  while dragged.

## 8. Motion

- **Springs:** use a critically damped spring for anything that moves (no
  overshoot). Add a little give (damping 0.8, response about 0.3 s) only
  where something physical lands, such as a flicked card.
- **Screen changes:** going deeper slides in from the end (the right, or the
  left in Arabic). Going back slides in from the start. Use 260 ms
  ease-out-cubic, with a fade (`_SlideIn` in `active_session_screen.dart`).
- **Interruptions:** anything the finger drives must follow it 1:1 and be
  interruptible, never a fixed-length animation (the exercise screen's edge
  swipe back is a spring that carries the finger's speed).
- **Numbers that change roll.** A stepper's value rolls up when it goes up
  and down when it goes down (`RollingNumber`, 160 ms), quick enough that
  fast taps never lag behind the finger.
- **Reduced motion:** check `MediaQuery.disableAnimationsOf`. With it on,
  things simply appear in place.
- **Haptics:** use them only for real moments. A selection tick for each
  stepper step and effort pick, a medium impact for a logged set and for
  finishing, a heavy one for a hold reaching its target or a rest running
  out. Never for decoration.

## 9. Colour and surfaces

- **Red is for the primary action.** Yellow (`accent`) marks "you are here":
  the current set row's bar, the current exercise in the overview (its
  edge and progress dots), a running rest. In the workout, nothing else is yellow:
  its links ("Add set", "Add exercise"), the rest setting, the plates and
  Skip are neutral grey, and a row's ✓ box looks the same on every row.
- **Green (`success`) only means done.** A ✓ on a finished exercise, a
  logged row.
- **Glass is only for chrome** (headers, the bottom bar, sheets). Content
  cards are solid (`GlassPanel(blur: false)`), so lists scroll smoothly.
- **Never use colour alone.** Pair it with an icon or text: ✓, `1/3`, W, D,
  F.

## 10. Accessibility

- **Labels:** every custom control has a `Semantics` label in a whole
  translated sentence. Adjustable values (steppers) take
  increase/decrease actions.
- **Screen readers:** when a screen reader is on, a value opens the keypad,
  not a gesture-only control.
- **Large text:** test at 200% text size. Cap headlines with
  `textScaler.clamp`, and let rows wrap rather than cut off.
- **Arabic:** test in Arabic (right to left). Use `EdgeInsetsDirectional` and
  `PositionedDirectional`, and chevrons that mirror themselves.

## Checklist before you open a pull request

- [ ] One solid button on the screen, and it is the main action.
- [ ] The main action is where the thumb is, in the same place as the
      screen before.
- [ ] Nothing shows that isn't needed for the task right now.
- [ ] Every term a beginner wouldn't know has an ⓘ or a hint.
- [ ] Every spacing value is an `AppSpacing` value.
- [ ] Targets are 48 dp or more; anything destructive has Undo or is out of
      reach.
- [ ] Motion respects reduced motion.
- [ ] Strings are in `tr()` with their Arabic, and the catalog test passes.
- [ ] Checked in light and dark mode, at 200% text size, and in Arabic.
