import 'package:flutter/material.dart';

import '../theme/app_palette.dart';
import '../theme/app_theme.dart';
import '../l10n/l10n.dart';

/// Basic charts for Phase 2. Real charting polish is Phase 3.

/// How far back a chart reaches: Measures and an exercise's detail. The
/// last 4 months are free (`FreeCharts` in `config/pro_features.dart`; Hevy
/// gives free lifters 3); a year and all time come with Pro once it is on
/// sale.
enum ChartRange {
  /// The free window (`FreeCharts.months`).
  fourMonths('4M', 'the last 4 months', 4),
  year('1Y', 'the last year', 12),
  all('All', 'all time', null);

  const ChartRange(this._label, this._spoken, this.months);

  /// The segment's label.
  final String _label;

  String get label => tr(_label);

  /// "the last 4 months", for the chart's description.
  final String _spoken;

  String get spoken => tr(_spoken);

  /// Null for all time.
  final int? months;

  /// Whether the range needs Pro once it is on sale (`ProController.allTimeCharts`).
  bool get isPro => this != fourMonths;

  /// The first moment the chart shows, before [now]; null for all time.
  DateTime? start(DateTime now) =>
      months == null ? null : DateTime(now.year, now.month - months!, now.day);

  /// Whether [date] is in range, before [now].
  bool includes(DateTime date, DateTime now) {
    final from = start(now);
    return from == null || !date.isBefore(from);
  }
}

/// Where each of [dates] (oldest first) goes across a chart, 0 to 1: by
/// date, from [from] (the first date when null) to [now], so a gap of
/// weeks looks like one ([SparkLine.positions]).
List<double> chartPositions(List<DateTime> dates, {DateTime? from, required DateTime now}) {
  if (dates.isEmpty) return const [];
  final start = (from ?? dates.first).millisecondsSinceEpoch;
  final span = now.millisecondsSinceEpoch - start;
  if (span <= 0) return [for (final _ in dates) 1.0];
  return [for (final d in dates) (d.millisecondsSinceEpoch - start) / span];
}

class BarDatum {
  const BarDatum(this.label, this.value, {this.color, this.partial = false, this.note, this.leading});
  final String label;
  final double value;

  /// Series color; charts fall back to their own default.
  final Color? color;

  /// A bar still filling up (this week so far): drawn as an outline, so it
  /// doesn't read as a drop next to the finished ones.
  final bool partial;

  /// A second, smaller line under [label], e.g. "so far".
  final String? note;

  /// Drawn before [label] in [HorizontalBars] (Trends' hard sets lead each
  /// muscle with its pictogram); decorative, as the row's label says it.
  final Widget? leading;
}

/// Vertical bars with labels underneath.
///
/// With [semanticLabel] the chart is one node to a screen reader, which
/// reads the label (the series in words) instead of each number in turn.
///
/// [SimpleBarChart.fill] takes the height it is given and asks for
/// [minHeight], as [SparkLine.fill] does: paired with a taller card, its
/// bars grow instead of leaving a gap under the chart.
class SimpleBarChart extends StatelessWidget {
  const SimpleBarChart({
    super.key,
    required this.data,
    double this.height = minHeight,
    this.valueLabel,
    this.semanticLabel,
  });

  const SimpleBarChart.fill({super.key, required this.data, this.valueLabel, this.semanticLabel})
      : height = null;

  /// Its height by default, and the least a filling one takes.
  static const minHeight = 150.0;

  final List<BarDatum> data;

