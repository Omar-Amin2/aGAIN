import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart';

import '../config/app_info.dart';
import '../config/pro_features.dart';
import '../l10n/l10n.dart';
import '../models/exercise.dart';
import '../models/exercise_tracking.dart';
import '../models/muscle.dart';
import '../models/set_entry.dart';
import '../services/file_sharer.dart';
import '../services/stats/exercise_stats.dart';
import '../services/stats/insights_plus.dart';
import '../services/stats_service.dart';
import '../state/history_store.dart';
import '../state/library_store.dart';
import '../state/lift_chart_store.dart';
import '../state/pro_controller.dart';
import '../state/settings_controller.dart';
import '../state/training_profile.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import '../widgets/adaptive.dart';
import '../widgets/buttons.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/glass.dart';
import '../widgets/lift_picker.dart';
import '../widgets/number_entry.dart';
import '../widgets/pro_gate.dart';
import '../widgets/pro_offer_cards.dart';
import '../widgets/undo_snack.dart';
import '../widgets/volume_context.dart';
import '../services/upsell_policy.dart';
import 'trends_screen.dart' show TrendsData;

/// Insights+ (Pro): plateau alerts, the lifter's own weekly set targets, a
/// custom chart of any exercise (the metrics that fit how it is logged,
/// RPE-adjusted estimated 1RM among them, year over year), the left/right
/// balance and a monthly report to share. Opened from Trends once Pro is on
/// sale ([InsightsPlusRow]); Trends' own charts stay free.
class InsightsPlusScreen extends StatelessWidget {
  const InsightsPlusScreen({super.key});

  static const routeName = '/insights-plus';

  static Future<void> push(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(
        settings: const RouteSettings(name: routeName),
        builder: (_) => const InsightsPlusScreen(),
      ));

  /// Insights+ with Pro; the Pro screen for it without.
  static Future<void> open(BuildContext context) => context.read<ProController>().isPro
      ? push(context)
      : ProGate.open(context, from: UpsellPlace.trends, feature: ProFeature.insightsPlus);

  @override
  Widget build(BuildContext context) {
    final history = context.watch<HistoryStore>();
    final isPro = context.select<ProController, bool>((p) => p.isPro);
    return GlassScaffold(
      appBar: AppBar(title: Text(tr(ProFeature.insightsPlus.title))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(AppSpacing.gutter, AppSpacing.sm, AppSpacing.gutter, AppSpacing.xxl),
        children: [
          if (!isPro)
            // Pro ended while it was open: what it does, never a blurred copy.
            const ProLockedPanel(feature: ProFeature.insightsPlus, place: UpsellPlace.trends)
          else if (history.sessions.where((s) => !s.isDeleted).isEmpty)
            EmptyState(
              icon: Icons.insights_rounded,
              title: tr('Nothing to look at yet'),
              message: tr('Finish a workout and Insights+ starts here.'),
            )
          else ...const [
            _Plateaus(),
            _SetTargets(),
            _CustomChart(),
            _SideBalanceCard(),
            _MonthlyReport(),
          ],
        ],
      ),
    );
  }
}

/// Trends' way in, shown once Pro is on sale: Insights+ with Pro, the Pro
/// screen without. A free lifter doesn't see it during the first 3 launches
/// (money.md §1.4's quiet start, `UpsellPolicy.inQuietLaunches`); a Pro
/// lifter always does, since it is the only way to what they paid for.
class InsightsPlusRow extends StatelessWidget {
  const InsightsPlusRow({super.key, this.margin = EdgeInsets.zero});

  /// Space around the row, only while it shows.
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) {
    final pro = context.watch<ProController>();
    if (!pro.salesOpen || (!pro.isPro && pro.upsell.inQuietLaunches)) return const SizedBox.shrink();
    final p = context.palette;
    const feature = ProFeature.insightsPlus;
    final row = GlassPanel(
      onTap: () => InsightsPlusScreen.open(context),
      child: Row(
        children: [
          Icon(Icons.insights_rounded, color: p.accent),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr(feature.title), style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700)),
                Text(tr(feature.summary), style: TextStyle(color: p.textSecondary, fontSize: 13)),
              ],
            ),
          ),
          if (!pro.isPro) ...[const SizedBox(width: AppSpacing.sm), const ProBadge()],
          Icon(Icons.chevron_right_rounded, color: p.textTertiary),
        ],
      ),
    );
    // A stalled lift in a free lifter's log, within the offers' caps. The
    // margin goes round both, so the offer doesn't touch the card above.
    return Padding(
      padding: margin,
      child: pro.isPro ? row : Column(children: [const ProPlateauOffer(), row]),
    );
  }
}

