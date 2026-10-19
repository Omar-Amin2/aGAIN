import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../app_routes.dart';
import '../config/pro_features.dart';
import '../models/body_measurement.dart';
import '../models/exercise.dart';
import '../models/exercise_tracking.dart';
import '../models/feature.dart';
import '../models/goal.dart';
import '../models/muscle.dart';
import '../models/set_entry.dart';
import '../models/workout_session.dart';
import '../services/pr_service.dart';
import '../services/stats/volume_rules.dart';
import '../services/stats_service.dart';
import '../services/upsell_policy.dart';
import '../state/body_store.dart';
import '../state/goal_store.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/lift_chart_store.dart';
import '../state/pro_controller.dart';
import '../state/routine_store.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../state/up_next_pick.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../theme/layout.dart';
import '../utils/units.dart';
import '../utils/validators.dart';
import '../utils/week_start.dart';
import '../widgets/adaptive.dart';
import '../widgets/buttons.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/feature_gate.dart';
import '../widgets/glass.dart';
import '../widgets/glass_nav_bar.dart';
import '../widgets/lift_picker.dart';
import '../widgets/measurement_sheet.dart';
import '../widgets/muscle_map.dart';
import '../widgets/muscle_pictogram.dart';
import '../widgets/pro_gate.dart';
import '../widgets/tab_section_sync.dart';
import '../widgets/undo_snack.dart';
import '../widgets/volume_context.dart';
import 'body_screen.dart';
import 'exercise_detail_screen.dart';
import 'insights_plus_screen.dart';
import 'progress_screen.dart';
import 'training_settings_screen.dart';
import 'workout_launcher.dart';
import '../l10n/l10n.dart';

/// Trends' three pages, as tabs on phones and small tablets.
enum TrendsSection {
  overview('Overview'),
  lifts('Lifts'),
  goals('Goals');

  const TrendsSection(this._label);
  final String _label;
  String get label => tr(_label);
}

/// Which Trends section shows, held by the shell as Routines' is
/// ([RoutinesTabController]), so another tab can open Trends on one
/// (`MainShell.openTrends`: Home's This week), and a window crossing 840 dp,
/// which swaps the tabs for the dashboard and back, comes back to the tab
/// it left.
class TrendsTabController {
  final section = ValueNotifier(TrendsSection.overview);

  /// From 840 dp, where there are no tabs: each section's place on the
  /// dashboard, brought into view instead ([show]).
  final _cards = {for (final s in TrendsSection.values) s: GlobalKey(debugLabel: 'Trends ${s.name}')};

  GlobalKey cardOf(TrendsSection s) => _cards[s]!;

  /// [s]'s tab, or on the dashboard its card scrolled into view, once the
  /// frame that shows Trends is laid out.
  void show(TrendsSection s) {
    section.value = s;
    SchedulerBinding.instance
      ..addPostFrameCallback((_) {
        final card = _cards[s]!.currentContext;
        if (card != null && card.mounted) {
          Scrollable.ensureVisible(card, duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic);
        }
      })
      ..ensureVisualUpdate();
  }

  void dispose() => section.dispose();
}

/// What Overview's weekly chart counts (Hevy's Duration / Volume / Sets).
enum WeeklyMetric {
  duration('Duration', 'Time trained per week'),
  volume('Volume', 'Weight lifted per week'),
  sets('Sets', 'Sets per week');

  const WeeklyMetric(this._label, this._title);

  /// The chip's label.
  final String _label;

  String get label => tr(_label);

  /// The card's title while it is chosen.
  final String _title;

  String get title => tr(_title);
}

/// What Overview's muscle card counts: hard sets per muscle (logging.md
/// §19, the default), or the weight lifted by muscle group it replaced,
/// which always favours legs.
enum MuscleMetric {
  hardSets('Hard sets'),
  weight('Weight');

  const MuscleMetric(this._label);
  final String _label;
  String get label => tr(_label);
}

/// Which week hard sets per muscle show (logging.md §19.3).
enum HardSetPeriod {
  thisWeek('This week', 'this week so far'),
  lastWeek('Last week', 'last week'),
  average('4-week avg', 'a week on average over the last 4 full weeks');

  const HardSetPeriod(this._label, this._spoken);

  /// The segment's label.
  final String _label;

  String get label => tr(_label);

  /// In a sentence: "this week so far".
  final String _spoken;

  String get spoken => tr(_spoken);
}

/// The tallest the weekly bars grow when they fill a paired card.
const _maxBarsHeight = 320.0;

/// Screen 9: weight lifted, personal records, estimated 1RM and goals.
///
/// The tabs are the same at every level; [Feature.strengthCharts] only
/// swaps sections (roadmap §4.3). Without it (a Beginner's default) the
/// muscle-group and estimated 1RM charts and the records give way to the
/// weekly bars titled "Total weight lifted per week" and "Best sets".
///
/// Phones and small tablets (under 840 dp) get a [TabBar], Overview | Lifts
/// | Goals, so Goals is a tap away instead of at the end of a long scroll.
/// Wider windows keep the dashboard, with its cards paired in rows of equal
/// height. Lifts (the 1RM chart and the records) sits side by side when
/// Trends is wider than it is tall, where height is short, and stacked
/// otherwise. It is the Progress tab's second page (owner, 17 Oct), under
/// that tab's header; its body card's Measures is that tab's third.
class TrendsScreen extends StatefulWidget {
  const TrendsScreen({super.key, this.controller});

  /// The section shown; the shell's, or one of its own.
  final TrendsTabController? controller;

  @override
  State<TrendsScreen> createState() => _TrendsScreenState();
}

class _TrendsScreenState extends State<TrendsScreen> {
  /// The lift on the 1RM chart: the one the lifter follows, kept on this
  /// phone (Home's Up next pick is kept the same way) and shared with
  /// Insights+'s custom chart. None yet, or one with no weighted sets any
  /// more, charts the default ([defaultLift]); the saved one stays, for
  /// when its sets come back.
  late final LiftChartStore _charts = context.read<SettingsController>().liftCharts;

  TrendsTabController? _own;
  TrendsTabController get _sections => widget.controller ?? (_own ??= TrendsTabController());

  @override
  void initState() {
    super.initState();
    _charts.addListener(_liftChanged);
  }

  void _liftChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _charts.removeListener(_liftChanged);
    _own?.dispose();
    super.dispose();
  }

  /// How far back the 1RM chart reaches. Null until the lifter picks one:
  /// then 4 months, or all time for a lift not done in them (as an
  /// exercise's page). A range picked stays as the lift changes.
  ChartRange? _range;

  /// What the weekly chart counts; volume until the lifter picks another.
  WeeklyMetric _metric = WeeklyMetric.volume;

  /// What the muscle card counts, and over which week.
  MuscleMetric _muscleMetric = MuscleMetric.hardSets;
  HardSetPeriod _period = HardSetPeriod.thisWeek;

  @override
  Widget build(BuildContext context) {
    final history = context.watch<HistoryStore>();
    final library = context.watch<LibraryStore>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    // Bodyweight work counts the body weight of its day (logging.md §17).
    final rules = context.watchVolumeRules();
    // Without Pro (once on sale), charts reach back 4 months (FreeCharts);
    // records, totals and goals always cover everything.
    final fullCharts = context.select<ProController, bool>((p) => p.allTimeCharts);
    final now = clock.now();
    final data = TrendsData.from(history, library,
        now: now,
        chartsFrom: fullCharts ? null : ChartRange.fourMonths.start(now),
        firstWeekday: context.select<SettingsController, int>((s) => s.weekStart),
        rules: rules);
    final saved = _charts.liftId;
    final selected = data.trackedIds.contains(saved)
        ? saved
        : defaultLift(
            lifts: data.trackedIds, sessions: history.sessions, setsBySession: history.setsBySession, now: clock.now());
    final parts = _Parts(
      data: data,
      unit: unit,
      strengthCharts: context.feature(Feature.strengthCharts),
      countsBodyweight: rules.countBodyweight,
      chartsFrom: data.chartsFrom,
      selectedId: selected,
      // A record row's tap charts its lift too, so it is saved the same way.
      onSelect: _charts.setLiftId,
      range: _range,
      onRange: (r) => setState(() => _range = r),
      metric: _metric,
      onMetric: (m) => setState(() => _metric = m),
      muscleMetric: _muscleMetric,
      onMuscleMetric: (m) => setState(() => _muscleMetric = m),
      period: _period,
      onPeriod: (p) => setState(() => _period = p),
    );
    final size = context.windowSize;
    // The orientation of the space Trends gets (a rail takes part of a
    // tablet's width), not of the device.
    return OrientationBuilder(builder: (context, orientation) {
      final landscape = orientation == Orientation.landscape;
      return size == WindowSize.expanded
          ? _Dashboard(parts: parts, landscape: landscape, sections: _sections)
          : _Tabs(parts: parts, liftsSideBySide: landscape && size != WindowSize.compact, sections: _sections);
    });
  }
}

/// Everything Trends derives from the history, computed once per build.
class TrendsData {
  TrendsData._({
    required this.sessions,
    required this.totalVolume,
    required this.prs,
    required this.weekly,
    required this.byGroup,
    required this.names,
    required this.liftRecords,
    required this.history,
    required this.exercises,
    required this.thisWeekStart,
    required this.chartsFrom,
  });

  /// Weeks start on [firstWeekday] (Settings' "Week starts on"). Volume
  /// follows [rules] (logging.md §17): bodyweight work counts the body
  /// weight of its day, a weight per dumbbell twice.
  factory TrendsData.from(HistoryStore history, LibraryStore library,
      {required DateTime now,
      int firstWeekday = DateTime.monday,
      VolumeRules rules = VolumeRules.plain,
      DateTime? chartsFrom}) {
    final sessionDates = {for (final s in history.sessions) s.id: s.date};
    bool charted(SetEntry s) {
      final date = sessionDates[s.sessionId];
      return chartsFrom == null || (date != null && !date.isBefore(chartsFrom));
    }

    final prs = _prsOf(history, library);
    return TrendsData._(
      sessions: history.sessions,
      totalVolume: StatsService.historyVolume(
        sessions: history.sessions,
        setsBySession: history.setsBySession,
        rules: rules,
      ),
      prs: prs,
      weekly: StatsService.weeklyVolume(
        sessions: history.sessions,
        setsBySession: history.setsBySession,
        now: now,
        firstWeekday: firstWeekday,
        rules: rules,
      ),
      byGroup: StatsService.volumeByMuscleGroup([for (final s in history.allSets) if (charted(s)) s], library.byId,
          rules: rules, sessionDates: sessionDates),
      names: {for (final r in prs.records) r.exerciseId: library.find(r.exerciseId)?.displayName ?? tr('Exercise')},
      liftRecords: _liftRecords(prs, library),
      history: history,
      exercises: library.byId,
      thisWeekStart: StatsService.startOfWeek(now, firstWeekday: firstWeekday),
      chartsFrom: chartsFrom,
    );
  }

