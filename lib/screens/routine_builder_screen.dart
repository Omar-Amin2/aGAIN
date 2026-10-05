import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../models/exercise.dart';
import '../models/routine.dart';
import '../models/routine_exercise.dart';
import '../services/demo_service.dart';
import '../state/library_store.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import '../utils/validators.dart';
import '../widgets/barbell.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/exercise_details_sheet.dart';
import 'exercise_library_screen.dart';

Future<void> openRoutineBuilder(BuildContext context, {Routine? routine}) {
  return Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => RoutineBuilderScreen(routine: routine)),
  );
}

/// Editable row state for one exercise in the routine.
class _Draft {
  _Draft({
    required this.exerciseId,
    required int sets,
    required int reps,
    required String weight,
    required this.restSeconds,
  })  : key = UniqueKey(),
        sets = TextEditingController(text: '$sets'),
        reps = TextEditingController(text: '$reps'),
        weight = TextEditingController(text: weight);

  final Key key;
  final String exerciseId;
  final TextEditingController sets;
  final TextEditingController reps;
  final TextEditingController weight;
  int restSeconds;

  void dispose() {
    sets.dispose();
    reps.dispose();
    weight.dispose();
  }
}

/// Screen 5: name a routine, add exercises, set targets, attach photos.
class RoutineBuilderScreen extends StatefulWidget {
  const RoutineBuilderScreen({super.key, this.routine});
  final Routine? routine;

  @override
  State<RoutineBuilderScreen> createState() => _RoutineBuilderScreenState();
}

class _RoutineBuilderScreenState extends State<RoutineBuilderScreen> {
  static const _uuid = Uuid();

  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final WeightUnit _unit;
  final List<_Draft> _drafts = [];

  /// true: one rest time for every exercise; false: each sets its own.
  bool _restForAll = true;
  late int _sharedRest;
  bool _saving = false;
  bool _dirty = false;

  bool get _isEdit => widget.routine != null;

