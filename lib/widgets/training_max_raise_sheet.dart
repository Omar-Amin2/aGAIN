import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/pro_features.dart';
import '../l10n/l10n.dart';
import '../models/program.dart';
import '../screens/pro_screen.dart';
import '../services/training_max_raise.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/pro_controller.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import 'buttons.dart';
import 'common.dart';
import 'glass.dart';

/// Whether [program] has lifts with a training max (5/3/1's four).
bool usesTrainingMax(BuildContext context, Program program, {bool listen = false}) {
  final store = listen ? context.watch<RoutineStore>() : context.read<RoutineStore>();
  return store
      .routinesIn(program.id)
      .any((r) => store.itemsFor(r.id).any((i) => i.setPlan?.usesTrainingMax ?? false));
}

/// The next cycle's training maxes for [program] (Pro's periodized blocks):
/// the sheet with Pro, the Pro screen without.
Future<void> openTrainingMaxRaise(BuildContext context, Program program) async {
  if (!context.read<ProController>().isPro) {
    await ProScreen.push(context, feature: ProFeature.periodizedBlocks);
    return;
  }
  final store = context.read<RoutineStore>();
  final history = context.read<HistoryStore>();
  final library = context.read<LibraryStore>();
  final lifts = TrainingMaxRaise.propose(
    routines: store.routinesIn(program.id),
    itemsFor: store.itemsFor,
    sessions: history.sessions,
    setsBySession: history.setsBySession,
    findExercise: library.find,
    unit: context.read<SettingsController>().unit,
    // The cycle's "+" sets, as cycleDone counts the cycle.
    since: context.read<TrainingProfile>().trainingMaxRaisedAt(program.id) ?? program.startedAt,
  );
  if (lifts.isEmpty) return;
  await showGlassSheet<void>(context, builder: (_) => _RaiseSheet(program: program, lifts: lifts));
}

class _RaiseSheet extends StatefulWidget {
  const _RaiseSheet({required this.program, required this.lifts});
  final Program program;
  final List<RaiseLift> lifts;

  @override
  State<_RaiseSheet> createState() => _RaiseSheetState();
}

class _RaiseSheetState extends State<_RaiseSheet> {
  late var _lifts = widget.lifts;
  var _busy = false;
  String? _error;

  Future<void> _apply() async {
    final store = context.read<RoutineStore>();
    final training = context.read<TrainingProfile>();
    final nav = Navigator.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final changes = TrainingMaxRaise.apply(
        routines: store.routinesIn(widget.program.id),
        itemsFor: store.itemsFor,
        lifts: {for (final l in _lifts) l.exerciseId: l.nextKg},
      );
      for (final MapEntry(key: routine, value: items) in changes.entries) {
        await store.save(routine, items);
      }
      await training.markTrainingMaxRaised(widget.program.id);
      nav.pop();
    } catch (e) {
      debugPrint('Training max raise: $e');
      if (mounted) {
        setState(() {
          _busy = false;
          _error = tr('Couldn\'t save the training maxes. Try again.');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final library = context.read<LibraryStore>();
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Next cycle'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: AppSpacing.xs),
          Text(
            tr('New training maxes for {0}. Every percentage in its days follows.', [widget.program.name]),
            style: TextStyle(color: p.textSecondary, height: 1.35),
          ),
          const SizedBox(height: AppSpacing.md),
          for (final (k, l) in _lifts.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(library.find(l.exerciseId)?.displayName ?? tr('Exercise'),
                            style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700)),
                        Text(tr('{0} → {1}', [unit.format(l.currentKg), unit.format(l.nextKg)]),
                            style: TextStyle(color: p.textSecondary)),
                        // What decides it: each "+" set and its reps,
                        // the short ones marked. Free to wrap.
                        if (l.plusSets.isNotEmpty)
                          Text.rich(
                            TextSpan(children: [
                              for (final (i, s) in l.plusSets.indexed) ...[
                                if (i > 0) const TextSpan(text: ' · '),
                                TextSpan(
                                  text: tr('{0}+: {1}', [s.planned, s.done]),
                                  style: s.short ? TextStyle(color: p.warningText, fontWeight: FontWeight.w700) : null,
                                ),
                              ],
                            ]),
                            style: TextStyle(color: p.textSecondary, fontSize: 13),
                          ),
                        if (l.missedReps && l.nextKg == l.currentKg)
                          Text(tr('A + set fell short of its reps, so it stays.'),
                              style: TextStyle(color: p.warningText, fontSize: 13)),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: tr('Lower it'),
                    onPressed: l.nextKg - l.stepKg > 0
                        ? () => setState(() => _lifts = [..._lifts]..[k] = l.withNext(l.nextKg - l.stepKg))
                        : null,
                    icon: Icon(Icons.remove_rounded, color: p.textPrimary),
                  ),
                  IconButton(
                    tooltip: tr('Raise it'),
                    onPressed: () => setState(() => _lifts = [..._lifts]..[k] = l.withNext(l.nextKg + l.stepKg)),
                    icon: Icon(Icons.add_rounded, color: p.textPrimary),
                  ),
                ],
              ),
            ),
          if (_error != null) ...[InlineError(_error!), const SizedBox(height: AppSpacing.sm)],
          const SizedBox(height: AppSpacing.sm),
          PrimaryButton(label: tr('Start the next cycle'), loading: _busy, onPressed: _busy ? null : _apply),
        ],
      ),
    );
  }
}

/// On a running program's section in Routines, for a Pro lifter whose
/// cycle is done (every deload day done since the last raise): the next
/// cycle's training maxes, a tap away. Nothing for anyone else.
class CycleDoneCard extends StatelessWidget {
  const CycleDoneCard({super.key, required this.program});
  final Program program;

  @override
  Widget build(BuildContext context) {
    final isPro = context.select<ProController, bool>((p) => p.isPro);
    if (!isPro || !program.isActive) return const SizedBox.shrink();
    final store = context.watch<RoutineStore>();
    final history = context.watch<HistoryStore>();
    final training = context.watch<TrainingProfile>();
    final done = TrainingMaxRaise.cycleDone(
      routines: store.routinesIn(program.id),
      itemsFor: store.itemsFor,
      sessions: history.sessions,
      since: training.trainingMaxRaisedAt(program.id) ?? program.startedAt,
    );
    if (!done) return const SizedBox.shrink();
    final p = context.palette;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: GlassPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Icon(Icons.trending_up_rounded, color: p.accent),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(tr('Cycle done'),
                    style: TextStyle(color: p.textPrimary, fontSize: 17, fontWeight: FontWeight.w700)),
              ),
            ]),
            const SizedBox(height: AppSpacing.xs),
            Text(
                tr('Raise your training maxes for the next one: about {0} on upper-body lifts, {1} on lower.', [
                  unit.format(TrainingMaxRaise.stepKg(false, unit)),
                  unit.format(TrainingMaxRaise.stepKg(true, unit)),
                ]),
                style: TextStyle(color: p.textSecondary, height: 1.35)),
            const SizedBox(height: AppSpacing.sm),
            GlassButton(
              label: tr('Review the training maxes'),
              icon: Icons.arrow_forward_rounded,
              expand: true,
              onPressed: () => openTrainingMaxRaise(context, program),
            ),
          ],
        ),
      ),
    );
  }
}