  static PrSummary _prsOf(HistoryStore history, LibraryStore library) => StatsService.personalRecords(
        sessions: history.sessions,
        setsBySession: history.setsBySession,
        isAssisted: (id) => library.find(id)?.tracking == ExerciseTracking.assisted,
      );

  /// [prs]' records of the lifts an estimated 1RM means something for
  /// (logging.md §17.5): weight × reps with a weight. A pull-up done at body
  /// weight would chart nothing and list as "0 kg est. 1RM"; its records
  /// are on its page.
  static List<PersonalRecord> _liftRecords(PrSummary prs, LibraryStore library) => [
        for (final r in prs.records)
          if (r.bestOneRepMax > PrService.epsilonKg &&
              (library.find(r.exerciseId)?.tracking ?? ExerciseTracking.weightReps) == ExerciseTracking.weightReps)
            r,
      ];

  /// [liftRecords] alone, for the full list ([_FullList]), without the rest
  /// of Trends.
  static List<PersonalRecord> liftRecordsOf(HistoryStore history, LibraryStore library) =>
      _liftRecords(_prsOf(history, library), library);

  /// Where the long-range charts (the 1RM progression's range, weight by
  /// muscle group) start: the free window's start without Pro, null for
  /// all time.
  final DateTime? chartsFrom;

  /// The library, by id: what hard sets read muscles from, and the
  /// records rows' thumbnails (an exercise no longer in it has none).
  final Map<String, Exercise> exercises;

  /// Midnight starting the week under way.
  final DateTime thisWeekStart;

  final _hardSets = <HardSetPeriod, Map<MuscleBucket, double>>{};

  /// The full weeks "4-week avg" averages: fewer for a lifter with less
  /// history ([StatsService.averageWeeks]).
  late final int averageWeeks =
      StatsService.averageWeeks(sessions: history.sessions, thisWeekStart: thisWeekStart);

  /// Hard sets per muscle in [period] (logging.md §19); worked out when
  /// first read.
  Map<MuscleBucket, double> hardSets(HardSetPeriod period) => _hardSets[period] ??= switch (period) {
        HardSetPeriod.thisWeek => StatsService.weeklyHardSets(
            sessions: history.sessions,
            setsBySession: history.setsBySession,
            exercises: exercises,
            weekStart: thisWeekStart,
          ),
        HardSetPeriod.lastWeek => StatsService.weeklyHardSets(
            sessions: history.sessions,
            setsBySession: history.setsBySession,
            exercises: exercises,
            weekStart: DateTime(thisWeekStart.year, thisWeekStart.month, thisWeekStart.day - 7),
          ),
        HardSetPeriod.average => StatsService.averageHardSets(
            sessions: history.sessions,
            setsBySession: history.setsBySession,
            exercises: exercises,
            thisWeekStart: thisWeekStart,
          ),
      };

  final List<WorkoutSession> sessions;
  final double totalVolume;
  final PrSummary prs;
  final List<WeeklyPoint> weekly;
  final List<MapEntry<String, double>> byGroup;

  /// Each exercise's best set, for "Best sets"; worked out when first read.
  late final List<BestSet> bestSets =
      StatsService.bestSets(sessions: history.sessions, setsBySession: history.setsBySession);

  /// Each logged exercise's name.
  final Map<String, String> names;

  /// The records of the lifts with an estimated 1RM (weight × reps, done
  /// with a weight), strongest first: what the 1RM chart and Personal
  /// records list. Bodyweight work, holds and runs are left out (§17.5).
  final List<PersonalRecord> liftRecords;
  final HistoryStore history;

  /// The lifts the 1RM chart can show, strongest first ([liftRecords]).
  List<String> get trackedIds => [for (final r in liftRecords) r.exerciseId];

  /// [trackedIds]' names, for the lift picker.
  Map<String, String> get liftNames => {for (final id in trackedIds) id: names[id] ?? tr('Exercise')};

  bool get isEmpty => sessions.isEmpty;

  /// [exerciseId]'s estimated 1RM, workout by workout, all of it: the 1RM
  /// chart's range keeps a free lifter's chart to [chartsFrom]
  /// ([chartRangeFor]), as an exercise's page does.
  List<OneRepMaxPoint> progressionOf(String exerciseId) => StatsService.oneRepMaxProgression(
        exerciseId: exerciseId,
        sessions: history.sessions,
        setsBySession: history.setsBySession,
      );
}

/// A week's label under its bar: "Oct 5".
String weekLabel(DateTime weekStart) => DateFormat.MMMd().format(weekStart);

/// The cards Trends is made of, shared by the tabs and the dashboard.
class _Parts {
  const _Parts({
    required this.data,
    required this.unit,
    required this.strengthCharts,
    required this.countsBodyweight,
    required this.chartsFrom,
    required this.selectedId,
    required this.onSelect,
    required this.range,
    required this.onRange,
    required this.metric,
    required this.onMetric,
    required this.muscleMetric,
    required this.onMuscleMetric,
    required this.period,
    required this.onPeriod,
  });

  final TrendsData data;
  final WeightUnit unit;

  /// [Feature.strengthCharts]: the muscle and 1RM charts and the records,
  /// or "Best sets" in their place.
  final bool strengthCharts;

  /// Settings' "Count body weight in volume", which the totals follow
  /// ([VolumeRules.countBodyweight]): the captions say which way it is.
  final bool countsBodyweight;

  /// [TrendsData.chartsFrom]: non-null while the charts are windowed.
  final DateTime? chartsFrom;
  final String? selectedId;
  final ValueChanged<String> onSelect;

  /// The 1RM chart's range; null picks it by the lift ([liftChart]).
  final ChartRange? range;
  final ValueChanged<ChartRange> onRange;
  final WeeklyMetric metric;
  final ValueChanged<WeeklyMetric> onMetric;
  final MuscleMetric muscleMetric;
  final ValueChanged<MuscleMetric> onMuscleMetric;
  final HardSetPeriod period;
  final ValueChanged<HardSetPeriod> onPeriod;

  String _vol(double kg) => formatCompact(unit.fromKg(kg));

  /// The empty states' one button (decisions.md, "one rule"): the workout
  /// Home's Up next offers ([offeredNext], its Change pick included), so a
  /// lifter with a plan starts its day, not a blank freeform workout. With
  /// no routine to start (none, or none with exercises), freeform, under
  /// its one name. The pick is only read here; Home clears a stale one.
  ({String label, IconData icon, VoidCallback onPressed}) _firstWorkout(BuildContext context) {
    final routines = context.watch<RoutineStore>();
    final withExercises = {
      for (final r in routines.routines)
        if (routines.itemsFor(r.id).isNotEmpty) r.id,
    };
    final next = offeredNext(routines, data.history, withExercises,
        pick: context.read<SettingsController>().upNextPick.read());
    if (next != null && !next.needsExercises) {
      return (
        // The name as the plan stored it, already in the lifter's language.
        label: tr('Start {0}', [next.routine.name]),
        icon: Icons.play_arrow_rounded,
        onPressed: () => startWorkout(context, routine: next.routine),
      );
    }
    return (label: tr(kStartFreeformLabel), icon: Icons.bolt_rounded, onPressed: () => startWorkout(context));
  }

  /// An [EmptyState] with [_firstWorkout]'s button, built again when Home's
  /// Change pick moves: Home is built beside this tab, so a pick there
  /// wouldn't rebuild it otherwise.
  Widget _empty(BuildContext context, {required IconData icon, required String title, required String message}) =>
      ListenableBuilder(
        listenable: context.read<SettingsController>().upNextPick,
        builder: (context, _) {
          final start = _firstWorkout(context);
          return EmptyState(
            icon: icon,
            title: title,
            message: message,
            actionLabel: start.label,
            actionIcon: start.icon,
            onAction: start.onPressed,
          );
        },
      );

  Widget emptyOverview(BuildContext context) => _empty(
        context,
        icon: Icons.insights_rounded,
        title: tr('Trends need a workout'),
        message:
            tr('Finish your first workout to see weight lifted, personal records and estimated 1RM here.'),
      );

