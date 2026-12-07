import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../db/repositories/exercise_repository.dart';
import '../models/exercise.dart';
import '../models/exercise_tracking.dart';
import '../models/muscle.dart';
import '../state/goal_store.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/routine_store.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/validators.dart';
import 'adaptive.dart' show AppIcons;
import 'buttons.dart';
import 'common.dart';
import 'exercise_merge_sheet.dart';
import 'undo_snack.dart';
import '../l10n/l10n.dart';

/// A screen that keeps exercise ids in memory while it is open: a workout
/// (its cards) or the routine builder (its unsaved cards). A details sheet
/// opened from one leaves out Merge and Delete, which would leave those ids
/// pointing at nothing (logging.md §13.2).
enum ExerciseHolder {
  workout('after your workout'),
  routineBuilder('from the exercise library, outside the day editor'),

  /// History's workout, adding an exercise forgotten (F51).
  history('from the exercise library');

  const ExerciseHolder(this._whenFree);

  /// Where merging and deleting are possible instead, for the hint.
  final String _whenFree;

  String get whenFree => tr(_whenFree);
}

/// Marks a screen as an [ExerciseHolder] for the details sheets opened
/// under it (the routine builder; a workout is found through its
/// `ActiveSessionController`).
class ExerciseHolderScope extends InheritedWidget {
  const ExerciseHolderScope({super.key, required this.holder, required super.child});

  final ExerciseHolder holder;

  static ExerciseHolder? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ExerciseHolderScope>()?.holder;

  @override
  bool updateShouldNotify(ExerciseHolderScope oldWidget) => holder != oldWidget.holder;
}

enum _Action { edit, merge, hide, show, delete }

/// The exercise page's ⋮ (in its bar since P8) for an exercise the lifter
/// created (logging.md §13.2, Hevy's exercise header ⋮): Edit… (name, muscle
/// group, equipment), Merge into…, Hide from library (or Show), and
/// Delete while nothing uses it. Merge and Delete are left out under a
/// [holder].
class CustomExerciseMenu extends StatefulWidget {
  const CustomExerciseMenu({super.key, required this.exercise, this.holder, this.onClosingPage});
  final Exercise exercise;

  /// The screen the page was opened from, when it holds the exercise.
  final ExerciseHolder? holder;

  /// Called just before Delete or Merge closes the page with a message of
  /// its own: the page then shows none as it closes (a cleared note's Undo
  /// would take the place of the Delete's, and so make it real at once).
  final VoidCallback? onClosingPage;

  /// "3 workouts and 1 routine": what [usage] counts, for messages.
  static String describeUsage(ExerciseReferences usage) {
    final parts = [
      if (usage.workouts > 0) plural(usage.workouts, 'workout'),
      if (usage.routines > 0) plural(usage.routines, 'day'),
      if (usage.goals > 0) plural(usage.goals, 'goal'),
    ];
    return listAnd(parts);
  }

  @override
  State<CustomExerciseMenu> createState() => _CustomExerciseMenuState();
}

class _CustomExerciseMenuState extends State<CustomExerciseMenu> {
  bool _busy = false;

  Exercise get _exercise => widget.exercise;

