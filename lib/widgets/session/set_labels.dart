import 'package:flutter/material.dart';

import '../../models/experience_level.dart';
import '../../models/set_entry.dart';
import '../../models/set_type.dart';
import '../../state/active_session_controller.dart';
import '../../theme/app_palette.dart';
import '../../utils/units.dart';

/// How a set is named in copy. "set 2" counts normal sets only, the way the
/// SET column numbers them (H3); the other kinds go by name ("warm-up",
/// "drop set", "failure set"), so copy never shows a number the table
/// doesn't (it shows W, D and F).
String setName(SessionExercise item, int setNumber) => switch (item.typeOf(setNumber)) {
      SetType.normal => 'set ${item.labelFor(setNumber)}',
      SetType.warmup => 'warm-up',
      SetType.drop => 'drop set',
      SetType.failure => 'failure set',
    };

/// [setName] as a screen reader says it, which can't see where a row sits:
/// a warm-up keeps its place among the warm-ups ("warm-up 2"), so the rows
/// of a ramp read apart.
String spokenSetName(SessionExercise item, int setNumber) => item.typeOf(setNumber) == SetType.warmup
    ? 'warm-up ${item.slotFor(setNumber).ordinal}'
    : setName(item, setNumber);

/// [setName] of [row], with its side: "set 2, right side". [spoken] names
/// it as [spokenSetName] does.
String rowName(SessionExercise item, SetRowKey row, {bool spoken = false}) {
  final name = spoken ? spokenSetName(item, row.setNumber) : setName(item, row.setNumber);
  final side = row.side;
  return side == null ? name : '$name, ${side.label.toLowerCase()} side';
}

/// [text] with its first letter in capitals: "Set 2".
String capitalized(String text) =>
    text.isEmpty ? text : '${text[0].toUpperCase()}${text.substring(1)}';

/// The letter colours of the SET column, from the plates lifters know
/// (§7.1): warm-up yellow, drop blue, failure red. Always paired with the
/// letter, never colour alone. The blue is lightened to read as text on
/// every row tint (the plate blue itself is about 3:1).
Color setTypeColor(SetType type, AppPalette p) => switch (type) {
      SetType.warmup => PlateColors.yellow,
      SetType.drop => dropSetText,
      SetType.failure => p.dangerText,
      SetType.normal => p.textPrimary,
    };

/// [PlateColors.blue] lightened for text: 5:1 on a completed row's tint.
const dropSetText = Color(0xFF8AB4F8);

/// A set as the PREVIOUS column shows it: "62.5 × 8", plus "@8" when it
/// was rated with RPE, "· 2 RIR" when the lifter rates in reps in reserve
/// ([scale]), or "· Hard" with the simple scale.
String formatPreviousSet(SetEntry s, WeightUnit unit, {EffortScale scale = EffortScale.rpe}) {
  final base = '${unit.format(s.actualWeight, withUnit: false)} × ${s.actualReps}';
  final rating = formatRating(s, scale: scale);
  if (rating == null) return base;
  return rating.startsWith('@') ? '$base $rating' : '$base · $rating';
}

/// [formatPreviousSet] as a screen reader says it.
String spokenSet(SetEntry s, WeightUnit unit, {EffortScale scale = EffortScale.rpe}) {
  final unitName = unit == WeightUnit.kg ? 'kilograms' : 'pounds';
  return '${unit.format(s.actualWeight, withUnit: false)} $unitName '
      'for ${s.actualReps} rep${s.actualReps == 1 ? '' : 's'}${spokenRating(s, scale: scale) ?? ''}';
}

/// How [s] was rated, as the set table shows it, in the lifter's [scale]:
/// "@8" (RPE), "2 RIR" (the RIR scale, stored as RPE 10 − RIR, so the
/// table says what the lifter picked), "Hard" (the simple scale), or null
/// when unrated.
String? formatRating(SetEntry s, {EffortScale scale = EffortScale.rpe}) {
  final rpe = s.rpe;
  if (rpe != null) return scale == EffortScale.rir ? '${_rir(rpe)} RIR' : '@${formatRpe(rpe)}';
  return s.effort?.label;
}

/// [formatRating] for a screen reader, to follow the values: ", RPE 8",
/// ", 2 reps in reserve", ", hard", or null when unrated.
String? spokenRating(SetEntry s, {EffortScale scale = EffortScale.rpe}) {
  final rpe = s.rpe;
  if (rpe != null) {
    if (scale != EffortScale.rir) return ', RPE ${formatRpe(rpe)}';
    final rir = _rir(rpe);
    return ', ${rir == '4+' ? '4 or more' : rir} reps in reserve';
  }
  final effort = s.effort;
  return effort == null ? null : ', ${effort.label.toLowerCase()}';
}

/// Reps in reserve for [rpe], as the RIR chips name it: 6 or less is "4+".
String _rir(double rpe) => rpe <= 6 ? '4+' : formatNumber(10 - rpe);

/// 8 -> "8", 8.5 -> "8.5".
String formatRpe(double rpe) => formatNumber(rpe);
