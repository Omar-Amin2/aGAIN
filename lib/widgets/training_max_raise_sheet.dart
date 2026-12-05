import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/pro_features.dart';
import '../data/starter_programs.dart';
import '../l10n/l10n.dart';
import '../models/program.dart';
import '../models/routine.dart';
import '../services/upsell_policy.dart';
import 'pro_gate.dart';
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
import 'program_sheets.dart' show TrainingMaxSheet;

/// Whether [program] has lifts with a training max (5/3/1's four).
bool usesTrainingMax(BuildContext context, Program program, {bool listen = false}) {
  final store = listen ? context.watch<RoutineStore>() : context.read<RoutineStore>();
  return store
      .routinesIn(program.id)
      .any((r) => store.itemsFor(r.id).any((i) => i.setPlan?.usesTrainingMax ?? false));
}

/// The next cycle's training maxes for [program] (Pro's periodized blocks),
/// from its ⋯ in Routines: the sheet with Pro, the Pro screen without.
Future<void> openTrainingMaxRaise(BuildContext context, Program program) async {
  if (!context.read<ProController>().isPro) {
    await ProGate.open(context, from: UpsellPlace.routines, feature: ProFeature.periodizedBlocks);
    return;
  }
  return _raise(context, program);
}

/// Pro's raise sheet itself, for a Pro lifter: nothing on its way opens Pro,
/// so the summary (where upsells never show) reaches it through
/// [reviewTrainingMaxes], and pro_gate_test's scan can tell.
Future<void> _raise(BuildContext context, Program program) async {
  final store = context.read<RoutineStore>();
  final history = context.read<HistoryStore>();
  final library = context.read<LibraryStore>();
  final lifts = TrainingMaxRaise.propose(
    routines: store.routinesIn(program.id),
    itemsFor: store.itemsFor,
    sessions: history.sessions,
    setsBySession: history.setsBySession,
    findExercise: library.find,
    unit: context.read<SettingsController>().workoutUnit,
    // The cycle's "+" sets, as cycleDone counts the cycle.
    since: context.read<TrainingProfile>().trainingMaxRaisedAt(program.id) ?? program.startedAt,
  );
  if (lifts.isEmpty) return;
  await showGlassSheet<void>(context, builder: (_) => _RaiseSheet(program: program, lifts: lifts));
}

/// The next cycle's training maxes for [program] from a done cycle (the
/// summary's [CycleDoneLine], F253): Pro's raise sheet with Pro, or for a
/// free lifter the training max sheet that started the program (a starter
/// program's or the lifter's own), with this cycle's maxes to raise by
/// hand. The raise worked out for them stays Pro's (decisions.md, "Free
/// 5/3/1 is unchanged"), and the Pro screen never opens from here: the
/// summary is a place upsells never show (D1).
Future<void> reviewTrainingMaxes(BuildContext context, Program program) async {
  if (context.read<ProController>().isPro) return _raise(context, program);
  return _maxesByHand(context, program, nextCycle: true);
}

/// A free lifter's training maxes for [program], from its ⋯ in Routines
/// (F253): the same sheet, the current maxes in it, so all of them change
/// in one go rather than day by day in the builder. Setting a max by hand
/// is free; the raise worked out from the "+" sets is Pro's (decisions.md
/// p8d). A max changed starts the next cycle, as one changed in the
/// builder does.
Future<void> editTrainingMaxes(BuildContext context, Program program) =>
    _maxesByHand(context, program, nextCycle: false);

