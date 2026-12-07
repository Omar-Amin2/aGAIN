import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:provider/provider.dart';

import '../l10n/l10n.dart';
import '../models/body_measurement.dart';
import '../models/inbody_scan.dart';
import '../screens/inbody_scan_screen.dart';
import '../screens/inbody_scans_screen.dart';
import '../services/upsell_policy.dart';
import '../state/body_store.dart';
import '../state/pro_controller.dart';
import '../state/settings_controller.dart';
import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../utils/units.dart';
import 'buttons.dart';
import 'glass.dart';
import 'pro_gate.dart';

/// The kinds the card follows, InBody's own "Muscle-Fat Analysis" and body
/// fat %.
const _followed = [
  MeasurementKind.weight,
  MeasurementKind.skeletalMuscle,
  MeasurementKind.bodyFatMass,
  MeasurementKind.bodyFat,
];

/// Measures' InBody card (decisions, 18 Oct). Before the first scan: what a
/// scan does, "Scan a sheet" (Pro, once on sale) and "Type in a scan"
/// (free). After it, with Pro, the progress view: the latest scan's weight,
/// skeletal muscle, body fat mass and body fat %, each with its change
/// since the scan before and since the first, and muscle against fat over
/// every scan. Without Pro the latest scan's values, and what Pro adds.
/// Every scan is in "All scans", Pro or not: what was logged stays the
/// lifter's to see and correct.
class InBodyScansCard extends StatelessWidget {
  const InBodyScansCard({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final t = Theme.of(context).textTheme;
    final scans = context.select<BodyStore, List<InBodyScan>>((b) => b.scans);
    final unit = context.select<SettingsController, WeightUnit>((s) => s.bodyWeightUnit);
    final (onSale, usable) = context.select<ProController, (bool, bool)>((p) => (p.salesOpen, inBodyScanUsable(p)));
    final scanButton = onSale
        ? GlassButton(
            label: usable ? tr('Scan a sheet') : tr('Scan a sheet · Pro'),
            icon: Icons.document_scanner_outlined,
            onPressed: () => scanInBodySheet(context),
          )
        : null;
    final typeButton = GlassButton(label: tr('Type in a scan'), icon: Icons.edit_outlined, onPressed: () => typeInBodyScan(context));
    if (scans.isEmpty) {
      return GlassPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('InBody scan'), style: t.titleMedium),
            const SizedBox(height: AppSpacing.xs),
            Text(
              onSale
                  ? tr('Had an InBody scan at the gym? Photograph the sheet and its values are read for you to check (Pro), or type them in.')
                  : tr('Had an InBody scan at the gym? Type its values in and each one charts here.'),
              style: context.secondaryText,
            ),
            const SizedBox(height: AppSpacing.md),
            Wrap(spacing: AppSpacing.sm, runSpacing: AppSpacing.sm, children: [?scanButton, typeButton]),
          ],
        ),
      );
    }
    final latest = scans.first;
    final previous = scans.length > 1 ? scans[1] : null;
    final first = scans.length > 1 ? scans.last : null;
    final now = clock.now();
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(child: Text(tr('InBody scans'), style: t.titleMedium)),
            Text(_day(latest.measuredAt, now), style: TextStyle(color: p.accentText, fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: AppSpacing.sm),
          for (final kind in _followed)
            if (latest.valueOf(kind) case final v?)
              _Row(
                label: kind.label,
                value: kind.format(v, unit),
                sinceLast: usable && previous?.valueOf(kind) != null
                    ? tr('{0} since the last', [kind.formatChange(v - previous!.valueOf(kind)!, unit)])
                    : null,
                sinceFirst: usable && first != null && first.valueOf(kind) != null
                    ? tr('{0} since the first', [kind.formatChange(v - first.valueOf(kind)!, unit)])
                    : null,
              ),
          if (usable && _MuscleFatChart.drawable(scans)) ...[
            const SizedBox(height: AppSpacing.md),
            _MuscleFatChart(scans: scans, unit: unit),
          ] else if (!usable && onSale) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(tr("Pro shows each scan's change since the last and the first, and muscle against fat over time."),
                style: context.secondaryText),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () => ProGate.open(context, from: UpsellPlace.measures),
                child: Text(tr('See what Pro adds')),
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          Wrap(spacing: AppSpacing.sm, runSpacing: AppSpacing.sm, children: [
            ?scanButton,
            typeButton,
            GlassButton(
              label: tr('All scans ({0})', [scans.length]),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const InBodyScansScreen())),
            ),
          ]),
        ],
      ),
    );
  }
}

