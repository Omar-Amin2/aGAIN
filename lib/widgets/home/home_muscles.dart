import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/exercise.dart' show MuscleGroups;
import '../../models/muscle.dart';
import '../../services/stats_service.dart';
import '../../state/history_store.dart';
import '../../state/library_store.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/units.dart';
import '../muscle_map.dart';
import '../../l10n/l10n.dart';

/// Home's muscles this week (workout-ui): the body map shaded by the week's
/// hard sets (as Trends counts them, logging.md §19), the most-trained
/// muscles as bars, and the big ones not trained for a week or more, so
/// the page answers "what should I train today?" under Start. A tap opens
/// Trends, where the full breakdown is. Nothing at all without a workout
/// in the last [_lookback] days: there would be nothing to say.
class HomeMuscles extends StatelessWidget {
  const HomeMuscles({super.key, required this.weekStart, required this.now, required this.onOpen});

  /// Midnight starting this week (the week-start setting's).
  final DateTime weekStart;
  final DateTime now;
  final VoidCallback onOpen;

  /// Bars shown at most.
  static const maxRows = 4;

  /// Days without a hard set before a big muscle is named as due.
  static const dueAfterDays = 7;

  /// How far back a muscle's last hard set is looked for: one not trained
  /// in two months isn't "due", the lifter doesn't train it here.
  static const _lookback = 56;

  /// The muscles named when due: the big ones, which a week usually trains.
  static const _big = [
    MuscleBucket.chest,
    MuscleBucket.back,
    MuscleBucket.shoulders,
    MuscleBucket.quads,
    MuscleBucket.hamstrings,
    MuscleBucket.glutes,
  ];

  static const panelKey = ValueKey('home-muscles');

  @override
  Widget build(BuildContext context) {
    final history = context.watch<HistoryStore>();
    final exercises = context.watch<LibraryStore>().byId;
    final today = DateUtils.dateOnly(now);
    final since = DateTime(today.year, today.month, today.day - _lookback);

    // Each big muscle's last day with a hard set, within the lookback.
    final last = <MuscleBucket, DateTime>{};
    var any = false;
    for (final s in history.sessions) {
      if (s.isDeleted || s.date.isBefore(since)) continue;
      any = true;
      final day = DateUtils.dateOnly(s.date);
      for (final e in history.setsFor(s.id)) {
        final exercise = exercises[e.exerciseId];
        if (!StatsService.isHardSet(e, exercise)) continue;
        for (final b in StatsService.hardSetShares(exercise).keys) {
          final seen = last[b];
          if (seen == null || day.isAfter(seen)) last[b] = day;
        }
      }
    }
    if (!any) return const SizedBox.shrink();

    final sets = StatsService.weeklyHardSets(
      sessions: history.sessions,
      setsBySession: history.setsBySession,
      exercises: exercises,
      weekStart: weekStart,
    );
    final rows = [
      for (final MapEntry(key: b, value: n) in sets.entries)
        if (n > 0 && b != MuscleBucket.other) (b, n),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    final shown = rows.take(maxRows).toList();
    final due =
        [
          for (final b in _big)
            if (last[b] != null && today.difference(last[b]!).inDays >= dueAfterDays) b,
        ]..sort((a, b) {
          // Longest ago first; a tie keeps [_big]'s order (sort isn't stable).
          final c = last[a]!.compareTo(last[b]!);
          return c != 0 ? c : _big.indexOf(a).compareTo(_big.indexOf(b));
        });

    final band = StatsService.hardSetBand;
    // A bar is full at the band's low end: ten hard sets is a good week.
    final full = [band.low, for (final (_, n) in shown) n].reduce((a, b) => a > b ? a : b);
    final dueLine = due.isEmpty
        ? null
        : tr('Not trained in {0}+ days: {1}', [dueAfterDays, due.map((b) => b.label).join(listComma)]);
    final spoken = [
      tr('Muscles this week'),
      if (shown.isEmpty)
        tr('No hard sets this week yet.')
      else
        shown.map((r) => '${_label(r.$1)}: ${tr('{0} hard sets', [formatNumber(r.$2)])}').join(listComma),
      ?dueLine,
    ].join('. ');

    final p = context.palette;
    return Semantics(
      key: panelKey,
      button: true,
      label: spoken,
      hint: tr('Opens Trends'),
      onTap: onOpen,
      excludeSemantics: true,
      // A section of the page under its heading, not a card (owner, Dec
      // 2026); the whole of it still opens Trends.
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.md),
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.cardInset, vertical: AppSpacing.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      tr('Muscles this week'),
                      style: TextStyle(color: p.textPrimary, fontSize: 18, fontWeight: FontWeight.w800),
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, color: p.textTertiary),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 104,
                    child: MuscleMap(
                      shades: shadesForSets(sets, fullFrom: band.low),
                      semanticLabel: '',
                      height: 100,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.lg),
                  Expanded(
                    child: shown.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.only(top: AppSpacing.sm),
                            child: Text(
                              tr('No hard sets this week yet.'),
                              style: TextStyle(color: p.textSecondary, fontSize: 15, height: 1.3),
                            ),
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [for (final (b, n) in shown) _Bar(label: _label(b), value: n, of: full)],
                          ),
                  ),
                ],
              ),
              if (dueLine != null) ...[
                const SizedBox(height: AppSpacing.md),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.schedule_rounded, size: 18, color: p.accentLarge),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        dueLine,
                        style: TextStyle(
                          color: p.textSecondary,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          height: 1.3,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// [b]'s name on Home: an exercise without muscle data counts toward its
/// group, named plainly here ("Legs"); Trends keeps "(unspecified)".
String _label(MuscleBucket b) => switch (b) {
  MuscleBucket.legsUnspecified => tr(MuscleGroups.legs),
  MuscleBucket.armsUnspecified => tr(MuscleGroups.arms),
  _ => b.label,
};

/// A muscle's row: its name and hard sets over a thick bar, full at [of].
class _Bar extends StatelessWidget {
  const _Bar({required this.label, required this.value, required this.of});

  final String label;
  final double value;
  final double of;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: p.textPrimary, fontSize: 14, fontWeight: FontWeight.w700),
                ),
              ),
              Text(formatNumber(value), style: AppType.numeral(16, color: p.textPrimary)),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadii.pill),
            child: SizedBox(
              height: 8,
              child: Stack(
                children: [
                  Positioned.fill(child: ColoredBox(color: p.textPrimary.withValues(alpha: 0.08))),
                  FractionallySizedBox(
                    alignment: AlignmentDirectional.centerStart,
                    widthFactor: (value / of).clamp(0.04, 1.0),
                    heightFactor: 1,
                    child: ColoredBox(color: p.accentLarge),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