  Widget get statTiles => Row(
        children: [
          Expanded(
            child: StatTile(
              label: tr('{0} lifted', [unit.label]),
              value: _vol(data.totalVolume),
              icon: Icons.stacked_bar_chart_rounded,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: StatTile(
              // The app's word for it, as Home's tile and History say.
              label: tr('Workouts'),
              value: '${data.sessions.length}',
              icon: Icons.event_available_rounded,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: StatTile(
              label: tr('PRs set'),
              value: '${data.prs.prEvents}',
              icon: Icons.emoji_events_rounded,
            ),
          ),
        ],
      );

  /// [w]'s value of the chosen metric, in the chart's units (minutes,
  /// weight in the lifter's unit, sets).
  double _weekValue(WeeklyPoint w) => switch (metric) {
        WeeklyMetric.duration => w.durationSeconds / 60,
        WeeklyMetric.volume => unit.fromKg(w.volume),
        WeeklyMetric.sets => w.sets.toDouble(),
      };

  /// A bar's label, short enough for a narrow bar: "45m", "2.5h", "4.7k", "18".
  String _barLabel(double v) => switch (metric) {
        WeeklyMetric.duration => v < 60 ? '${v.round()}m' : '${formatNumber((v / 6).round() / 10)}h',
        WeeklyMetric.volume => formatCompact(v),
        WeeklyMetric.sets => formatNumber(v),
      };

  /// A week's value as words: "1h 05m", "4.7k kg", "18 sets".
  String _spokenValue(WeeklyPoint w) => switch (metric) {
        WeeklyMetric.duration => formatWorkoutLength(w.durationSeconds),
        WeeklyMetric.volume => '${_vol(w.volume)} ${unit.label}',
        WeeklyMetric.sets => plural(w.sets, 'set'),
      };

  /// The weekly chart's title: plainer for volume without strength charts.
  String get _weeklyTitle => !strengthCharts && metric == WeeklyMetric.volume
      ? tr('Total weight lifted per week')
      : metric.title;

  _Card weekly(BuildContext context) {
    final p = context.palette;
    final weeks = data.weekly;
    final thisWeek = weeks.last;
    final title = _weeklyTitle;
    String spoken(WeeklyPoint w) =>
        '${w == thisWeek ? HardSetPeriod.thisWeek.spoken : weekLabel(w.weekStart)} ${_spokenValue(w)}';
    final bars = [
      for (final w in weeks)
        BarDatum(
          weekLabel(w.weekStart),
          _weekValue(w),
          // This week is still filling up: outlined, so it doesn't read as
          // a drop next to the finished weeks.
          color: w == thisWeek ? p.selectionEdge : null,
          partial: w == thisWeek,
          note: w == thisWeek ? tr('so far') : null,
        ),
    ];
    final chartLabel = tr('{0}, last {1} weeks: {2}', [title, weeks.length, weeks.map(spoken).join(listComma)]);
    String rule(WeeklyMetric m) => switch (m) {
          WeeklyMetric.duration => tr('Each workout from start to finish, added up'),
          // P3's counting: warm-ups are left out (SetType.countsForVolume);
          // P8's: body weight where it is the load (VolumeRules), unless
          // Settings turned that off.
          WeeklyMetric.volume => countsBodyweight
              ? tr('Reps × weight, added up over every working set (warm-ups left out; your body weight counted where it is the load)')
              : tr('Reps × weight, added up over every working set (warm-ups left out; body weight not counted, as set in Settings › Body & health)'),
          WeeklyMetric.sets =>
            tr('Every working set logged (warm-ups left out), a left and right pair counted once'),
        };
    return _section(
      title: title,
      // One line whatever the chip, so the chips under the chart stay where
      // the thumb left them; how each metric is counted is behind the (?),
      // all three at once. The 8 weeks stay in sight: the chart's span is
      // fixed (decisions.md, P2d).
      caption: tr('Last 8 weeks. The outlined bar is this week so far.'),
      explain: (
        title: tr('How weekly totals are counted'),
        lines: [for (final m in WeeklyMetric.values) (m.label, rule(m))],
      ),
      child: (fill) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // "This week" first, as Hevy's chart leads with it. At large text
          // the words go under the number: side by side, "7.7k kg" at 200%
          // left them no room on a 360 dp phone (found at the merge of main
          // into ux1).
          MergeSemantics(
            child: isLargeText(context)
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_spokenValue(thisWeek), style: AppType.numeral(26, color: p.textPrimary)),
                      Text(tr('this week · {0}', [plural(thisWeek.sessions, 'workout')]), style: context.secondaryText),
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(_spokenValue(thisWeek), style: AppType.numeral(26, color: p.textPrimary)),
                      const SizedBox(width: AppSpacing.sm),
                      Flexible(
                        child: Text(
                          tr('this week · {0}', [plural(thisWeek.sessions, 'workout')]),
                          style: context.secondaryText,
                        ),
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: AppSpacing.md),
          // Filling, the bars grow with the card it is paired with, up to
          // [_maxBarsHeight]: beside the muscle map on an iPad that card is
          // about 1,000 dp tall, and the bars stretched into pillars. Past
          // it the room stays under the chips.
          if (fill)
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: _maxBarsHeight),
                child: SimpleBarChart.fill(data: bars, valueLabel: _barLabel, semanticLabel: chartLabel),
              ),
            )
          else
            SimpleBarChart(data: bars, valueLabel: _barLabel, semanticLabel: chartLabel),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            children: [
              for (final m in WeeklyMetric.values)
                GlassChip(label: m.label, selected: m == metric, onTap: () => onMetric(m)),
            ],
          ),
        ],
      ),
    );
  }

  /// Overview's muscle card: hard sets per muscle (logging.md §19, free
  /// as hevy-reference H20 asks) on the front and back figures and as bars
  /// against the 10–20 band, for this week so far, last week or a 4-week
  /// average; or, toggled, the weight lifted by muscle group.
  _Card muscles(BuildContext context) {
    final toggle = Wrap(
      spacing: AppSpacing.sm,
      children: [
        for (final m in MuscleMetric.values)
          GlassChip(label: m.label, selected: m == muscleMetric, onTap: () => onMuscleMetric(m)),
      ],
    );
    if (muscleMetric == MuscleMetric.weight) {
      return _section(
        title: tr('Weight lifted by muscle group'),
        // Its span differs from the cards beside it, so it stays in sight:
        // all time, or the free 4 months without Pro once on sale (FreeCharts).
        caption: chartsFrom == null ? tr('All time') : tr('The last {0} months', ['${FreeCharts.months}']),
        explain: (
          title: tr('How weight by muscle is counted'),
          lines: [
            (
              null,
              switch ((chartsFrom == null, countsBodyweight)) {
                (true, true) => tr('All time, reps × weight over every working set, your body weight counted where it is the load'),
                (true, false) => tr('All time, reps × weight over every working set; body weight not counted, as set in Settings › Body & health'),
                (false, true) => tr('The last {0} months, reps × weight over every working set, your body weight counted where it is the load', ['${FreeCharts.months}']),
                (false, false) => tr('The last {0} months, reps × weight over every working set; body weight not counted, as set in Settings › Body & health', ['${FreeCharts.months}']),
              },
            ),
            (null, tr('Each exercise\'s weight all goes to its own muscle group.')),
          ],
        ),
        child: (_) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            toggle,
            const SizedBox(height: AppSpacing.md),
            HorizontalBars(
              data: [
                for (final e in data.byGroup)
                  BarDatum(e.key, unit.fromKg(e.value), color: context.palette.muscle(e.key)),
              ],
              valueLabel: formatCompact,
            ),
            const ChartWindowNote(),
          ],
        ),
      );
    }
    final band = StatsService.hardSetBand;
    return _section(
      title: tr('Hard sets per muscle'),
      // The band's "not a prescription" stays in sight (decisions.md, P8's
      // hard sets: the range is guidance, logging.md marks it [weak]); the
      // counting rules are behind the (?).
      caption: tr('Shaded: {0}–{1} sets a week, a commonly cited range, not a prescription.',
          [formatNumber(band.low), formatNumber(band.high)]),
      explain: (
        title: tr('How hard sets are counted'),
        lines: [
          (null, tr('Working and failure sets at RPE 7 or harder count. Sets without an RPE count too.')),
          (null, tr('A left and right pair counts once.')),
          (null, tr('A muscle an exercise also works counts half a set.')),
        ],
      ),
      child: (_) => _HardSetsBody(
        sets: data.hardSets(period),
        period: period,
        averageWeeks: data.averageWeeks,
        onPeriod: onPeriod,
        toggle: toggle,
      ),
    );
  }

  /// Trends › Body (logging.md §16.2): the latest weigh-in and its change,
  /// opening Measures.
  _Card body(BuildContext context) => _Card(
        label: SectionLabel(
          tr('Body weight'),
          // Measures and the progress photos live here (owner, 13 Oct: the
          // side menu that held them is gone). No Pro badge by Photos: on a
          // phone it dropped to a line of its own under the title (owner,
          // 19 Oct); the photos screen says where Pro stands.
          trailing: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.6),
            child: Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                AdaptiveTextButton(label: tr('Measures'), onPressed: () => openMeasures(context)),
                AdaptiveTextButton(
                  label: tr('Photos'),
                  onPressed: () => Navigator.of(context).pushNamed(AppRoutes.progressPhotos),
                ),
              ],
            ),
          ),
        ),
        // Paired, the panel stretches to its neighbour's height by itself.
        body: (_) => const _BodySummary(),
      );

  Widget emptyLifts(BuildContext context) => _empty(
        context,
        icon: Icons.show_chart_rounded,
        title: strengthCharts ? tr('No lifts to chart yet') : tr('No best sets yet'),
        message: strengthCharts
            ? tr('Log a set and its estimated one-rep max shows here, workout by workout, with your personal records.')
            : tr('Log a set and your best one of each exercise shows here.'),
      );

  /// Lifts with sets, none of them with a weight (pull-ups, planks): no
  /// 1RM to estimate.
  bool get _noWeightedLifts => !data.isEmpty && data.trackedIds.isEmpty;

  static String get _noWeightedText =>
      tr('The estimated 1RM charts lifts done with a weight. Your bodyweight work\'s records are on each exercise\'s page.');

  _Card liftChart(BuildContext context) {
    if (_noWeightedLifts) {
      return _section(
        title: tr('Estimated 1RM progression'),
        child: (_) => Text(_noWeightedText, style: context.secondaryText),
      );
    }
    final id = selectedId;
    final progression = id == null ? const <OneRepMaxPoint>[] : data.progressionOf(id);
    final name = id == null ? '' : data.names[id] ?? tr('Exercise');
    // Placed by date over a range, with the dates under it, as the
    // exercise's page draws it (ux.md's start/end dates): a two-month
    // break looks like one, and two years of bench aren't 200 dots in a
    // row.
    final now = clock.now();
    // A year or all time only with Pro once it is on sale (FreeCharts).
    final range = chartRangeFor(
        this.range ??
            (progression.isNotEmpty && ChartRange.fourMonths.includes(progression.last.date, now)
                ? ChartRange.fourMonths
                : ChartRange.all),
        full: chartsFrom == null);
    final shown = [for (final pt in progression) if (range.includes(pt.date, now)) pt];
    final spoken = shown.isEmpty
        ? null
        : tr('Estimated one-rep max for {0} over {1} in {2}: from {3} to {4}', [name, plural(shown.length, 'workout'), range.spoken, unit.format(shown.first.value), unit.format(shown.last.value)]);
    Widget chart(bool fill) => RangedSparkLine(
          dates: [for (final pt in shown) pt.date],
          values: [for (final pt in shown) unit.fromKg(pt.value)],
          range: range,
          now: now,
          formatDate: _shortDate,
          semanticLabel: spoken,
          emptyText: progression.isEmpty ? null : tr('No workouts with it in {0}.', [range.spoken]),
          fill: fill,
        );
    return _section(
      title: tr('Estimated 1RM progression'),
      // A goal starts from the lift in view, not from a second pick of it.
      trailing: id == null ? null : _LiftGoalButton(exerciseId: id),
      child: (fill) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LiftPicker(
            names: data.liftNames,
            selectedId: id,
            onSelected: onSelect,
          ),
          const SizedBox(height: AppSpacing.lg),
          // Filling, the chart grows with the card it is paired with.
          if (fill) Expanded(child: chart(true)) else chart(false),
          const SizedBox(height: AppSpacing.sm),
          Text(
            _progressCaption(progression, shown, range),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: AppSpacing.sm),
          ChartRangeControl(selected: range, onChanged: onRange, place: UpsellPlace.trends),
        ],
      ),
    );
  }

  /// "Oct 5", or "Oct 5, 2025" from another year.
  static String _shortDate(DateTime d) =>
      d.year == clock.now().year ? DateFormat.MMMd().format(d) : DateFormat.yMMMd().format(d);

  /// "Latest 105 kg · +12.5 kg since Aug 10": the latest of all time, the
  /// change over the [shown] points in [range].
  String _progressCaption(List<OneRepMaxPoint> points, List<OneRepMaxPoint> shown, ChartRange range) {
    if (points.isEmpty) return tr('No weighted sets of this exercise yet.');
    final latest = tr('Latest {0}', [unit.format(points.last.value)]);
    if (points.length == 1) {
      return tr('{0} · first logged {1}', [latest, DateFormat.MMMd().format(points.first.date)]);
    }
    if (shown.isEmpty) return latest;
    if (shown.length == 1) return tr('{0} · {1}', [latest, tr('One workout in {0}', [range.spoken])]);
    final change = shown.last.value - shown.first.value;
    final sign = change < 0 ? '−' : '+';
    return tr('{0} · {1}{2} since {3}', [latest, sign, unit.format(change.abs()), _shortDate(shown.first.date)]);
  }

  /// The rows Personal records and Best sets show beside another card or
  /// on the dashboard. Paired ([_pair]), a longer list would stretch its
  /// neighbour (the 1RM chart, the goals) to its own height; the rest are a
  /// "See all" away, as Home's Recent activity is (decisions.md, ux2-a).
  static const listCap = 8;

  /// "See all 15 records" by a cut card's title, opening the whole list.
  Widget _seeAll(BuildContext context, {required bool bestSets, required int count}) => AdaptiveTextButton(
        label: tr('See all {0}', [bestSets ? plural(count, 'exercise') : plural(count, 'record')]),
        onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => _FullList(bestSets: bestSets, selectedId: selectedId, onSelect: onSelect),
        )),
      );

  /// Up to [limit] records, strongest first; all of them with null (the
  /// Lifts tab, where the card is stacked on its own page).
  _Card records(BuildContext context, {int? limit = listCap}) {
    final rows = data.liftRecords;
    final cut = limit != null && rows.length > limit;
    return _section(
      title: tr('Personal records'),
      trailing: cut ? _seeAll(context, bestSets: false, count: rows.length) : null,
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: (_) => Column(
        children: [
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Text(tr('No weighted records yet.'), style: context.secondaryText),
            ),
          for (final r in cut ? rows.take(limit) : rows)
            _PrRow(
              exercise: data.exercises[r.exerciseId],
              name: data.names[r.exerciseId] ?? tr('Exercise'),
              oneRm: unit.format(r.bestOneRepMax),
              heaviest: unit.format(r.heaviestWeight),
              date: DateFormat.MMMd().format(r.achievedOn),
              selected: r.exerciseId == selectedId,
              // Its records and history (H18); back here, its chart.
              onTap: () {
                onSelect(r.exerciseId);
                _openDetail(context, r.exerciseId);
              },
            ),
        ],
      ),
    );
  }

  /// "Best sets": each exercise's heaviest set (most reps for bodyweight),
  /// in place of the records and the 1RM chart. Up to [limit], as
  /// [records]; bodyweight sets sort last, so they are the first cut and
  /// "See all" counts exercises, not records.
  _Card bestSets(BuildContext context, {int? limit = listCap}) {
    final rows = data.bestSets;
    final cut = limit != null && rows.length > limit;
    return _section(
      title: tr('Best sets'),
      trailing: cut ? _seeAll(context, bestSets: true, count: rows.length) : null,
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: (_) => Column(
        children: [
          for (final b in cut ? rows.take(limit) : rows)
            _BestSetRow(
              exercise: data.exercises[b.exerciseId],
              name: data.names[b.exerciseId] ?? tr('Exercise'),
              best: _bestText(b, unit),
              date: DateFormat.MMMd().format(b.date),
              onTap: () => _openDetail(context, b.exerciseId),
            ),
          // Its footer, where the records would be: the charts the level
          // hides, and the way to them.
          const _ChartsHint(),
        ],
      ),
    );
  }

  /// "100 kg × 5", or "20 reps" for bodyweight.
  static String _bestText(BestSet b, WeightUnit unit) =>
      b.isBodyweight ? plural(b.reps, 'rep') : '${unit.format(b.weightKg)} × ${b.reps}';

  /// The exercise detail of [exerciseId] (hevy-reference H18), when the
  /// library still has it.
  void _openDetail(BuildContext context, String exerciseId) {
    final e = context.read<LibraryStore>().find(exerciseId);
    if (e != null) openExerciseDetail(context, e);
  }

  /// The Lifts tab's cards: the chart over the records, or with
  /// [sideBySide] the two in one row; "Best sets" alone without strength
  /// charts. Stacked, the list is whole; side by side it is cut as on the
  /// dashboard ([listCap]).
  List<Widget> liftsPage(BuildContext context, {required bool sideBySide}) {
    if (data.isEmpty) return [emptyLifts(context)];
    if (!strengthCharts) return [bestSets(context, limit: null).stacked];
    if (_noWeightedLifts) {
      return [
        EmptyState(
          icon: Icons.show_chart_rounded,
          title: tr('No weighted lifts yet'),
          message: _noWeightedText,
        ),
      ];
    }
    return sideBySide
        ? [_pair(liftChart(context), records(context))]
        : [liftChart(context).stacked, records(context, limit: null).stacked];
  }
}

