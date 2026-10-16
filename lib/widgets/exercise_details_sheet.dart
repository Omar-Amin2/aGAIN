import 'package:flutter/material.dart';

import '../models/exercise.dart';
import '../screens/exercise_detail_screen.dart';

export '../screens/exercise_detail_screen.dart'
    show ExerciseDetailTab, offerClearedNoteUndo, openExerciseDetail;

/// An exercise's details, notes and machine photo. Since P8 they are a
/// screen ([openExerciseDetail], hevy-reference H18), and the sheet that
/// held them is gone: its single side, notes and machine photo moved to
/// the screen's How to tab, its ★ and ⋮ to the screen's bar.
///
/// A note cleared there, or in the workout's notes sheet, comes back with
/// Undo ([offerClearedNoteUndo], UX round 1).
///
/// The cards that set an exercise up (a workout's thumbnail and its notes
/// sheet's "Single side and machine photo", the routine builder's
/// thumbnail and notes line) open it here, on How to. The library, the
/// picker, Trends, a workout card's name ([ExerciseNameLink]) and an
/// exercise's heading in History's workout sheet open it on Summary.
Future<void> showExerciseDetails(BuildContext context, Exercise exercise) =>
    openExerciseDetail(context, exercise, tab: ExerciseDetailTab.howTo);

/// An exercise's name that opens its detail on Summary when tapped (Hevy's
/// workout card, H18: "tapping the card's exercise name opens it"). It
/// takes [Text]'s arguments, so a card swaps one for the other.
///
/// The tap is for fingers only: the name is still read as text, and the
/// card's thumbnail, a labelled 48 dp button, opens the same screen for a
/// screen reader. A name a line tall would otherwise be a tap target below
/// 48 dp.
class ExerciseNameLink extends StatelessWidget {
  const ExerciseNameLink(this.exercise, {super.key, this.style, this.maxLines, this.overflow});

  final Exercise exercise;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: () => openExerciseDetail(context, exercise),
        child: Text(exercise.displayName, style: style, maxLines: maxLines, overflow: overflow),
      );
}
