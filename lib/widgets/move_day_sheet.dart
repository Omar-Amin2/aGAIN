import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/program.dart';
import '../models/routine.dart';
import '../services/routine_sections.dart';
import '../state/routine_folders.dart';
import '../state/routine_sections_store.dart';
import '../state/routine_store.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'adaptive.dart';
import 'common.dart';
import 'training_max_raise_sheet.dart' show usesTrainingMax;
import 'undo_snack.dart';
import '../l10n/l10n.dart';

/// A day's ⋯ › Move to… and a drag onto another program: the day joins
/// that program, with Undo (owner, 4 Dec: programs only, as folders became
/// programs).

RoutineFolders _folders(BuildContext context) =>
    RoutineFolders(context.read<RoutineStore>(), context.read<RoutineSectionsStore>());

void _say(ScaffoldMessengerState messenger, String text) => messenger
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));

/// A routine's ⋯ › Move to… (owner request, 1.0.1): another program, where
/// it becomes the last day (owner, 4 Dec: programs only, as folders became
/// programs). The one day a running program has left has no Move to…
/// ([RoutineStore.moveTargets]).
Future<void> showMoveToSheet(BuildContext context, Routine routine) async {
  final program = await showGlassSheet<Program>(context, builder: (_) => _MoveToSheet(routine: routine));
  if (program == null || !context.mounted) return;
  await moveRoutineToProgram(context, routine, program);
}

/// Makes [routine] a day of [program], before day [before] or its last
/// ([RoutineFolders.moveToProgramForUndo]), and says so with Undo, which
/// puts it, and the days of the programs it left and joined, back as they
/// were. A failure says so.
Future<void> moveRoutineToProgram(BuildContext context, Routine routine, Program program,
    {String? before}) async {
  final messenger = ScaffoldMessenger.of(context);
  final folders = _folders(context);
  try {
    final moved = await folders.moveToProgramForUndo(routine.id, program.id, before: before);
    if (moved == null) return;
    showUndoSnack(
      messenger,
      tr('Moved {0} to {1}.', [routine.name, program.name]),
      undo: () => folders.putBack(moved),
      failed: tr('Couldn\'t bring {0} back. Try again.', [routine.name]),
    );
  } catch (e) {
    debugPrint('Move to program: $e');
    _say(messenger, tr('Couldn\'t move it. Try again.'));
  }
}

class _MoveToSheet extends StatelessWidget {
  const _MoveToSheet({required this.routine});
  final Routine routine;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final store = context.watch<RoutineStore>();
    final day = store.find(routine.id) ?? routine;
    final from = store.isOwn(day) ? null : store.findProgram(day.programId);
    // The programs with days, as the list shows them (running first). No
    // folders since they became programs (owner, 4 Dec).
    final programs = store.moveTargets(day);
    Widget row(IconData icon, String title, String? subtitle, Program to) => ListTile(
          contentPadding: EdgeInsets.zero,
          minTileHeight: 48,
          leading: Icon(icon, color: p.textSecondary),
          title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: subtitle == null
              ? null
              : Text(subtitle, style: TextStyle(color: p.textSecondary, fontSize: 13)),
          onTap: () => Navigator.pop(context, to),
        );
    Widget heading(String text) => Padding(
          padding: const EdgeInsets.only(top: AppSpacing.sm),
          child: Text(text, style: Theme.of(context).textTheme.titleSmall),
        );
    final String now;
    if (from == null) {
      // Not filed yet (RoutineStore.load files it).
      now = tr('Now in {0}.', [day.folder ?? tr(RoutineSection.mineTitle)]);
    } else if (from.neverRan) {
      now = tr('Now in {0}.', [from.name]);
    } else if (!from.isActive) {
      now = tr('It leaves {0}. Start again won\'t include it.', [from.name]);
    } else {
      final at = store.routinesIn(from.id).indexWhere((r) => r.id == day.id);
      now = tr('Now day {0} of {1}. Moved out, the program goes on without it.', [at + 1, from.name]);
    }
    // 5/3/1's raise and cycle go by its days: one moved out keeps its
    // percentages, but its maxes are no longer raised with the others.
    final maxes = from != null && from.isActive && usesTrainingMax(context, from);
    return SingleChildScrollView(
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Move {0}', [routine.name]),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(now, style: context.secondaryText),
            if (maxes) ...[
              const SizedBox(height: 4),
              Text(tr('Its training maxes and cycle won\'t count it then.'), style: context.secondaryText),
            ],
            const SizedBox(height: AppSpacing.sm),
            heading(tr('Programs')),
            for (final program in programs)
              row(
                  AppIcons.program,
                  program.name,
                  program.isActive || program.neverRan
                      ? tr('As day {0}', [store.routinesIn(program.id).length + 1])
                      : tr('Ended. As day {0}', [store.routinesIn(program.id).length + 1]),
                  program),
          ],
        ),
      ),
    );
  }
}
