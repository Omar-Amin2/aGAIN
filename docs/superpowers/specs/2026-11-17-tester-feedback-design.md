# Tester feedback, 17 Nov: a calmer workout screen

**Date:** 17 November 2026. **Owner:** Omar. **Status:** built (Omar picked each option).

## What the testers said

1. The workout page feels bloated. Too many choices for someone in the gym.
2. Every button looks equally important, so there is no clear path.
3. Split exercises into their own screens: start Bench Press and see only its sets.
4. A set ticked by accident can't be undone. *Already fixed on this branch (the dock's Undo); the testers had an older store build.*
5. Some metrics need explaining, like RPE.
6. Spacing is off in places. Omar: the Home header has too much space.
7. The colors are too dark.

## Decisions

### Focus view (3, 1, 2)

The workout screen gets two views, remembered on the phone (`workout.view`, `SettingsController.workoutView`):

- **Focus** (the default for everyone): only the exercise the dock is on, or its whole superset. Above the card a strip shows "Exercise 2 of 5", a dot per exercise (green once done), and ‹ › to step. Logging an exercise's last set already moves the dock to the next exercise with sets left (`ActiveSessionController.focusedExercise`), so the view follows on its own. Stepping with ‹ › moves the dock there too (`focusRow` on its current row); an exercise with nothing left is just shown. "Add exercise" is a quiet text button under the card. The workout note, Workout settings and Discard are left to the list view.
- **All exercises** (the list): today's screen, unchanged, every card in full. "Show one exercise at a time" at the end of the list goes back.

The header keeps its button count. In Focus, the view button takes the "+" slot; where the header has no room for it (a small phone at large text), it moves onto the focus strip. In the list the header is as before. The dock's red Log stays the only solid button.

Tests under `test/` default to the list view (`test/flutter_test_config.dart`), since they were written for it; `test/screens/workout_focus_view_test.dart` covers Focus.

### RPE explained (5)

The effort row's caption names the scale and asks the question ("How hard? RPE · set 2") instead of "Effort · set 2". The ⓘ that opens the guide stays.

### Colors (7)

Competition, the default look, lifts from #0A0A0B to #16171A with stronger glass fills (9% / 17%), so cards read as surfaces rather than black on black. The native launch screens follow. Blue plate, Garage, Green plate and Black iron stay as they are: their secondary text was already at 4.5:1, and a lighter base broke it (`test/theme/contrast_test.dart`). The light "Chalk" theme is unchanged.

### Spacing (6)

`ScreenHeader` sits closer to the status bar and the first card (12 → 4 above, 12 → 8 below), and `SectionLabel`'s top gap goes from 24 to 16, on every screen that uses them.

## Out of scope

- A separate route per exercise. Focus is a view of the same screen, so the rest timer, the dock, the keypad and the reorder host keep working as they do.
- Changing the default theme mode.
