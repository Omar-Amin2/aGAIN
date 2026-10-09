import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../config/level_presets.dart';
import '../config/rest_limits.dart';
import '../data/summary_bands.dart';
import '../models/rest_plan.dart';
import '../models/routine.dart';
import '../models/routine_exercise.dart';
import '../models/workout_session.dart';
import '../services/routine_change_set.dart';
import '../services/workout_summary.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import '../widgets/buttons.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/rest_alert_cards.dart';
import '../widgets/save_as_routine.dart';
import '../widgets/session/pr_chip.dart';
import '../widgets/session/pr_toast.dart';
import '../widgets/session_tile.dart';

/// The workout summary (roadmap P3 item 7, Lab 2's result screen): it takes
/// the finished workout's place, so Back and Done both go Home.
///
/// Route `'/workout-summary'` (`AppRoutes.workoutSummary`), arguments
/// `{'sessionId': id}`, plus `'plan'` ([SessionPlan]) from the workout
/// screen for the routine's change set ([WorkoutSummaryScreen.arguments]).
/// It reads the workout from the stores when it opens and keeps no
/// controller: the workout screen is gone by then.
///
/// Top to bottom: the workout's number and name, the score with its band
/// (routines only, and not for Advanced lifters, whose deloads and planned
/// light days a completion score would misjudge: `LevelDefaults.summaryScore`,
/// roadmap §4.3), duration · sets · volume against the last time, the
/// records (one per exercise), then the routine's change set or, for a
/// freeform workout, "Save as routine", and last, once, the card about
/// rest alerts that came late during a workout ([LateRestAlertsCard], a
/// nudge: never in the workout itself). Done stays at the bottom.
class WorkoutSummaryScreen extends StatefulWidget {
  const WorkoutSummaryScreen({super.key});

  static const routeName = '/workout-summary';

  /// The route arguments for the summary of workout [sessionId]. [plan] is
  /// the workout's tables at the finish (see [SessionPlan]).
  static Map<String, Object> arguments(String sessionId, {SessionPlan? plan}) =>
      <String, Object>{'sessionId': sessionId, 'plan': ?plan};

  @override
  State<WorkoutSummaryScreen> createState() => _WorkoutSummaryScreenState();
}

class _WorkoutSummaryScreenState extends State<WorkoutSummaryScreen> {
  bool _ready = false;
  WorkoutSummary? _summary;
  RoutineChangeSet? _changes;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    _ready = true;
    // Worked out once: applying the change set mustn't move the score it
    // was offered under.
    final args = ModalRoute.of(context)?.settings.arguments;
    final map = args is Map ? args : const {};
    final id = map['sessionId'];
    final plan = map['plan'];
    if (id is! String) return;
    final history = context.read<HistoryStore>();
    final routines = context.read<RoutineStore>();
    final session = history.sessionById(id);
    if (session == null) return;
    final sets = history.setsFor(id);
    final routine = routines.find(session.routineId);
    final items = routine == null ? const <RoutineExercise>[] : routines.itemsFor(routine.id);
    _summary = WorkoutSummary.build(
      session: session,
      sets: sets,
      items: [...items],
      history: history.sessions,
      setsBySession: history.setsBySession,
    );
    if (routine != null) {
      final library = context.read<LibraryStore>();
      final training = context.read<TrainingProfile>();
      final changes = RoutineChangeSet.compute(
        routine: routine,
        items: [...items],
        sets: sets,
        plan: plan is SessionPlan ? plan : null,
        restFor: (exerciseId) => training.restFor(library.find(exerciseId)),
      );
      if (!changes.isEmpty) _changes = changes;
    }
  }

  /// Lab 2's restart: back to Home, with everything above it closed.
  void _done() => Navigator.of(context).popUntil(ModalRoute.withName('/'));

  @override
  Widget build(BuildContext context) {
    final summary = _summary;
    final banded = context.select<TrainingProfile, bool>(
        (t) => LevelPresets.defaultsFor(t.effectiveLevel).summaryScore);
    return GlassScaffold(
      // Not a lazy list: the cards keep their state (a routine saved, the
      // changes ticked) however far they scroll away.
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: summary == null
              ? const [_Headline(title: 'Workout saved', subtitle: null, number: null)]
              : [
                  _Headline(
                    title: sessionTitle(context, summary.session),
                    subtitle: DateFormat('EEEE, MMM d · h:mm a').format(summary.session.date),
                    number: summary.workoutNumber,
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  if (summary.score != null && banded) ...[
                    _ScoreHero(score: summary.score!),
                    const SizedBox(height: AppSpacing.md),
                  ],
                  _Stats(summary: summary),
                  if (summary.records.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.xl),
                    _Records(records: summary.records),
                  ],
                  if (_changes != null) ...[
                    const SizedBox(height: AppSpacing.xl),
                    _ChangeSetCard(changes: _changes!),
                  ],
                  if (summary.isFreeform) ...[
                    const SizedBox(height: AppSpacing.xl),
                    _SaveAsRoutineCard(session: summary.session),
                  ],
                  const LateRestAlertsCard(),
                ],
        ),
      ),
      bottom: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.sm,
          AppSpacing.lg,
          AppSpacing.md,
        ),
        child: PrimaryButton(label: 'Done', icon: Icons.check_rounded, onPressed: _done),
      ),
    );
  }
}