String _name(BuildContext context, String id) =>
    context.read<LibraryStore>().find(id)?.displayName ?? tr('Exercise');

/// Lifts with no new best for 4 weeks while still done.
class _Plateaus extends StatelessWidget {
  const _Plateaus();

  @override
  Widget build(BuildContext context) {
    final history = context.watch<HistoryStore>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final p = context.palette;
    final list = InsightsPlus.plateaus(
      sessions: history.sessions,
      setsBySession: history.setsBySession,
      now: clock.now(),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(tr('Plateaus')),
        GlassPanel(
          child: list.isEmpty
              ? Text(
                  tr('No lift has stalled. One shows here after 4 weeks without a new best '
                      'while you keep training it.'),
                  style: TextStyle(color: p.textSecondary, height: 1.35),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final s in list)
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.md),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.trending_flat_rounded, color: p.warningText),
                            const SizedBox(width: AppSpacing.sm),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(_name(context, s.exerciseId),
                                      style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700)),
                                  Text(
                                    tr('No new best in {0}, over {1}. Best: {2} est. 1RM on {3}.', [
                                      plural(s.weeks, 'week'),
                                      plural(s.workoutsSince, 'workout'),
                                      unit.format(s.best),
                                      DateFormat.MMMd().format(s.bestOn),
                                    ]),
                                    style: TextStyle(color: p.textSecondary, height: 1.35),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    Text(
                      tr('To get going again: a lighter week, a new rep range, or a variation of the lift.'),
                      style: TextStyle(color: p.textTertiary, fontSize: 13, height: 1.35),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// The lifter's hard sets a week per muscle, against this week's.
class _SetTargets extends StatelessWidget {
  const _SetTargets();

  @override
  Widget build(BuildContext context) {
    final history = context.watch<HistoryStore>();
    final library = context.watch<LibraryStore>();
    final training = context.watch<TrainingProfile>();
    final weekStart = StatsService.startOfWeek(clock.now(),
        firstWeekday: context.select<SettingsController, int>((s) => s.weekStart));
    final done = StatsService.weeklyHardSets(
      sessions: history.sessions,
      setsBySession: history.setsBySession,
      exercises: library.byId,
      weekStart: weekStart,
    );
    final targets = training.setTargets;
    final p = context.palette;

    Future<void> add() async {
      final bucket = await showAdaptiveChooser<MuscleBucket>(
        context,
        title: tr('Set a weekly target'),
        options: [
          for (final b in MuscleBucket.muscles)
            if (!targets.containsKey(b)) ChooserOption(value: b, label: b.label, icon: Icons.flag_outlined),
        ],
      );
      if (bucket == null) return;
      // Where the muscle is now, so most targets are a tap or two away; an
      // untrained one starts at the band's low end, not at 1.
      final average = StatsService.averageHardSets(
        sessions: history.sessions,
        setsBySession: history.setsBySession,
        exercises: library.byId,
        thisWeekStart: weekStart,
      )[bucket];
      final start = average == null || average < 1
          ? StatsService.hardSetBand.low.round()
          : average.round().clamp(1, TrainingProfile.maxSetTarget);
      await training.setSetTarget(bucket, start);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(tr('Weekly set targets')),
        GlassPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (targets.isEmpty)
                Text(
                  tr('Choose how many hard sets a week each muscle gets, and see this week against it.'),
                  style: TextStyle(color: p.textSecondary, height: 1.35),
                ),
              for (final MapEntry(key: bucket, value: target) in targets.entries)
                _TargetRow(bucket: bucket, target: target, done: done[bucket] ?? 0),
              const SizedBox(height: AppSpacing.sm),
              if (targets.length < MuscleBucket.muscles.length)
                GlassButton(label: tr('Add a target'), icon: Icons.add_rounded, expand: true, onPressed: add),
            ],
          ),
        ),
      ],
    );
  }
}