/// "Today", "Yesterday", "Oct 12", or with the year when it isn't this one.
String _day(DateTime d, DateTime now) {
  final day = DateUtils.dateOnly(d), today = DateUtils.dateOnly(now);
  if (day == today) return tr('Today');
  if (today.difference(day).inDays == 1) return tr('Yesterday');
  return d.year == now.year ? DateFormat.MMMd().format(d) : DateFormat.yMMMd().format(d);
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.value, this.sinceLast, this.sinceFirst});
  final String label, value;
  final String? sinceLast, sinceFirst;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final changes = [?sinceLast, ?sinceFirst];
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: Text(label, style: TextStyle(color: p.textSecondary))),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(value, style: AppType.numeral(18, color: p.textPrimary)),
                for (final c in changes) Text(c, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Skeletal muscle and body fat mass over the scans, on one scale (kg),
/// by date: InBody's muscle-fat picture, two lines.
class _MuscleFatChart extends StatelessWidget {
  const _MuscleFatChart({required this.scans, required this.unit});

  /// Newest first.
  final List<InBodyScan> scans;
  final WeightUnit unit;

  static List<InBodyScan> _both(List<InBodyScan> scans) => [
        for (final s in scans.reversed)
          if (s.valueOf(MeasurementKind.skeletalMuscle) != null && s.valueOf(MeasurementKind.bodyFatMass) != null) s,
      ];

  /// Two scans or more with both.
  static bool drawable(List<InBodyScan> scans) => _both(scans).length >= 2;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final both = _both(scans);
    double shown(InBodyScan s, MeasurementKind k) => k.toDisplay(s.valueOf(k)!, unit);
    final muscle = [for (final s in both) shown(s, MeasurementKind.skeletalMuscle)];
    final fat = [for (final s in both) shown(s, MeasurementKind.bodyFatMass)];
    final start = both.first.measuredAt.millisecondsSinceEpoch;
    final span = math.max(1, both.last.measuredAt.millisecondsSinceEpoch - start);
    final at = [for (final s in both) (s.measuredAt.millisecondsSinceEpoch - start) / span];
    final label = tr('Muscle against fat over {0}: skeletal muscle from {1} to {2}, body fat mass from {3} to {4}', [
      plural(both.length, 'scan'),
      MeasurementKind.skeletalMuscle.format(both.first.valueOf(MeasurementKind.skeletalMuscle)!, unit),
      MeasurementKind.skeletalMuscle.format(both.last.valueOf(MeasurementKind.skeletalMuscle)!, unit),
      MeasurementKind.bodyFatMass.format(both.first.valueOf(MeasurementKind.bodyFatMass)!, unit),
      MeasurementKind.bodyFatMass.format(both.last.valueOf(MeasurementKind.bodyFatMass)!, unit),
    ]);
    Widget key(Color c, String text) => Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 12, height: 3, color: c),
          const SizedBox(width: AppSpacing.xs),
          Text(text, style: Theme.of(context).textTheme.bodySmall),
        ]);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          container: true,
          label: label,
          child: SizedBox(
            height: 110,
            child: Transform.flip(
              flipX: Directionality.of(context) == TextDirection.rtl,
              child: CustomPaint(
                painter: _TwoLinePainter(at, muscle, fat, p.selectionEdge, p.warningText, p.glassBorder),
              ),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        ExcludeSemantics(
          child: Wrap(spacing: AppSpacing.md, children: [
            key(p.selectionEdge, MeasurementKind.skeletalMuscle.label),
            key(p.warningText, MeasurementKind.bodyFatMass.label),
          ]),
        ),
      ],
    );
  }
}

class _TwoLinePainter extends CustomPainter {
  _TwoLinePainter(this.at, this.a, this.b, this.colorA, this.colorB, this.grid);
  final List<double> at, a, b;
  final Color colorA, colorB, grid;

  @override
  void paint(Canvas canvas, Size size) {
    final all = [...a, ...b];
    var lo = all.reduce(math.min), hi = all.reduce(math.max);
    final pad = math.max(1.0, (hi - lo) * 0.1);
    lo -= pad;
    hi += pad;
    Offset point(int i, List<double> v) =>
        Offset(at[i] * size.width, size.height - (v[i] - lo) / (hi - lo) * size.height);
    canvas.drawLine(Offset(0, size.height), Offset(size.width, size.height), Paint()..color = grid);
    for (final (values, color) in [(a, colorA), (b, colorB)]) {
      final path = Path()..moveTo(point(0, values).dx, point(0, values).dy);
      for (var i = 1; i < values.length; i++) {
        path.lineTo(point(i, values).dx, point(i, values).dy);
      }
      canvas.drawPath(
          path,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5
            ..strokeJoin = StrokeJoin.round);
      for (var i = 0; i < values.length; i++) {
        canvas.drawCircle(point(i, values), 3, Paint()..color = color);
      }
    }
  }

  @override
  bool shouldRepaint(_TwoLinePainter old) =>
      old.at != at || old.a != a || old.b != b || old.colorA != colorA || old.colorB != colorB;
}