/// "Workout #12", the workout's name and when it was.
class _Headline extends StatelessWidget {
  const _Headline({required this.title, required this.subtitle, required this.number});

  final String title;
  final String? subtitle;
  final int? number;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      header: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (number != null)
            Text(
              'Workout #$number',
              style: TextStyle(color: p.accentText, fontWeight: FontWeight.w700, fontSize: 14),
            ),
          Text(title, style: AppType.title(32, color: p.textPrimary)),
          if (subtitle != null) Text(subtitle!, style: TextStyle(color: p.textSecondary)),
        ],
      ),
    );
  }
}

/// The score, sized from the screen's height, its band, and the scale of
/// every band ([summaryBands], rendered with `...map`).
class _ScoreHero extends StatelessWidget {
  const _ScoreHero({required this.score});

  final WorkoutScore score;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final band = summaryBandFor(score.score);
    final size = (MediaQuery.sizeOf(context).height * 0.12).clamp(56.0, 120.0);
    final sets = '${score.done} of ${plural(score.planned, 'planned set')}';
    return GlassPanel(
      strong: true,
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            label: 'Score ${score.score} percent. ${bandLabel(band)}. $sets done.',
            excludeSemantics: true,
            child: Column(
              children: [
                // Sized from the screen's height (Lab 2's MediaQuery
                // fraction), not scaled again with the text: at 200% it would
                // fill the screen.
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '${score.score}%',
                    textScaler: TextScaler.noScaling,
                    style: AppType.numeral(size, color: p.accentText),
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  bandLabel(band),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700, fontSize: 18),
                ),
                Text(
                  '$sets done',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: p.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          ExcludeSemantics(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ...summaryBands.map((b) {
                  final active = identical(b, band);
                  return Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: Column(
                        children: [
                          Container(
                            height: 6,
                            decoration: BoxDecoration(
                              color: active ? p.accentLarge : p.glassBorder,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            b['range'] as String,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              color: active ? p.accentText : p.textSecondary,
                              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Duration, sets, and volume against the last time this routine was done.
class _Stats extends StatelessWidget {
  const _Stats({required this.summary});

  final WorkoutSummary summary;

  @override
  Widget build(BuildContext context) {
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final change = summary.volumeChangePercent;
    final vsLast = change == null
        ? null
        : change == 0
        ? 'Same as last time'
        : '${change > 0 ? '+' : '−'}${change.abs()}% vs last time';
    // Three tiles side by side while their words fit; one under another
    // for large text, so "Duration" never breaks mid-word.
    final wide = MediaQuery.textScalerOf(context).scale(10) > 13.5;
    final stats = [
      _Stat(
        icon: Icons.timer_outlined,
        value: formatWorkoutLength(summary.session.durationSeconds),
        label: 'Duration',
        wide: wide,
      ),
      _Stat(
        icon: Icons.format_list_numbered_rounded,
        value: '${summary.sets}',
        label: 'Sets',
        wide: wide,
      ),
      _Stat(
        icon: Icons.fitness_center_rounded,
        value: formatCompact(unit.fromKg(summary.volume)),
        label: 'Volume (${unit.label})',
        note: vsLast,
        wide: wide,
      ),
    ];
    if (wide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, s) in stats.indexed) ...[
            if (i > 0) const SizedBox(height: AppSpacing.sm),
            s,
          ],
        ],
      );
    }
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, s) in stats.indexed) ...[
            if (i > 0) const SizedBox(width: AppSpacing.sm),
            Expanded(child: s),
          ],
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.icon,
    required this.value,
    required this.label,
    this.note,
    this.wide = false,
  });

  final IconData icon;
  final String value;
  final String label;

  /// A line under the label ("+4% vs last time").
  final String? note;

  /// One full-width line (large text): label at the start, value at the end.
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final number = Text(value, style: AppType.numeral(28, color: p.textPrimary));
    final words = [
      Text(label, style: TextStyle(color: p.textSecondary, fontSize: 12)),
      if (note != null)
        Text(
          note!,
          style: TextStyle(color: p.textPrimary, fontSize: 12, fontWeight: FontWeight.w600),
        ),
    ];
    return GlassPanel(
      radius: AppRadii.md,
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Semantics(
        label: '$label: $value${note == null ? '' : ', $note'}',
        excludeSemantics: true,
        child: wide
            ? Row(
                children: [
                  Icon(icon, size: 18, color: p.textSecondary),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: words),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  number,
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, size: 18, color: p.textSecondary),
                  const SizedBox(height: AppSpacing.xs),
                  FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: number),
                  ...words,
                ],
              ),
      ),
    );
  }
}

