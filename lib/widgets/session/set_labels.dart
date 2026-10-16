import 'package:flutter/material.dart';

import '../../models/exercise.dart';
import '../../models/exercise_tracking.dart';
import '../../models/experience_level.dart';
import '../../models/set_entry.dart';
import '../../models/set_type.dart';
import '../../state/active_session_controller.dart';
import '../../theme/app_palette.dart';
import '../../utils/set_format.dart';
import '../../utils/units.dart';
import '../../l10n/l10n.dart';

/// How a set is named in copy. "set 2" counts normal sets only, the way the
/// SET column numbers them (H3); the other kinds go by name ("warm-up",
/// "drop set", "failure set"), so copy never shows a number the table
/// doesn't (it shows W, D and F).
String setName(SessionExercise item, int setNumber) => item.nameOf(setNumber);

/// [setName] as a screen reader says it, which can't see where a row sits:
/// a warm-up keeps its place among the warm-ups ("warm-up 2"), so the rows
/// of a ramp read apart.
String spokenSetName(SessionExercise item, int setNumber) => item.typeOf(setNumber) == SetType.warmup
    ? tr('warm-up {0}', [item.slotFor(setNumber).ordinal])
    : setName(item, setNumber);

/// [setName] of [row], with its side: "set 2, right side". [spoken] names
/// it as [spokenSetName] does.
String rowName(SessionExercise item, SetRowKey row, {bool spoken = false}) {
  final name = spoken ? spokenSetName(item, row.setNumber) : setName(item, row.setNumber);
  final side = row.side;
  return side == null ? name : tr('{0}, {1} side', [name, side.label.toLowerCase()]);
}

/// [rowName] without its side: "set 2" of "set 2, right side". Arabic joins
/// the side with its own comma (،), so the cut is at either.
String withoutSide(String name) => name.split(RegExp('[,،]')).first;

/// [text] with its first letter in capitals: "Set 2".
String capitalized(String text) =>
    text.isEmpty ? text : '${text[0].toUpperCase()}${text.substring(1)}';

/// The letter colours of the SET column, from the plates lifters know
/// (§7.1): warm-up yellow, drop blue, failure red. Always paired with the
/// letter, never colour alone. Each is its palette's text shade, so it
/// reads on every row tint in dark and in chalk ([AppPalette.warmupText],
/// [AppPalette.dropText]).
Color setTypeColor(SetType type, AppPalette p) => switch (type) {
      SetType.warmup => p.warmupText,
      SetType.drop => p.dropText,
      SetType.failure => p.dangerText,
      SetType.normal => p.textPrimary,
    };

/// A set as the PREVIOUS column shows it, as its exercise is logged
/// ([tracking]): "62.5 × 8", "12" (bodyweight reps), "+10 × 8" (added),
/// "−20 × 8" (assistance), "0:45" (a hold), "5 km · 25:00" (a run); plus
/// "@8" when it was rated with RPE, "· 2 RIR" when the lifter rates in reps
/// in reserve ([scale]), or "· Hard" with the simple scale. A set logged
/// before the exercise's tracking changed shows what it holds.
String formatPreviousSet(SetEntry s, WeightUnit unit,
    {EffortScale scale = EffortScale.rpe, ExerciseTracking tracking = ExerciseTracking.weightReps}) {
  final w = unit.format(s.actualWeight, withUnit: false);
  final weighted = s.actualWeight > 0.01;
  final time = s.durationSeconds ?? 0;
  final distance = s.distanceM ?? 0;
  final String base;
  if (s.actualReps > 0) {
    base = switch (tracking) {
      ExerciseTracking.weightReps => '$w × ${s.actualReps}',
      ExerciseTracking.assisted => weighted ? '−$w × ${s.actualReps}' : '${s.actualReps}',
      _ => weighted ? '+$w × ${s.actualReps}' : '${s.actualReps}',
    };
  } else {
    base = [
      if (distance > 0) '${formatDistanceValue(distance, unit)} ${distanceUnitLabel(unit)}',
      if (time > 0) formatClock(time),
      if (weighted && tracking.usesWeight) '+$w',
    ].join(' · ');
  }
  final rating = formatRating(s, scale: scale);
  if (rating == null) return base;
  return rating.startsWith('@') ? '$base $rating' : '$base · $rating';
}

/// [formatPreviousSet] as a screen reader says it.
String spokenSet(SetEntry s, WeightUnit unit,
    {EffortScale scale = EffortScale.rpe, ExerciseTracking tracking = ExerciseTracking.weightReps}) {
  if (s.actualReps > 0 && tracking == ExerciseTracking.weightReps) {
    final unitName = unit == WeightUnit.kg ? 'kilograms' : 'pounds';
    return tr('{0} {1} for {2} rep{3}{4}', [unit.format(s.actualWeight, withUnit: false), unitName, s.actualReps, s.actualReps == 1 ? '' : 's', spokenRating(s, scale: scale) ?? '']);
  }
  final e = Exercise(id: s.exerciseId, name: '', muscleGroup: '', equipmentType: '', tracking: tracking);
  return '${spokenSetSummary(s, e, unit)}${spokenRating(s, scale: scale) ?? ''}';
}

/// How [s] was rated, as the set table shows it, in the lifter's [scale]:
/// "@8" (RPE), "2 RIR" (the RIR scale, stored as RPE 10 − RIR, so the
/// table says what the lifter picked), "Hard" (the simple scale), or null
/// when unrated.
String? formatRating(SetEntry s, {EffortScale scale = EffortScale.rpe}) {
  final rpe = s.rpe;
  if (rpe != null) return scale == EffortScale.rir ? tr('{0} RIR', [_rir(rpe)]) : '@${formatRpe(rpe)}';
  return s.effort?.label;
}

/// [formatRating] for a screen reader, to follow the values: ", RPE 8",
/// ", 2 reps in reserve", ", hard", or null when unrated.
String? spokenRating(SetEntry s, {EffortScale scale = EffortScale.rpe}) {
  final rpe = s.rpe;
  if (rpe != null) {
    if (scale != EffortScale.rir) return tr(', RPE {0}', [formatRpe(rpe)]);
    final rir = _rir(rpe);
    return tr(', {0} reps in reserve', [rir == '4+' ? '4 or more' : rir]);
  }
  final effort = s.effort;
  return effort == null ? null : ', ${effort.label.toLowerCase()}';
}

/// Reps in reserve for [rpe], as the RIR chips name it: 6 or less is "4+".
String _rir(double rpe) => rpe <= 6 ? '4+' : formatNumber(10 - rpe);

/// 8 -> "8", 8.5 -> "8.5".
String formatRpe(double rpe) => formatNumber(rpe);
