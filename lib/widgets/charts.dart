import 'package:flutter/material.dart';

import '../theme/app_palette.dart';
import '../theme/app_theme.dart';

/// Basic charts for Phase 2. Real charting polish is Phase 3.

class BarDatum {
  const BarDatum(this.label, this.value, {this.color, this.partial = false, this.note});
  final String label;
  final double value;

  /// Series color; charts fall back to their own default.
  final Color? color;

  /// A bar still filling up (this week so far): drawn as an outline, so it
  /// doesn't read as a drop next to the finished ones.
  final bool partial;

  /// A second, smaller line under [label], e.g. "so far".
  final String? note;
}

/// Vertical bars with labels underneath.
///
/// With [semanticLabel] the chart is one node to a screen reader, which
/// reads the label (the series in words) instead of each number in turn.
class SimpleBarChart extends StatelessWidget {
  const SimpleBarChart({
    super.key,
    required this.data,
    this.height = 150,
    this.valueLabel,
    this.semanticLabel,
  });

  final List<BarDatum> data;
  final double height;
  final String Function(double)? valueLabel;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final chart = _bars(context);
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
      height: height,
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
class HorizontalBars extends StatelessWidget {
  const HorizontalBars({super.key, required this.data, required this.valueLabel});

  final List<BarDatum> data;
  final String Function(double) valueLabel;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final max = data.fold<double>(0, (m, d) => d.value > m ? d.value : m);
    return Column(
      children: [
        for (final d in data)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                SizedBox(
                  width: 78,
                  child: Text(d.label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.textSecondary, fontSize: 13)),
                ),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Stack(
                      children: [
                        Container(height: 12, color: p.glassFill),
                        FractionallySizedBox(
                          widthFactor: max == 0 ? 0 : d.value / max,
                          child: Container(
                            height: 12,
                            color: d.color ?? p.accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 56,
                  child: Text(valueLabel(d.value),
                      textAlign: TextAlign.right,
                      style: AppType.numeral(17)),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Minimal line chart for 1RM progression. [semanticLabel] says what it
/// shows in words (a picture has nothing to read).
///
/// [SparkLine.fill] takes the height it is given (it must be bounded, e.g.
/// under an `Expanded`), and asks for [minHeight]: in a row of cards paired
/// with `IntrinsicHeight`, the chart grows with a taller neighbour instead
/// of leaving a gap under itself.
class SparkLine extends StatelessWidget {
  const SparkLine({super.key, required this.values, double this.height = minHeight, this.semanticLabel});

  const SparkLine.fill({super.key, required this.values, this.semanticLabel}) : height = null;

  /// The height of a [SparkLine] by default, and the least a filling one takes.
  static const minHeight = 120.0;

  final List<double> values;

  /// Null for [SparkLine.fill].
  final double? height;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final paint = CustomPaint(painter: _SparkPainter(values, p.selectionEdge, p.glassBorder));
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

class _SparkPainter extends CustomPainter {
  _SparkPainter(this.values, this.color, this.grid);

  final List<double> values;
  final Color color;
  final Color grid;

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
    Offset pt(int i) {
      final x = values.length == 1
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
      old.values != values || old.color != color;
}