/// One personal record per exercise, each with Hevy's medal.
class _Records extends StatelessWidget {
  const _Records({required this.records});

  final List<ExerciseRecord> records;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final library = context.watch<LibraryStore>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(
          records.length == 1 ? 'Personal record' : '${records.length} personal records',
        ),
        for (final r in records) ...[
          const SizedBox(height: AppSpacing.sm),
          GlassPanel(
            radius: AppRadii.md,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md, vertical: AppSpacing.md),
            child: Semantics(
              label:
                  'Personal record, ${library.find(r.exerciseId)?.name ?? 'Exercise'}: '
                  '${spokenRecord(r.hit, unit)}${r.others > 0 ? ', and ${plural(r.others, 'more record')}' : ''}',
              excludeSemantics: true,
              child: Row(
                children: [
                  const PrMedal(size: 28),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          library.find(r.exerciseId)?.name ?? 'Exercise',
                          style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700),
                        ),
                        Text(
                          '${prRecordText(r.hit, unit)}${r.others > 0 ? ' · +${r.others} more' : ''}',
                          style: TextStyle(
                            color: p.recordText,
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

enum _ChangeSetState { open, saving, updated, kept }

/// "Update Legs? 3 changes" (roadmap P3 item 8): Hevy's choice, Update or
/// Keep original, over a collapsed list of the changes as
/// `CheckboxListTile`s. The lifter's own edits start ticked, derived ones
/// (today's weight × reps) don't. Shown once: the workout is never offered
/// again.
class _ChangeSetCard extends StatefulWidget {
  const _ChangeSetCard({required this.changes});

  final RoutineChangeSet changes;

  @override
  State<_ChangeSetCard> createState() => _ChangeSetCardState();
}

class _ChangeSetCardState extends State<_ChangeSetCard> {
  late final Set<String> _selected = widget.changes.defaultSelection;
  _ChangeSetState _state = _ChangeSetState.open;
  int _saved = 0;
  String? _error;

  Routine get _routine => widget.changes.routine;

  Future<void> _update() async {
    if (_selected.isEmpty || _state != _ChangeSetState.open) return;
    final store = context.read<RoutineStore>();
    setState(() {
      _state = _ChangeSetState.saving;
      _error = null;
    });
    try {
      final note = await widget.changes.save(store, {..._selected});
      if (!mounted) return;
      setState(() {
        _saved = _selected.length;
        _state = _ChangeSetState.updated;
      });
      // The rest times had nowhere to go (the routine was edited).
      if (note != null) showSnack(context, note);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _state = _ChangeSetState.open;
        _error = 'Couldn\'t update ${_routine.name}. Please try again.';
      });
    }
  }

  /// "Bench Press: rest 2:00 (was 1:30)", or with per-set values and "→
  /// Next" when those changed: "Bench Press: rest 2:00 · 1 custom · then
  /// 2:30 (was 2:00)".
  String _describeRest(String ex, RoutineChange c, String Function(int) rest) {
    final from = c.fromRest;
    final to = c.toRest;
    if (from == null || to == null || from.withSet(1, to.defaultSeconds) == to) {
      return '$ex: rest ${rest(c.to!)} (was ${rest(c.from!)})';
    }
    String plan(RestPlan p) {
      final custom = p.customCount(RestLimits.max);
      final next = p.nextSeconds;
      return [
        rest(p.defaultSeconds),
        if (custom > 0) '$custom custom',
        if (next != null) 'then ${rest(next)}',
      ].join(' · ');
    }

    return '$ex: rest ${plan(to)} (was ${plan(from)})';
  }

  /// "Back Squat: 4 sets (was 3)". Words, not an arrow: the app's font
  /// has no arrow glyph, and a screen reader reads it as written.
  String _describe(RoutineChange c, String Function(String) name, WeightUnit unit) {
    final ex = name(c.exerciseId);
    String load(int reps, double kg) => '$reps × ${unit.format(kg)}';
    String rest(int s) => s == 0 ? 'off' : formatDuration(s);
    return switch (c.kind) {
      RoutineChangeKind.added => () {
        final a = c.added!;
        return 'Add $ex: ${a.targetSets} × ${a.targetReps} · ${unit.format(a.targetWeight)}';
      }(),
      RoutineChangeKind.setCount => '$ex: ${plural(c.to!, 'set')} (was ${c.from})',
      RoutineChangeKind.warmups => '$ex: ${plural(c.to!, 'warm-up')} (was ${c.from})',
      RoutineChangeKind.target =>
        '$ex: ${load(c.toReps!, c.toWeightKg!)} (was ${load(c.fromReps!, c.fromWeightKg!)})',
      RoutineChangeKind.rest => _describeRest(ex, c, rest),
      RoutineChangeKind.order => 'Exercise order: ${c.order!.map(name).join(', ')}',
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final library = context.watch<LibraryStore>();
    String name(String id) => library.find(id)?.name ?? 'Exercise';
    final changes = widget.changes.changes;

    if (_state == _ChangeSetState.updated || _state == _ChangeSetState.kept) {
      final updated = _state == _ChangeSetState.updated;
      return GlassPanel(
        radius: AppRadii.md,
        child: Semantics(
          liveRegion: true,
          child: Row(
            children: [
              Icon(
                updated ? Icons.check_circle_rounded : Icons.bookmark_rounded,
                color: updated ? p.successText : p.textSecondary,
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Text(
                  updated
                      ? '${_routine.name} updated · ${plural(_saved, 'change')} saved'
                      : '${_routine.name} kept as it was',
                  style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final saving = _state == _ChangeSetState.saving;
    return GlassPanel(
      radius: AppRadii.md,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.xs,
        AppSpacing.lg,
        AppSpacing.md,
      ),
      // The tiles' ink paints on this, above the glass.
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Theme(
              // No divider lines on glass.
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: EdgeInsets.zero,
                iconColor: p.textPrimary,
                collapsedIconColor: p.textPrimary,
                title: Text(
                  'Update ${_routine.name}?',
                  style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700, fontSize: 17),
                ),
                subtitle: Text(
                  '${plural(changes.length, 'change')} · ${_selected.length} selected · Details',
                  style: TextStyle(color: p.textSecondary),
                ),
                children: [
                  ...changes.map(
                    (c) => CheckboxListTile(
                      value: _selected.contains(c.id),
                      onChanged: saving
                          ? null
                          : (on) => setState(() {
                              if (on ?? false) {
                                _selected.add(c.id);
                              } else {
                                _selected.remove(c.id);
                              }
                            }),
                      controlAffinity: ListTileControlAffinity.leading,
                      contentPadding: EdgeInsets.zero,
                      // P2's checkbox theme: the selection edge, which reads on
                      // chalk where the plate yellow is 1.6:1.
                      title: Text(_describe(c, name, unit), style: TextStyle(color: p.textPrimary)),
                      subtitle: Text(
                        c.explicit ? 'Changed in this workout' : 'Most of today\'s sets',
                        style: TextStyle(color: p.textSecondary, fontSize: 13),
                      ),
                    ),
                  ),
                  for (final s in widget.changes.skipped)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                      child: Row(
                        children: [
                          // Lined up with the checkboxes' column.
                          SizedBox(
                            width: 48,
                            child: Icon(
                              Icons.remove_circle_outline_rounded,
                              size: 20,
                              color: p.textSecondary,
                            ),
                          ),
                          Expanded(
                            child: Text(
                              '${name(s.exerciseId)} skipped · stays in the routine',
                              style: TextStyle(color: p.textSecondary),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            if (_error != null) ...[InlineError(_error!), const SizedBox(height: AppSpacing.sm)],
            OverflowBar(
              alignment: MainAxisAlignment.end,
              spacing: AppSpacing.sm,
              overflowSpacing: AppSpacing.sm,
              overflowAlignment: OverflowBarAlignment.end,
              children: [
                TextButton(
                  onPressed: saving ? null : () => setState(() => _state = _ChangeSetState.kept),
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  child: Text('Keep original', style: TextStyle(color: p.textSecondary)),
                ),
                FilledButton.tonal(
                  onPressed: saving || _selected.isEmpty ? null : _update,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    backgroundColor: p.glassFillStrong,
                    foregroundColor: p.textPrimary,
                    side: BorderSide(color: p.controlBorder),
                  ),
                  child: Text(
                    'Update ${_routine.name}',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// "Save as routine" for a freeform workout; once saved, says so.
class _SaveAsRoutineCard extends StatefulWidget {
  const _SaveAsRoutineCard({required this.session});

  final WorkoutSession session;

  @override
  State<_SaveAsRoutineCard> createState() => _SaveAsRoutineCardState();
}

class _SaveAsRoutineCardState extends State<_SaveAsRoutineCard> {
  Routine? _saved;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final saved = _saved;
    return GlassPanel(
      radius: AppRadii.md,
      child: saved == null
          ? SaveAsRoutineForm(session: widget.session, onSaved: (r) => setState(() => _saved = r))
          : Semantics(
              liveRegion: true,
              child: Row(
                children: [
                  Icon(Icons.check_circle_rounded, color: p.successText),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Text(
                      'Saved as routine “${saved.name}”',
                      style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
