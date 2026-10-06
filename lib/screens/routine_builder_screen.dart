import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../app_routes.dart';
import '../models/exercise.dart';
import '../models/routine.dart';
import '../models/routine_exercise.dart';
import '../services/demo_service.dart';
import '../services/prefill_policy.dart';
import '../state/library_store.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../utils/units.dart';
import '../utils/validators.dart';
import '../widgets/adaptive.dart';
import '../widgets/barbell.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/custom_exercise_actions.dart' show ExerciseHolder, ExerciseHolderScope;
import '../widgets/glass.dart';
import '../widgets/exercise_details_sheet.dart';
import 'exercise_library_screen.dart';

/// Opens the builder on [routine], or on a new routine when null: the
/// named route [AppRoutes.routineBuilder] with `{'routine': routine}`.
Future<void> openRoutineBuilder(BuildContext context, {Routine? routine}) =>
    Navigator.of(context).pushNamed(AppRoutes.routineBuilder, arguments: {'routine': routine});

/// A target on an exercise card, as the save check names it.
enum _Target {
  sets('sets'),
  reps('reps'),
  weight('weight');

  const _Target(this.noun);
  final String noun;
}

/// Editable row state for one exercise in the routine.
class _Draft {
  _Draft({
    required this.exerciseId,
    required int sets,
    required int reps,
    required String weight,
    required this.restSeconds,
    this.warmupSets = 0,
    this.ownRest = false,
    this.original,
  })  : key = UniqueKey(),
        cardKey = GlobalKey(),
        sets = TextEditingController(text: '$sets'),
        reps = TextEditingController(text: '$reps'),
        weight = TextEditingController(text: weight),
        _shownWeight = weight;

  /// A card for an item the routine already has.
  factory _Draft.of(RoutineExercise item, WeightUnit unit, {required bool ownRest}) => _Draft(
        exerciseId: item.exerciseId,
        sets: item.targetSets,
        reps: item.targetReps,
        weight: formatNumber(unit.fromKg(item.targetWeight)),
        restSeconds: item.restSeconds,
        warmupSets: item.warmupSets,
        ownRest: ownRest,
        original: item,
      );

  final Key key;

  /// The saved item this card edits; null for an exercise added since the
  /// builder opened. Saving starts from it, so what the builder doesn't
  /// show (rep range, target RPE, rule, per-set rest) survives.
  final RoutineExercise? original;

  /// The weight as the card first showed it. It is rounded for display, so
  /// while the field still says this, saving keeps the stored kilograms.
  final String _shownWeight;

  /// On the card, so save can scroll to it. Null context while the card is
  /// scrolled far enough away that the list hasn't built it.
  final GlobalKey cardKey;
  final String exerciseId;
  final TextEditingController sets;
  final TextEditingController reps;
  final TextEditingController weight;
  int restSeconds;

  /// Warm-up sets before the working sets, 0 to [RoutineExercise.maxWarmupSets].
  int warmupSets;

  /// Whether [restSeconds] is this exercise's own: set on its card, or
  /// loaded from a routine whose exercises rest differently. Otherwise it
  /// follows the time for every exercise.
  bool ownRest;

  /// The first target that won't save, or null. It reads the controllers,
  /// not the form: a card scrolled off screen has no fields in the form.
  _Target? get invalidTarget {
    if (Validators.positiveInt(sets.text) != null) return _Target.sets;
    if (Validators.positiveInt(reps.text) != null) return _Target.reps;
    if (Validators.nonNegativeDouble(weight.text) != null) return _Target.weight;
    return null;
  }

  /// The item this card saves as, at [order] in [routineId]. Call only
  /// once [invalidTarget] is null.
  RoutineExercise toItem({
    required String routineId,
    required int order,
    required int restSeconds,
    required WeightUnit unit,
    required String Function() newId,
  }) {
    final o = original;
    final targetSets = int.parse(sets.text.trim());
    final targetReps = int.parse(reps.text.trim());
    final targetWeight = o != null && weight.text.trim() == _shownWeight
        ? o.targetWeight
        : unit.toKg(Validators.parseDouble(weight.text)!);
    // A range can't end below its start (the column's CHECK): reps typed
    // past the top of the range make the target a fixed count again.
    final rangeTop = o?.targetRepsMax;
    final rangeLost = rangeTop != null && rangeTop < targetReps;
    return o?.copyWith(
          targetSets: targetSets,
          targetReps: targetReps,
          targetWeight: targetWeight,
          restSeconds: restSeconds,
          orderInRoutine: order,
          targetRepsMax: rangeLost ? () => null : null,
          warmupSets: warmupSets,
        ) ??
        RoutineExercise(
          id: newId(),
          routineId: routineId,
          exerciseId: exerciseId,
          targetSets: targetSets,
          targetReps: targetReps,
          targetWeight: targetWeight,
          restSeconds: restSeconds,
          orderInRoutine: order,
          warmupSets: warmupSets,
        );
  }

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
  final _nameKey = GlobalKey();
  final _scroll = ScrollController();
  late final TextEditingController _name;
  late final WeightUnit _unit;
  final List<_Draft> _drafts = [];