/// A titled card: its title line, and what goes under it (an optional
/// caption, then the panel). The two are built apart so a dashboard row
/// can put two titles on one line and end two cards on one line ([_pair]).
class _Card {
  const _Card({required this.label, required this.body});

  final Widget label;

  /// With `fill` true the panel takes the height it is given.
  final Widget Function(bool fill) body;

  /// The title over its card, at the card's own height.
  Widget get stacked => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [label, body(false)],
      );
}

/// A [_Card] of [title] over a glass panel holding [child]. The child is
/// told whether the panel fills a given height. With [explain], a (?) by
/// the title opens how the card is counted ([_explain]); [trailing] (a
/// text button: "See all") takes its place.
_Card _section({
  required String title,
  required Widget Function(bool fill) child,
  String? caption,
  _Explainer? explain,
  Widget? trailing,
  EdgeInsetsGeometry padding = const EdgeInsets.all(AppSpacing.lg),
}) =>
    _Card(
      label: SectionLabel(
        title,
        trailing: trailing != null || explain == null
            ? trailing
            : Builder(
                builder: (context) => IconButton(
                  // Each its own name: two (?) on Overview must not sound alike.
                  tooltip: explain.title,
                  icon: Icon(Icons.help_outline_rounded, color: context.palette.textSecondary),
                  onPressed: () => _explain(context, explain),
                ),
              ),
      ),
      body: (fill) {
        final panel = GlassPanel(padding: padding, child: child(fill));
        return Builder(
          builder: (context) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (caption != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                      AppSpacing.cardInset, 0, AppSpacing.cardInset, AppSpacing.sm),
                  child: Text(caption, style: Theme.of(context).textTheme.bodySmall),
                ),
              fill ? Expanded(child: panel) : panel,
            ],
          ),
        );
      },
    );

/// How a card is counted: the sheet's title (also the (?)'s tooltip), and
/// its paragraphs, each with an optional lead ("Volume").
typedef _Explainer = ({String title, List<(String?, String)> lines});

/// The (?) beside a card's title: how it is counted, in a glass sheet, as
/// the exercise page's "How records are counted" (the app's explainers are
/// sheets, with UX round 1's close X).
Future<void> _explain(BuildContext context, _Explainer explain) => showGlassSheet<void>(
      context,
      builder: (ctx) {
        final p = ctx.palette;
        final body = TextStyle(color: p.textSecondary, fontSize: 15, height: 1.4);
        return SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(explain.title, style: Theme.of(ctx).textTheme.titleLarge),
              for (final (lead, line) in explain.lines) ...[
                const SizedBox(height: AppSpacing.md),
                if (lead != null) Text(lead, style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700)),
                Text(line, style: body),
              ],
              const SizedBox(height: AppSpacing.lg),
              PrimaryButton(label: tr('Got it'), onPressed: () => Navigator.pop(ctx)),
            ],
          ),
        );
      },
    );

/// Two cards side by side: their titles on one line (a title with a text
/// button beside it sits a little lower, and the other follows it), and
/// the cards as tall as the taller one, so no gap opens under the shorter.
/// A screen reader still reads each title with its own card.
Widget _pair(_Card start, _Card end) {
  Widget ordered(double order, Widget child) =>
      Semantics(container: true, sortKey: OrdinalSortKey(order), child: child);
  const gap = SizedBox(width: AppSpacing.xl);
  return Semantics(
    container: true,
    explicitChildNodes: true,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Expanded(child: ordered(0, start.label)),
            gap,
            Expanded(child: ordered(2, end.label)),
          ],
        ),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: ordered(1, start.body(true))),
              gap,
              Expanded(child: ordered(3, end.body(true))),
            ],
          ),
        ),
      ],
    ),
  );
}

/// Phones and small tablets: Overview | Lifts | Goals.
class _Tabs extends StatelessWidget {
  const _Tabs({required this.parts, required this.liftsSideBySide, required this.sections});

