import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../models/set_entry.dart';
import '../models/workout_session.dart';

/// Which lift a chart shows: a [DropdownMenu] of the exercises with logged
/// sets, A–Z. A long list can be filtered by typing; a short one opens as a
/// plain menu, without the keyboard. Trends' 1RM chart and Insights+'s
/// custom chart both pick with it, from the same lifts, so the two list
/// them alike.
class LiftPicker extends StatelessWidget {
  const LiftPicker({super.key, required this.names, required this.selectedId, required this.onSelected});

  final Map<String, String> names;
  final String? selectedId;
  final ValueChanged<String> onSelected;

  /// From this many lifts the menu takes typing.
  static const filterFrom = 9;

  @override
  Widget build(BuildContext context) {
    final entries = names.entries.toList()
      ..sort((a, b) => a.value.toLowerCase().compareTo(b.value.toLowerCase()));
    final searchable = entries.length >= filterFrom;
    return DropdownMenu<String>(
      initialSelection: selectedId,
      label: Text(tr('Exercise')),
      expandedInsets: EdgeInsets.zero,
      menuHeight: 320,
      enableFilter: searchable,
      requestFocusOnTap: searchable,
      leadingIcon: const Icon(Icons.show_chart_rounded),
      dropdownMenuEntries: [
        for (final e in entries) DropdownMenuEntry(value: e.key, label: e.value),
      ],
      onSelected: (id) {
        if (id != null) onSelected(id);
      },
    );
  }
}

/// The lift a chart shows before one is picked: of [lifts] (strongest
/// first), the one done in the most workouts over the last 8 weeks, the
/// strongest on a tie; with none done in them, the strongest. A lift the
/// lifter follows, with points to chart, rather than the heaviest machine
/// or the last accessory of the last workout. Null for no lifts.
String? defaultLift({
  required List<String> lifts,
  required Iterable<WorkoutSession> sessions,
  required Map<String, List<SetEntry>> setsBySession,
  required DateTime now,
}) {
  final since = now.subtract(const Duration(days: 56));
  final workouts = <String, int>{};
  for (final s in sessions) {
    if (s.isDeleted || s.date.isBefore(since)) continue;
    for (final id in {for (final e in setsBySession[s.id] ?? const <SetEntry>[]) if (e.actualWeight > 0) e.exerciseId}) {
      workouts[id] = (workouts[id] ?? 0) + 1;
    }
  }
  String? best;
  var most = 0;
  for (final id in lifts) {
    final n = workouts[id] ?? 0;
    if (n > most) (best, most) = (id, n);
  }
  return best ?? lifts.firstOrNull;
}
