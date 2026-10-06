import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/exercise.dart';
import '../services/import/exercise_matcher.dart';
import '../state/library_store.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import 'common.dart';

/// Picks the exercise to merge [from] into: the closest names first (the
/// importer's matcher), then a search of the library. Returns null when
/// the sheet is closed.
Future<Exercise?> showMergeTargetSheet(BuildContext context, Exercise from) =>
    showGlassSheet<Exercise>(context, builder: (_) => _MergeTargetSheet(from: from));

class _MergeTargetSheet extends StatefulWidget {
  const _MergeTargetSheet({required this.from});
  final Exercise from;

  @override
  State<_MergeTargetSheet> createState() => _MergeTargetSheetState();
}

class _MergeTargetSheetState extends State<_MergeTargetSheet> {
  final _search = TextEditingController();
  late final List<Exercise> _suggestions;

  @override
  void initState() {
    super.initState();
    final from = widget.from;
    final others = [
      for (final e in context.read<LibraryStore>().search())
        if (e.id != from.id) e,
    ];
    final match = ExerciseMatcher(others)
        .match(from.name, muscleGroup: from.muscleGroup, equipment: from.equipmentType);
    _suggestions = {
      ?match.exercise,
      ...match.candidates,
    }.take(5).toList();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final library = context.watch<LibraryStore>();
    final from = widget.from;
    final query = _search.text.trim();
    final results = query.isEmpty
        ? const <Exercise>[]
        : [
            for (final e in library.search(query: query))
              if (e.id != from.id) e,
          ].take(30).toList();

    Widget tile(Exercise e) => ListTile(
          contentPadding: EdgeInsets.zero,
          minTileHeight: 48,
          title: Text(e.name, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text('${e.muscleGroup} · ${e.equipmentType}${e.isCustom ? ' · yours' : ''}',
              style: TextStyle(color: p.textSecondary, fontSize: 13)),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => Navigator.pop(context, e),
        );

    return SingleChildScrollView(
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Merge ${from.name} into…', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text('Pick the exercise to keep. It takes this one\'s history, routines and goals, '
                'and ${from.name} is deleted.', style: context.secondaryText),
            if (_suggestions.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.lg),
              const Text('Closest names', style: TextStyle(fontWeight: FontWeight.w700)),
              for (final e in _suggestions) tile(e),
            ],
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Search the library',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => setState(_search.clear),
                      ),
              ),
            ),
            if (query.isNotEmpty && results.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
                child: Text('No exercises match.', style: TextStyle(color: p.textSecondary)),
              ),
            for (final e in results) tile(e),
          ],
        ),
      ),
    );
  }
}
