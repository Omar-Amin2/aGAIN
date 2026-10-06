import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/exercise.dart';
import '../state/library_store.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/validators.dart';
import '../widgets/barbell.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/exercise_details_sheet.dart';

/// Screen 6: searchable, filterable exercise library.
///
/// In [pickMode] the user multi-selects exercises and the screen pops with
/// a `List<Exercise>`; otherwise tapping an exercise opens its photo sheet.
class ExerciseLibraryScreen extends StatefulWidget {
  const ExerciseLibraryScreen({
    super.key,
    this.pickMode = false,
    this.alreadyAdded = const {},
  });

  final bool pickMode;
  final Set<String> alreadyAdded;

  @override
  State<ExerciseLibraryScreen> createState() => _ExerciseLibraryScreenState();
}

class _ExerciseLibraryScreenState extends State<ExerciseLibraryScreen> {
  final _search = TextEditingController();
  String? _group;

  /// Showing the exercises the lifter hid instead of the library.
  bool _hidden = false;
  final List<Exercise> _selected = [];

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _toggle(Exercise e) {
    setState(() {
      final i = _selected.indexWhere((x) => x.id == e.id);
      i >= 0 ? _selected.removeAt(i) : _selected.add(e);
    });
  }

  Future<void> _createCustom() async {
    final created = await showGlassSheet<Exercise>(
      context,
      builder: (_) => _NewExerciseForm(
        initialName: _nameFromQuery(_search.text),
        initialGroup: _group,
      ),
    );
    if (created != null && widget.pickMode) {
      setState(() => _selected.add(created));
    }
  }

  /// What was searched for, as a name: "cable fly" becomes "Cable Fly".
  /// Letters after the first are kept, so "DB row" stays "DB Row".
  static String _nameFromQuery(String query) => query
      .trim()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .map((w) => w[0].toUpperCase() + w.substring(1))
      .join(' ');

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final store = context.watch<LibraryStore>();
    final results = store.search(query: _search.text, muscleGroup: _group, hidden: _hidden);
    final hiddenCount = store.hiddenExercises.length;

