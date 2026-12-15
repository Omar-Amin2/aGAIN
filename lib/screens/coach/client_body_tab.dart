import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart';

import '../../l10n/l10n.dart';
import '../../models/body_measurement.dart';
import '../../models/coach_link.dart';
import '../../services/cloud/client_data.dart';
import '../../services/coach/client_stats.dart';
import '../../state/client_data_store.dart';
import '../../state/settings_controller.dart';
import '../../theme/app_palette.dart';
import '../../theme/app_theme.dart';
import '../../utils/units.dart' show LengthUnit, WeightUnit;
import '../../widgets/charts.dart';
import '../../widgets/interactive_line_chart.dart';
import 'chart_date.dart';

/// A client's body data, when they share it ([CoachLink.shareBody]): the
/// body-weight chart and every kind's latest value with its change. The
/// `measurements` are watched only while the link shares them (Ruling P13);
/// with sharing off, or the server refusing them, it says so and reads none.
class ClientBodyTab extends StatefulWidget {
  const ClientBodyTab({super.key, required this.feed, required this.link, required this.name});

  final ClientFeed feed;
  final CoachLink link;

  /// The client's name for "{0} hasn't shared body data.".
  final String name;

  @override
  State<ClientBodyTab> createState() => _ClientBodyTabState();
}

class _ClientBodyTabState extends State<ClientBodyTab> {
  static const _needs = {ClientCollection.measurements};

  ClientFeed? _watching;
  bool _read = false;

  @override
  void initState() {
    super.initState();
    widget.feed.addListener(_changed);
    _sync();
  }

  @override
  void didUpdateWidget(ClientBodyTab old) {
    super.didUpdateWidget(old);
    _sync();
  }

  /// Watches `measurements` while shared; gives that back when it stops.
  void _sync() {
    if (widget.link.shareBody && _watching == null) {
      final feed = context.read<ClientDataStore>().watch(widget.link.clientUid, _needs);
      _watching = feed;
      // The read the watch started (or one more): body data is known after it.
      unawaited(
        feed.refresh().whenComplete(() {
          if (mounted) setState(() => _read = true);
        }),
      );
    } else if (!widget.link.shareBody && _watching != null) {
      _watching!.release(needs: _needs);
      _watching = null;
      _read = false;
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.feed.removeListener(_changed);
    _watching?.release(needs: _needs);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final feed = widget.feed;
    const padding = EdgeInsetsDirectional.fromSTEB(AppSpacing.lg, AppSpacing.xl, AppSpacing.lg, AppSpacing.xl);
    Widget line(String text) => ListView(
      padding: padding,
      children: [Text(text, textAlign: TextAlign.center, style: context.secondaryText)],
    );
    final data = feed.data;
    if (!widget.link.shareBody || data.bodyHidden) {
      return line(tr("{0} hasn't shared body data.", [widget.name]));
    }
    if (!_read || feed.state == ClientFeedState.loading) {
      return const Center(child: CircularProgressIndicator.adaptive());
    }
    final body = ClientStats.body(data);
    if (body.isEmpty) {
      return line(
        feed.state == ClientFeedState.offline ? tr("You're offline. Connect and try again.") : tr('No body data yet.'),
      );
    }
    final (unit, length) = context.select<SettingsController, (WeightUnit, LengthUnit)>(
      (s) => (s.bodyWeightUnit, s.tapeUnit),
    );
    final weight = body[MeasurementKind.weight];
    return ListView(
      padding: padding.copyWith(top: AppSpacing.md),
      children: [
        if (weight != null) ...[
          _weightChart(weight, unit),
          const SizedBox(height: AppSpacing.md),
        ],
        // The kinds in the order the app lists them.
        for (final kind in MeasurementKind.values)
          if (body[kind] case final list?)
            Padding(
              padding: const EdgeInsetsDirectional.only(bottom: AppSpacing.sm),
              child: Text(_line(kind, list, unit, length), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
            ),
      ],
    );
  }

  /// "Skeletal muscle 32.1 kg (+0.4)": the latest, and the change since the
  /// one before it (none for a first).
  static String _line(MeasurementKind kind, List<BodyMeasurement> list, WeightUnit unit, LengthUnit length) {
    final latest = list.last;
    final text = '${kind.label} ${kind.format(latest.value, unit, length: length)}';
    if (list.length < 2) return text;
    final delta = latest.value - list[list.length - 2].value;
    return '$text (${kind.formatChange(delta, unit, length: length, withUnit: false)})';
  }

  Widget _weightChart(List<BodyMeasurement> weight, WeightUnit unit) {
    final now = clock.now();
    final range = ChartRange.fourMonths.includes(weight.last.measuredAt, now) ? ChartRange.fourMonths : ChartRange.all;
    final shown = [for (final m in weight) if (range.includes(m.measuredAt, now)) m];
    const kind = MeasurementKind.weight;
    return InteractiveLineChart(
      dates: [for (final m in shown) m.measuredAt],
      values: [for (final m in shown) kind.toDisplay(m.value, unit)],
      rangeStart: range.start(now) ?? (shown.isEmpty ? now : shown.first.measuredAt),
      rangeEnd: now,
      metric: kind.label,
      formatDate: chartDate,
      formatTooltipDate: (date) => DateFormat.yMMMd().format(date),
      formatValue: (value) => kind.format(kind.fromDisplay(value, unit), unit),
      formatAxisValue: (value, interval) => '${formatLineChartNumber(value, interval)} ${kind.displayUnit(unit)}',
      interactionHint: tr('Tap a point to see its value.'),
      semanticLabel: tr('Body weight {0}', [kind.format(weight.last.value, unit)]),
    );
  }
}