  @override
  void initState() {
    super.initState();
    final settings = context.read<SettingsController>();
    _unit = settings.unit;
    _sharedRest = settings.defaultRestSeconds;
    _name = TextEditingController(text: widget.routine?.name ?? '')
      ..addListener(_markDirty);
    if (_isEdit) {
      final items = context.read<RoutineStore>().itemsFor(widget.routine!.id);
      for (final i in items) {
        _drafts.add(_Draft(
          exerciseId: i.exerciseId,
          sets: i.targetSets,
          reps: i.targetReps,
          weight: formatNumber(_unit.fromKg(i.targetWeight)),
          restSeconds: i.restSeconds,
        ));
      }
      // Existing routine: "one for all" if every exercise shares a rest time.
      final rests = items.map((i) => i.restSeconds).toSet();
      _restForAll = rests.length <= 1;
      if (rests.length == 1) _sharedRest = rests.single;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    for (final d in _drafts) {
      d.dispose();
    }
    super.dispose();
  }

  void _markDirty() => _dirty = true;

  Future<void> _addExercises() async {
    final picked = await Navigator.of(context).push<List<Exercise>>(
      MaterialPageRoute(
        builder: (_) => ExerciseLibraryScreen(
          pickMode: true,
          alreadyAdded: _drafts.map((d) => d.exerciseId).toSet(),
        ),
      ),
    );
    if (picked == null || picked.isEmpty) return;
    setState(() {
      _dirty = true;
      for (final e in picked) {
        _drafts.add(_Draft(
          exerciseId: e.id,
          sets: 3,
          reps: 10,
          weight: '0',
          restSeconds: _sharedRest,
        ));
      }
    });
  }

  void _remove(_Draft d) {
    setState(() {
      _drafts.remove(d);
      _dirty = true;
    });
    d.dispose();
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (!_form.currentState!.validate()) return;
    if (_drafts.isEmpty) {
      showSnack(context, 'Add at least one exercise.');
      return;
    }
    final store = context.read<RoutineStore>();
    final demos = context.read<DemoService>();
    final library = context.read<LibraryStore>();
    final nav = Navigator.of(context);
    final routine = Routine(
      id: widget.routine?.id ?? _uuid.v4(),
      name: _name.text.trim(),
      createdAt: widget.routine?.createdAt ?? DateTime.now(),
    );
    final items = [
      for (var i = 0; i < _drafts.length; i++)
        RoutineExercise(
          id: _uuid.v4(),
          routineId: routine.id,
          exerciseId: _drafts[i].exerciseId,
          targetSets: int.parse(_drafts[i].sets.text.trim()),
          targetReps: int.parse(_drafts[i].reps.text.trim()),
          targetWeight: _unit.toKg(Validators.parseDouble(_drafts[i].weight.text)!),
          restSeconds: _restForAll ? _sharedRest : _drafts[i].restSeconds,
          orderInRoutine: i,
        ),
    ];
    setState(() => _saving = true);
    try {
      await store.save(routine, items);
      demos.prefetch(items.map((i) => library.find(i.exerciseId)).whereType<Exercise>());
      _dirty = false;
      nav.pop();
    } catch (_) {
      if (mounted) showSnack(context, 'Couldn\'t save the routine.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final ok = await confirmDialog(
      context,
      title: 'Delete routine?',
      message: 'Past workouts stay in your history.',
    );
    if (!ok || !mounted) return;
    final store = context.read<RoutineStore>();
    final nav = Navigator.of(context);
    await store.delete(widget.routine!.id);
    _dirty = false;
    nav.pop();
  }

  Future<void> _maybeLeave() async {
    if (!_dirty) {
      Navigator.of(context).pop();
      return;
    }
    final discard = await confirmDialog(
      context,
      title: 'Discard changes?',
      message: 'Your edits to this routine haven\'t been saved.',
      confirmLabel: 'Discard',
    );
    if (discard && mounted) {
      _dirty = false;
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryStore>();
    return PopScope(
      // Always intercept back; _maybeLeave pops directly when nothing changed.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _maybeLeave();
      },
      child: GlassScaffold(
        body: Form(
          key: _form,
          child: Column(
            children: [
              ScreenHeader(
                title: _isEdit ? 'Edit routine' : 'New routine',
                showBack: true,
                onBack: _maybeLeave,
                actions: [
                  if (_isEdit)
                    GlassIconButton(
                      icon: Icons.delete_outline_rounded,
                      tooltip: 'Delete routine',
                      color: context.palette.danger,
                      onPressed: _delete,
                    ),
                ],
              ),
              Expanded(
                child: ReorderableListView.builder(
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  // Top inset leaves room for the name field's floating label.
                  padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xl),
                  buildDefaultDragHandles: false,
                  header: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextFormField(
                        controller: _name,
                        textCapitalization: TextCapitalization.sentences,
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                        decoration: const InputDecoration(
                          labelText: 'Routine name',
                          hintText: 'e.g. Push Day',
                        ),
                        validator: (v) => Validators.required(v, 'Name'),
                      ),
                      const SectionLabel('Rest between sets'),
                      GlassPanel(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            GlassSegmented<bool>(
                              values: const [true, false],
                              selected: _restForAll,
                              labelOf: (v) => v ? 'One for all' : 'Per exercise',
                              onChanged: (v) => setState(() {
                                if (!v) {
                                  // Start each exercise from the shared value.
                                  for (final d in _drafts) {
                                    d.restSeconds = _sharedRest;
                                  }
                                }
                                _restForAll = v;
                                _dirty = true;
                              }),
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            if (_restForAll)
                              Row(
                                children: [
                                  Expanded(
                                    child: Text('Every exercise',
                                        style: TextStyle(color: context.palette.textSecondary)),
                                  ),
                                  RestStepper(
                                    seconds: _sharedRest,
                                    onChanged: (v) => setState(() {
                                      _sharedRest = v;
                                      _dirty = true;
                                    }),
                                  ),
                                ],
                              )
                            else
                              Padding(
                                padding: const EdgeInsets.only(top: AppSpacing.xs),
                                child: Text('Set the rest on each exercise below.',
                                    style: TextStyle(color: context.palette.textSecondary)),
                              ),
                          ],
                        ),
                      ),
                      SectionLabel(
                        'Exercises (${_drafts.length})',
                        trailing: _drafts.length > 1
                            ? Text('Drag to reorder',
                                style: TextStyle(color: context.palette.textTertiary, fontSize: 12))
                            : null,
                      ),
                    ],
                  ),
                  footer: Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.sm),
                    child: GlassButton(
                      label: 'Add exercises',
                      icon: Icons.add_rounded,
                      expand: true,
                      onPressed: _addExercises,
                    ),
                  ),
                  itemCount: _drafts.length,
                  onReorder: (from, to) => setState(() {
                    if (to > from) to--;
                    _drafts.insert(to, _drafts.removeAt(from));
                    _dirty = true;
                  }),
                  itemBuilder: (context, i) {
                    final d = _drafts[i];
                    final exercise = library.find(d.exerciseId);
                    return Padding(
                      key: d.key,
                      padding: const EdgeInsets.only(bottom: AppSpacing.md),
                      child: exercise == null
                          ? const SizedBox.shrink()
                          : _ExerciseTargetCard(
                              index: i,
                              draft: d,
                              exercise: exercise,
                              unit: _unit,
                              onRemove: () => _remove(d),
                              onChanged: _markDirty,
                              showRest: !_restForAll,
                              onRestChanged: (v) => setState(() {
                                d.restSeconds = v;
                                _dirty = true;
                              }),
                            ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        bottom: Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.md),
          child: PrimaryButton(
            label: _isEdit ? 'Save changes' : 'Save routine',
            icon: Icons.check_rounded,
            loading: _saving,
            onPressed: _save,
          ),
        ),
      ),
    );
  }
}

class _ExerciseTargetCard extends StatelessWidget {
  const _ExerciseTargetCard({
    required this.index,
    required this.draft,
    required this.exercise,
    required this.unit,
    required this.onRemove,
    required this.onChanged,
    required this.showRest,
    required this.onRestChanged,
  });

  final bool showRest;
  final ValueChanged<int> onRestChanged;
  final int index;
  final _Draft draft;
  final Exercise exercise;
  final WeightUnit unit;
  final VoidCallback onRemove;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      radius: AppRadii.md,
      padding: const EdgeInsets.all(AppSpacing.cardInset),
      child: Column(
        children: [
          Row(
            children: [
              ReorderableDragStartListener(
                index: index,
                child: Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Icon(Icons.drag_indicator_rounded, color: p.textTertiary),
                ),
              ),
              Semantics(
                button: true,
                label: 'Machine photo for ${exercise.name}',
                child: GestureDetector(
                  onTap: () => showExerciseDetails(context, exercise),
                  child: ExerciseThumb(exercise: exercise, showCameraBadge: true),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(exercise.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        MuscleTag(exercise.muscleGroup),
                        const SizedBox(width: 10),
                        Text(exercise.equipmentType,
                            style: TextStyle(color: p.textTertiary, fontSize: 13)),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Remove',
                icon: Icon(Icons.close_rounded, color: p.textTertiary),
                onPressed: onRemove,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _NumberField(
                  label: 'Sets',
                  controller: draft.sets,
                  validator: (v) => Validators.positiveInt(v),
                  onChanged: onChanged,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: _NumberField(
                  label: 'Reps',
                  controller: draft.reps,
                  validator: (v) => Validators.positiveInt(v),
                  onChanged: onChanged,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                flex: 2,
                child: _NumberField(
                  label: 'Weight (${unit.label})',
                  controller: draft.weight,
                  decimal: true,
                  validator: Validators.nonNegativeDouble,
                  onChanged: onChanged,
                ),
              ),
            ],
          ),
          if (showRest)
            Row(
              children: [
                Icon(Icons.hourglass_bottom_rounded, size: 18, color: p.textTertiary),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text('Rest after each set',
                      style: TextStyle(color: p.textSecondary)),
                ),
                RestStepper(seconds: draft.restSeconds, onChanged: onRestChanged, size: 22),
              ],
            ),
          if (exercise.hasNotes) ...[
            const SizedBox(height: AppSpacing.sm),
            ExerciseNotesSummary(
              exercise: exercise,
              onTap: () => showExerciseDetails(context, exercise),
            ),
          ] else
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
                onPressed: () => showExerciseDetails(context, exercise),
                icon: const Icon(Icons.edit_note_rounded, size: 20),
                label: const Text('Add notes or single-side setup'),
              ),
            ),
        ],
      ),
    );
  }
}

class _NumberField extends StatelessWidget {
  const _NumberField({
    required this.label,
    required this.controller,
    required this.validator,
    required this.onChanged,
    this.decimal = false,
  });

  final String label;
  final TextEditingController controller;
  final FormFieldValidator<String> validator;
  final VoidCallback onChanged;
  final bool decimal;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      textAlign: TextAlign.center,
      keyboardType: TextInputType.numberWithOptions(decimal: decimal),
      // Minus sign can't be typed, so negatives are impossible from the keypad;
      // the validator still rejects pasted input.
      inputFormatters: [
        FilteringTextInputFormatter.allow(decimal ? RegExp(r'[0-9.,]') : RegExp(r'[0-9]')),
      ],
      autovalidateMode: AutovalidateMode.onUserInteraction,
      onChanged: (_) => onChanged(),
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        errorMaxLines: 2,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
      ),
      validator: validator,
    );
  }
}
