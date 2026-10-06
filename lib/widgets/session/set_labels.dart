import 'package:flutter/material.dart';

import '../../models/set_entry.dart';
import '../../models/set_type.dart';
import '../../state/active_session_controller.dart';
import '../../theme/app_palette.dart';
import '../../utils/units.dart';

/// How a set is named in copy. "set 2" counts normal sets only, the way the
/// SET column numbers them (H3); the other kinds go by name ("warm-up 1",
/// "drop set", "failure set"), so copy never shows a number the table
/// doesn't.
String setName(SessionExercise item, int setNumber) => switch (item.typeOf(setNumber)) {
      SetType.normal => 'set ${item.labelFor(setNumber)}',
      SetType.warmup => 'warm-up ${item.slotFor(setNumber).ordinal}',
      SetType.drop => 'drop set',
      SetType.failure => 'failure set',
    };

/// [setName] of [row], with its side: "set 2, right side".
String rowName(SessionExercise item, SetRowKey row) {
  final name = setName(item, row.setNumber);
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
/// was rated with RPE or "· Hard" with the simple scale.
String formatPreviousSet(SetEntry s, WeightUnit unit) {
  final base = '${unit.format(s.actualWeight, withUnit: false)} × ${s.actualReps}';
  final rating = formatRating(s);
  if (rating == null) return base;
  return s.rpe != null ? '$base $rating' : '$base · $rating';
}

/// [formatPreviousSet] as a screen reader says it.
String spokenSet(SetEntry s, WeightUnit unit) {
  final unitName = unit == WeightUnit.kg ? 'kilograms' : 'pounds';
  return '${unit.format(s.actualWeight, withUnit: false)} $unitName '
      'for ${s.actualReps} rep${s.actualReps == 1 ? '' : 's'}${spokenRating(s) ?? ''}';
}

/// How [s] was rated, as the set table shows it: "@8" (RPE, which the RIR
/// scale stores too), "Hard" (the simple scale), or null when unrated.
String? formatRating(SetEntry s) {
  final rpe = s.rpe;
  if (rpe != null) return '@${formatRpe(rpe)}';
  return s.effort?.label;
}

/// [formatRating] for a screen reader, to follow the values: ", RPE 8",
/// ", hard", or null when unrated.
String? spokenRating(SetEntry s) {
  final rpe = s.rpe;
  if (rpe != null) return ', RPE ${formatRpe(rpe)}';
  final effort = s.effort;
  return effort == null ? null : ', ${effort.label.toLowerCase()}';
}

/// 8 -> "8", 8.5 -> "8.5".
String formatRpe(double rpe) => formatNumber(rpe);