enum _TargetAction { edit, remove }

class _TargetRow extends StatelessWidget {
  const _TargetRow({required this.bucket, required this.target, required this.done});
  final MuscleBucket bucket;
  final int target;
  final double done;

  /// Any number at once, rather than tap by tap from where it is.
  Future<void> _edit(BuildContext context, TrainingProfile training) async {
    final n = await showNumberEntry(
      context,
      title: tr('Weekly target for {0}', [bucket.label]),
      initial: target,
      kind: NumberKind.integer,
      min: 1,
      max: TrainingProfile.maxSetTarget,
    );
    if (n != null) await training.setSetTarget(bucket, n.toInt());
  }

  /// Removes it at once, with Undo (owner, UX round 1: a removal gets an
  /// Undo, not a question first), as a goal's Delete does.
  Future<void> _remove(BuildContext context, TrainingProfile training) async {
    final messenger = ScaffoldMessenger.of(context);
    final old = target;
    await training.setSetTarget(bucket, null);
    showUndoSnack(messenger, tr('Removed the target for {0}', [bucket.label]),
        undo: () => training.setSetTarget(bucket, old));
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final training = context.read<TrainingProfile>();
    final fraction = (done / target).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(bucket.label, style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w600)),
                    Text(tr('{0} of {1} this week', [formatNumber(done), target]),
                        style: TextStyle(color: done >= target ? p.successText : p.textSecondary, fontSize: 13)),
                  ],
                ),
              ),
              // Stops at 1: removing is the menu's, with Undo, not a silent
              // last tap.
              IconButton(
                tooltip: tr('Fewer sets for {0}', [bucket.label]),
                onPressed: target > 1 ? () => training.setSetTarget(bucket, target - 1) : null,
                icon: Icon(Icons.remove_rounded, color: target > 1 ? p.textPrimary : p.textTertiary),
              ),
              IconButton(
                tooltip: tr('More sets for {0}', [bucket.label]),
                onPressed:
                    target < TrainingProfile.maxSetTarget ? () => training.setSetTarget(bucket, target + 1) : null,
                icon: Icon(Icons.add_rounded, color: p.textPrimary),
              ),
              PopupMenuButton<_TargetAction>(
                tooltip: tr('Target options for {0}', [bucket.label]),
                icon: Icon(AppIcons.more, color: p.textSecondary),
                onSelected: (a) => switch (a) {
                  _TargetAction.edit => _edit(context, training),
                  _TargetAction.remove => _remove(context, training),
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: _TargetAction.edit, child: Text(tr('Edit'))),
                  PopupMenuItem(
                    value: _TargetAction.remove,
                    child: Text(tr('Remove'), style: TextStyle(color: p.dangerText)),
                  ),
                ],
              ),
            ],
          ),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadii.pill),
            child: LinearProgressIndicator(
              value: fraction,
              minHeight: 6,
              color: done >= target ? p.success : p.accent,
              backgroundColor: p.glassBorder,
            ),
          ),
        ],
      ),
    );
  }
}

/// Any lift, any metric, any range; or this year against last.
class _CustomChart extends StatefulWidget {
  const _CustomChart();

  @override
  State<_CustomChart> createState() => _CustomChartState();
}

/// Kept as it was left ([LiftChartStore]): the exercise (a lift is the one
/// Trends' 1RM chart follows too), and the metric, range and
/// this-year-against-last switch, each back on its default when unread.
class _CustomChartState extends State<_CustomChart> {
  late final LiftChartStore _charts = context.read<SettingsController>().liftCharts;
  late InsightMetric _metric =
      _charts.choice(LiftChartStore.insightsMetricKey, InsightMetric.values) ?? InsightMetric.adjustedE1rm;
  late ChartRange _range = _charts.choice(LiftChartStore.insightsRangeKey, ChartRange.values) ?? ChartRange.year;
  late bool _yearOverYear = _charts.flag(LiftChartStore.insightsYoYKey) ?? false;