  /// A failure, said in a dialog: a snackbar would show behind the sheet.
  Future<void> _fail(String message) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(message),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('OK')))],
      ),
    );
  }

  /// Runs [action] with the menu disabled, reporting [failure] if it throws.
  Future<void> _run(Future<void> Function() action, String failure) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      debugPrint('Custom exercise: $e');
      await _fail(failure);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _choose(_Action action) => switch (action) {
        _Action.edit => _edit(),
        _Action.merge => _merge(),
        _Action.hide => _setHidden(true),
        _Action.show => _setHidden(false),
        _Action.delete => _delete(),
      };

  Future<void> _edit() => showGlassSheet<void>(
        context,
        builder: (_) => EditCustomExerciseForm(exercise: _exercise),
      );

  Future<void> _setHidden(bool hidden) {
    final library = context.read<LibraryStore>();
    return _run(() => library.setHidden(_exercise.id, hidden),
        hidden ? tr('Couldn\'t hide the exercise. Try again.') : tr('Couldn\'t show the exercise. Try again.'));
  }

  /// Delete, with Undo rather than a question first (owner feedback, UX
  /// round 1). A row deleted can't come back with its id, so it goes in two
  /// steps: hidden at once (out of the library and the picker) and deleted
  /// once the snackbar closes without Undo; Undo shows it again. If the app
  /// closes first, it stays hidden, never lost. While something uses it,
  /// it can't be deleted, and Hide is offered instead.
  Future<void> _delete() async {
    final library = context.read<LibraryStore>();
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final closing = widget.onClosingPage;
    final exercise = _exercise;
    final ExerciseReferences usage;
    try {
      usage = await library.usage(exercise.id);
    } catch (e) {
      await _fail(tr('Couldn\'t delete the exercise. Try again.'));
      return;
    }
    if (!mounted) return;
    if (usage.isUsed) {
      await _offerHide(usage);
      return;
    }
    final wasHidden = exercise.isArchived;
    setState(() => _busy = true);
    try {
      await library.setHidden(exercise.id, true);
    } catch (e) {
      debugPrint('Custom exercise: $e');
      if (mounted) setState(() => _busy = false);
      await _fail(tr('Couldn\'t delete the exercise. Try again.'));
      return;
    }
    closing?.call();
    nav.pop(); // the exercise's page: its exercise is going
    showUndoSnack(
      messenger,
      tr('Deleted {0}', [exercise.displayName]),
      undo: () => library.setHidden(exercise.id, wasHidden),
      failed: tr('Couldn\'t bring {0} back. Try again.', [exercise.displayName]),
      commit: () async {
        try {
          await library.deleteCustom(exercise.id);
        } on ExerciseInUseException {
          // Used since (a routine saved meanwhile): it stays hidden, and
          // what uses it keeps it.
        }
      },
    );
  }

  Future<void> _merge() async {
    final library = context.read<LibraryStore>();
    final routines = context.read<RoutineStore>();
    final history = context.read<HistoryStore>();
    final goals = context.read<GoalStore>();
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final closing = widget.onClosingPage;
    final from = _exercise;
    final into = await showMergeTargetSheet(context, from);
    if (into == null || !mounted) return;
    final ExerciseReferences usage;
    try {
      usage = await library.usage(from.id);
    } catch (e) {
      await _fail(tr('Couldn\'t merge the exercise. Try again.'));
      return;
    }
    if (!mounted) return;
    final what = usage.isUsed
        ? tr('Everything that uses {0} ({1}) moves to {2}, and {3} is deleted.', [from.displayName, CustomExerciseMenu.describeUsage(usage), into.displayName, from.displayName])
        : tr('Nothing uses {0} yet. It is deleted, and an import that names it uses {1} instead.', [from.displayName, into.displayName]);
    final ok = await confirmDialog(
      context,
      title: tr('Merge into {0}?', [into.displayName]),
      message: tr('{0} This can\'t be undone.', [what]),
      confirmLabel: tr('Merge'),
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await library.mergeCustom(from.id, into.id);
    } on ExerciseInWorkoutException {
      if (mounted) setState(() => _busy = false);
      await _fail(tr('Your unfinished workout uses {0}. Finish or discard it first, then merge.', [from.displayName]));
      return;
    } catch (e) {
      debugPrint('Merge: $e');
      if (mounted) setState(() => _busy = false);
      await _fail(tr('Couldn\'t merge the exercise. Try again.'));
      return;
    }
    // They still hold the merged exercise's id.
    await Future.wait([routines.load(), history.load(), goals.load()]);
    closing?.call();
    nav.pop(); // the exercise's page: its exercise is gone
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(tr('Merged {0} into {1}.', [from.displayName, into.displayName]))));
  }

  /// Deleting is blocked while something uses it: say what, and offer to
  /// hide it instead (or, when it is hidden already, just say so).
  Future<void> _offerHide(ExerciseReferences usage) async {
    final title = tr('Can\'t delete {0}', [_exercise.displayName]);
    final where = tr('It\'s used in {0}.', [CustomExerciseMenu.describeUsage(usage)]);
    if (_exercise.isArchived) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(tr('{0} It stays hidden from the library and the picker, and your history keeps it.', [where])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('OK'))),
          ],
        ),
      );
      return;
    }
    final hide = await confirmDialog(
      context,
      title: title,
      message: tr('{0} Hide it instead: it leaves the library and the picker, and your history keeps it.', [where]),
      confirmLabel: tr('Hide it'),
      destructive: false,
    );
    if (hide && mounted) await _setHidden(true);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final hidden = _exercise.isArchived;
    final free = widget.holder == null;
    PopupMenuItem<_Action> item(_Action value, IconData icon, String label, {Color? color}) =>
        PopupMenuItem(
          value: value,
          child: Row(
            children: [
              Icon(icon, size: 20, color: color ?? p.textSecondary),
              const SizedBox(width: AppSpacing.md),
              Flexible(child: Text(label, style: TextStyle(color: color))),
            ],
          ),
        );
    return PopupMenuButton<_Action>(
      tooltip: tr('More for {0}', [_exercise.displayName]),
      enabled: !_busy,
      icon: Icon(AppIcons.more),
      color: Color.alphaBlend(p.glassFillStrong, p.base),
      onSelected: _choose,
      itemBuilder: (_) => [
        item(_Action.edit, Icons.edit_outlined, tr('Edit…')),
        if (free) item(_Action.merge, Icons.merge_rounded, tr('Merge into…')),
        hidden
            ? item(_Action.show, Icons.visibility_outlined, tr('Show in library'))
            : item(_Action.hide, Icons.visibility_off_outlined, tr('Hide from library')),
        if (free) ...[
          const PopupMenuDivider(),
          item(_Action.delete, Icons.delete_outline_rounded, tr('Delete'), color: p.dangerText),
        ],
      ],
    );
  }
}