Future<void> _maxesByHand(BuildContext context, Program program, {required bool nextCycle}) async {
  final template = StarterPrograms.byId(program.templateId);
  final store = context.read<RoutineStore>();
  final training = context.read<TrainingProfile>();
  final unit = context.read<SettingsController>().workoutUnit;
  // This cycle's maxes, the highest where the days differ.
  final current = <String, double>{};
  for (final r in store.routinesIn(program.id)) {
    for (final i in store.itemsFor(r.id)) {
      if ((i.setPlan?.usesTrainingMax ?? false) && i.trainingMaxKg != null) {
        current[i.exerciseId] = [current[i.exerciseId] ?? 0, i.trainingMaxKg!].reduce((a, b) => a > b ? a : b);
      }
    }
  }
  if (current.isEmpty) return;
  final given = await showGlassSheet<Map<String, double>>(
    context,
    builder: (_) => TrainingMaxSheet(
        template: template,
        unit: unit,
        suggested: current,
        lifts: [...current.keys],
        nextCycle: nextCycle,
        edit: !nextCycle),
  );
  if (given == null || !context.mounted) return;
  try {
    final changes =
        TrainingMaxRaise.apply(routines: store.routinesIn(program.id), itemsFor: store.itemsFor, lifts: given);
    for (final MapEntry(key: routine, value: items) in changes.entries) {
      await store.save(routine, items);
    }
    // Saved unchanged from the ⋯, the cycle goes on; the next cycle's
    // sheet starts one either way, as Keep these maxes does.
    if (nextCycle || changes.isNotEmpty) await training.markTrainingMaxRaised(program.id);
  } catch (e) {
    debugPrint('Training maxes not saved: $e');
    if (context.mounted) showSnack(context, tr('Couldn\'t save the training maxes. Try again.'));
  }
}

/// On a workout's summary, when it was the deload day of the running
/// program that ended a cycle (every deload day done since the last raise,
/// or since the cycle before ended): the
/// step that makes 5/3/1 progress, where the lifter is when the app knows,
/// on their way back to Home and the next W1 (F253). A line in the Targets
/// line's style, not a card, so it takes no NudgeQueue turn. Review opens
/// [reviewTrainingMaxes]; Keep these maxes starts the next cycle on them.
class CycleDoneLine extends StatelessWidget {
  const CycleDoneLine({super.key, required this.routineId, required this.sessionId});

  /// The finished workout's routine.
  final String? routineId;