  /// Null for [SimpleBarChart.fill].
  final double? height;
  final String Function(double)? valueLabel;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final bars = _bars(context);
    final chart = height == null
        ? ConstrainedBox(
            constraints: const BoxConstraints(minHeight: minHeight),
            child: SizedBox.expand(child: bars),
          )
        : SizedBox(height: height, child: bars);
    if (semanticLabel == null) return chart;
    return Semantics(
      container: true,
      label: semanticLabel,
      child: ExcludeSemantics(child: chart),
    );
  }

  Widget _bars(BuildContext context) {
    final p = context.palette;
    final max = data.fold<double>(0, (m, d) => d.value > m ? d.value : m);
    return SizedBox(
      width: double.infinity,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final d in data)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (valueLabel != null && d.value > 0)
                      FittedBox(
                        child: Text(valueLabel!(d.value),
                            style: TextStyle(fontSize: 10, color: p.textSecondary)),
                      ),
                    const SizedBox(height: 4),
                    Flexible(
                      child: FractionallySizedBox(
                        heightFactor: max == 0 ? 0.02 : (d.value / max).clamp(0.02, 1.0),
                        child: _Bar(color: d.color ?? p.textTertiary, partial: d.partial),
                      ),
                    ),
                    const SizedBox(height: 6),
                    FittedBox(
                      child: Text(d.label,
                          style: TextStyle(fontSize: 10, color: p.textTertiary)),
                    ),
                    if (d.note != null)
                      FittedBox(
                        child: Text(d.note!,
                            style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: d.color ?? p.textSecondary)),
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

class _Bar extends StatelessWidget {
  const _Bar({required this.color, required this.partial});
  final Color color;
  final bool partial;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(4),
          color: partial ? color.withValues(alpha: 0.16) : color,
          border: partial ? Border.all(color: color, width: 1.5) : null,
        ),
        child: const SizedBox.expand(),
      );
}

/// Horizontal labelled bars (e.g. volume by muscle group).
///
/// With [band] the track shades a target range (hard sets per muscle's
/// 10–20, logging.md §19.3), marked at both ends so it shows through a bar
/// that covers it, and the scale reaches past its top. A datum's
/// [BarDatum.note] is a second line under its label ("In range"), so the
/// bar's meaning is never its colour or length alone. A [BarDatum.partial]
/// bar (this week so far) is outlined, as [SimpleBarChart]'s is. With
/// [semanticsOf] each row is one node to a screen reader, read as that text.
class HorizontalBars extends StatelessWidget {
  const HorizontalBars({
    super.key,
    required this.data,
    required this.valueLabel,
    this.band,
    this.labelWidth = 78,
    this.semanticsOf,
  });

  final List<BarDatum> data;
  final String Function(double) valueLabel;

  /// A target range to shade, in the data's units.
  final ({double low, double high})? band;

  /// The labels' column.
  final double labelWidth;

  /// A row in words; null leaves each text to be read on its own.
  final String Function(BarDatum)? semanticsOf;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final band = this.band;
    var max = data.fold<double>(0, (m, d) => d.value > m ? d.value : m);
    if (band != null && max < band.high * 1.15) max = band.high * 1.15;
    double at(double v) => max == 0 ? 0 : (v / max).clamp(0.0, 1.0);
    // Right to left, the bar grows from the label's side, as a
    // LinearProgressIndicator does: the painter's x mirrored, band and all.
    final rtl = Directionality.of(context) == TextDirection.rtl;
    Widget track(BarDatum d) => SizedBox(
          height: 18,
          width: double.infinity,
          child: Transform.flip(
            flipX: rtl,
            child: CustomPaint(
              painter: _TrackPainter(
                value: at(d.value),
                band: band == null ? null : (at(band.low), at(band.high)),
                track: p.glassFill,
                bar: d.color ?? p.accent,
                partial: d.partial,
                bandFill: p.success.withValues(alpha: 0.28),
                bandEdge: p.textSecondary,
              ),
            ),
          ),
        );
    // Large text: the label and value over a full-width bar, so a label
    // doesn't break mid-word in its narrow column.
    final stacked = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    Widget row(BarDatum d) {
      final note = d.note;
      final leading = d.leading;
      final lead = leading == null
          ? const <Widget>[]
          : [ExcludeSemantics(child: leading), const SizedBox(width: AppSpacing.sm)];
      final value = Text(valueLabel(d.value), textAlign: TextAlign.end, style: AppType.numeral(17));
      final label = Text(d.label, style: TextStyle(color: p.textSecondary, fontSize: 13));
      final status = note == null ? null : Text(note, style: TextStyle(color: p.textTertiary, fontSize: 11.5));
      final content = stacked
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [...lead, Expanded(child: label), const SizedBox(width: 10), value]),
                  track(d),
                  ?status,
                ],
              ),
            )
          : Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  ...lead,
                  SizedBox(
                    width: labelWidth,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(d.label,
                            maxLines: note == null ? 1 : 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: p.textSecondary, fontSize: 13)),
                        if (note != null)
                          Text(note,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: p.textTertiary, fontSize: 11.5)),
                      ],
                    ),
                  ),
                  Expanded(child: track(d)),
                  const SizedBox(width: 10),
                  SizedBox(width: 56, child: value),
                ],
              ),
            );
      final spoken = semanticsOf;
      if (spoken == null) return content;
      return Semantics(container: true, label: spoken(d), child: ExcludeSemantics(child: content));
    }

    return Column(children: [for (final d in data) row(d)]);
  }
}