  @override
  Widget build(BuildContext context) {
    final history = context.watch<HistoryStore>();
    final library = context.watch<LibraryStore>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final rules = context.watchVolumeRules();
    final firstWeekday = context.select<SettingsController, int>((s) => s.weekStart);
    final p = context.palette;
    // The lifts Trends' 1RM chart lists (weight × reps, done with a
    // weight), whose pick it shares, then every other exercise with a
    // working set: bodyweight work, holds, runs.
    final lifts = [for (final r in TrendsData.liftRecordsOf(history, library)) r.exerciseId];
    final weighted = lifts.toSet();
    final others = <String>{
      for (final s in history.sessions)
        if (!s.isDeleted)
          for (final e in history.setsBySession[s.id] ?? const <SetEntry>[])
            if (e.setType.countsForVolume && e.hasMetric && !weighted.contains(e.exerciseId)) e.exerciseId,
    };
    final exercises = [...lifts, ...others];
    if (exercises.isEmpty) return const SizedBox.shrink();
    final now = clock.now();
    final saved = _charts.insightsExerciseId ?? _charts.liftId;
    final id = exercises.contains(saved)
        ? saved!
        : defaultLift(lifts: exercises, sessions: history.sessions, setsBySession: history.setsBySession, now: now)!;
    final tracking = library.find(id)?.tracking ?? ExerciseTracking.weightReps;
    List<OneRepMaxPoint> seriesOf(InsightMetric m) => InsightsPlus.series(
          exerciseId: id,
          metric: m,
          sessions: history.sessions,
          setsBySession: history.setsBySession,
          rules: rules,
          firstWeekday: firstWeekday,
        );
    // The exercise's metrics with something to chart. One saved for
    // another kind of exercise shows its first, and stays saved for when a
    // lift is picked again.
    final series = {for (final m in InsightMetric.forTracking(tracking)) m: seriesOf(m)}
      ..removeWhere((_, points) => points.isEmpty);
    if (series.isEmpty) return const SizedBox.shrink();
    final metric = series.containsKey(_metric) ? _metric : series.keys.first;
    final points = series[metric]!;
    String format(double v) => metric.format(v, unit);

    final Widget chart;
    final String latest;
    if (_yearOverYear) {
      final yoy = InsightsPlus.yearOverYear(points, now);
      latest = yoy.thisYear.isEmpty ? '—' : format(yoy.thisYear.last.value);
      chart = _YearChart(yoy: yoy, display: (v) => metric.display(v, unit));
    } else {
      final shown = [for (final pt in points) if (_range.includes(pt.date, now)) pt];
      latest = shown.isEmpty ? '—' : format(shown.last.value);
      chart = shown.isEmpty
          ? SizedBox(
              height: SparkLine.minHeight,
              child: Center(child: Text(tr('Nothing in this range'), style: TextStyle(color: p.textSecondary))),
            )
          : SparkLine(
              values: [for (final pt in shown) metric.display(pt.value, unit)],
              positions: chartPositions([for (final pt in shown) pt.date], from: _range.start(now), now: now),
              semanticLabel:
                  tr('{0} of {1}, {2}: latest {3}', [metric.label(tracking), _name(context, id), _range.spoken, latest]),
            );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(tr('Custom chart')),
        GlassPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LiftPicker(
                names: {for (final l in exercises) l: _name(context, l)},
                selectedId: id,
                onSelected: (chosen) {
                  if (weighted.contains(chosen)) {
                    _charts.setLiftId(chosen);
                  } else {
                    _charts.setInsightsExerciseId(chosen);
                  }
                  setState(() {});
                },
              ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                children: [
                  for (final m in series.keys)
                    GlassChip(
                      label: m.label(tracking),
                      selected: m == metric,
                      onTap: () {
                        _charts.setChoice(LiftChartStore.insightsMetricKey, m);
                        setState(() => _metric = m);
                      },
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              if (!_yearOverYear)
                GlassSegmented<ChartRange>(
                  values: ChartRange.values,
                  selected: _range,
                  labelOf: (r) => r.label,
                  onChanged: (r) {
                    _charts.setChoice(LiftChartStore.insightsRangeKey, r);
                    setState(() => _range = r);
                  },
                ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: Text(tr('This year against last')),
                value: _yearOverYear,
                onChanged: (v) {
                  _charts.setFlag(LiftChartStore.insightsYoYKey, v);
                  setState(() => _yearOverYear = v);
                },
              ),
              Text(tr('Latest: {0}', [latest]), style: TextStyle(color: p.textSecondary)),
              const SizedBox(height: AppSpacing.sm),
              chart,
              if (metric == InsightMetric.adjustedE1rm) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  tr('Counts the reps you had left: a set at RPE 8 counts as two more reps. Sets without '
                      'an RPE count as logged.'),
                  style: TextStyle(color: p.textTertiary, fontSize: 13, height: 1.35),
                ),
              ],
              if (metric == InsightMetric.setsPerWeek) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  tr('Every working set of the week (warm-ups left out), a left and right pair counted once.'),
                  style: TextStyle(color: p.textTertiary, fontSize: 13, height: 1.35),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Two lines across one year: this year's and, fainter, last year's.
class _YearChart extends StatelessWidget {
  const _YearChart({required this.yoy, required this.display});
  final YearOverYear yoy;

  /// A value in the lifter's unit ([InsightMetric.display]).
  final double Function(double value) display;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return _TwoLines(
      label: tr('{0} against {1}', ['${yoy.year}', '${yoy.year - 1}']),
      lines: [
        (
          points: [for (final pt in yoy.lastYear) (YearOverYear.dayOfYear(pt.date), display(pt.value))],
          color: p.textTertiary,
          width: 1.5,
          name: '${yoy.year - 1}',
        ),
        (
          points: [for (final pt in yoy.thisYear) (YearOverYear.dayOfYear(pt.date), display(pt.value))],
          color: p.selectionEdge,
          width: 2.5,
          name: '${yoy.year}',
        ),
      ],
    );
  }
}

/// One line of a [_TwoLines]: its points (0 to 1 across, value), and its
/// colour, width and name in the key.
typedef _Line = ({List<(double, double)> points, Color color, double width, String name});

/// Lines across one span, the last drawn on top, and their key (the top
/// line's first): a year against the one before, or the left side against
/// the right.
class _TwoLines extends StatelessWidget {
  const _TwoLines({required this.label, required this.lines});

  /// What a screen reader says for the lines.
  final String label;
  final List<_Line> lines;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    Widget key(Color color, String label) => Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 12, height: 3, color: color),
          const SizedBox(width: AppSpacing.xs),
          Text(label, style: TextStyle(color: p.textSecondary, fontSize: 13)),
        ]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          label: label,
          child: SizedBox(
            height: SparkLine.minHeight,
            // The span's start at the start edge, as SparkLine's oldest
            // point is (right to left in Arabic); the painter draws no text.
            child: Transform.flip(
              flipX: Directionality.of(context) == TextDirection.rtl,
              child: CustomPaint(painter: _LinesPainter(lines: lines, grid: p.glassBorder)),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Wrap(spacing: AppSpacing.md, children: [
          for (final l in lines.reversed) key(l.color, l.name),
        ]),
      ],
    );
  }
}

