import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/exercise.dart';
import '../../services/import/import_service.dart';
import '../../state/import_controller.dart';
import '../../state/library_store.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/units.dart';
import '../../utils/validators.dart';
import '../../widgets/buttons.dart';
import '../../widgets/common.dart';
import '../../l10n/l10n.dart';

/// The review step for one exercise name: pick a suggestion or a library
/// search result (one tap: the sheet closes with it, as the merge picker
/// does, so a drag down never drops a pick), or create a new exercise
/// ("Use this" under its form). The choice is remembered as an alias when
/// the import runs.
///
/// A tap on the exercise already chosen counts too: it is how a guess
/// ("Check") is confirmed as it is.
Future<void> showImportMappingSheet(BuildContext context, ImportItem item) async {
  final c = context.read<ImportController>();
  final choice = await showGlassSheet<ExerciseChoice>(
    context,
    builder: (_) => ImportMappingSheet(
      item: item,
      current: c.choiceFor(item),
      weightUnit: c.preview?.parsed.needsWeightUnit ?? false ? c.weightUnit : null,
    ),
  );
  if (choice != null) c.choose(item, choice);
}

class ImportMappingSheet extends StatefulWidget {
  const ImportMappingSheet({
    super.key,
    required this.item,
    required this.current,
    this.weightUnit,
  });

  final ImportItem item;
  final ExerciseChoice current;

  /// The unit the lifter picked for a file that states none, for the
  /// example set.
  final WeightUnit? weightUnit;

  @override
  State<ImportMappingSheet> createState() => _ImportMappingSheetState();
}

class _ImportMappingSheetState extends State<ImportMappingSheet> {
  final _search = TextEditingController();
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late String _group;
  late String _equipment;
  String? _exerciseId;
  bool _create = false;

  @override
  void initState() {
    super.initState();
    final current = widget.current;
    final spec = current is CreateExercise ? current.spec : widget.item.match.suggestion;
    _name = TextEditingController(text: spec.name);
    _group = MuscleGroups.all.contains(spec.muscleGroup) ? spec.muscleGroup : MuscleGroups.chest;
    _equipment = EquipmentTypes.all.contains(spec.equipment) ? spec.equipment : 'Other';
    switch (current) {
      case UseExercise(:final exerciseId):
        _exerciseId = exerciseId;
      case CreateExercise():
        _create = true;
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _name.dispose();
    super.dispose();
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    Navigator.pop(
      context,
      CreateExercise(widget.item.match.suggestion
          .copyWith(name: _name.text.trim(), muscleGroup: _group, equipment: _equipment)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final library = context.watch<LibraryStore>();
    final item = widget.item;
    final chosen = _exerciseId == null ? null : library.find(_exerciseId!);
    final suggestions = <Exercise>[
      if (chosen != null && !item.match.candidates.any((e) => e.id == chosen.id)) chosen,
      ...item.match.candidates,
    ];
    final query = _search.text.trim();
    final results = query.isEmpty
        ? const <Exercise>[]
        : [
            for (final e in library.search(query: query))
              if (!suggestions.any((s) => s.id == e.id)) e,
          ].take(30).toList();
    final sample = item.sample;
    final unit = sample?.weightUnit ?? widget.weightUnit;
    final example = sample == null
        ? ''
        : tr(' · e.g. {0}{1} × {2}', [formatNumber(sample.weight!), unit == null ? '' : ' ${unit.label}', sample.reps]);

    Widget option(Exercise e) => _OptionTile(
          title: e.displayName,
          subtitle: e.isCustom
              ? tr('{0} · {1} · yours', [e.displayMuscle, e.displayEquipment])
              : '${e.displayMuscle} · ${e.displayEquipment}',
          selected: !_create && _exerciseId == e.id,
          onTap: () => Navigator.pop(context, UseExercise(e.id)),
        );

    return SingleChildScrollView(
      child: Material(
        type: MaterialType.transparency,
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(item.name, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 2),
              Text(tr('{0} in this file{1}', [plural(item.sets, 'set'), example]),
                  style: TextStyle(color: p.textSecondary)),
              if (item.match.isAssisted) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  tr('Its weight is assistance. On an ordinary exercise it would count as added weight, so keep it as its own exercise unless you have an assisted one.'),
                  style: TextStyle(color: p.warningText, fontSize: 13),
                ),
              ],
              if (suggestions.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.lg),
                Text(tr('Suggestions'), style: TextStyle(fontWeight: FontWeight.w700)),
                for (final e in suggestions) option(e),
              ],
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: tr('Search the library'),
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: tr('Clear'),
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => setState(_search.clear),
                        ),
                ),
              ),
              if (query.isNotEmpty && results.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                  child: Text(tr('No exercises match.'), style: TextStyle(color: p.textSecondary)),
                ),
              for (final e in results) option(e),
              const SizedBox(height: AppSpacing.sm),
              _OptionTile(
                title: tr('Create a new exercise'),
                subtitle: tr('Yours to edit, rename or hide later'),
                selected: _create,
                icon: Icons.add_circle_outline_rounded,
                expands: true,
                onTap: () => setState(() => _create = true),
              ),
              if (_create) ...[
                const SizedBox(height: AppSpacing.sm),
                TextFormField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(labelText: tr('Name')),
                  validator: (v) => Validators.required(v, tr('Name')),
                ),
                const SizedBox(height: AppSpacing.md),
                DropdownButtonFormField<String>(
                  initialValue: _group,
                  isExpanded: true,
                  dropdownColor: Color.alphaBlend(p.glassFillStrong, p.base),
                  decoration: InputDecoration(labelText: tr('Muscle group')),
                  items: [
                    for (final g in MuscleGroups.all) DropdownMenuItem(value: g, child: Text(trMuscle(g))),
                  ],
                  onChanged: (v) => setState(() => _group = v!),
                ),
                const SizedBox(height: AppSpacing.md),
                DropdownButtonFormField<String>(
                  initialValue: _equipment,
                  isExpanded: true,
                  dropdownColor: Color.alphaBlend(p.glassFillStrong, p.base),
                  decoration: InputDecoration(labelText: tr('Equipment')),
                  items: [
                    for (final e in EquipmentTypes.all) DropdownMenuItem(value: e, child: Text(tr(e))),
                  ],
                  onChanged: (v) => setState(() => _equipment = v!),
                ),
                const SizedBox(height: AppSpacing.lg),
                PrimaryButton(label: tr('Use this'), icon: Icons.check_rounded, onPressed: _save),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// One choice of the sheet: a button, not a radio (its tap closes the sheet,
/// even on the one already chosen), the current choice ticked at its end.
/// With [expands], the row that opens the create form instead (ticked once
/// open, its "Use this" under the form).
class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
    this.icon,
    this.expands = false,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final bool expands;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      selected: selected,
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        minTileHeight: 48,
        leading: icon == null ? null : Icon(icon, color: selected ? p.accentText : p.textTertiary),
        title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(subtitle, style: TextStyle(color: p.textSecondary, fontSize: 12.5)),
        trailing: selected
            ? Icon(Icons.check_rounded, color: p.accentText)
            : expands
                ? Icon(Icons.expand_more_rounded, color: p.textTertiary)
                : null,
        onTap: onTap,
      ),
    );
  }
}