  final _Parts parts;

  /// The tab shown, kept outside the tabs ([TrendsTabController]).
  final TrendsTabController sections;

  /// Chart and records side by side (a tablet held sideways).
  final bool liftsSideBySide;

  @override
  Widget build(BuildContext context) {
    final empty = parts.data.isEmpty;
    Widget page(List<Widget> children) => _KeepAlive(
          child: ListView(
            padding: EdgeInsets.fromLTRB(
                AppSpacing.lg, AppSpacing.md, AppSpacing.lg, navClearance(context)),
            children: children,
          ),
        );
    return DefaultTabController(
      length: TrendsSection.values.length,
      initialIndex: sections.section.value.index,
      child: TabSectionSync(
        section: sections.section,
        values: TrendsSection.values,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              child: TabBar(
                // Large text would clip three fixed tabs on a phone ("Overv…").
                isScrollable: isLargeText(context),
                tabAlignment: isLargeText(context) ? TabAlignment.start : null,
                tabs: [for (final s in TrendsSection.values) Tab(text: s.label, height: 48)],
              ),
            ),
            Expanded(
              child: TabBarView(
                children: [
                  page(empty
                      ? [parts.emptyOverview(context), parts.body(context).stacked]
                      : [
                          parts.statTiles,
                          parts.weekly(context).stacked,
                          _insightsPlus,
                          // The short body card (and its way to Measures and
                          // the photos) before the long muscle card.
                          parts.body(context).stacked,
                          // In the muscle card's place, the same line as
                          // under Best sets (the dashboard has only that one).
                          if (parts.strengthCharts)
                            parts.muscles(context).stacked
                          else
                            const _ChartsHint(
                              padding: EdgeInsets.fromLTRB(
                                  AppSpacing.cardInset, AppSpacing.lg, AppSpacing.cardInset, AppSpacing.md),
                            ),
                        ]),
                  page(parts.liftsPage(context, sideBySide: liftsSideBySide)),
                  page([_goals(compactTitle: true).stacked]),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Insights+ (Pro), under This week once Pro is on sale: at Overview's end,
/// under the long muscle card, it was out of sight, and it met that card's
/// edge with no gap (owner, 19 Oct). The next card's title brings its own
/// space below.
const _insightsPlus = InsightsPlusRow(margin: EdgeInsets.only(top: AppSpacing.lg));

/// From 840 dp: everything on one page, the cards paired in rows.
class _Dashboard extends StatelessWidget {
  const _Dashboard({required this.parts, required this.landscape, required this.sections});

  final _Parts parts;
  final bool landscape;

  /// Asked for a section (Home's This week), it scrolls to its card.
  final TrendsTabController sections;

  @override
  Widget build(BuildContext context) {
    final goals = _goals();
    // Where each section is: [child] holds the cards of [of].
    Widget at(List<TrendsSection> of, Widget child) =>
        of.fold(child, (inner, s) => KeyedSubtree(key: sections.cardOf(s), child: inner));
    return ListView(
      padding: EdgeInsets.only(bottom: navClearance(context)),
      children: [
        // The page's top (the Progress tab's header is above it).
        at(const [TrendsSection.overview], const SizedBox(height: AppSpacing.sm)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ...parts.data.isEmpty
                ? [
                    at(const [TrendsSection.lifts], parts.emptyOverview(context)),
                    at(const [TrendsSection.goals], _pair(goals, parts.body(context))),
                  ]
                : !parts.strengthCharts
                ? [
                    parts.statTiles,
                    parts.weekly(context).stacked,
                    _insightsPlus,
                    at(const [TrendsSection.lifts, TrendsSection.goals], _pair(parts.bestSets(context), goals)),
                    parts.body(context).stacked,
                  ]
                : [
                    parts.statTiles,
                    _pair(parts.weekly(context), parts.muscles(context)),
                    _insightsPlus,
                    // Sideways the lift's chart and records read as one;
                    // upright, the chart pairs with the goals and the
                    // records take the full width.
                    if (landscape) ...[
                      at(const [TrendsSection.lifts], _pair(parts.liftChart(context), parts.records(context))),
                      at(const [TrendsSection.goals], _pair(goals, parts.body(context))),
                    ] else ...[
                      at(const [TrendsSection.lifts, TrendsSection.goals], _pair(parts.liftChart(context), goals)),
                      parts.records(context).stacked,
                      parts.body(context).stacked,
                    ],
                  ],
            ],
          ),
        ),
      ],
    );
  }
}

/// The Body weight card: the latest weigh-in, its day and the change over
/// 30 days ([recentChangeText], as Measures' card says it), opening
/// Measures, and Log beside it, as Settings' Body weight row has (the next
/// weigh-in is one tap, not Measures and its +). Before the first weigh-in
/// it offers to log one.
class _BodySummary extends StatelessWidget {
  const _BodySummary();

  Future<void> _log(BuildContext context) async {
    final result = await showMeasurementSheet(context, kind: MeasurementKind.weight);
    if (result == null || result.deleted || !context.mounted) return;
    showSnack(context, measurementSavedMessage(result.measurement, edited: false));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final body = context.watch<BodyStore>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    const kind = MeasurementKind.weight;
    final weighIns = body.history(kind);
    if (weighIns.isEmpty) {
      return GlassPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(tr('Log your body weight to follow it here. Waist, body fat and the other measurements are in Measures.'), style: context.secondaryText),
            const SizedBox(height: AppSpacing.md),
            GlassButton(label: tr('Log body weight'), icon: Icons.add, expand: true, onPressed: () => _log(context)),
          ],
        ),
      );
    }
    final latest = weighIns.first;
    final change = recentChangeText(body.recentChange(kind, now: clock.now())!, unit);
    // Two buttons side by side, not one inside the other: the weigh-in
    // opens Measures, Log opens the sheet.
    final info = MergeSemantics(
      child: Semantics(
        button: true,
        hint: tr('Opens Measures'),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadii.sm),
          onTap: () => openMeasures(context),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.end,
                      spacing: AppSpacing.sm,
                      children: [
                        Text(kind.format(latest.value, unit), style: AppType.numeral(26, color: p.textPrimary)),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 3),
                          child: Text(DateFormat.MMMd().format(latest.measuredAt), style: context.secondaryText),
                        ),
                      ],
                    ),
                    Text(change, style: context.secondaryText),
                  ],
                ),
              ),
              ExcludeSemantics(child: Icon(Icons.chevron_right_rounded, color: p.textSecondary)),
            ],
          ),
        ),
      ),
    );
    // "Log" on screen, "Log body weight" to a screen reader among the cards.
    final log = Semantics(
      container: true,
      button: true,
      label: tr('Log body weight'),
      onTap: () => _log(context),
      excludeSemantics: true,
      child: AdaptiveTextButton(label: tr('Log'), onPressed: () => _log(context)),
    );
    return GlassPanel(
      child: isLargeText(context)
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [info, log])
          : Row(children: [Expanded(child: info), const SizedBox(width: AppSpacing.xs), log]),
    );
  }
}

/// Where [Feature.strengthCharts] is off by the level's default (a
/// Beginner's, roadmap §4.3): one quiet line that the charts exist, and the
/// way to turn them on (Training settings, scrolled to the switch). Level
/// gates hide, they don't delete; a lifter who switched the charts off
/// themselves, at any level, isn't asked again. "Turn on", not "Show": in
/// this app "Show" reveals something in place, and this goes to a screen.
class _ChartsHint extends StatelessWidget {
  const _ChartsHint({this.padding = const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.sm, AppSpacing.lg, 0)});

  /// In a card, in line with its rows; on its own, with the titles.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final profile = context.watch<TrainingProfile>();
    if (profile.overrides.containsKey(Feature.strengthCharts)) return const SizedBox.shrink();
    // A column, not a row with a separator, so it wraps at large text and
    // mirrors in Arabic.
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr('Hard sets per muscle, the muscle map and estimated 1RM charts are hidden at your level.'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: AdaptiveTextButton(
              label: tr('Turn on in Training settings'),
              semanticsLabel: tr('Turn on strength charts in Training settings'),
              onPressed: () => openTrainingSettings(context, focus: Feature.strengthCharts),
            ),
          ),
        ],
      ),
    );
  }
}

/// Keeps a tab's page (and its scroll position) while another tab shows.
class _KeepAlive extends StatefulWidget {
  const _KeepAlive({required this.child});
  final Widget child;

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// By the 1RM chart's title: "Set a goal" for the lift charted (a target
/// 1RM for it, the field ready to type in), or "Edit goal" once it has one,
/// so a lift doesn't get two. Not "Add goal": on the dashboard the Goals
/// card's own is beside it. Saved from the Lifts tab, with the goals on
/// another tab, a snackbar says so and leads there (a snackbar after the
/// sheet has closed, not in it).
class _LiftGoalButton extends StatelessWidget {
  const _LiftGoalButton({required this.exerciseId});
  final String exerciseId;

  Future<void> _open(BuildContext context, Goal? goal) async {
    final messenger = ScaffoldMessenger.of(context);
    final tabs = DefaultTabController.maybeOf(context);
    final reader = MediaQuery.accessibleNavigationOf(context);
    final saved =
        await showGoalForm(context, goal: goal, type: GoalType.targetOneRepMax, exerciseId: exerciseId);
    if (!saved || tabs == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(tr('Goal saved')),
        persist: reader,
        action: SnackBarAction(
          label: tr('See goals'),
          onPressed: () => tabs.animateTo(TrendsSection.goals.index),
        ),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final goal = context.watch<GoalStore>().goals.where(
        (g) => g.type == GoalType.targetOneRepMax && g.targetExerciseId == exerciseId).firstOrNull;
    return AdaptiveTextButton(
      label: goal == null ? tr('Set a goal') : tr('Edit goal'),
      onPressed: () => _open(context, goal),
    );
  }
}

class _PrRow extends StatelessWidget {
  const _PrRow({
    required this.exercise,
    required this.name,
    required this.oneRm,
    required this.heaviest,
    required this.date,
    required this.selected,
    required this.onTap,
  });
  /// Its thumbnail; a gone exercise has the medal.
  final Exercise? exercise;
  final String name;
  final String oneRm;
  final String heaviest;
  final String date;