  /// true: one rest time for every exercise; false: each sets its own.
  late bool _restForAll;
  late int _sharedRest;
  bool _saving = false;
  bool _dirty = false;

  /// A snackbar names a field to fix. It floats over the Save button, so
  /// the first edit takes it away.
  bool _problemShown = false;

  bool get _isEdit => widget.routine != null;

  @override
  void initState() {
    super.initState();
    final training = context.read<TrainingProfile>();
    _unit = context.read<SettingsController>().unit;
    _sharedRest = training.restFor(null);
    _name = TextEditingController(text: widget.routine?.name ?? '');
    // A new routine starts from the lifter's rest defaults: one time for
    // every exercise when big lifts and the rest share one, otherwise each
    // exercise gets its own as it is added.
    _restForAll = training.restCompoundSeconds == training.restOtherSeconds;
    if (_isEdit) {
      final items = context.read<RoutineStore>().itemsFor(widget.routine!.id);
      // Existing routine: "one for all" if every exercise shares a rest time.
      final rests = items.map((i) => i.restSeconds).toSet();
      _restForAll = rests.length <= 1;
      if (rests.length == 1) _sharedRest = rests.single;
      for (final i in items) {
        _drafts.add(_Draft.of(i, _unit, ownRest: !_restForAll));
      }
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _scroll.dispose();
    for (final d in _drafts) {
      d.dispose();
    }
    super.dispose();
  }

  void _edited() {
    _dirty = true;
    if (_problemShown) {
      _problemShown = false;
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
    }
  }

  Future<void> _addExercises() async {
    final picked = await pickExercises(
      context,
      alreadyAdded: _drafts.map((d) => d.exerciseId).toSet(),
      holder: ExerciseHolder.routineBuilder,
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    final training = context.read<TrainingProfile>();
    setState(() {
      _dirty = true;
      for (final e in picked) {
        _drafts.add(_Draft(
          exerciseId: e.id,
          sets: 3,
          reps: 10,
          weight: '0',
          restSeconds: _restForAll ? _sharedRest : training.restFor(e),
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
    if (_saving) return;
    FocusScope.of(context).unfocus();
    final store = context.read<RoutineStore>();
    final demos = context.read<DemoService>();
    final library = context.read<LibraryStore>();
    final nav = Navigator.of(context);

    // Marks every field that is built. Cards far off screen aren't, so the
    // drafts themselves decide, top to bottom.
    _form.currentState!.validate();
    if (Validators.required(_name.text) != null) {
      showSnack(context, 'Give the routine a name.');
      _problemShown = true;
      await _reveal(_nameKey, -1);
      return;
    }
    if (_drafts.isEmpty) {
      showSnack(context, 'Add at least one exercise.');
      return;
    }
    final bad = _drafts.indexWhere((d) => d.invalidTarget != null);
    if (bad >= 0) {
      final d = _drafts[bad];
      final name = library.find(d.exerciseId)?.name ?? 'exercise ${bad + 1}';
      showSnack(context, 'Check the ${d.invalidTarget!.noun} for $name.');
      _problemShown = true;
      await _reveal(d.cardKey, bad);
      // The card may have just been built: show its field's message too.
      _form.currentState?.validate();
      return;
    }

    setState(() => _saving = true);
    try {
      final name = _name.text.trim();
      final routine = widget.routine?.copyWith(name: name) ??
          Routine(id: _uuid.v4(), name: name, createdAt: DateTime.now());
      // Kept items keep their ids, so the repository updates them in place.
      final items = [
        for (var i = 0; i < _drafts.length; i++)
          _drafts[i].toItem(
            routineId: routine.id,
            order: i,
            restSeconds: _restForAll ? _sharedRest : _drafts[i].restSeconds,
            unit: _unit,
            newId: _uuid.v4,
          ),
      ];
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

  /// Scrolls [key]'s widget into view. The list builds cards lazily, so
  /// while card [index] isn't built it jumps a screen at a time toward it.
  Future<void> _reveal(GlobalKey key, int index) async {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 250);
    // Far more screens than any routine has; it only guards the loop.
    for (var jumps = 0; jumps < 100 && mounted; jumps++) {
      final target = key.currentContext;
      if (target != null && target.mounted) {
        await Scrollable.ensureVisible(target,
            alignment: 0.1, duration: duration, curve: Curves.easeOut);
        return;
      }
      if (!_scroll.hasClients) return;
      final built = [
        for (var i = 0; i < _drafts.length; i++)
          if (_drafts[i].cardKey.currentContext != null) i,
      ];
      final position = _scroll.position;
      final forward = built.isEmpty
          ? position.pixels < position.maxScrollExtent
          : index > built.last;
      final next = (position.pixels + (forward ? 1 : -1) * position.viewportDimension)
          .clamp(position.minScrollExtent, position.maxScrollExtent);
      if (next == position.pixels) return;
      position.jumpTo(next);
      await WidgetsBinding.instance.endOfFrame;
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

  // The cards hold exercise ids until saved: no merging or deleting one
  // from a details sheet opened here.
  @override
  Widget build(BuildContext context) =>
      ExerciseHolderScope(holder: ExerciseHolder.routineBuilder, child: _screen(context));

  Widget _screen(BuildContext context) {
    final library = context.watch<LibraryStore>();
    return PopScope(
      // Always intercept back; _maybeLeave pops directly when nothing changed.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _maybeLeave();
      },
      child: GlassScaffold(
        // A form: 480 dp at most on a tablet (roadmap P6).
        maxWidth: kFormMaxWidth,
        // Back goes through the PopScope above, which asks before
        // discarding edits.
        appBar: AppBar(
          title: Text(_isEdit ? 'Edit routine' : 'New routine'),
          actions: [
            if (_isEdit)
              IconButton(
                icon: Icon(AppIcons.delete),
                tooltip: 'Delete routine',
                color: context.palette.dangerText,
                onPressed: _delete,
              ),
            const SizedBox(width: AppSpacing.xs),
          ],
        ),
        body: Form(
          key: _form,
          child: Column(
            children: [
              Expanded(
                child: ReorderableListView.builder(
                  scrollController: _scroll,
                  keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                  // Top inset leaves room for the name field's floating label.
                  padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.xl),
                  buildDefaultDragHandles: false,
                  header: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextFormField(
                        key: _nameKey,
                        controller: _name,
                        textCapitalization: TextCapitalization.sentences,
                        onChanged: (_) => _edited(),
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
                              // Switching modes never rewrites an exercise's
                              // own time; those without one already follow
                              // the shared time.
                              onChanged: (v) => setState(() {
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
                                      for (final d in _drafts) {
                                        if (!d.ownRest) d.restSeconds = v;
                                      }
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
                  onReorderItem: (from, to) => setState(() {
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
                          ? SizedBox.shrink(key: d.cardKey)
                          : _ExerciseTargetCard(
                              key: d.cardKey,
                              index: i,
                              draft: d,
                              exercise: exercise,
                              unit: _unit,
                              onRemove: () => _remove(d),
                              onChanged: _edited,
                              showRest: !_restForAll,
                              onRestChanged: (v) => setState(() {
                                d.restSeconds = v;
                                d.ownRest = true;
                                _dirty = true;
                              }),
                              onWarmupsChanged: (v) {
                                setState(() => d.warmupSets = v);
                                _edited();
                              },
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
    super.key,
    required this.index,
    required this.draft,
    required this.exercise,
    required this.unit,
    required this.onRemove,
    required this.onChanged,
    required this.showRest,
    required this.onRestChanged,
    required this.onWarmupsChanged,
  });

  final bool showRest;
  final ValueChanged<int> onRestChanged;
  final ValueChanged<int> onWarmupsChanged;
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
                    // Wraps at large text rather than overflowing.
                    Wrap(
                      spacing: 10,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        MuscleTag(exercise.muscleGroup),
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
          _WarmupSetsRow(
            count: draft.warmupSets,
            exerciseName: exercise.name,
            onChanged: onWarmupsChanged,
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

/// "Warm-up sets − 2 +": how many warm-ups come before the working sets.
/// In the workout they are pre-filled as a ramp up to the working weight.
class _WarmupSetsRow extends StatelessWidget {
  const _WarmupSetsRow({
    required this.count,
    required this.exerciseName,
    required this.onChanged,
  });

  final int count;
  final String exerciseName;
  final ValueChanged<int> onChanged;

  /// "40% · 60% · 80%": the share of the working weight each warm-up starts at.
  static String rampLabel(int count) =>
      PrefillPolicy.warmupRamp(count).map((s) => '${(s * 100).round()}%').join(' · ');

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget step(IconData icon, int next, String tooltip) {
      final enabled = next >= 0 && next <= RoutineExercise.maxWarmupSets;
      return IconButton(
        tooltip: '$tooltip for $exerciseName',
        onPressed: enabled ? () => onChanged(next) : null,
        icon: Icon(icon, color: enabled ? p.textPrimary : p.textDisabled),
      );
    }

    return Row(
      children: [
        Icon(Icons.trending_up_rounded, size: 18, color: p.textTertiary),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Warm-up sets', style: TextStyle(color: p.textSecondary)),
              if (count > 0)
                Text('${rampLabel(count)} of the working weight',
                    style: TextStyle(color: p.textSecondary, fontSize: 12)),
            ],
          ),
        ),
        step(Icons.remove_rounded, count - 1, 'Fewer warm-up sets'),
        Semantics(
          label: 'Warm-up sets for $exerciseName',
          value: '$count',
          excludeSemantics: true,
          child: SizedBox(
            width: 28,
            child: Text('$count',
                textAlign: TextAlign.center, style: AppType.numeral(22, color: p.textPrimary)),
          ),
        ),
        step(Icons.add_rounded, count + 1, 'More warm-up sets'),
      ],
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
