import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../app_routes.dart';
import '../config/app_info.dart';
import '../db/repositories/session_repository.dart';
import '../data/form_cues.dart';
import '../models/exercise.dart';
import '../models/exercise_tracking.dart';
import '../models/feature.dart';
import '../models/muscle.dart';
import '../models/routine.dart';
import '../models/routine_exercise.dart';
import '../services/live_activity_service.dart';
import '../services/next_time.dart';
import '../services/photo_service.dart';
import '../services/pr_service.dart';
import '../services/progression_service.dart' show ProgressionSettings;
import '../services/session_planner.dart';
import '../services/stats/exercise_stats.dart';
import '../services/stats/volume_rules.dart';
import '../services/stats_service.dart' show RepMaxRow;
import '../services/upsell_policy.dart';
import '../state/active_session_controller.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/live_workout.dart';
import '../state/pro_controller.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/set_format.dart';
import '../utils/units.dart';
import '../widgets/adaptive.dart';
import '../widgets/barbell.dart';
import '../widgets/buttons.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/custom_exercise_actions.dart';
import '../widgets/exercise_demo.dart';
import '../widgets/favorite_button.dart';
import '../widgets/feature_gate.dart';
import '../widgets/glass.dart';
import '../widgets/muscle_map.dart';
import '../widgets/next_time_list.dart';
import '../widgets/pro_gate.dart';
import '../widgets/session_tile.dart';
import '../widgets/undo_snack.dart';
import '../widgets/volume_context.dart';
import '../utils/date_grouping.dart' show clockTime;
import '../l10n/l10n.dart';
import 'settings_screen.dart' show SettingsGroup, SettingsScreen;
import 'form_check_screen.dart';

/// The exercise detail's tabs (hevy-reference H18).
enum ExerciseDetailTab {
  summary('Summary'),
  history('History'),
  howTo('How to');

  const ExerciseDetailTab(this._label);
  final String _label;
  String get label => tr(_label);
}

/// Opens [exercise]'s detail ([AppRoutes.exerciseDetail]) on [tab].
///
/// Opened from a workout, the routine builder, or while a minimised
/// workout holds the exercise, its menu leaves out Merge and Delete
/// (logging.md §13.2): those screens keep its id until they are done.
Future<void> openExerciseDetail(
  BuildContext context,
  Exercise exercise, {
  ExerciseDetailTab tab = ExerciseDetailTab.summary,
}) {
  final inWorkout = context.read<ActiveSessionController?>() != null ||
      (context.read<LiveWorkout?>()?.holds(exercise.id) ?? false);
  final holder = inWorkout ? ExerciseHolder.workout : ExerciseHolderScope.of(context);
  return Navigator.of(context).pushNamed(
    AppRoutes.exerciseDetail,
    arguments: {'exerciseId': exercise.id, 'tab': tab, 'holder': ?holder},
  );
}

/// Everything about one exercise, as Hevy's exercise page (H18, logging.md
/// §18): **Summary** (the demo frames, its muscles, a chart of a metric
/// over 3M / 1Y / All, its personal records and the rep-max "Set records"
/// to 20 reps; once it has sets, the chart and records lead),
/// **History** (each workout with it and its sets) and **How to** (the demo
/// frames, the steps and form tips, then the lifter's own setup: single
/// side, notes, how its volume counts and a machine photo, which the
/// details sheet held before). Every range and record is free.
///
/// The bar holds the ★ and, for an exercise the lifter made, its ⋮ (Edit,
/// Merge, Hide, Delete). It opens from the library and the picker (ⓘ),
/// Trends' records, History's workout sheet (an exercise's heading, on
/// Summary), and in a workout from the card's name (Summary) or its
/// thumbnail (How to).
class ExerciseDetailScreen extends StatefulWidget {
  const ExerciseDetailScreen({
    super.key,
    required this.exerciseId,
    this.initialTab = ExerciseDetailTab.summary,
    this.holder,
  });

  /// The route's arguments: `{'exerciseId': String, 'tab':
  /// ExerciseDetailTab?, 'holder': ExerciseHolder?}`.
  factory ExerciseDetailScreen.fromArguments(Map<Object?, Object?> args) => ExerciseDetailScreen(
        exerciseId: args['exerciseId'] as String,
        initialTab: args['tab'] as ExerciseDetailTab? ?? ExerciseDetailTab.summary,
        holder: args['holder'] as ExerciseHolder?,
      );

  final String exerciseId;
  final ExerciseDetailTab initialTab;

  /// The screen it was opened from, when that screen holds the exercise.
  final ExerciseHolder? holder;

  @override
  State<ExerciseDetailScreen> createState() => _ExerciseDetailScreenState();
}

/// The page closing by its own ⋮ (Delete, Merge), which says so with a
/// message of its own: its tabs then add none as they go. A cleared
/// note's Undo, shown as How to closes, would replace the Delete's Undo,
/// which then deletes the exercise for good (the merge's review).
class _PageExit {
  bool byMenu = false;
}

class _ExerciseDetailScreenState extends State<ExerciseDetailScreen> {
  final _exit = _PageExit();