class _LinesPainter extends CustomPainter {
  _LinesPainter({required this.lines, required this.grid});

  final List<_Line> lines;
  final Color grid;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var i = 0; i <= 3; i++) {
      canvas.drawLine(Offset(0, size.height * i / 3), Offset(size.width, size.height * i / 3), gridPaint);
    }
    final all = [for (final l in lines) ...l.points];
    if (all.isEmpty) return;
    var lo = all.map((e) => e.$2).reduce((a, b) => a < b ? a : b);
    var hi = all.map((e) => e.$2).reduce((a, b) => a > b ? a : b);
    if (hi - lo < 1) {
      hi += 1;
      lo -= 1;
    }
    const pad = 8.0;
    Offset at((double, double) e) => Offset(
          pad + (size.width - 2 * pad) * e.$1.clamp(0.0, 1.0),
          pad + (size.height - 2 * pad) * (1 - (e.$2 - lo) / (hi - lo)),
        );
    void line(List<(double, double)> points, Color c, double width) {
      if (points.isEmpty) return;
      final path = Path()..moveTo(at(points.first).dx, at(points.first).dy);
      for (final e in points.skip(1)) {
        path.lineTo(at(e).dx, at(e).dy);
      }
      canvas.drawPath(
          path,
          Paint()
            ..color = c
            ..strokeWidth = width
            ..style = PaintingStyle.stroke
            ..strokeJoin = StrokeJoin.round);
      for (final e in points) {
        canvas.drawCircle(at(e), width + 1, Paint()..color = c);
      }
    }

    for (final l in lines) {
      line(l.points, l.color, l.width);
    }
  }

  @override
  bool shouldRepaint(_LinesPainter old) => old.lines != lines || old.grid != grid;
}