    return GlassScaffold(
      body: Column(
        children: [
          ScreenHeader(
            title: widget.pickMode ? 'Add exercises' : 'Exercise library',
            showBack: true,
            actions: [
              GlassIconButton(
                icon: Icons.add_rounded,
                tooltip: 'New exercise',
                onPressed: _createCustom,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            child: TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Search exercises or equipment',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => setState(_search.clear),
                      ),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              children: [
                GlassChip(
                  label: 'All',
                  selected: _group == null,
                  onTap: () => setState(() => _group = null),
                ),
                for (final g in MuscleGroups.all) ...[
                  const SizedBox(width: AppSpacing.sm),
                  GlassChip(
                    label: g,
                    selected: _group == g,
                    onTap: () => setState(() => _group = _group == g ? null : g),
                  ),
                ],
                // Hidden exercises can be found (and shown again) here; the
                // picker never offers them.
                if (!widget.pickMode && (hiddenCount > 0 || _hidden)) ...[
                  const SizedBox(width: AppSpacing.sm),
                  GlassChip(
                    label: 'Hidden ($hiddenCount)',
                    selected: _hidden,
                    onTap: () => setState(() => _hidden = !_hidden),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Expanded(
            child: results.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Column(
                      children: [
                        Text('No exercises match.',
                            style: TextStyle(color: p.textSecondary)),
                        const SizedBox(height: AppSpacing.md),
                        GlassButton(
                          label: 'Create "${_search.text.trim().isEmpty ? 'new exercise' : _search.text.trim()}"',
                          icon: Icons.add_rounded,
                          onPressed: _createCustom,
                        ),
                      ],
                    ),
                  )
                : LayoutBuilder(builder: (context, c) {
                    // As many ~360pt columns as fit; built lazily row by row.
                    final cols = ((c.maxWidth - AppSpacing.lg * 2 + AppSpacing.sm) /
                            (360 + AppSpacing.sm))
                        .floor()
                        .clamp(1, 3);
                    Widget row(Exercise e) {
                      final added = widget.alreadyAdded.contains(e.id);
                      final selected = _selected.any((x) => x.id == e.id);
                      return _ExerciseRow(
                        exercise: e,
                        pickMode: widget.pickMode,
                        added: added,
                        selected: selected,
                        onTap: widget.pickMode
                            ? (added ? null : () => _toggle(e))
                            : () => showExerciseDetails(context, e),
                      );
                    }

                    return ListView.builder(
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(
                          AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.xl),
                      itemCount: (results.length / cols).ceil(),
                      itemBuilder: (context, r) => Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                        child: IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (var k = 0; k < cols; k++) ...[
                                if (k > 0) const SizedBox(width: AppSpacing.sm),
                                Expanded(
                                  child: r * cols + k < results.length
                                      ? row(results[r * cols + k])
                                      : const SizedBox.shrink(),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
          ),
        ],
      ),
      bottom: widget.pickMode
          ? Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, AppSpacing.md),
              child: PrimaryButton(
                label: _selected.isEmpty
                    ? 'Select exercises'
                    : 'Add ${_selected.length} exercise${_selected.length == 1 ? '' : 's'}',
                icon: Icons.check_rounded,
                onPressed: _selected.isEmpty
                    ? null
                    : () => Navigator.of(context).pop(List<Exercise>.of(_selected)),
              ),
            )
          : null,
    );
  }
}

class _ExerciseRow extends StatelessWidget {
  const _ExerciseRow({
    required this.exercise,
    required this.pickMode,
    required this.added,
    required this.selected,
    required this.onTap,
  });

  final Exercise exercise;
  final bool pickMode;
  final bool added;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final Widget trailing;
    if (!pickMode) {
      trailing = const SizedBox.shrink();
    } else if (added) {
      trailing = Text('Added', style: TextStyle(color: p.textTertiary, fontSize: 12));
    } else {
      trailing = AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: selected ? p.primary : null,
          border: selected ? null : Border.all(color: p.glassBorder, width: 1.5),
        ),
        child: selected
            ? Icon(Icons.check_rounded, size: 16, color: p.onPrimary)
            : null,
      );
    }

    return Opacity(
      opacity: added ? 0.55 : 1,
      child: GlassPanel(
        radius: AppRadii.md,
        strong: selected,
        padding: const EdgeInsets.all(AppSpacing.cardInset),
        onTap: onTap,
        child: Row(
          children: [
            ExerciseThumb(exercise: exercise, size: 44, showCameraBadge: !pickMode),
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
            trailing,
          ],
        ),
      ),
    );
  }
}

class _NewExerciseForm extends StatefulWidget {
  const _NewExerciseForm({this.initialName = '', this.initialGroup});

  /// Prefilled from the search, so a lifter who searched for an exercise
  /// that isn't there doesn't type its name twice.
  final String initialName;
  final String? initialGroup;

  @override
  State<_NewExerciseForm> createState() => _NewExerciseFormState();
}

class _NewExerciseFormState extends State<_NewExerciseForm> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.initialName);
  late String _group = widget.initialGroup ?? MuscleGroups.chest;
  String _equipment = EquipmentTypes.all.first;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final store = context.read<LibraryStore>();
    final nav = Navigator.of(context);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final e = await store.addCustom(
        name: _name.text,
        muscleGroup: _group,
        equipmentType: _equipment,
      );
      nav.pop(e);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'Couldn\'t create the exercise. Try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return SingleChildScrollView(
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('New exercise', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: AppSpacing.lg),
            TextFormField(
              controller: _name,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Name'),
              validator: (v) => Validators.required(v, 'Name'),
            ),
            const SizedBox(height: AppSpacing.md),
            DropdownButtonFormField<String>(
              initialValue: _group,
              dropdownColor: Color.alphaBlend(p.glassFillStrong, p.base),
              decoration: const InputDecoration(labelText: 'Muscle group'),
              items: [
                for (final g in MuscleGroups.all) DropdownMenuItem(value: g, child: Text(g)),
              ],
              onChanged: (v) => setState(() => _group = v!),
            ),
            const SizedBox(height: AppSpacing.md),
            DropdownButtonFormField<String>(
              initialValue: _equipment,
              dropdownColor: Color.alphaBlend(p.glassFillStrong, p.base),
              decoration: const InputDecoration(labelText: 'Equipment'),
              items: [
                for (final e in EquipmentTypes.all) DropdownMenuItem(value: e, child: Text(e)),
              ],
              onChanged: (v) => setState(() => _equipment = v!),
            ),
            if (_error != null) ...[
              const SizedBox(height: AppSpacing.md),
              InlineError(_error!),
            ],
            const SizedBox(height: AppSpacing.xl),
            PrimaryButton(label: 'Create exercise', loading: _saving, onPressed: _save),
          ],
        ),
      ),
    );
  }
}