/// One [HorizontalBars] track: the bar from the left to [value] (0 to 1)
/// on a rounded track, over the [band] shaded between its two ends, which
/// are marked on top so they show through the bar. A [partial] bar is a
/// faint fill with an outline.
class _TrackPainter extends CustomPainter {
  const _TrackPainter({
    required this.value,
    required this.band,
    required this.track,
    required this.bar,
    required this.bandFill,
    required this.bandEdge,
    this.partial = false,
  });

  final double value;
  final (double, double)? band;
  final Color track, bar, bandFill, bandEdge;
  final bool partial;

  @override
  void paint(Canvas canvas, Size size) {
    const h = 12.0;
    final top = (size.height - h) / 2;
    final rect = Rect.fromLTWH(0, top, size.width, h);
    final shape = RRect.fromRectAndRadius(rect, const Radius.circular(6));
    canvas.save();
    canvas.clipRRect(shape);
    canvas.drawRect(rect, Paint()..color = track);
    final band = this.band;
    if (band != null) {
      canvas.drawRect(
          Rect.fromLTRB(band.$1 * size.width, top, band.$2 * size.width, top + h), Paint()..color = bandFill);
    }
    final filled = Rect.fromLTWH(0, top, value * size.width, h);
    if (!partial) {
      canvas.drawRect(filled, Paint()..color = bar);
    } else if (value > 0) {
      canvas.drawRect(filled, Paint()..color = bar.withValues(alpha: 0.16));
      canvas.drawRRect(
          RRect.fromRectAndRadius(filled.deflate(0.75), const Radius.circular(6)),
          Paint()
            ..color = bar
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5);
    }
    canvas.restore();
    if (band != null) {
      final edge = Paint()..color = bandEdge;
      for (final f in [band.$1, band.$2]) {
        final x = (f * size.width).clamp(1.0, size.width - 1);
        canvas.drawRect(Rect.fromLTRB(x - 1, 0, x + 1, size.height), edge);
      }
    }
  }

  @override
  bool shouldRepaint(_TrackPainter old) =>
      old.value != value ||
      old.band != band ||
      old.track != track ||
      old.bar != bar ||
      old.bandFill != bandFill ||
      old.bandEdge != bandEdge ||
      old.partial != partial;
}

/// Minimal line chart for 1RM progression and body measurements.
/// [semanticLabel] says what it shows in words (a picture has nothing to
/// read).
///
/// The points are spaced evenly unless [positions] places each one across
/// the width (0 the start edge, 1 the end), e.g. by date, so a gap of
/// weeks between two weigh-ins looks like one.
///
/// Time runs with the reading direction (money.md §4.1, Material's
/// bidirectional guidance): right to left in Arabic the oldest point is on
/// the right, as [SimpleBarChart]'s oldest week and a date row under the
/// chart (start date first) are. The painter draws no text, so it is
/// mirrored whole.
///
/// [SparkLine.fill] takes the height it is given (it must be bounded, e.g.
/// under an `Expanded`), and asks for [minHeight]: in a row of cards paired
/// with `IntrinsicHeight`, the chart grows with a taller neighbour instead
/// of leaving a gap under itself.
class SparkLine extends StatelessWidget {
  const SparkLine({
    super.key,
    required this.values,
    double this.height = minHeight,
    this.semanticLabel,
    this.positions,
  }) : assert(positions == null || positions.length == values.length);

  const SparkLine.fill({super.key, required this.values, this.semanticLabel, this.positions})
      : height = null,
        assert(positions == null || positions.length == values.length);

  /// The height of a [SparkLine] by default, and the least a filling one takes.
  static const minHeight = 120.0;

  final List<double> values;

  /// Each value's place across the chart, from 0 to 1; null spaces them
  /// evenly.
  final List<double>? positions;