  @override
  Widget build(BuildContext context) {
    final holder = widget.holder;
    final exercise = context.select<LibraryStore, Exercise?>((l) => l.find(widget.exerciseId));
    if (exercise == null) {
      // Deleted or merged meanwhile (its menu pops the screen as it goes).
      return GlassScaffold(
        appBar: AppBar(title: Text(tr('Exercise'))),
        body: Center(child: Text(tr('This exercise is no longer in your library.'))),
      );
    }
    return DefaultTabController(
      length: ExerciseDetailTab.values.length,
      initialIndex: widget.initialTab.index,
      child: GlassScaffold(
        appBar: AppBar(
          title: Text(exercise.displayName),
          actions: [
            FavoriteButton(exercise: exercise),
            if (exercise.isCustom)
              CustomExerciseMenu(exercise: exercise, holder: holder, onClosingPage: () => _exit.byMenu = true),
            const SizedBox(width: AppSpacing.xs),
          ],
          bottom: TabBar(
            // Large text would clip three fixed tabs on a phone ("Summ…").
            isScrollable: isLargeText(context),
            tabAlignment: isLargeText(context) ? TabAlignment.start : null,
            tabs: [for (final t in ExerciseDetailTab.values) Tab(text: t.label, height: 48)],
          ),
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // What the ⋮ can't do here (or that it is hidden), on every tab
            // as the ⋮ is.
            if (exercise.isCustom)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                child: CustomExerciseNote(exercise: exercise, holder: holder),
              ),
            Expanded(
              child: TabBarView(
                children: [
                  _KeepAlive(
                    tab: ExerciseDetailTab.summary,
                    // Pro never comes up from a workout or the routine
                    // builder (roadmap §5.3).
                    child: _SummaryTab(exercise: exercise, upsell: holder == null),
                  ),
                  _KeepAlive(tab: ExerciseDetailTab.history, child: _HistoryTab(exercise: exercise)),
                  _KeepAlive(tab: ExerciseDetailTab.howTo, child: _HowToTab(exerciseId: exercise.id, exit: _exit)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Keeps a tab (its scroll, the chart's choices, the notes being typed)
/// while another tab shows, with its tickers off while none of it is in
/// view: Summary and How to each have a demo, and a kept tab's would
/// otherwise go on playing out of sight (a pack's video decoded twice at
/// once; the merge's review). [ExerciseDemo] pauses with them, and plays
/// again as the tab slides back in.
class _KeepAlive extends StatefulWidget {
  const _KeepAlive({required this.tab, required this.child});
  final ExerciseDetailTab tab;
  final Widget child;

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive> with AutomaticKeepAliveClientMixin {
  /// The tab bar's position: the tab shown, between two while it slides.
  Animation<double>? _position;
  bool _inView = true;

  @override
  bool get wantKeepAlive => true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = DefaultTabController.of(context).animation;
    if (identical(position, _position)) return;
    _position?.removeListener(_moved);
    _position = position?..addListener(_moved);
    _inView = _isInView;
  }

  @override
  void dispose() {
    _position?.removeListener(_moved);
    super.dispose();
  }

  bool get _isInView {
    final at = _position?.value;
    return at == null || (at - widget.tab.index).abs() < 1;
  }

  void _moved() {
    final inView = _isInView;
    if (inView != _inView) setState(() => _inView = inView);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return TickerMode(enabled: _inView, child: widget.child);
  }
}

/// [exercise]'s history as the screen reads it: finished workouts, volume
/// by the app's rules (body weight on the day, per-dumbbell weights twice).
ExerciseStats _statsOf(BuildContext context, Exercise exercise) {
  final history = context.watch<HistoryStore>();
  return ExerciseStats.of(
    exercise: exercise,
    sessions: history.sessions,
    setsBySession: history.setsBySession,
    rules: context.watchVolumeRules(),
  );
}

/// "Oct 1"; with the year when it isn't this year's.
String _short(DateTime d) =>
    d.year == clock.now().year ? DateFormat.MMMd().format(d) : DateFormat.yMMMd().format(d);

const _pagePadding = EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.xxl);

// ---------------------------------------------------------------------------
// Summary
// ---------------------------------------------------------------------------

class _SummaryTab extends StatefulWidget {
  const _SummaryTab({required this.exercise, required this.upsell});
  final Exercise exercise;

  /// Whether the chart's range may mention Pro ([ChartRangeControl]).
  final bool upsell;

  @override
  State<_SummaryTab> createState() => _SummaryTabState();
}

class _SummaryTabState extends State<_SummaryTab> {
  ExerciseMetric? _metric;
  ChartRange? _range;

  @override
  Widget build(BuildContext context) {
    final e = widget.exercise;
    final stats = _statsOf(context, e);
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    // Beginners see the simple charts (roadmap §4.3): no estimated maxes.
    final strength = context.feature(Feature.strengthCharts);
    final demo = hasDemoMedia(context, e);
    // Hevy's Summary leads with the demo (H18), then the muscles: while the
    // exercise is new to the lifter. Once it has sets, what they open the
    // page for comes first (the chart, records, Set records), the muscles
    // and the demo after them, rather than ~600 dp down; the header's
    // thumbnail is the picture at the top then.
    final leadWithDemo = demo && stats.isEmpty;
    final muscles = [
      if (e.hasMuscleData) ...[
        const SizedBox(height: AppSpacing.md),
        _MusclesPanel(exercise: e),
      ],
    ];
    return ListView(
      padding: _pagePadding,
      children: [
        // A pack's animation or video, else the frames; the steps are on
        // How to.
        if (leadWithDemo) ...[
          ExerciseDemo(exercise: e, showSteps: false),
          const SizedBox(height: AppSpacing.md),
        ],
        _Header(exercise: e, demoAbove: leadWithDemo),
        if (stats.isEmpty) ...[
          ...muscles,
          const SizedBox(height: AppSpacing.md),
          EmptyState(
            icon: Icons.show_chart_rounded,
            title: tr('No sets of it yet'),
            message: tr('Log {0} in a workout and its chart, records and set records show here.', [e.displayName]),
          ),
        ] else ...[
          const SizedBox(height: AppSpacing.md),
          _chart(context, stats, unit, strength),
          ..._records(context, stats, unit, strength),
          // P5b's suggestion for each routine with it (the merge of main
          // into p8ui): what its next workout there starts with, and why.
          _NextTimeSection(exercise: e),
          if (stats.repMaxes.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            _SetRecords(
              rows: [for (final r in stats.repMaxes) if (strength || !r.isEstimate) r],
              unit: unit,
              bodyweight: e.tracking.weightIsOptional,
            ),
          ],
          ...muscles,
          if (demo) ...[
            const SizedBox(height: AppSpacing.md),
            ExerciseDemo(exercise: e, showSteps: false),
          ],
        ],
      ],
    );
  }

  Widget _chart(BuildContext context, ExerciseStats stats, WeightUnit unit, bool strength) {
    final metrics = [
      for (final m in stats.metrics)
        if (strength || m != ExerciseMetric.e1rm) m,
    ];
    if (metrics.isEmpty) return const SizedBox.shrink();
    final metric = metrics.contains(_metric) ? _metric! : metrics.first;
    final now = clock.now();
    // The free 4 months, unless nothing was done in them; a year or all
    // time only with Pro once it is on sale (FreeCharts).
    final full = context.select<ProController, bool>((p) => p.allTimeCharts);
    final range = chartRangeFor(
        _range ??
            (ChartRange.fourMonths.includes(stats.sessions.first.session.date, now)
                ? ChartRange.fourMonths
                : ChartRange.all),
        full: full);
    final points = [
      for (final pt in stats.series(metric))
        if (range.includes(pt.date, now)) pt,
    ];
    return _ChartCard(
      tracking: stats.exercise.tracking,
      metric: metric,
      metrics: metrics,
      points: points,
      range: range,
      unit: unit,
      upsell: widget.upsell,
      edge: ChartEdge.since(
        stats.sessions.last.session.date,
        now: now,
        exerciseId: stats.exercise.id,
        exerciseName: stats.exercise.displayName,
      ),
      onMetric: (m) => setState(() => _metric = m),
      onRange: (r) => setState(() => _range = r),
    );
  }

  List<Widget> _records(BuildContext context, ExerciseStats stats, WeightUnit unit, bool strength) {
    final p = context.palette;
    final tracking = stats.exercise.tracking;
    final records = [
      for (final r in stats.records)
        if (strength || r.metric != ExerciseMetric.e1rm) r,
    ];
    if (records.isEmpty) return const [];
    return [
      SectionLabel(
        tr('Personal records'),
        trailing: IconButton(
          tooltip: tr('How records are counted'),
          icon: Icon(Icons.help_outline_rounded, color: p.textSecondary),
          onPressed: () => _explainRecords(context, stats.exercise, strength),
        ),
      ),
      GlassPanel(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: Column(
          children: [
            for (final r in records)
              MergeSemantics(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: 8),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 40),
                    child: Row(
                      children: [
                        // Hevy's medal, gold as the 15 kg plate.
                        ExcludeSemantics(
                          child: Icon(Icons.emoji_events_rounded, size: 20, color: p.recordText),
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(r.metric.recordLabel(tracking),
                                  style: const TextStyle(fontWeight: FontWeight.w600)),
                              Text(_short(r.date), style: TextStyle(color: p.textTertiary, fontSize: 12)),
                            ],
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Text(r.metric.format(r.value, unit), style: AppType.numeral(20)),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ];
  }

  /// The (?) beside Personal records: how they are counted, in a glass
  /// sheet (the app's explainers are sheets, as the suggestion's Why?, with
  /// UX round 1's close X).
  Future<void> _explainRecords(BuildContext context, Exercise e, bool strength) => showGlassSheet<void>(
        context,
        builder: (ctx) {
          final p = ctx.palette;
          final body = TextStyle(color: p.textSecondary, fontSize: 15, height: 1.4);
          final lines = [
            tr('Your best of each, and the day you first reached it. Working and failure sets count; warm-ups and drop sets don\'t.'),
            if (e.tracking.usesWeight)
              tr('Weights are as you logged them: per dumbbell, and for bodyweight work the weight you added.'),
            if (e.tracking.countsForVolume)
              tr('Session volume is reps × weight over the workout\'s sets, counting your body weight on the day where it is the load, and both dumbbells when the weight is per dumbbell.'),
            if (strength && e.tracking == ExerciseTracking.weightReps)
              tr('The estimated 1RM is the Epley formula: weight × (1 + reps ÷ 30), from your best set.'),
          ];
          return SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(tr('How records are counted'), style: Theme.of(ctx).textTheme.titleLarge),
                const SizedBox(height: 2),
                Text(e.displayName, style: TextStyle(color: p.textSecondary, fontSize: 13)),
                for (final line in lines) ...[
                  const SizedBox(height: AppSpacing.md),
                  Text(line, style: body),
                ],
                const SizedBox(height: AppSpacing.lg),
                PrimaryButton(label: tr('Got it'), onPressed: () => Navigator.pop(ctx)),
              ],
            ),
          );
        },
      );
}

/// "Next time" for [exercise] in each routine that has it (P5b's progression,
/// roadmap §4.7): what the routine's next workout suggests and why, in the
/// workout card's and the summary's words, by `SessionPlanner.load`, the read
/// a workout starts with. Only suggestions read from history are listed (a
/// first time says nothing new here), so an item whose rule is none, an
/// Intermediate's own routine before they opt in, or an item planned by
/// time list nothing, and the section is left out. Over a workout (the
/// card's name, the picker) it is left out too: there the next workout is
/// the one under way, whose card already shows its suggestion. So is a
/// routine with a workout under way elsewhere (minimised, or left open when
/// the app was closed): its next workout is that one.
///
/// Kept alive in the Summary's list, so scrolling it out of view and back
/// doesn't read the history again or make the page jump as it reappears.
class _NextTimeSection extends StatefulWidget {
  const _NextTimeSection({required this.exercise});
  final Exercise exercise;

  @override
  State<_NextTimeSection> createState() => _NextTimeSectionState();
}

class _NextTimeSectionState extends State<_NextTimeSection> with AutomaticKeepAliveClientMixin {
  /// What the entries were read for: the history, the routines' items, the
  /// exercise's progression inputs and the settings. A change reads them
  /// again.
  int? _readFor;
  Future<List<(Routine, NextTimeEntry)>>? _entries;

  /// Opened over the workout screen.
  late final bool _overWorkout;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _overWorkout = context.read<LiveWorkout?>()?.onScreen ?? false;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_overWorkout) return const SizedBox.shrink();
    final e = widget.exercise;
    final history = context.watch<HistoryStore>();
    final routines = context.watch<RoutineStore>();
    final training = context.watch<TrainingProfile>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.workoutUnit);
    final settings = training.progressionSettings(unit);
    // Routines with a workout under way: minimised (kept, as soon as it
    // is), or left open when the app was closed.
    final underWay = {
      for (final s in history.inProgress) ?s.routineId,
      ?context.read<LiveWorkout?>()?.keptRoutineId,
    };
    // Every item of the exercise in each routine: a routine with it twice
    // plans each copy on its own card (SessionPlanner.plan counts them).
    final items = <(Routine, RoutineExercise)>[
      for (final r in routines.routines)
        if (!underWay.contains(r.id))
          for (final item in [...routines.itemsFor(r.id)]
            ..sort((a, b) => a.orderInRoutine.compareTo(b.orderInRoutine)))
            if (item.exerciseId == e.id) (r, item),
    ];
    final key = Object.hash(
      identityHashCode(history.sessions),
      identityHashCode(history.setsBySession),
      Object.hashAll([
        for (final (r, i) in items)
          Object.hash(r.name, i.id, i.targetSets, i.targetReps, i.targetRepsMax, i.targetWeight, i.progression,
              i.targetRpe, i.targetDurationSeconds, i.setPlan),
      ]),
      // What the suggestion reads off the exercise: its step comes from the
      // equipment (and for a barbell whether it is lower body), its own
      // step, and how it is tracked. Edit… on this page changes them.
      Object.hash(e.equipmentType, e.stepEquipment, e.isLowerBody, e.weightStepKg, e.tracking),
      Object.hash(settings.level, settings.unit, settings.suggestOwnRoutines, settings.autoApply,
          settings.effortScale, settings.steps),
    );
    if (key != _readFor) {
      _readFor = key;
      _entries = items.isEmpty ? Future.value(const []) : _load(items, settings);
    }
    return FutureBuilder<List<(Routine, NextTimeEntry)>>(
      future: _entries,
      builder: (context, snapshot) {
        final entries = snapshot.data ?? const [];
        if (entries.isEmpty) return const SizedBox.shrink();
        // A routine with the exercise twice names each copy: "Push (2 of 2)".
        final copies = <String, int>{};
        for (final (r, _) in items) {
          copies.update(r.id, (n) => n + 1, ifAbsent: () => 1);
        }
        final routineOf = <String, String>{};
        final seen = <String, int>{};
        for (final (r, i) in items) {
          final n = seen.update(r.id, (k) => k + 1, ifAbsent: () => 1);
          routineOf[i.id] = copies[r.id]! > 1 ? tr('{0} ({1} of {2})', [r.name, n, copies[r.id]]) : r.name;
        }
        return Padding(
          padding: const EdgeInsets.only(top: AppSpacing.sm),
          child: NextTimeList(
            entries: [for (final (_, e) in entries) e],
            titleOf: (e) => routineOf[e.item.id] ?? widget.exercise.displayName,
            today: false,
          ),
        );
      },
    );
  }

  Future<List<(Routine, NextTimeEntry)>> _load(
      List<(Routine, RoutineExercise)> items, ProgressionSettings settings) async {
    try {
      final plans = await SessionPlanner.load(
        context.read<SessionRepository>(),
        items: [for (final (_, i) in items) i],
        library: context.read<LibraryStore>().byId,
        settings: settings,
        deloadDays: SessionPlanner.deloadDaysIn(context.read<RoutineStore>()),
      );
      return [
        for (final (r, i) in items)
          if (plans[i.id] case final plan? when plan.suggestion.basis.isNotEmpty)
            (r, NextTimeEntry(item: i, suggestion: plan.suggestion)),
      ];
    } catch (e) {
      // The page works without it, as a workout starts without suggestions.
      debugPrint('Exercise detail: next time not read: $e');
      return const [];
    }
  }
}

/// The name, then its muscle group, equipment, level and how it is logged,
/// beside the exercise's thumbnail (UX round 1's [ExerciseThumb], as in
/// every list: its machine photo, its demo's still, or the muscle
/// pictogram). With the demo right above ([demoAbove]) the thumbnail shows
/// only when it is the lifter's machine photo, so the page never shows the
/// same frame twice.
class _Header extends StatelessWidget {
  const _Header({required this.exercise, this.demoAbove = false});
  final Exercise exercise;
  final bool demoAbove;

  /// Whether the header leads with [e]'s thumbnail.
  static bool showsThumb(BuildContext context, Exercise e, {required bool demoAbove}) =>
      !demoAbove ||
      resolveThumbnail(e, photos: Provider.of<PhotoService?>(context, listen: false)) is MachinePhotoThumbnail;

  @override
  Widget build(BuildContext context) {
    final e = exercise;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(e.displayName, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: AppSpacing.xs),
        Wrap(
          spacing: 10,
          runSpacing: 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            MuscleTag(e.muscleGroup),
            Text(e.displayEquipment, style: context.secondaryText),
            if (e.level case final level?)
              Text(tr(level[0].toUpperCase() + level.substring(1)), style: context.secondaryText),
            if (e.tracking != ExerciseTracking.weightReps)
              Text(e.tracking.label, style: context.secondaryText),
          ],
        ),
      ],
    );
    if (!showsThumb(context, e, demoAbove: demoAbove)) return text;
    return Row(
      children: [
        // The name is read beside it.
        ExerciseThumb(exercise: e, size: 56, excludeFromSemantics: true),
        const SizedBox(width: AppSpacing.md),
        Expanded(child: text),
      ],
    );
  }
}

/// The muscles it works on the front and back figures: the primary ones
/// solid, the others striped, and both named in words.
class _MusclesPanel extends StatelessWidget {
  const _MusclesPanel({required this.exercise});
  final Exercise exercise;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final primary = exercise.primaryMuscleList;
    final secondary = exercise.secondaryMuscleList;
    String names(List<Muscle> list) => list.map((m) => m.label).join(listComma);
    final lines = [
      if (primary.isNotEmpty) tr('Primary: {0}', [names(primary)]),
      if (secondary.isNotEmpty) tr('Secondary: {0}', [names(secondary)]),
    ];
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MuscleMap(
            shades: shadesForExercise(primary, secondary),
            height: 170,
            semanticLabel: tr('Muscles worked. {0}.', [lines.join('. ')]),
          ),
          const SizedBox(height: AppSpacing.md),
          // The map's label already reads them.
          ExcludeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final l in lines)
                  Text(l, style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600)),
                const SizedBox(height: AppSpacing.sm),
                MuscleMapLegend(items: [
                  if (primary.isNotEmpty) (MuscleShade.full, tr('Primary')),
                  if (secondary.isNotEmpty) (MuscleShade.light, tr('Secondary')),
                ]),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Hevy's summary chart: the latest value in range and its day (in the
/// accent), the change over the range, the line, the metric chips and 3M /
/// 1Y / All.
class _ChartCard extends StatelessWidget {
  const _ChartCard({
    required this.tracking,
    required this.metric,
    required this.metrics,
    required this.points,
    required this.range,
    required this.unit,
    required this.upsell,
    required this.onMetric,
    required this.onRange,
    this.edge,
  });

  final ExerciseTracking tracking;
  final ExerciseMetric metric;
  final List<ExerciseMetric> metrics;

  /// The metric's values in range, oldest first.
  final List<MetricPoint> points;
  final ChartRange range;
  final WeightUnit unit;
  final ValueChanged<ExerciseMetric> onMetric;
  final ValueChanged<ChartRange> onRange;

  /// Whether the range may mention Pro ([ChartRangeControl.place]).
  final bool upsell;

  /// The lift and how far back its history goes ([ChartRangeControl.edge]).
  final ChartEdge? edge;

  /// The chart's numbers in the lifter's unit: what is drawn.
  double _display(double v) => switch (metric.kind) {
        MetricKind.weight => unit.fromKg(v),
        MetricKind.distance => unit == WeightUnit.lb ? v / metersPerMile : v / 1000,
        _ => v,
      };

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final now = clock.now();
    final label = metric.chipLabel(tracking);
    final latest = points.lastOrNull;
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: TextStyle(color: p.textSecondary, fontWeight: FontWeight.w600)),
          const SizedBox(height: AppSpacing.xs),
          if (latest == null)
            SizedBox(
              height: SparkLine.minHeight,
              child: Center(
                child: Text(tr('No workouts with it in {0}.', [range.spoken]),
                    textAlign: TextAlign.center, style: context.secondaryText),
              ),
            )
          else ...[
            MergeSemantics(
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.end,
                spacing: AppSpacing.sm,
                children: [
                  Text(metric.format(latest.value, unit), style: AppType.numeral(32, color: p.textPrimary)),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(_short(latest.date),
                        style: TextStyle(color: p.accentText, fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
            Text(_changeLine(), style: context.secondaryText),
            const SizedBox(height: AppSpacing.md),
            // The same chart as Trends' 1RM ([RangedSparkLine]).
            RangedSparkLine(
              dates: [for (final pt in points) pt.date],
              values: [for (final pt in points) _display(pt.value)],
              range: range,
              now: now,
              formatDate: _short,
              semanticLabel: _spoken(label),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          if (metrics.length > 1)
            Semantics(
              container: true,
              label: tr('Chart'),
              explicitChildNodes: true,
              child: Wrap(
                spacing: AppSpacing.sm,
                children: [
                  for (final m in metrics)
                    GlassChip(label: m.chipLabel(tracking), selected: m == metric, onTap: () => onMetric(m)),
                ],
              ),
            ),
          const SizedBox(height: AppSpacing.sm),
          ChartRangeControl(
            selected: range,
            onChanged: onRange,
            place: upsell ? UpsellPlace.library : null,
            edge: edge,
          ),
        ],
      ),
    );
  }

  /// "+12.5 kg since Aug 10", or how many workouts the range holds.
  String _changeLine() {
    if (points.length == 1) return tr('One workout in {0}', [range.spoken]);
    final change = points.last.value - points.first.value;
    if (metric.format(change.abs(), unit) == metric.format(0, unit)) {
      return tr('No change since {0}', [_short(points.first.date)]);
    }
    final sign = change < 0 ? '−' : '+';
    return tr('{0}{1} since {2}', [sign, metric.format(change.abs(), unit), _short(points.first.date)]);
  }

  /// "Heaviest weight over the last 4 months, 6 workouts: from 80 kg on
  /// Aug 10 to 100 kg on Oct 7, best 100 kg".
  String _spoken(String label) {
    final values = [for (final pt in points) pt.value];
    final best = metric.lowerIsBetter
        ? values.reduce((a, b) => a < b ? a : b)
        : values.reduce((a, b) => a > b ? a : b);
    final first = points.first, last = points.last;
    return tr('{0} over {1}, {2}: from {3} on {4} to {5} on {6}, best {7}', [label, range.spoken, plural(points.length, 'workout'), metric.format(first.value, unit), _short(first.date), metric.format(last.value, unit), _short(last.date), metric.format(best, unit)]);
  }
}

/// Hevy's collapsible "Set records": the heaviest weight for at least 1 to
/// 20 reps (logging.md §18.1). A row no set reached yet is an estimate from
/// the best estimated 1RM, in grey and marked "est.".
class _SetRecords extends StatelessWidget {
  const _SetRecords({
    required this.rows,
    required this.unit,
    required this.bodyweight,
  });

  final List<RepMaxRow> rows;
  final WeightUnit unit;

  /// The weight is added weight: 0 is the body alone.
  final bool bodyweight;

  String _load(double kg) {
    if (bodyweight) return kg <= PrService.epsilonKg ? tr('Body weight') : '+${unit.format(kg)}';
    return unit.format(kg);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      padding: EdgeInsets.zero,
      radius: AppRadii.md,
      child: Material(
        type: MaterialType.transparency,
        child: ExpansionTile(
          title: Text(tr('Set records'), style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
          subtitle: Text(
            rows.any((r) => r.isEstimate)
                ? tr('Your heaviest for at least each number of reps. Grey rows are estimates from your best set.')
                : tr('Your heaviest for at least each number of reps.'),
            style: context.secondaryText,
          ),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          childrenPadding: const EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, AppSpacing.md),
          children: [
            for (final r in rows) _row(context, p, r),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, AppPalette p, RepMaxRow r) {
    final reps = plural(r.reps, 'rep');
    final from = r.fromReps;
    final date = r.date;
    final String detail;
    final String spoken;
    if (r.isEstimate) {
      detail = tr('est.');
      spoken = tr('{0}: about {1}, estimated', [reps, _load(r.loadKg)]);
    } else {
      final when = date == null ? '' : _short(date);
      detail = from != null && from > r.reps ? tr('from {0} reps · {1}', [from, when]) : when;
      // Arabic's dual and 3–10 plural for the set's reps; no trailing comma
      // without a day.
      spoken = [
        tr('{0}: {1}', [reps, _load(r.loadKg)]),
        if (from != null && from > r.reps) tr('a set of {0}', [plural(from, 'rep')]),
        if (when.isNotEmpty) when,
      ].join(listComma);
    }
    final color = r.isEstimate ? p.textTertiary : p.textPrimary;
    return Semantics(
      container: true,
      label: spoken,
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              SizedBox(
                width: 64,
                child: Text(reps, style: TextStyle(color: p.textSecondary, fontSize: 13)),
              ),
              Expanded(
                child: Text(
                  r.isEstimate ? '≈ ${_load(r.loadKg)}' : _load(r.loadKg),
                  style: AppType.numeral(18, color: color),
                ),
              ),
              Flexible(
                child: Text(detail,
                    textAlign: TextAlign.end,
                    style: TextStyle(
                        color: p.textTertiary,
                        fontSize: 12,
                        fontStyle: r.isEstimate ? FontStyle.italic : FontStyle.normal)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// History
// ---------------------------------------------------------------------------

/// Each workout with the exercise, newest first, with its sets of it
/// ("when did I last squat?"). Tap one to open the workout.
class _HistoryTab extends StatelessWidget {
  const _HistoryTab({required this.exercise});
  final Exercise exercise;

  @override
  Widget build(BuildContext context) {
    final stats = _statsOf(context, exercise);
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    if (stats.isEmpty) {
      return ListView(
        padding: _pagePadding,
        children: [
          EmptyState(
            icon: Icons.history_rounded,
            title: tr('Not in a workout yet'),
            message: tr('Each workout you log {0} in shows here, with its sets.', [exercise.displayName]),
          ),
        ],
      );
    }
    return ListView.separated(
      padding: _pagePadding,
      itemCount: stats.sessions.length,
      separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
      itemBuilder: (context, i) =>
          _SessionCard(entry: stats.sessions[i], exercise: exercise, unit: unit),
    );
  }
}

class _SessionCard extends StatelessWidget {
  const _SessionCard({required this.entry, required this.exercise, required this.unit});
  final ExerciseSession entry;
  final Exercise exercise;
  final WeightUnit unit;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final session = entry.session;
    // A normal set's number counts normal sets only, as the workout's table
    // numbers them (W W 1 2 F 3); both sides of a single-side set share
    // one. The exercise done on two cards (P7) counts on from the first
    // card's.
    final sets = [...entry.sets]
      ..sort((a, b) {
        final byCard = a.occurrence.compareTo(b.occurrence);
        return byCard != 0 ? byCard : a.setNumber.compareTo(b.setNumber);
      });
    final ordinal = <(int, int), int>{};
    for (final s in sets) {
      if (s.setType.badge == null) ordinal.putIfAbsent((s.occurrence, s.setNumber), () => ordinal.length + 1);
    }
    // Large text: the number and side take their own width rather than
    // breaking mid-word in fixed columns.
    final large = isLargeText(context);
    Widget cell(double width, Widget child) => large
        ? Padding(padding: const EdgeInsetsDirectional.only(end: AppSpacing.sm), child: child)
        : SizedBox(width: width, child: child);
    return MergeSemantics(
      child: Semantics(
        button: true,
        hint: tr('Opens the workout'),
        child: GlassPanel(
          radius: AppRadii.md,
          padding: const EdgeInsets.all(AppSpacing.cardInset),
          onTap: () => showSessionDetail(context, session, fromExerciseId: exercise.id),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(sessionTitle(context, session),
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              Text(
                  '${DateFormat.yMMMEd().format(session.date)} · '
                  '${clockTime(session.date, use24h: MediaQuery.alwaysUse24HourFormatOf(context))}',
                  style: context.secondaryText),
              const SizedBox(height: AppSpacing.sm),
              for (final s in sets)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      cell(
                        32,
                        Text(
                          s.setType.badge ?? '${ordinal[(s.occurrence, s.setNumber)] ?? s.setNumber}',
                          style: TextStyle(color: p.textTertiary, fontWeight: FontWeight.w700),
                        ),
                      ),
                      if (s.side != null)
                        cell(44, Text(s.side!.label, style: TextStyle(color: p.textSecondary, fontSize: 13))),
                      Expanded(child: Text(setSummary(s, exercise, unit))),
                      if (s.rpe != null)
                        Text(tr('RPE {0}', [formatNumber(s.rpe!)]), style: TextStyle(color: p.textSecondary, fontSize: 13))
                      else if (s.effort != null)
                        Text(s.effort!.label, style: TextStyle(color: p.textSecondary, fontSize: 13)),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// How to
// ---------------------------------------------------------------------------

/// A note emptied in a sheet or screen now closing ([before] had words,
/// the field none): once its save is done, a snackbar says so with Undo
/// (owner feedback, UX round 1: "an undo for removing anything"), which
/// writes [before] back. Nothing when there was no note, or the save failed
/// (the note is still there; the failure message says so). The How to tab
/// and the workout's notes sheet use it.
void offerClearedNoteUndo(
  ScaffoldMessengerState? messenger,
  LibraryStore library,
  String exerciseId, {
  required String before,
  required Future<bool> saved,
}) {
  if (messenger == null || before.trim().isEmpty) return;
  final name = library.find(exerciseId)?.displayName ?? tr('this exercise');
  saved.then((ok) {
    if (!ok || !messenger.mounted) return;
    // After the frame the sheet or screen closes in: no snackbar while the
    // tree is locked.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // The exercise gone meanwhile (merged, deleted): no note to put back.
      if (!messenger.mounted || library.find(exerciseId) == null) return;
      showUndoSnack(messenger, tr('Cleared the note for {0}', [name]), undo: () async {
        final e = library.find(exerciseId);
        if (e == null) return;
        await library.setDetails(exerciseId, notes: before, isUnilateral: e.isUnilateral, weakerSide: e.weakerSide);
      });
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  });
}

/// One-tap cues appended to the notes (English; shown and added through tr).
const _quickCues = [
  'Start with the weaker side',
  'Stuck? Slow, controlled reps before adding weight',
  'Pause at the bottom',
  '3 seconds down',
];

/// The demo and how-to, then the lifter's own setup: single side with the
/// weaker side to start on, notes (saved as they are typed), how its volume
/// counts, and a machine photo (camera or library). What the details sheet
/// held before P8; permission problems are explained, never crash.
class _HowToTab extends StatefulWidget {
  const _HowToTab({required this.exerciseId, required this.exit});
  final String exerciseId;

  /// How the page is closing: by its ⋮ (Delete, Merge), no cleared note's
  /// Undo.
  final _PageExit exit;

  @override
  State<_HowToTab> createState() => _HowToTabState();
}

class _HowToTabState extends State<_HowToTab> {
  /// Notes save this long after the last keystroke, and when the screen
  /// closes.
  static const _autosaveDelay = Duration(milliseconds: 600);

  bool _busy = false;
  late final LibraryStore _library;
  late final TextEditingController _notes;
  ScaffoldMessengerState? _messenger;
  Timer? _autosave;

  /// The notes as last saved (or as loaded), trimmed.
  late String _savedNotes;

  /// The notes when the screen opened: cleared, they come back with Undo.
  late final String _opened;

  /// The field's text when the listener last ran, to tell typing from a
  /// cursor move.
  late String _lastText;

  /// Every write, in order. Each reads the stored exercise only when its
  /// turn comes, so a notes save and a single-side change can't undo each
  /// other.
  Future<void> _writes = Future.value();

  /// The notes save still running, if any.
  Future<bool>? _notesInFlight;

  bool _notesFailed = false;
  bool _sideFailed = false;
  bool _volumeFailed = false;
  String? _photoError;

  /// The machine photo's Undo while it shows: a new photo or a Remove
  /// takes it away first, so it is made real (its old file goes) as the
  /// details sheet's did. Left up, it would put that old photo back over
  /// the new one later. Only [ScreenUndo.show] and [ScreenUndo.dismiss]:
  /// it isn't dismissed with the screen, whose Undo outlives it.
  final _photoUndo = ScreenUndo();

  /// Logged in fewer than 3 workouts: the how-to starts open.
  late final bool _newToIt;

  @override
  void initState() {
    super.initState();
    _library = context.read<LibraryStore>();
    _savedNotes = _library.find(widget.exerciseId)?.notes ?? '';
    _opened = _savedNotes.trim();
    _lastText = _savedNotes;
    _notes = TextEditingController(text: _savedNotes)..addListener(_notesChanged);
    final history = context.read<HistoryStore>();
    _newToIt = history.sessions
            .where((s) => history.setsFor(s.id).any((e) => e.exerciseId == widget.exerciseId))
            .take(3)
            .length <
        3;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.maybeOf(context);
  }

  @override
  void dispose() {
    // Closing the screen saves whatever the debounce hadn't yet. Once it is
    // gone a snackbar can be seen, so a failure (of that save or of one
    // still running) is reported there.
    final last = _notes.text.trim() != _savedNotes ? _saveNotes() : _notesInFlight;
    // Not when the page's ⋮ closed it with its own message (Delete's Undo):
    // this one would replace it, and so make the delete real at once.
    if (_notes.text.trim().isEmpty && !widget.exit.byMenu) {
      offerClearedNoteUndo(_messenger, _library, widget.exerciseId,
          before: _opened, saved: last ?? Future.value(true));
    }
    if (last != null) {
      final name = _library.find(widget.exerciseId)?.displayName ?? tr('this exercise');
      final messenger = _messenger;
      last.then((ok) {
        // Not when the whole app went away with the screen.
        if (!ok && messenger != null && messenger.mounted) {
          messenger.showSnackBar(SnackBar(content: Text(tr('Couldn\'t save your notes for {0}.', [name]))));
        }
      });
    }
    _autosave?.cancel();
    _notes.dispose();
    super.dispose();
  }

  void _notesChanged() {
    if (_notes.text == _lastText) return; // only the cursor moved
    _lastText = _notes.text;
    _autosave?.cancel();
    _autosave = null;
    if (_notes.text.trim() != _savedNotes) {
      _autosave = Timer(_autosaveDelay, _saveNotes);
    } else if (_notesFailed && _notesInFlight == null) {
      // Back to what is stored: nothing is left unsaved.
      setState(() => _notesFailed = false);
    }
  }

  /// Queues [write] behind every earlier one and runs it on the exercise as
  /// stored by then. Completes with false if the write failed.
  Future<bool> _write(Future<void> Function(Exercise e) write) {
    final id = widget.exerciseId;
    final done = _writes.then((_) async {
      final e = _library.find(id);
      if (e == null) return true; // deleted meanwhile: nothing left to save
      try {
        await write(e);
        return true;
      } catch (error) {
        debugPrint('Exercise detail: save failed: $error');
        return false;
      }
    });
    _writes = done;
    return done;
  }

  Future<void> _saveSide({required bool unilateral, Side? side}) async {
    final ok = await _write((e) => _library.setDetails(
          e.id,
          notes: e.notes,
          isUnilateral: unilateral,
          weakerSide: side,
        ));
    if (mounted && _sideFailed == ok) setState(() => _sideFailed = !ok);
  }

  Future<void> _saveVolume(Future<void> Function(Exercise e) write) async {
    final ok = await _write(write);
    if (mounted && _volumeFailed == ok) setState(() => _volumeFailed = !ok);
  }

  /// Writes the notes if they changed since the last save. False if that
  /// failed; the next edit, a retry or closing the screen tries again.
  Future<bool> _saveNotes() async {
    _autosave?.cancel();
    _autosave = null;
    final text = _notes.text.trim();
    if (text == _savedNotes) return true;
    final previous = _savedNotes;
    _savedNotes = text;
    final save = _notesInFlight = _write((e) => _library.setDetails(
          e.id,
          notes: text,
          isUnilateral: e.isUnilateral,
          weakerSide: e.weakerSide,
        ));
    final ok = await save;
    if (identical(_notesInFlight, save)) _notesInFlight = null;
    if (!ok && _savedNotes == text) _savedNotes = previous;
    if (mounted && _notesFailed == ok) setState(() => _notesFailed = !ok);
    return ok;
  }

  void _addCue(String cue) {
    final t = _notes.text.trim();
    _notes.text = t.isEmpty ? cue : '$t\n$cue';
    _notes.selection = TextSelection.collapsed(offset: _notes.text.length);
  }

  Future<void> _pick(ImageSource source) async {
    final photos = context.read<PhotoService>();
    setState(() {
      _busy = true;
      _photoError = null;
    });
    try {
      final path = await photos.pickAndStore(source, widget.exerciseId);
      if (path != null) {
        // An earlier Remove's or replace's Undo goes first (the merge's
        // review: a "Photo removed" Undo left up put the old photo back and
        // deleted this one).
        _photoUndo.dismiss();
        final previous = await _library.replacePhoto(widget.exerciseId, path);
        if (previous != null) _offerPhotoUndo(previous, path, tr('Photo replaced'));
      }
    } on PhotoException catch (e) {
      if (mounted) await _explain(e.failure);
    } catch (_) {
      if (mounted) _photoError = tr('Couldn\'t save the photo. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Remove photo, with Undo rather than at once for good (UX round 1):
  /// the photo goes and its file waits aside ([LibraryStore.replacePhoto])
  /// until the Undo snackbar closes without Undo.
  Future<void> _removePhoto() async {
    setState(() {
      _busy = true;
      _photoError = null;
    });
    try {
      _photoUndo.dismiss();
      final previous = await _library.replacePhoto(widget.exerciseId, null);
      if (previous != null) _offerPhotoUndo(previous, null, tr('Photo removed'));
    } catch (_) {
      if (mounted) _photoError = tr('Couldn\'t remove the photo. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The machine photo taken off or replaced (by [replacedBy], null for
  /// none) has Undo: [previous] (its old file, aside) comes back with it,
  /// and goes for good once the snackbar closes without it ("make it real
  /// later"). The snackbar is the app's one Undo ([showUndoSnack]), on the
  /// screen; it stays on the screen underneath when this one closes, where
  /// its Undo still puts the photo back on the exercise, unless the photo
  /// was changed since ([LibraryStore.restorePhoto]).
  void _offerPhotoUndo(String previous, String? replacedBy, String message) {
    final messenger = _messenger;
    if (!mounted || messenger == null || !messenger.mounted) {
      unawaited(_library.forgetPhoto(previous));
      return;
    }
    final exerciseId = widget.exerciseId;
    final library = _library;
    _photoUndo.show(
      messenger,
      message,
      undo: () => library.restorePhoto(exerciseId, previous, replacedBy: replacedBy),
      commit: () => library.forgetPhoto(previous),
      failed: tr('Couldn\'t put the photo back. Try again.'),
    );
  }

  Future<void> _explain(PhotoFailure f) {
    final (title, body) = switch (f) {
      PhotoFailure.cameraDenied => (
          tr('Camera access is off'),
          tr('To photograph a machine, allow camera access for {0} in your phone\'s Settings. You can still choose a photo from your library.', [AppInfo.name])
        ),
      PhotoFailure.libraryDenied => (
          tr('Photo access is off'),
          tr('To attach an existing photo, allow photo library access for {0} in your phone\'s Settings (Limited access is fine).', [AppInfo.name])
        ),
      PhotoFailure.cameraUnavailable => (
          tr('No camera available'),
          tr('This device has no usable camera. Choose a photo from your library instead.')
        ),
      PhotoFailure.cameraRestricted => (
          tr('Camera blocked on this phone'),
          tr('Screen Time or a device profile blocks the camera. You can still choose a photo from your library.')
        ),
      PhotoFailure.unknown => (
          tr('Couldn\'t open photos'),
          tr('Something went wrong opening the picker. Please try again.')
        ),
    };
    // A camera denied on iOS opens the app's page in Settings (Android has
    // no camera permission to turn on), as progress photos do.
    final settings = f == PhotoFailure.cameraDenied && AppPlatform.isIOS ? context.read<LiveActivityService?>() : null;
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog.adaptive(
        title: Text(title),
        content: Text(body),
        actions: [
          if (settings != null) ...[
            AdaptiveTextButton.dialogAction(label: tr('Not now'), onPressed: () => Navigator.pop(ctx)),
            AdaptiveTextButton.dialogAction(
              label: tr('Open settings'),
              isDefaultAction: true,
              onPressed: () {
                Navigator.pop(ctx);
                settings.openSettings();
              },
            ),
          ] else
            AdaptiveTextButton.dialogAction(
              label: tr('OK'),
              isDefaultAction: true,
              onPressed: () => Navigator.pop(ctx),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final exercise = context.select<LibraryStore, Exercise?>((l) => l.find(widget.exerciseId));
    if (exercise == null) return const SizedBox.shrink();
    final photos = context.read<PhotoService>();
    final file = photos.resolve(exercise.machinePhotoUrl);
    final tips = FormCues.tipsFor(exercise.id);
    // The demo (a pack's animation or video, or the dataset's frames) and
    // the steps.
    final hasDemo = hasHowTo(context, exercise);
    final noPhoto = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.photo_camera_outlined, size: 40, color: p.textTertiary),
        const SizedBox(height: 8),
        Text(tr('No photo yet'), style: TextStyle(color: p.textTertiary)),
      ],
    );

    return ListView(
      padding: _pagePadding,
      children: [
        if (hasDemo) ...[
          ExerciseDemo(exercise: exercise, instructionsExpanded: _newToIt),
          const SizedBox(height: AppSpacing.md),
        ],
        if (tips.isNotEmpty) ...[
          _FormTips(tips: tips),
          const SizedBox(height: AppSpacing.md),
        ],
        if (!hasDemo && tips.isEmpty) ...[
          Text(tr('No how-to for this exercise yet. Your own notes and setup go below.'),
              style: context.secondaryText),
          const SizedBox(height: AppSpacing.md),
        ],
        GlassButton(
          label: tr('Check my form'),
          icon: Icons.videocam_outlined,
          expand: true,
          onPressed: () => FormCheckScreen.open(context, exercise),
        ),
        const SizedBox(height: AppSpacing.md),
        _SideSection(
          exercise: exercise,
          onChanged: (unilateral, side) => _saveSide(unilateral: unilateral, side: side),
        ),
        if (_sideFailed) ...[
          const SizedBox(height: AppSpacing.sm),
          InlineError(tr('Couldn\'t save the single-side setting. Try again.')),
        ],
        const SizedBox(height: AppSpacing.xl),
        Text(tr('Notes'), style: AppType.title(22, color: p.textPrimary)),
        const SizedBox(height: AppSpacing.sm),
        TextField(
          controller: _notes,
          minLines: 2,
          maxLines: 5,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            hintText: tr('Cues, seat settings, what to do when you stall…'),
            helperText: tr('Saves automatically'),
            errorText: _notesFailed ? tr('Couldn\'t save your notes.') : null,
            suffixIcon: _notesFailed
                ? IconButton(
                    tooltip: tr('Try saving the notes again'),
                    icon: const Icon(Icons.refresh_rounded),
                    onPressed: _saveNotes,
                  )
                : null,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            // In the app's language, label and note alike: what it adds is
            // the lifter's own note from then on.
            for (final cue in _quickCues.map(tr)) GlassChip.action(label: '+ $cue', onTap: () => _addCue(cue)),
          ],
        ),
        if (_VolumeSection.applies(exercise)) ...[
          const SizedBox(height: AppSpacing.xl),
          Text(tr('Volume'), style: AppType.title(22, color: p.textPrimary)),
          const SizedBox(height: AppSpacing.sm),
          _VolumeSection(
            exercise: exercise,
            onPerDumbbell: (on) => _saveVolume((e) => _library.setPerDumbbell(e.id, on)),
            onFactor: (f) => _saveVolume((e) => _library.setBodyweightFactor(e.id, f)),
          ),
          if (_volumeFailed) ...[
            const SizedBox(height: AppSpacing.sm),
            InlineError(tr('Couldn\'t save that. Try again.')),
          ],
        ],
        const SizedBox(height: AppSpacing.xl),
        Text(tr('Machine photo'), style: AppType.title(22, color: p.textPrimary)),
        const SizedBox(height: 4),
        Text(
          tr('Photograph the machine or its seat and pin settings so you can set it up fast next time.'),
          style: context.secondaryText,
        ),
        const SizedBox(height: AppSpacing.md),
        AspectRatio(
          aspectRatio: 4 / 3,
          child: Container(
            decoration: BoxDecoration(
              color: p.glassFill,
              borderRadius: BorderRadius.circular(AppRadii.md),
              border: Border.all(color: p.glassBorder),
            ),
            clipBehavior: Clip.antiAlias,
            child: _busy
                ? const Center(child: CircularProgressIndicator.adaptive())
                : file != null
                    ? Image.file(
                        file,
                        fit: BoxFit.cover,
                        semanticLabel: tr('Machine photo for {0}', [exercise.displayName]),
                        // Its file gone meanwhile (set aside by a Remove whose
                        // Undo is showing): the empty box, not an error.
                        errorBuilder: (_, _, _) => noPhoto,
                      )
                    : noPhoto,
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        Row(
          children: [
            if (photos.cameraSupported) ...[
              Expanded(
                child: GlassButton(
                  label: tr('Take photo'),
                  icon: Icons.photo_camera_rounded,
                  expand: true,
                  onPressed: _busy ? null : () => _pick(ImageSource.camera),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
            ],
            Expanded(
              child: GlassButton(
                label: tr('From library'),
                icon: Icons.photo_library_outlined,
                expand: true,
                onPressed: _busy ? null : () => _pick(ImageSource.gallery),
              ),
            ),
          ],
        ),
        if (file != null) ...[
          const SizedBox(height: AppSpacing.md),
          GlassButton(
            label: tr('Remove photo'),
            icon: Icons.delete_outline_rounded,
            color: p.dangerText,
            expand: true,
            onPressed: _busy ? null : _removePhoto,
          ),
        ],
        if (_photoError != null) ...[
          const SizedBox(height: AppSpacing.md),
          InlineError(_photoError!, textAlign: TextAlign.center),
        ],
      ],
    );
  }
}

/// The form cues of a starter exercise (P5's `FormCues`), the most
/// important first.
class _FormTips extends StatelessWidget {
  const _FormTips({required this.tips});
  final List<String> tips;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      radius: AppRadii.md,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Form tips'), style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
          const SizedBox(height: AppSpacing.sm),
          for (final t in tips)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.xs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ExcludeSemantics(
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(top: 1, end: AppSpacing.sm),
                      child: Icon(Icons.check_rounded, size: 18, color: p.accentText),
                    ),
                  ),
                  Expanded(
                    child: Text(t, style: TextStyle(color: p.textSecondary, fontSize: 15, height: 1.4)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// "Single side" switch plus which side to start with.
class _SideSection extends StatelessWidget {
  const _SideSection({required this.exercise, required this.onChanged});
  final Exercise exercise;
  final void Function(bool unilateral, Side? side) onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return GlassPanel(
      padding: const EdgeInsetsDirectional.fromSTEB(
          AppSpacing.cardInset, AppSpacing.sm, AppSpacing.sm, AppSpacing.cardInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The tile's ink paints on the nearest Material, which the panel's
          // fill would hide (a debug-mode error since the Flutter upgrade).
          Material(
            type: MaterialType.transparency,
            child: SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              activeTrackColor: p.success,
              // The workout ⋮'s name for it (F210; UX round 2, one name per action).
              title: Text(tr('Log each side separately'), style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
              subtitle: Text(tr('One arm or leg at a time'), style: TextStyle(color: p.textSecondary, fontSize: 13)),
              value: exercise.isUnilateral,
              onChanged: (v) => onChanged(v, v ? exercise.weakerSide : null),
            ),
          ),
          if (exercise.isUnilateral) ...[
            Text(tr('Start with your weaker side'), style: TextStyle(color: p.textSecondary, fontSize: 13)),
            const SizedBox(height: AppSpacing.sm),
            Padding(
              padding: const EdgeInsetsDirectional.only(end: AppSpacing.sm),
              child: GlassSegmented<Side?>(
                values: const [Side.left, Side.right, null],
                selected: exercise.weakerSide,
                labelOf: (s) => s?.label ?? tr('Not sure'),
                onChanged: (s) => onChanged(true, s),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// How the exercise's sets count in volume (logging.md §17): "Weight is per
/// dumbbell" on dumbbell work, and for bodyweight and assisted work the
/// share of the body weight one rep moves. That share is the library's on
/// a library exercise (shown, not edited: P8 data's review) and chips of 0
/// / 50 / 65 / 100% on one the lifter made.
class _VolumeSection extends StatelessWidget {
  const _VolumeSection({required this.exercise, required this.onPerDumbbell, required this.onFactor});

  final Exercise exercise;
  final ValueChanged<bool> onPerDumbbell;
  final ValueChanged<double> onFactor;

  /// The chips' shares (§17.2).
  static const factors = [0.0, 0.5, 0.65, 1.0];

  static bool _perDumbbell(Exercise e) => e.equipmentType == 'Dumbbell' || e.loadCount == 2;

  /// Whether it has anything to show for [e].
  static bool applies(Exercise e) =>
      e.tracking.countsForVolume && (_perDumbbell(e) || e.tracking.usesBodyweight);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final e = exercise;
    final rule = VolumeRules.bodyweightRule(e);
    final counted = context.select<SettingsController, bool>((s) => s.bodyweightInVolume);
    return GlassPanel(
      padding: const EdgeInsetsDirectional.fromSTEB(
          AppSpacing.cardInset, AppSpacing.sm, AppSpacing.sm, AppSpacing.cardInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_perDumbbell(e))
            Material(
              type: MaterialType.transparency,
              child: SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                activeTrackColor: p.success,
                title: Text(tr('Weight is per dumbbell'),
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                subtitle: Text(tr('Counts it twice in volume. Records stay per dumbbell.'),
                    style: TextStyle(color: p.textSecondary, fontSize: 13)),
                value: e.loadCount == 2,
                onChanged: onPerDumbbell,
              ),
            ),
          if (rule != null) ...[
            if (_perDumbbell(e)) const SizedBox(height: AppSpacing.sm),
            Padding(
              padding: const EdgeInsetsDirectional.only(top: AppSpacing.sm, end: AppSpacing.sm),
              child: Text(rule, style: TextStyle(color: p.textPrimary, fontSize: 15)),
            ),
            // The switch is one tap away (`counted` follows it, so the line
            // goes once the lifter comes back with it on).
            if (!counted) ...[
              Padding(
                padding: const EdgeInsetsDirectional.only(top: AppSpacing.xs, end: AppSpacing.sm),
                child: Text(tr('Your body weight isn\'t counted now.'), style: context.secondaryText),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: AdaptiveTextButton(
                  label: tr('Count it in Workout'),
                  onPressed: () => SettingsScreen.openGroup(context, SettingsGroup.workout),
                ),
              ),
            ],
            if (e.isCustom) ...[
              const SizedBox(height: AppSpacing.sm),
              Semantics(
                container: true,
                label: tr('Share of your body weight'),
                explicitChildNodes: true,
                child: Wrap(
                  spacing: AppSpacing.sm,
                  children: [
                    for (final f in factors)
                      GlassChip(
                        label: '${(f * 100).round()}%',
                        selected: (e.bodyweightFactor - f).abs() < 0.001,
                        onTap: () => onFactor(f),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