/// What the exercise's page says under its bar for a custom exercise that is
/// hidden, or whose Merge and Delete are left out of the menu here.
class CustomExerciseNote extends StatelessWidget {
  const CustomExerciseNote({super.key, required this.exercise, this.holder});
  final Exercise exercise;
  final ExerciseHolder? holder;

  @override
  Widget build(BuildContext context) {
    final lines = [
      if (exercise.isArchived)
        tr('Hidden: it isn\'t in the library or the exercise picker, but your history and programs '
           'still show it.'),
      if (holder != null) tr('Merge or delete it {0}.', [holder!.whenFree]),
    ];
    if (lines.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Text(lines.join(' '), style: context.secondaryText),
    );
  }
}

/// The custom exercise form's optional "Main muscle" (logging.md §13.2,
/// §19.2): one of free-exercise-db's 17 muscles, A–Z, or none. With one,
/// hard sets per muscle and the muscle map count the exercise by it;
/// without, by its muscle group.
class MainMuscleField extends StatelessWidget {
  const MainMuscleField({super.key, required this.value, required this.onChanged});

  final Muscle? value;
  final ValueChanged<Muscle?> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final muscles = [...Muscle.values]..sort((a, b) => a.label.compareTo(b.label));
    return DropdownButtonFormField<Muscle?>(
      initialValue: value,
      isExpanded: true,
      dropdownColor: Color.alphaBlend(p.glassFillStrong, p.base),
      decoration: InputDecoration(
        labelText: tr('Main muscle (optional)'),
        helperText: tr('Hard sets per muscle and the muscle map count it here.'),
        helperMaxLines: 3,
      ),
      hint: Text(tr('Not set')),
      items: [
        DropdownMenuItem<Muscle?>(value: null, child: Text(tr('Not set'))),
        for (final m in muscles) DropdownMenuItem<Muscle?>(value: m, child: Text(m.label)),
      ],
      onChanged: onChanged,
    );
  }
}

/// The custom exercise form's "Logged as" (hevy-reference §3.5, logging.md
/// §14): weight and reps, bodyweight reps, assisted reps, a time (a hold) or
/// a distance and time (a run). It picks the workout's columns for it.
/// [changing] is the edit form's: sets already logged keep how they were
/// logged (§14.6).
class TrackingField extends StatelessWidget {
  const TrackingField({super.key, required this.value, required this.onChanged, this.changing = false});

  final ExerciseTracking value;
  final ValueChanged<ExerciseTracking> onChanged;
  final bool changing;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return DropdownButtonFormField<ExerciseTracking>(
      initialValue: value,
      isExpanded: true,
      dropdownColor: Color.alphaBlend(p.glassFillStrong, p.base),
      decoration: InputDecoration(
        labelText: tr('Logged as'),
        helperText: changing ? tr('Sets you already logged stay as they were.') : null,
        helperMaxLines: 2,
      ),
      items: [
        for (final t in ExerciseTracking.values) DropdownMenuItem(value: t, child: Text(t.label)),
      ],
      onChanged: (t) {
        if (t != null) onChanged(t);
      },
    );
  }
}

/// Edits a custom exercise's name, muscle group, equipment, how it is
/// logged and its main muscle ([LibraryStore.updateCustom]). Another custom exercise's name is
/// refused; a library exercise's name is allowed after a warning, since
/// the two would look alike in the picker.
class EditCustomExerciseForm extends StatefulWidget {
  const EditCustomExerciseForm({super.key, required this.exercise});
  final Exercise exercise;

  @override
  State<EditCustomExerciseForm> createState() => _EditCustomExerciseFormState();
}