  /// Null for [SparkLine.fill].
  final double? height;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final paint = Transform.flip(
      flipX: Directionality.of(context) == TextDirection.rtl,
      child: CustomPaint(painter: _SparkPainter(values, p.selectionEdge, p.glassBorder, positions)),
    );
    return Semantics(
      container: semanticLabel != null,
      label: semanticLabel,
      child: height == null
          ? ConstrainedBox(
              constraints: const BoxConstraints(minHeight: minHeight),
              child: SizedBox.expand(child: paint),
            )
          : SizedBox(height: height, width: double.infinity, child: paint),
    );
  }
}

/// A [SparkLine] of the points in a [ChartRange], placed by date from the
/// range's start (or the first point, for all time) to [now], with the two
/// ends' dates under it: Trends' 1RM chart and an exercise's page draw a
/// lift the same way. [dates] and [values] are in range, oldest first; with
/// none, [emptyText] stands in the line's place, as tall. [fill] fills a
/// bounded height, as [SparkLine.fill] does.
///
/// The date row follows the reading direction, as the line does: right to
/// left, the start date is on the right, under the oldest point.
class RangedSparkLine extends StatelessWidget {
  const RangedSparkLine({
    super.key,
    required this.dates,
    required this.values,
    required this.range,
    required this.now,
    required this.formatDate,
    this.semanticLabel,
    this.emptyText,
    this.fill = false,
  }) : assert(dates.length == values.length);

  final List<DateTime> dates;
  final List<double> values;
  final ChartRange range;
  final DateTime now;
  final String Function(DateTime) formatDate;
  final String? semanticLabel;

  /// What shows with no point in range.
  final String? emptyText;
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    if (dates.isEmpty) {
      final empty = Center(
        child: Text(emptyText ?? '', textAlign: TextAlign.center, style: context.secondaryText),
      );
      return fill
          ? ConstrainedBox(constraints: const BoxConstraints(minHeight: SparkLine.minHeight), child: empty)
          : SizedBox(height: SparkLine.minHeight, child: empty);
    }
    final positions = chartPositions(dates, from: range.start(now), now: now);
    final line = fill
        ? Expanded(child: SparkLine.fill(values: values, positions: positions, semanticLabel: semanticLabel))
        : SparkLine(values: values, positions: positions, semanticLabel: semanticLabel);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
      children: [
        line,
        const SizedBox(height: AppSpacing.xs),
        // The line says it all to a screen reader.
        ExcludeSemantics(
          child: Row(
            children: [
              // Large text in a half-width card wraps rather than overflows.
              Flexible(child: Text(formatDate(range.start(now) ?? dates.first), style: small)),
              const Spacer(),
              Flexible(child: Text(formatDate(now), textAlign: TextAlign.end, style: small)),
            ],
          ),
        ),
      ],
    );
  }
}

class _SparkPainter extends CustomPainter {
  _SparkPainter(this.values, this.color, this.grid, this.positions);

  final List<double> values;
  final Color color;
  final Color grid;
  final List<double>? positions;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var i = 0; i <= 3; i++) {
      final y = size.height * i / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    if (values.isEmpty) return;

    var lo = values.reduce((a, b) => a < b ? a : b);
    var hi = values.reduce((a, b) => a > b ? a : b);
    if (hi - lo < 1) {
      hi += 1;
      lo -= 1;
    }
    const pad = 8.0;
    final at = positions;
    Offset pt(int i) {
      final x = at != null
          ? pad + (size.width - 2 * pad) * at[i].clamp(0.0, 1.0)
          : values.length == 1
              ? size.width / 2
              : pad + (size.width - 2 * pad) * i / (values.length - 1);
      final y = pad + (size.height - 2 * pad) * (1 - (values[i] - lo) / (hi - lo));
      return Offset(x, y);
    }

    final path = Path()..moveTo(pt(0).dx, pt(0).dy);
    for (var i = 1; i < values.length; i++) {
      path.lineTo(pt(i).dx, pt(i).dy);
    }
    final fill = Path.from(path)
      ..lineTo(pt(values.length - 1).dx, size.height)
      ..lineTo(pt(0).dx, size.height)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: 0.35), color.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round,
    );
    final dot = Paint()..color = color;
    for (var i = 0; i < values.length; i++) {
      canvas.drawCircle(pt(i), 3.5, dot);
    }
  }

  @override
  bool shouldRepaint(_SparkPainter old) =>
      old.values != values || old.color != color || old.positions != positions;
}