/// The left/right balance of the exercises logged one side at a time: each
/// side's best a week, and how far apart they are. Pro (owner, 17 Oct:
/// Strong and Hevy log no sides at all, so it is a reason for Pro);
/// logging each side stays free.
class _SideBalanceCard extends StatelessWidget {
  const _SideBalanceCard();

  /// The weeks a chart shows at most, the latest last.
  static const weeks = 12;

  @override
  Widget build(BuildContext context) {
    final history = context.watch<HistoryStore>();
    final library = context.watch<LibraryStore>();
    final p = context.palette;
    final list = InsightsPlus.balance(
      sessions: history.sessions,
      setsBySession: history.setsBySession,
      trackingOf: (id) => library.find(id)?.tracking ?? ExerciseTracking.weightReps,
      firstWeekday: context.select<SettingsController, int>((s) => s.weekStart),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(tr('Left/right balance')),
        GlassPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                list.isEmpty
                    ? tr('Turn on Log each side separately for a one-arm or one-leg exercise, and how its '
                        'two sides compare shows here, week by week.')
                    : tr('Each side\'s best each week, for the exercises you log one side at a time. Sides '
                        'within 10% of each other are even.'),
                style: TextStyle(color: p.textSecondary, height: 1.35),
              ),
              for (final b in list) ...[
                const SizedBox(height: AppSpacing.lg),
                _BalanceRow(balance: b),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// One exercise's sides: the latest week in words, the gap where its
/// weeks start, and both sides' lines.
class _BalanceRow extends StatelessWidget {
  const _BalanceRow({required this.balance});
  final SideBalance balance;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final metric = balance.metric;
    final name = _name(context, balance.exerciseId);
    String value(double v) => metric.format(v, unit);
    double display(double v) => metric.kind == MetricKind.weight ? unit.fromKg(v) : v;
    String gap(SideWeek w) => '${(w.gap * 100).round()}%';
    final latest = balance.latest;
    final status = switch (latest.weaker) {
      Side.left => tr('Your left side is {0} behind: {1} against {2}.',
          [gap(latest), value(latest.left), value(latest.right)]),
      Side.right => tr('Your right side is {0} behind: {1} against {2}.',
          [gap(latest), value(latest.right), value(latest.left)]),
      null => tr('Even: left {0}, right {1}.', [value(latest.left), value(latest.right)]),
    };
    final all = balance.weeks;
    final shown = all.length > _SideBalanceCard.weeks ? all.sublist(all.length - _SideBalanceCard.weeks) : all;
    final across = chartPositions([for (final w in shown) w.weekStart], now: shown.last.weekStart);
    List<(double, double)> line(double Function(SideWeek w) side) => [
          for (final (i, w) in shown.indexed) (across[i], display(side(w))),
        ];
    final caption = TextStyle(color: p.textTertiary, fontSize: 13, height: 1.35);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(name, style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700)),
        Text(
          switch (metric) {
            ExerciseMetric.e1rm => tr('Best est. 1RM of each side, by week'),
            ExerciseMetric.mostReps => tr('Most reps in a set on each side, by week'),
            _ => tr('Longest hold on each side, by week'),
          },
          style: caption,
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(status, style: TextStyle(color: p.textPrimary, height: 1.35)),
        if (shown.length > 1)
          Text(
            tr('The gap was {0} in the week of {1}.', [gap(shown.first), DateFormat.MMMd().format(shown.first.weekStart)]),
            style: TextStyle(color: p.textSecondary, height: 1.35),
          ),
        const SizedBox(height: AppSpacing.sm),
        _TwoLines(
          label: tr('Left against right for {0}, by week', [name]),
          lines: [
            (points: line((w) => w.right), color: p.textSecondary, width: 2.5, name: Side.right.label),
            (points: line((w) => w.left), color: p.selectionEdge, width: 2.5, name: Side.left.label),
          ],
        ),
      ],
    );
  }
}

/// A month in numbers, and a way to share it.
class _MonthlyReport extends StatefulWidget {
  const _MonthlyReport();

  @override
  State<_MonthlyReport> createState() => _MonthlyReportState();
}