class _EditCustomExerciseFormState extends State<EditCustomExerciseForm> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.exercise.name);
  late String _group = widget.exercise.muscleGroup;
  late String _equipment = widget.exercise.equipmentType;

  /// Its first primary muscle (an imported exercise may list several);
  /// saved only when the lifter changes it.
  late final Muscle? _mainBefore = widget.exercise.primaryMuscleList.firstOrNull;
  late Muscle? _main = _mainBefore;
  late ExerciseTracking _tracking = widget.exercise.tracking;
  bool _saving = false;
  String? _error;

  /// The name the lifter already confirmed despite a library exercise
  /// having it.
  String? _libraryNameAccepted;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  String? _validateName(String? v) {
    final required = Validators.required(v, tr('Name'));
    if (required != null) return required;
    final name = v!.trim();
    // The name it has stays, however long or shared ([LibraryStore.updateCustom]).
    if (name != widget.exercise.name && LibraryStore.tooLong(name)) {
      return tr('Names can be up to {0} characters.', [LibraryStore.maxNameLength]);
    }
    if (name.toLowerCase() == widget.exercise.name.trim().toLowerCase()) return null;
    final clash =
        context.read<LibraryStore>().customNamed(name, exceptId: widget.exercise.id);
    if (clash != null) return tr('You already have an exercise called {0}.', [clash.displayName]);
    return null;
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final library = context.read<LibraryStore>();
    final nav = Navigator.of(context);
    final name = _name.text.trim();
    final same = library.libraryNamed(name);
    if (same != null &&
        name.toLowerCase() != widget.exercise.name.trim().toLowerCase() &&
        _libraryNameAccepted != name) {
      final ok = await confirmDialog(
        context,
        title: tr('The library has a {0}', [same.displayName]),
        message: tr('Yours and the library\'s will look the same in the exercise picker. Use the name anyway?'),
        confirmLabel: tr('Use it'),
        destructive: false,
      );
      if (!ok || !mounted) return;
      _libraryNameAccepted = name;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final mainChanged = _main != _mainBefore;
      await library.updateCustom(widget.exercise.id,
          name: name,
          muscleGroup: _group,
          equipmentType: _equipment,
          mainMuscle: mainChanged ? _main : null,
          clearMainMuscle: mainChanged && _main == null,
          tracking: _tracking);
      nav.pop();
    } on DuplicateExerciseNameException catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = tr('You already have an exercise called {0}.', [e.existing.displayName]);
        });
      }
    } catch (e) {
      debugPrint('Edit exercise: $e');
      if (mounted) {
        setState(() {
          _saving = false;
          _error = tr('Couldn\'t save the exercise. Try again.');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    // An imported exercise may carry a value the lists don't (kept, so
    // saving never changes what wasn't touched).
    final groups = {...MuscleGroups.all, widget.exercise.muscleGroup}.toList();
    final equipment = {...EquipmentTypes.all, widget.exercise.equipmentType}.toList();
    return SingleChildScrollView(
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Edit exercise'), style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(tr('Your workouts, programs and goals with it keep it.'),
                style: context.secondaryText),
            const SizedBox(height: AppSpacing.lg),
            TextFormField(
              controller: _name,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.done,
              inputFormatters: [LengthLimitingTextInputFormatter(LibraryStore.maxNameLength)],
              // The clashing name in full, at large text too.
              decoration: InputDecoration(labelText: tr('Name'), errorMaxLines: 3),
              validator: _validateName,
              onFieldSubmitted: (_) => _save(),
            ),
            const SizedBox(height: AppSpacing.md),
            DropdownButtonFormField<String>(
              initialValue: _group,
              dropdownColor: Color.alphaBlend(p.glassFillStrong, p.base),
              decoration: InputDecoration(labelText: tr('Muscle group')),
              items: [for (final g in groups) DropdownMenuItem(value: g, child: Text(trMuscle(g)))],
              onChanged: (v) => setState(() => _group = v!),
            ),
            const SizedBox(height: AppSpacing.md),
            DropdownButtonFormField<String>(
              initialValue: _equipment,
              dropdownColor: Color.alphaBlend(p.glassFillStrong, p.base),
              decoration: InputDecoration(labelText: tr('Equipment')),
              items: [for (final e in equipment) DropdownMenuItem(value: e, child: Text(tr(e)))],
              onChanged: (v) => setState(() => _equipment = v!),
            ),
            const SizedBox(height: AppSpacing.md),
            TrackingField(value: _tracking, changing: true, onChanged: (t) => setState(() => _tracking = t)),
            const SizedBox(height: AppSpacing.md),
            MainMuscleField(value: _main, onChanged: (m) => setState(() => _main = m)),
            if (_error != null) ...[
              const SizedBox(height: AppSpacing.md),
              InlineError(_error!),
            ],
            const SizedBox(height: AppSpacing.xl),
            PrimaryButton(label: tr('Save'), loading: _saving, onPressed: _save),
          ],
        ),
      ),
    );
  }
}
