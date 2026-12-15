import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../services/coach/client_stats.dart';
import '../../services/stats_service.dart';
import '../../state/client_data_store.dart';
import '../../state/library_store.dart';
import '../../state/settings_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/units.dart';
import '../../widgets/charts.dart';
import '../../widgets/glass.dart';
import '../../widgets/interactive_line_chart.dart';
import '../../widgets/lift_picker.dart';
import 'chart_date.dart';

/// A client's personal records, strongest lift first, and the estimated
/// 1RM chart of the lift picked (the strongest at first). The chart has no
/// Pro choice of range: it draws the last 4 months, or everything when the
/// newest workout of the lift is older (spec §14).
class ClientProgressTab extends StatefulWidget {
  const ClientProgressTab({super.key, required this.feed});

  final ClientFeed feed;

  @override
  State<ClientProgressTab> createState() => _ClientProgressTabState();
}

class _ClientProgressTabState extends State<ClientProgressTab> {
  String? _picked;

  @override
  void initState() {
    super.initState();
    widget.feed.addListener(_changed);
  }

  @override
  void dispose() {
    widget.feed.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final feed = widget.feed;
    if (feed.state == ClientFeedState.loading) {
      return const Center(child: CircularProgressIndicator.adaptive());
    }
    final data = feed.data;
    final unit = context.select<SettingsController, WeightUnit>((s) => s.unit);
    final library = context.read<LibraryStore>();
    final records = [...ClientStats.records(data).records]
      ..sort((a, b) => b.bestOneRepMax.compareTo(a.bestOneRepMax));
    const padding = EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.md, AppSpacing.lg, AppSpacing.xl);
    if (records.isEmpty) {
      // Offline before anything loaded isn't "no records".
      return ListView(
        padding: padding,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(top: AppSpacing.xl),
            child: Text(
              feed.state == ClientFeedState.ready ? tr('No records yet.') : tr("You're offline. Connect and try again."),
              textAlign: TextAlign.center,
              style: context.secondaryText,
            ),
          ),
        ],
      );
    }
    String nameOf(String id) => ClientStats.exerciseName(data, id, library.find);
    final ids = {for (final r in records) r.exerciseId};
    final id = _picked != null && ids.contains(_picked) ? _picked! : records.first.exerciseId;
    return ListView(
      padding: padding,
      children: [
        Text(tr('Personal records'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
        const SizedBox(height: AppSpacing.sm),
        for (final r in records)
          Padding(
            padding: const EdgeInsetsDirectional.only(bottom: AppSpacing.sm),
            child: GlassPanel(
              radius: AppRadii.md,
              padding: const EdgeInsetsDirectional.all(AppSpacing.cardInset),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(nameOf(r.exerciseId), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                        Text(
                          tr('Heaviest {0} · {1}', [unit.format(r.heaviestWeight), chartDate(r.achievedOn)]),
                          style: context.secondaryText,
                        ),
                      ],
                    ),
                  ),
                  Text(tr('e1RM {0}', [unit.format(r.bestOneRepMax)]), style: const TextStyle(fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ),
        const SizedBox(height: AppSpacing.lg),
        Text(tr('Estimated 1RM progression'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
        const SizedBox(height: AppSpacing.sm),
        LiftPicker(
          names: {for (final i in ids) i: nameOf(i)},
          selectedId: id,
          onSelected: (v) => setState(() => _picked = v),
        ),
        const SizedBox(height: AppSpacing.lg),
        _chart(context, ClientStats.liftSeries(data, id), unit),
      ],
    );
  }

  Widget _chart(BuildContext context, List<OneRepMaxPoint> series, WeightUnit unit) {
    final now = clock.now();
    final range = series.isNotEmpty && ChartRange.fourMonths.includes(series.last.date, now)
        ? ChartRange.fourMonths
        : ChartRange.all;
    final shown = [for (final pt in series) if (range.includes(pt.date, now)) pt];
    return InteractiveLineChart(
      key: ValueKey(series.length * 31 + (series.isEmpty ? 0 : series.last.date.millisecondsSinceEpoch)),
      dates: [for (final pt in shown) pt.date],
      values: [for (final pt in shown) unit.fromKg(pt.value)],
      rangeStart: range.start(now) ?? (shown.isEmpty ? now : shown.first.date),
      rangeEnd: now,
      metric: tr('Estimated 1RM'),
      formatDate: chartDate,
      formatTooltipDate: (date) => DateFormat.yMMMd().format(date),
      formatValue: (value) => '${formatNumber(value)} ${unit.label}',
      formatAxisValue: (value, interval) => '${formatLineChartNumber(value, interval)} ${unit.label}',
      interactionHint: tr('Tap a point to see its value.'),
      semanticLabel: shown.isEmpty
          ? null
          : tr('Estimated one-rep max over {0}: from {1} to {2}', [
              range.spoken,
              unit.format(shown.first.value),
              unit.format(shown.last.value),
            ]),
      emptyText: tr('No workouts with it in {0}.', [range.spoken]),
    );
  }
}