class _MonthlyReportState extends State<_MonthlyReport> {
  /// Months back from this one: 0 is this month.
  var _back = 0;
  String? _error;

  @override
  Widget build(BuildContext context) {
    final history = context.watch<HistoryStore>();
    final library = context.watch<LibraryStore>();
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final p = context.palette;
    final now = clock.now();
    final month = DateTime(now.year, now.month - _back);
    final first = history.sessions.where((s) => !s.isDeleted).map((s) => s.date).fold<DateTime?>(
        null, (a, b) => a == null || b.isBefore(a) ? b : a);
    final canGoBack = first != null && DateTime(first.year, first.month).isBefore(month);
    final report = InsightsPlus.monthly(
      month: month,
      sessions: history.sessions,
      setsBySession: history.setsBySession,
      rules: context.watchVolumeRules(),
      isAssisted: (id) => library.find(id)?.tracking == ExerciseTracking.assisted,
    );
    final title = DateFormat.yMMMM().format(month);

    Future<void> share() async {
      final sharer = context.read<FileSharer>();
      final text = encodeMonthlyReport(report, unit: unit, nameOf: (id) => _name(context, id));
      setState(() => _error = null);
      try {
        await sharer.shareText(text, subject: tr('{0}, {1}', [AppInfo.name, title]));
      } catch (e) {
        debugPrint('Monthly report: $e');
        if (mounted) setState(() => _error = tr('Couldn\'t share the report. Try again.'));
      }
    }

    Widget stat(String label, String value) => Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.xs),
          child: Row(children: [
            Expanded(child: Text(label, style: TextStyle(color: p.textSecondary))),
            Text(value, style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700)),
          ]),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(tr('Monthly report')),
        GlassPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: tr('Month before'),
                    onPressed: canGoBack ? () => setState(() => _back++) : null,
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                  Expanded(
                    child: Text(title,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: p.textPrimary, fontSize: 17, fontWeight: FontWeight.w700)),
                  ),
                  IconButton(
                    tooltip: tr('Month after'),
                    onPressed: _back > 0 ? () => setState(() => _back--) : null,
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                ],
              ),
              if (report.isEmpty)
                Text(tr('No workouts this month.'), style: TextStyle(color: p.textSecondary))
              else ...[
                stat(tr('Workouts'), '${report.workouts}'),
                stat(tr('Time trained'), formatWorkoutLength(report.durationSeconds)),
                stat(tr('Weight lifted'), '${formatCompact(unit.fromKg(report.volumeKg))} ${unit.label}'),
                stat(tr('Sets'), '${report.sets}'),
                stat(tr('Records'), '${report.records}'),
                if (report.gains.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(tr('New bests'), style: TextStyle(color: p.textPrimary, fontWeight: FontWeight.w700)),
                  for (final g in report.gains.take(5))
                    stat(_name(context, g.exerciseId),
                        '${unit.format(g.to)} (+${formatNumber(g.fraction * 100)}%)'),
                ],
                const SizedBox(height: AppSpacing.sm),
                GlassButton(label: tr('Share'), icon: Icons.ios_share_rounded, expand: true, onPressed: share),
                if (_error != null) ...[const SizedBox(height: AppSpacing.sm), InlineError(_error!)],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// [report] as text to share: the month, its numbers and the new bests.
String encodeMonthlyReport(MonthlyReport report,
    {required WeightUnit unit, required String Function(String exerciseId) nameOf}) {
  final lines = [
    tr('My training in {0}', [DateFormat.yMMMM().format(report.month)]),
    tr('{0} · {1} · {2} lifted', [
      plural(report.workouts, 'workout'),
      formatWorkoutLength(report.durationSeconds),
      '${formatCompact(unit.fromKg(report.volumeKg))} ${unit.label}',
    ]),
    tr('{0} · {1}', [plural(report.sets, 'set'), plural(report.records, 'record')]),
    if (report.gains.isNotEmpty) ...[
      '',
      tr('New bests (est. 1RM):'),
      for (final g in report.gains.take(5))
        '• ${nameOf(g.exerciseId)}: ${unit.format(g.from)} → ${unit.format(g.to)}',
    ],
    '',
    tr('Logged with {0}', [AppInfo.name]),
  ];
  return lines.join('\n');
}