  /// Whether this lift is on the chart.
  final bool selected;

  /// Opens the lift's detail, and charts it here.
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      selected: selected,
      button: true,
      hint: tr('Opens its records and history'),
      child: InkWell(
        onTap: onTap,
        child: Ink(
          color: selected ? p.glassFillStrong : Colors.transparent,
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: 8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Row(
              children: [
                _RowThumb(exercise: exercise, icon: Icons.emoji_events_rounded),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        tr('Heaviest {0} · {1}', [heaviest, date]),
                        style: TextStyle(color: p.textTertiary, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(oneRm, style: AppType.numeral(20)),
                    Text(
                      tr('est. 1RM'),
                      style: TextStyle(color: p.textTertiary, fontSize: 11),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A records row's lead: the exercise's thumbnail (its name is read beside
/// it), or [icon] in gold for one no longer in the library.
class _RowThumb extends StatelessWidget {
  const _RowThumb({required this.exercise, required this.icon});
  final Exercise? exercise;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final e = exercise;
    if (e == null) return Icon(icon, size: 18, color: PlateColors.yellow);
    return ExerciseThumb(exercise: e, size: 36, excludeFromSemantics: true);
  }
}

/// One exercise's best set: its name and day, then the set. Tap for the
/// exercise's detail (H18).
class _BestSetRow extends StatelessWidget {
  const _BestSetRow({
    required this.exercise,
    required this.name,
    required this.best,
    required this.date,
    required this.onTap,
  });

  /// Its thumbnail; a gone exercise has the star.
  final Exercise? exercise;
  final String name;

  /// "100 kg × 5", or "20 reps" for bodyweight.
  final String best;
  final String date;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return MergeSemantics(
      child: Semantics(
        button: true,
        hint: tr('Opens its records and history'),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg, vertical: 8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 40),
              child: Row(
                children: [
                  _RowThumb(exercise: exercise, icon: Icons.star_rounded),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        Text(date, style: TextStyle(color: p.textTertiary, fontSize: 12)),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Text(best, style: AppType.numeral(20)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Every personal record, or with [bestSets] every exercise's best set: the
/// list a Trends card cuts at [_Parts.listCap], on a page of its own. It
/// works its rows out from the stores, so an edit made from an exercise's
/// page it opens shows on return, and builds them as they scroll in (a
/// thumbnail each). A long list takes typing, as the lift picker does.
class _FullList extends StatefulWidget {
  const _FullList({required this.bestSets, required this.selectedId, required this.onSelect});

  final bool bestSets;

  /// The lift on Trends' chart, marked; a record tapped here is charted
  /// there on the way back.
  final String? selectedId;
  final ValueChanged<String> onSelect;

  @override
  State<_FullList> createState() => _FullListState();
}

class _FullListState extends State<_FullList> {
  final _filter = TextEditingController();
  late String? _selected = widget.selectedId;

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  void _open(String exerciseId) {
    final e = context.read<LibraryStore>().find(exerciseId);
    if (e != null) openExerciseDetail(context, e);
  }

  @override
  Widget build(BuildContext context) {
    final history = context.watch<HistoryStore>();
    final library = context.watch<LibraryStore>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    String nameOf(String id) => library.find(id)?.displayName ?? tr('Exercise');
    final query = _filter.text.trim().toLowerCase();
    bool matches(String id) => query.isEmpty || nameOf(id).toLowerCase().contains(query);
    final records = widget.bestSets ? const <PersonalRecord>[] : TrendsData.liftRecordsOf(history, library);
    final best = widget.bestSets
        ? StatsService.bestSets(sessions: history.sessions, setsBySession: history.setsBySession)
        : const <BestSet>[];
    final total = widget.bestSets ? best.length : records.length;
    final shownRecords = [for (final r in records) if (matches(r.exerciseId)) r];
    final shownBest = [for (final b in best) if (matches(b.exerciseId)) b];
    final count = widget.bestSets ? shownBest.length : shownRecords.length;

    Widget row(int i) {
      if (widget.bestSets) {
        final b = shownBest[i];
        return _BestSetRow(
          exercise: library.find(b.exerciseId),
          name: nameOf(b.exerciseId),
          best: _Parts._bestText(b, unit),
          date: DateFormat.MMMd().format(b.date),
          onTap: () => _open(b.exerciseId),
        );
      }
      final r = shownRecords[i];
      return _PrRow(
        exercise: library.find(r.exerciseId),
        name: nameOf(r.exerciseId),
        oneRm: unit.format(r.bestOneRepMax),
        heaviest: unit.format(r.heaviestWeight),
        date: DateFormat.MMMd().format(r.achievedOn),
        selected: r.exerciseId == _selected,
        onTap: () {
          setState(() => _selected = r.exerciseId);
          widget.onSelect(r.exerciseId);
          _open(r.exerciseId);
        },
      );
    }

    return GlassScaffold(
      appBar: AppBar(title: Text(widget.bestSets ? tr('Best sets') : tr('Personal records'))),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (total >= LiftPicker.filterFrom)
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.sm),
              child: TextField(
                controller: _filter,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  labelText: tr('Search'),
                  prefixIcon: const Icon(Icons.search_rounded),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
          Expanded(
            child: count == 0
                ? Padding(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: Text(tr('No exercises match.'), style: context.secondaryText),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                    itemCount: count,
                    itemBuilder: (_, i) => row(i),
                  ),
          ),
        ],
      ),
    );
  }
}

/// The hard-sets card's panel: the week picked, the muscle map shaded by
/// it, and a bar per muscle against the 10–20 band with what it means in
/// words ("Below range", "In range", "Above range"; this week, still under
/// way, "6 to go" below the band). A Pro lifter's own weekly target from
/// Insights+ takes the band's place in its row's words ("Target 12 met").
class _HardSetsBody extends StatelessWidget {
  const _HardSetsBody({
    required this.sets,
    required this.period,
    required this.averageWeeks,
    required this.onPeriod,
    required this.toggle,
  });

  final Map<MuscleBucket, double> sets;
  final HardSetPeriod period;

  /// The full weeks the average is of: 4, or fewer with less history.
  final int averageWeeks;
  final ValueChanged<HardSetPeriod> onPeriod;

  bool get _shortAverage =>
      period == HardSetPeriod.average && averageWeeks < StatsService.hardSetAverageWeeks;

  /// [period] in a sentence, the average's real weeks included.
  String get _spoken => !_shortAverage
      ? period.spoken
      : averageWeeks == 1
          ? tr('last week, your only full week so far')
          : tr('a week on average over your {0} full weeks so far', [averageWeeks]);

  /// Hard sets | Weight.
  final Widget toggle;

  /// Each muscle row's pictogram.
  static const pictogramSize = 32.0;

  /// Where [n] hard sets in [period] stand, in words: against the lifter's
  /// own weekly [target] when they set one, otherwise against the band.
  /// This week is still filling up, as the weekly chart's outlined bar is,
  /// so below the band it says what is left rather than judging a week that
  /// has barely started (a Monday, or a Saturday in Egypt, read "Below
  /// range" on every muscle). Finished weeks keep "Below range".
  static String status(double n, HardSetPeriod period, {int? target}) {
    if (target != null) return n >= target ? tr('Target {0} met', [target]) : tr('Target {0}', [target]);
    final band = StatsService.hardSetBand;
    if (n < band.low) {
      return period == HardSetPeriod.thisWeek ? tr('{0} to go', [formatNumber(band.low - n)]) : tr('Below range');
    }
    if (n > band.high) return tr('Above range');
    return tr('In range');
  }

  /// [status] in a sentence: "below range", "target 12, met".
  static String spokenStatus(double n, HardSetPeriod period, {int? target}) => target == null
      ? status(n, period).toLowerCase()
      : n >= target
          ? tr('target {0}, met', [target])
          : tr('target {0}', [target]);

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final band = StatsService.hardSetBand;
    // The lifter's own targets, set in Insights+ (Pro). When Pro ends they
    // still show here, read-only: nothing the lifter made is locked (F106,
    // owner 17 Oct). Changing them stays in Insights+, which is Pro's.
    final targets = context.watch<TrainingProfile>().setTargets;
    // The 14 muscles always, so a week without one shows it; the coarse
    // groups (exercises without muscle data) only with sets.
    final rows = [
      for (final b in MuscleBucket.muscles) (b, sets[b] ?? 0.0),
      for (final b in MuscleBucket.values)
        if (!b.isMuscle && (sets[b] ?? 0) > 0) (b, sets[b]!),
    ];
    String names(bool Function(double n) test) => [
          for (final (b, n) in rows)
            if (b.isMuscle && test(n)) b.label,
        ].join(listComma);
    final full = names((n) => n >= band.low);
    final some = names((n) => n > 0 && n < band.low);
    final none = names((n) => n == 0);
    final total = rows.fold(0.0, (t, r) => t + r.$2);
    final spoken = {for (final (b, n) in rows) b.label: spokenStatus(n, period, target: targets[b])};
    final mapLabel = [
      tr('Muscle map of hard sets, {0}', [_spoken]),
      if (full.isNotEmpty) tr('{0} or more: {1}', [formatNumber(band.low), full]),
      if (some.isNotEmpty) tr('fewer: {0}', [some]),
      if (none.isNotEmpty) tr('none: {0}', [none]),
    ].join('. ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // What, then when, then the data: the toggle at the top, where it
        // stays put when tapped, not under some 1,000 dp of rows.
        toggle,
        const SizedBox(height: AppSpacing.md),
        GlassSegmented<HardSetPeriod>(
          values: HardSetPeriod.values,
          selected: period,
          labelOf: (v) => v.label,
          onChanged: onPeriod,
        ),
        // A new lifter's average is of the weeks they have trained in.
        if (_shortAverage) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            averageWeeks == 1
                ? tr('Last week only: your one full week so far.')
                : tr('Averaged over {0} weeks: your full weeks so far.', [averageWeeks]),
            style: context.secondaryText,
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        MuscleMap(
          shades: shadesForSets(sets, fullFrom: band.low),
          semanticLabel: mapLabel,
          height: 190,
        ),
        const SizedBox(height: AppSpacing.sm),
        MuscleMapLegend(items: [
          (MuscleShade.full, tr('{0}+ sets', [formatNumber(band.low)])),
          (MuscleShade.light, tr('Fewer')),
        ]),
        const SizedBox(height: AppSpacing.md),
        if (total == 0)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: Text(
              period == HardSetPeriod.thisWeek
                  ? tr('No hard sets this week yet.')
                  : tr('No hard sets in {0}.', [_spoken]),
              style: context.secondaryText,
            ),
          ),
        HorizontalBars(
          data: [
            for (final (b, n) in rows)
              BarDatum(
                b.label,
                n,
                color: p.accentLarge,
                note: status(n, period, target: targets[b]),
                // This week so far, outlined as the weekly chart's is.
                partial: period == HardSetPeriod.thisWeek,
                // UX round 1's pictogram, the muscle lit as the thumbnails
                // light it (the merge of main into ux1).
                leading: MusclePictogram.muscles(
                  view: PictogramView.ofBucket(b),
                  group: b.muscleGroup,
                  size: _HardSetsBody.pictogramSize,
                ),
              ),
          ],
          valueLabel: formatNumber,
          band: band,
          labelWidth: 96,
          // Hard sets can be fractions (a muscle an exercise also works
          // counts half), so the count is written out rather than plural().
          semanticsOf: (d) => d.value == 1
              ? tr('{0}: 1 hard set, {1}', [d.label, spoken[d.label]!])
              : tr('{0}: {1} hard sets, {2}', [d.label, formatNumber(d.value), spoken[d.label]!]),
        ),
      ],
    );
  }
}

enum _GoalAction { edit, delete }

/// The goals as a [_Card]: the title with "Add goal", then the goal cards.
/// [compactTitle] (the Goals tab, whose name is already on the tab) titles
/// the list "Your goals".
_Card _goals({bool compactTitle = false}) => _Card(
      label: Builder(
        builder: (context) => SectionLabel(
          compactTitle ? tr('Your goals') : tr('Goals'),
          trailing: AdaptiveTextButton(
            label: tr('Add goal'),
            onPressed: () => showGoalForm(context),
          ),
        ),
      ),
      body: (_) => const _GoalList(),
    );

class _GoalList extends StatelessWidget {
  const _GoalList();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final goals = context.watch<GoalStore>().goals;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (goals.isEmpty)
          GlassPanel(
            child: Row(
              children: [
                Icon(Icons.flag_outlined, color: p.textSecondary),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Text(
                    tr('Set a 1RM target or a weekly workout count to track it here.'),
                    style: TextStyle(color: p.textSecondary),
                  ),
                ),
              ],
            ),
          ),
        for (final g in goals)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: _GoalCard(goal: g),
          ),
      ],
    );
  }
}

class _GoalCard extends StatelessWidget {
  const _GoalCard({required this.goal});
  final Goal goal;

  /// Delete, with Undo rather than a question first (owner feedback, UX
  /// round 1): Undo puts the same goal back.
  Future<void> _delete(BuildContext context, String title) async {
    final goals = context.read<GoalStore>();
    final messenger = ScaffoldMessenger.of(context);
    final goal = this.goal;
    try {
      await goals.delete(goal.id);
    } catch (_) {
      if (context.mounted) showSnack(context, tr('Couldn\'t delete the goal. Try again.'));
      return;
    }
    showUndoSnack(
      messenger,
      tr('Deleted "{0}"', [title]),
      undo: () => goals.restore(goal),
      failed: tr('Couldn\'t bring the goal back. Try again.'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final history = context.watch<HistoryStore>();
    final library = context.watch<LibraryStore>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final prog = StatsService.goalProgress(
      goal: goal,
      sessions: history.sessions,
      setsBySession: history.setsBySession,
      now: clock.now(),
      firstWeekday: context.select<SettingsController, int>((s) => s.weekStart),
    );
    final isOneRm = goal.type == GoalType.targetOneRepMax;
    final title = isOneRm
        ? tr('{0} 1RM', [library.find(goal.targetExerciseId ?? '')?.displayName ?? tr('Exercise')])
        : tr('Workouts this week');
    final progressText = isOneRm
        ? '${unit.format(prog.current)} / ${unit.format(goal.targetValue)}'
        : '${prog.current.toInt()} / ${goal.targetValue.toInt()}';
    // What the bar says to a screen reader after the title, before its
    // percentage (a progress bar's value must be a number): "1 of 3
    // workouts, 33%".
    final spoken = isOneRm
        ? tr('{0} of {1}', [unit.format(prog.current), unit.format(goal.targetValue)])
        : tr('{0} of {1}', [prog.current.toInt(), plural(goal.targetValue.toInt(), 'workout')]);

    return GlassPanel(
      radius: AppRadii.md,
      padding: const EdgeInsetsDirectional.fromSTEB(
          AppSpacing.cardInset, AppSpacing.xs, AppSpacing.xs, AppSpacing.cardInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                prog.achieved ? Icons.verified_rounded : Icons.flag_rounded,
                size: 18,
                color: prog.achieved ? p.success : p.selectionEdge,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              // The bar reads it out.
              ExcludeSemantics(
                child: Text(progressText, style: TextStyle(color: p.textSecondary, fontSize: 13)),
              ),
              PopupMenuButton<_GoalAction>(
                tooltip: tr('Goal options'),
                icon: Icon(AppIcons.more, color: p.textSecondary),
                onSelected: (a) => switch (a) {
                  _GoalAction.edit => showGoalForm(context, goal: goal),
                  _GoalAction.delete => _delete(context, title),
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: _GoalAction.edit, child: Text(tr('Edit'))),
                  PopupMenuItem(
                    value: _GoalAction.delete,
                    child: Text(tr('Delete'), style: TextStyle(color: p.dangerText)),
                  ),
                ],
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(end: AppSpacing.cardInset - AppSpacing.xs),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: prog.fraction,
                minHeight: 8,
                backgroundColor: p.glassFill,
                color: prog.achieved ? p.success : p.selectionEdge,
                semanticsLabel: spoken,
              ),
            ),
          ),
          // A reached 1RM stays reached: its next step in view, not in ⋯
          // (F96). A weekly goal starts again each week.
          if (isOneRm && prog.achieved)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: AdaptiveTextButton(
                label: tr('Reached · Set next target'),
                semanticsLabel: tr('Reached. Set the next target for {0}', [title]),
                onPressed: () => showGoalForm(
                  context,
                  goal: goal,
                  suggestedTarget: StatsService.nextOneRepMaxTarget(goal.targetValue, prog.current, unit),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A new goal set up and closed without Save (in memory only, one per
/// [GoalStore]), brought back when the sheet opens again: closing never
/// drops it, and never adds it. A sheet opened for a kind or a lift (the
/// 1RM chart's "Set a goal") starts on that instead, and leaves it be.
final _goalDrafts = Expando<({GoalType type, String? exerciseId, String value, double perWeek})>('goal drafts');

/// Opens the goal sheet: a new goal, or [goal] to edit. A new one starts
/// on [type] and [exerciseId] when given (the 1RM chart's "Set a goal");
/// otherwise on a weekly count, or on a target 1RM once there is a weekly
/// goal (onboarding usually sets one), so a second isn't saved by accident.
/// A reached 1RM goal's "Set next target" (F96) passes [suggestedTarget]
/// (kg, `StatsService.nextOneRepMaxTarget`): the field starts on it, under
/// "Next target", still to change. True once saved.
Future<bool> showGoalForm(BuildContext context,
        {Goal? goal, GoalType? type, String? exerciseId, double? suggestedTarget}) async =>
    await showGlassSheet<bool>(context,
        builder: (_) =>
            _GoalForm(goal: goal, type: type, exerciseId: exerciseId, suggestedTarget: suggestedTarget)) ??
    false;

class _GoalForm extends StatefulWidget {
  const _GoalForm({this.goal, this.type, this.exerciseId, this.suggestedTarget});

  /// The goal being edited; null for a new one.
  final Goal? goal;
  final double? suggestedTarget;

  /// A new goal's kind and lift, filled in ([showGoalForm]).
  final GoalType? type;
  final String? exerciseId;

  @override
  State<_GoalForm> createState() => _GoalFormState();
}

class _GoalFormState extends State<_GoalForm> {
  final _form = GlobalKey<FormState>();
  final _value = TextEditingController();
  /// A new goal opened for no kind or lift in particular: the one that
  /// keeps and brings back [_goalDrafts].
  bool get _drafted => widget.goal == null && widget.type == null && widget.exerciseId == null;
  late final _draft = _drafted ? _goalDrafts[context.read<GoalStore>()] : null;
  late GoalType _type;
  late String? _exerciseId = _draft == null ? widget.goal?.targetExerciseId ?? widget.exerciseId : _draft.exerciseId;

  /// The weekly target: whole workouts, from one a week to every day. A
  /// slider can't land on 0 or a fraction, which the database refuses.
  late double _perWeek = _draft?.perWeek ??
      (widget.goal?.type == GoalType.weeklySessionCount
          ? widget.goal!.targetValue.roundToDouble().clamp(minPerWeek, _maxPerWeek)
          : 3);

  static const double minPerWeek = 1;
  static const double maxPerWeek = 7;

  /// The slider's end: every day, or further for a goal saved before the
  /// slider (the old field took up to 14), so opening and saving it never
  /// rewrites it to 7.
  late final double _maxPerWeek = widget.goal?.type == GoalType.weeklySessionCount
      ? math.max(maxPerWeek, widget.goal!.targetValue.roundToDouble())
      : maxPerWeek;

  bool _saving = false;
  String? _error;
  String? _exerciseError;

  /// The fields as the sheet opened, to tell a change from none.
  late final (GoalType, String?, String, double) _opened;
  (GoalType, String?, String, double) get _fields => (_type, _exerciseId, _value.text, _perWeek);

  /// Save closed the sheet: nothing is left to keep.
  bool _closed = false;

  /// Read while the sheet is up, for what closing it keeps.
  late GoalStore _store;
  late WeightUnit _unit;
  ScaffoldMessengerState? _messenger;

  @override
  void initState() {
    super.initState();
    final goal = widget.goal;
    _type = _draft?.type ??
        goal?.type ??
        widget.type ??
        (context.read<GoalStore>().weekly == null ? GoalType.weeklySessionCount : GoalType.targetOneRepMax);
    if (_draft != null) {
      _value.text = _draft.value;
    } else if (goal != null && goal.type == GoalType.targetOneRepMax) {
      final unit = context.read<SettingsController>().unit;
      _value.text = formatNumber(unit.fromKg(widget.suggestedTarget ?? goal.targetValue));
    }
    _opened = _fields;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _store = context.read<GoalStore>();
    _unit = context.read<SettingsController>().unit;
    _messenger = ScaffoldMessenger.maybeOf(context);
  }

  /// Closed with the X, a drag or a tap outside: a goal's edit is saved,
  /// with Undo, as the workout's keypad and notes keep theirs (one rule for
  /// closing a sheet); a new goal is kept for the next time ([_goalDrafts]).
  @override
  void dispose() {
    final goal = widget.goal;
    if (!_closed) {
      if (goal == null) {
        if (_fields != _opened || _draft != null) {
          _goalDrafts[_store] = (type: _type, exerciseId: _exerciseId, value: _value.text, perWeek: _perWeek);
        } else if (_drafted) {
          _goalDrafts[_store] = null;
        }
      } else if (_fields != _opened) {
        _keepEdit(goal);
      }
    }
    _value.dispose();
    super.dispose();
  }

  /// Saves [goal] as the fields left it, with Undo; or says why it can't be.
  void _keepEdit(Goal goal) {
    final messenger = _messenger;
    if (messenger == null) return;
    final isOneRm = _type == GoalType.targetOneRepMax;
    final problem = isOneRm ? (_exerciseId == null ? tr('Choose an exercise') : _validateTarget(_value.text)) : null;
    if (problem != null) {
      final message = tr('Goal not changed: {0}', [problem]);
      // After this frame: the tree is locked while the sheet goes.
      Future.microtask(() {
        if (!messenger.mounted) return;
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(message)));
      });
      return;
    }
    final store = _store;
    final edited = Goal(
      id: goal.id,
      type: _type,
      targetValue: isOneRm ? _unit.toKg(Validators.parseDouble(_value.text)!) : _perWeek.roundToDouble(),
      targetExerciseId: isOneRm ? _exerciseId : null,
    );
    // After this frame: the tree is locked while the sheet goes.
    Future.microtask(() => store.update(edited)).then((_) {
      if (!messenger.mounted) return;
      showUndoSnack(messenger, tr('Goal saved'), undo: () => store.update(goal));
    }, onError: (Object e) {
      debugPrint('Goal save on close failed: $e');
      if (!messenger.mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(tr('Couldn\'t save the goal. Try again.'))));
    });
  }

  Future<void> _save() async {
    final isOneRm = _type == GoalType.targetOneRepMax;
    final exerciseMissing = isOneRm && _exerciseId == null;
    setState(() => _exerciseError = exerciseMissing ? tr('Choose an exercise') : null);
    final valid = _form.currentState!.validate();
    if (_saving || exerciseMissing || !valid) return;
    final unit = context.read<SettingsController>().unit;
    final store = context.read<GoalStore>();
    final nav = Navigator.of(context);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final target =
          isOneRm ? unit.toKg(Validators.parseDouble(_value.text)!) : _perWeek.roundToDouble();
      final editing = widget.goal;
      if (editing == null) {
        await store.add(type: _type, targetValue: target, exerciseId: _exerciseId);
      } else {
        await store.update(Goal(
          id: editing.id,
          type: _type,
          targetValue: target,
          targetExerciseId: _exerciseId,
        ));
      }
      _closed = true;
      if (_drafted) _goalDrafts[_store] = null;
      nav.pop(true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = tr('Couldn\'t save the goal. Try again.');
        });
      }
    }
  }

  String? _validateTarget(String? v) {
    if (v == null || v.trim().isEmpty) return tr('Enter a target');
    return Validators.optionalPositiveDouble(v, max: 1000);
  }

  /// Under the target: the lift's best estimated 1RM and its day, from the
  /// sets the goal's "current" counts (the same filters as
  /// [StatsService.goalProgress]), so the target isn't picked blind. A
  /// target at or below it says the goal will show as done: a warning, not
  /// a refusal. Null until a lift is chosen.
  String? _bestHelper(HistoryStore history, WeightUnit unit) {
    final id = _exerciseId;
    if (id == null) return null;
    final points = StatsService.oneRepMaxProgression(
        exerciseId: id, sessions: history.sessions, setsBySession: history.setsBySession);
    if (points.isEmpty) return tr('No weighted sets of this exercise yet.');
    final best = points.reduce((a, b) => b.value > a.value ? b : a);
    final typed = Validators.parseDouble(_value.text);
    if (typed != null && typed > 0 && unit.toKg(typed) <= best.value + PrService.epsilonKg) {
      return tr('You have already reached this: the goal will show as done.');
    }
    return tr('Your best so far: {0} estimated 1RM, {1}', [unit.format(best.value), _Parts._shortDate(best.date)]);
  }

  /// Exercises with logged sets, A–Z: what a 1RM can be measured on. An
  /// edited goal keeps its own exercise even if its sets were deleted.
  /// Hidden exercises leave the picker; the one chosen, or the edited
  /// goal's own, stays listed.
  List<Exercise> _choices(HistoryStore history, LibraryStore library) {
    final ids = {
      for (final s in history.allSets) s.exerciseId,
      ?widget.goal?.targetExerciseId,
    };
    final keep = {?_exerciseId, ?widget.goal?.targetExerciseId};
    return [
      for (final id in ids)
        if (library.find(id) case final e? when !e.isArchived || keep.contains(e.id)) e,
    ]..sort((a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final history = context.watch<HistoryStore>();
    final choices = _choices(history, context.watch<LibraryStore>());
    final isOneRm = _type == GoalType.targetOneRepMax;
    final perWeek = _perWeek.round();
    // The goal counts from Settings' "Week starts on" (StatsService.goalProgress).
    final first = context.select<SettingsController, int>((s) => s.weekStart);
    final last = first == DateTime.monday ? DateTime.sunday : first - 1;

    return SingleChildScrollView(
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
                widget.goal == null
                    ? tr('New goal')
                    : widget.suggestedTarget != null
                        ? tr('Next target')
                        : tr('Edit goal'),
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: AppSpacing.lg),
            GlassSegmented<GoalType>(
              values: const [
                GoalType.weeklySessionCount,
                GoalType.targetOneRepMax,
              ],
              selected: _type,
              labelOf: (t) => t == GoalType.weeklySessionCount
                  ? tr('Weekly workouts')
                  : tr('Target 1RM'),
              onChanged: (t) => setState(() {
                _type = t;
                _exerciseError = null;
              }),
            ),
            const SizedBox(height: AppSpacing.lg),
            if (isOneRm) ...[
              if (choices.isEmpty)
                Text(
                  tr('Log a set of an exercise first: a 1RM goal is measured from your logged sets.'),
                  style: context.secondaryText,
                )
              else
                DropdownMenu<String>(
                  initialSelection: _exerciseId,
                  label: Text(tr('Exercise')),
                  hintText: tr('Type to search'),
                  errorText: _exerciseError,
                  expandedInsets: EdgeInsets.zero,
                  menuHeight: 280,
                  enableFilter: true,
                  requestFocusOnTap: true,
                  dropdownMenuEntries: [
                    for (final e in choices) DropdownMenuEntry(value: e.id, label: e.displayName),
                  ],
                  onSelected: (id) => setState(() {
                    _exerciseId = id;
                    if (id != null) _exerciseError = null;
                  }),
                ),
              const SizedBox(height: AppSpacing.md),
              TextFormField(
                controller: _value,
                // From the chart's "Set a goal" the lift is chosen: the
                // target is what's left to type.
                autofocus: widget.goal == null && widget.exerciseId != null,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: tr('Target 1RM ({0})', [unit.label]),
                  helperText: _bestHelper(history, unit),
                  // Whole in Arabic and at large text, not cut to one line.
                  helperMaxLines: 3,
                ),
                validator: _validateTarget,
                onChanged: (_) => setState(() {}),
              ),
            ] else ...[
              // The slider below says both to a screen reader.
              ExcludeSemantics(
                child: Row(
                  children: [
                    Expanded(
                      child: Text(tr('Workouts per week'),
                          style: TextStyle(color: p.textSecondary, fontWeight: FontWeight.w600)),
                    ),
                    // CupertinoSlider shows no value, so the number is always
                    // written out (and stands in for Material's bubble).
                    Text('$perWeek', style: AppType.numeral(30, color: p.textPrimary)),
                  ],
                ),
              ),
              // One node: "Workouts per week, slider, 3 workouts". The values
              // are given here because CupertinoSlider ignores
              // semanticFormatterCallback and reads a percentage; a value
              // set on the merged parent wins over the slider's own.
              MergeSemantics(
                child: Semantics(
                  label: tr('Workouts per week'),
                  value: plural(perWeek, 'workout'),
                  increasedValue:
                      plural(math.min(perWeek + 1, _maxPerWeek.round()), 'workout'),
                  decreasedValue:
                      plural(math.max(perWeek - 1, minPerWeek.round()), 'workout'),
                  child: Slider.adaptive(
                    value: _perWeek,
                    min: minPerWeek,
                    max: _maxPerWeek,
                    divisions: (_maxPerWeek - minPerWeek).round(),
                    semanticFormatterCallback: (v) => plural(v.round(), 'workout'),
                    onChanged: (v) => setState(() => _perWeek = v),
                  ),
                ),
              ),
              Text(
                switch (perWeek) {
                  7 => tr('Every day of the week.'),
                  > 7 => tr('More than one a day. New goals go up to 7.'),
                  // Workouts, not days: two in one day count twice.
                  _ => tr('{0} a week, {1} to {2}.',
                      [plural(perWeek, 'workout'), WeekStart.label(first), WeekStart.label(last)]),
                },
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: AppSpacing.md),
              InlineError(_error!),
            ],
            const SizedBox(height: AppSpacing.xl),
            PrimaryButton(
              label: widget.goal == null ? tr('Save goal') : tr('Save changes'),
              loading: _saving,
              onPressed: isOneRm && choices.isEmpty ? null : _save,
            ),
          ],
        ),
      ),
    );
  }
}
