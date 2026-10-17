import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/routine.dart';
import '../services/routine_sections.dart';
import '../state/history_store.dart';
import '../state/routine_folders.dart';
import '../state/routine_sections_store.dart';
import '../state/routine_store.dart';
import 'rename_sheet.dart';
import 'undo_snack.dart';
import '../l10n/l10n.dart';

/// A routine's own actions outside the builder (owner feedback, UX round
/// 1): Rename from its ⋯, and Delete from its ⋯, a swipe or the builder,
/// with Undo instead of a confirm (the builder asks only when it has edits
/// not saved, which Undo can't bring back).

void _say(ScaffoldMessengerState messenger, String text) => messenger
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));

/// A routine's ⋯ › Rename: the rename sheet, then the name saved
/// ([RoutineStore.rename]). Nothing else about the routine changes.
Future<void> renameRoutine(BuildContext context, Routine routine) async {
  final store = context.read<RoutineStore>();
  final messenger = ScaffoldMessenger.of(context);
  final name = await showRenameSheet(
    context,
    title: tr('Rename routine'),
    label: tr('Routine name'),
    initial: routine.name,
    problem: RoutineNames.problem,
    save: (name) => store.rename(routine.id, name),
    failed: tr('Couldn\'t rename the routine. Try again.'),
  );
  if (name != null) _say(messenger, tr('Renamed "{0}" to "{1}".', [routine.name, name]));
}

/// Deletes [routine] at once (its ⋯ › Delete, a swipe, the builder's
/// Delete) and offers Undo, which puts it back as it was: its exercises,
/// targets and rest plans, its folder, its place in the list (a program
/// day its day, and a program its delete ended runs again), and the link
/// from its workouts. Its workouts are never deleted, so no confirm is
/// asked: Undo is the way back, and after it Recently deleted for 30 days
/// (F193), as a deleted workout has. [messenger] is the one to say it on when
/// the caller's route is about to pop (the builder).
Future<void> deleteRoutineWithUndo(
  BuildContext context,
  Routine routine, {
  ScaffoldMessengerState? messenger,
}) async {
  final m = messenger ?? ScaffoldMessenger.of(context);
  final store = context.read<RoutineStore>();
  final history = context.read<HistoryStore>();
  final folders = RoutineFolders(store, context.read<RoutineSectionsStore>());
  try {
    final removed = await folders.deleteRoutine(routine);
    // Its workouts no longer name it.
    await history.reread(removed.sessions.keys);
    showUndoSnack(
      m,
      store.keepsDeleted
          ? tr('Deleted "{0}". It stays in Recently deleted for {1} days.',
              [routine.name, RoutineStore.deletedRetention.inDays])
          : tr('Deleted "{0}".', [routine.name]),
      undo: () async {
        await store.restore(removed);
        await history.reread(removed.sessions.keys);
      },
      failed: tr('Couldn\'t bring back {0}. Try again.', [routine.name]),
    );
  } catch (e) {
    debugPrint('Delete routine ${routine.id}: $e');
    _say(m, tr('Couldn\'t delete {0}. Try again.', [routine.name]));
  }
}
