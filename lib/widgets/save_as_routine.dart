import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/routine.dart';
import '../models/workout_session.dart';
import '../services/routine_change_set.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/routine_store.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'common.dart';
import '../l10n/l10n.dart';

/// The name a workout saved as a routine starts with: the name it was done
/// under, else "Workout Oct 6".
String defaultRoutineName(WorkoutSession session) =>
    session.name ?? tr('Workout {0}', [DateFormat.MMMd().format(session.date)]);

/// "Save as routine" (roadmap P3 items 7 and 13): a name, prefilled, and a
/// tonal Save that plans a new routine as [session] was done
/// ([RoutineFromSession]). Used on the workout summary and in History's
/// session detail. [onSaved] runs once the routine is saved.
class SaveAsRoutineForm extends StatefulWidget {
  const SaveAsRoutineForm({super.key, required this.session, this.onSaved});

  final WorkoutSession session;
  final ValueChanged<Routine>? onSaved;

  @override
  State<SaveAsRoutineForm> createState() => _SaveAsRoutineFormState();
}

class _SaveAsRoutineFormState extends State<SaveAsRoutineForm> {
  late final _name = TextEditingController(text: defaultRoutineName(widget.session));
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = tr('Give the day a name.'));
      return;
    }
    final routines = context.read<RoutineStore>();
    final history = context.read<HistoryStore>();
    final library = context.read<LibraryStore>();
    final training = context.read<TrainingProfile>();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final routine = await RoutineFromSession.save(
        routines: routines,
        history: history,
        session: widget.session,
        sets: history.setsFor(widget.session.id),
        name: name,
        restFor: (id) => training.restFor(library.find(id)),
      );
      if (!mounted) return;
      setState(() => _saving = false);
      widget.onSaved?.call(routine);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = tr('Couldn\'t save the day. Please try again.');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('Save as a day'), style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 2),
        Text(tr('Plan a day from this workout: its exercises, sets and weights. It goes to My workouts.'),
            style: TextStyle(color: p.textSecondary)),
        const SizedBox(height: AppSpacing.md),
        TextField(
          controller: _name,
          enabled: !_saving,
          textCapitalization: TextCapitalization.sentences,
          textInputAction: TextInputAction.done,
          maxLength: 60,
          decoration: InputDecoration(labelText: tr('Day name'), counterText: ''),
          onSubmitted: (_) => _save(),
        ),
        if (_error != null) ...[
          const SizedBox(height: AppSpacing.xs),
          InlineError(_error!),
        ],
        const SizedBox(height: AppSpacing.md),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: FilledButton.tonalIcon(
            onPressed: _saving ? null : _save,
            style: FilledButton.styleFrom(
              minimumSize: const Size(48, 48),
              backgroundColor: p.glassFillStrong,
              foregroundColor: p.textPrimary,
            ),
            icon: _saving
                ? SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator.adaptive(
                        strokeWidth: 2.2, valueColor: AlwaysStoppedAnimation(p.textPrimary)),
                  )
                : const Icon(Icons.bookmark_add_outlined),
            label: Text(tr('Save day'), style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ),
      ],
    );
  }
}

/// "Saved as routine “Push”" with its check: where the form was, once the
/// routine is saved (the summary's card, History's workout), and read out
/// as it shows.
class SavedAsRoutineLine extends StatelessWidget {
  const SavedAsRoutineLine({super.key, required this.routine});

  final Routine routine;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      liveRegion: true,
      child: Row(
        children: [
          Icon(Icons.check_circle_rounded, color: p.successText),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Text(
              tr('Saved “{0}” in My workouts', [routine.name]),
              style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// History's "Save as routine": the form in a sheet, which closes with the
/// routine once it is saved (null when closed without saving). The workout's
/// sheet under it says so ([SavedAsRoutineLine]): a snackbar would be under
/// both sheets.
Future<Routine?> showSaveAsRoutineSheet(BuildContext context, WorkoutSession session) {
  return showGlassSheet<Routine>(
    context,
    builder: (ctx) => SingleChildScrollView(
      child: SaveAsRoutineForm(session: session, onSaved: (routine) => Navigator.pop(ctx, routine)),
    ),
  );
}