  /// The finished workout: the line is on the one that ended the cycle
  /// ([TrainingMaxRaise.lastCycleEnd]), not on each deload day after it.
  final String sessionId;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<RoutineStore>();
    final program = store.activeProgram;
    if (routineId == null || program == null) return const SizedBox.shrink();
    final days = store.routinesIn(program.id);
    if (!TrainingMaxRaise.deloadDays(days, store.itemsFor).any((r) => r.id == routineId)) {
      return const SizedBox.shrink();
    }
    final history = context.watch<HistoryStore>();
    final training = context.watch<TrainingProfile>();
    final end = TrainingMaxRaise.lastCycleEnd(
      routines: days,
      itemsFor: store.itemsFor,
      sessions: history.sessions,
      since: training.trainingMaxRaisedAt(program.id) ?? program.startedAt,
    );
    if (end?.id != sessionId) return const SizedBox.shrink();
    final p = context.palette;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.workoutUnit);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xl),
      child: GlassPanel(
        radius: AppRadii.md,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Icon(Icons.trending_up_rounded, size: 20, color: p.accent),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(tr('Cycle done'), style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700)),
                ),
              ),
            ]),
            const SizedBox(height: AppSpacing.xs),
            Text(
                tr('Raise your training maxes for the next one: about {0} on upper-body lifts, {1} on lower.',
                    [for (final lower in [false, true]) unit.format(TrainingMaxRaise.stepKg(lower, unit))]),
                style: TextStyle(color: p.textSecondary, height: 1.35)),
            const SizedBox(height: AppSpacing.xs),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              spacing: AppSpacing.sm,
              overflowSpacing: AppSpacing.xs,
              overflowAlignment: OverflowBarAlignment.end,
              children: [
                TextButton(
                  onPressed: () => training.markTrainingMaxRaised(program.id),
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  child: Text(tr('Keep these maxes'), style: TextStyle(color: p.textSecondary)),
                ),
                TextButton(
                  onPressed: () => reviewTrainingMaxes(context, program),
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  child: Text(tr('Review the training maxes'),
                      style: TextStyle(color: p.accentText, fontWeight: FontWeight.w800)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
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
    final unit = context.select<SettingsController, WeightUnit>((s) => s.workoutUnit);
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

/// On a running program's section in Routines, for a Pro lifter, when
/// Home's Up next says Cycle done ([cycleJustDone]): the next cycle's
/// training maxes, a tap away. Once a cycle, as Home's line and the
/// summary's: a lifter who never raises doesn't see it from the first
/// cycle on for good, and it goes once the next cycle is past its first
/// week on the maxes it had. Nothing for anyone else.
class CycleDoneCard extends StatelessWidget {
  const CycleDoneCard({super.key, required this.program, this.upNext});
  final Program program;

  /// The routine Home's Up next offers (`offeredNext`), as Routines marks it.
  final Routine? upNext;

  @override
  Widget build(BuildContext context) {
    final isPro = context.select<ProController, bool>((p) => p.isPro);
    if (!isPro || !program.isActive || !cycleJustDone(context, program, upNext)) return const SizedBox.shrink();
    final p = context.palette;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.workoutUnit);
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

/// Whether [next] (Up next) is a first-week day of [program] after a cycle
/// of it ended ([TrainingMaxRaise.lastCycleEnd]) and no training max has
/// changed since: when Home's line and Routines' card say Cycle done. The
/// first week is as many days as the deload week has (5/3/1's four W1
/// days), so a program without training maxes has none.
bool cycleJustDone(BuildContext context, Program program, Routine? next) {
  if (next == null || next.programId != program.id) return false;
  final store = context.watch<RoutineStore>();
  final days = store.routinesIn(program.id);
  final deload = TrainingMaxRaise.deloadDays(days, store.itemsFor);
  final day = days.indexWhere((r) => r.id == next.id);
  if (day < 0 || day >= deload.length || deload.any((r) => r.id == next.id)) return false;
  final history = context.watch<HistoryStore>();
  final training = context.watch<TrainingProfile>();
  return TrainingMaxRaise.lastCycleEnd(
        routines: days,
        itemsFor: store.itemsFor,
        sessions: history.sessions,
        since: training.trainingMaxRaisedAt(program.id) ?? program.startedAt,
      ) !=
      null;
}

/// On Home's Up next, under its "5/3/1 · workout 1 of 16", while [routine]
/// is a first-week day of the running program, a cycle of it has ended
/// ([TrainingMaxRaise.lastCycleEnd]) and no training max has changed since
/// (a raise, Keep these maxes, either sheet or a max changed in the
/// builder starts the next cycle): "Cycle done: raise your training maxes",
/// which opens [reviewTrainingMaxes]. The lifter who goes Summary › Home ›
/// Start never sees Routines (F253). A line, not a card, so it takes no
/// NudgeQueue turn.
class CycleDoneHint extends StatelessWidget {
  const CycleDoneHint({super.key, required this.routine});

  /// Up next's routine.
  final Routine routine;

  @override
  Widget build(BuildContext context) {
    final program = context.watch<RoutineStore>().activeProgram;
    if (program == null || !cycleJustDone(context, program, routine)) return const SizedBox.shrink();
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: InkWell(
        onTap: () => reviewTrainingMaxes(context, program),
        borderRadius: BorderRadius.circular(AppRadii.sm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(children: [
            Icon(Icons.trending_up_rounded, size: 18, color: p.accent),
            const SizedBox(width: AppSpacing.sm),
            Flexible(
              child: Text(tr('Cycle done: raise your training maxes'),
                  style: TextStyle(color: p.accentText, fontSize: 13, fontWeight: FontWeight.w700)),
            ),
            Icon(Icons.chevron_right_rounded, size: 18, color: p.accentText),
          ]),
        ),
      ),
    );
  }
}
