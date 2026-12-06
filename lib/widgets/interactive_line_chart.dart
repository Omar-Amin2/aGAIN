import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_palette.dart';
import '../theme/app_theme.dart';

/// Formats an axis value at the precision implied by its tick spacing.
String formatLineChartNumber(double value, double interval) {
  var places = 0;
  while (places < 6 && (interval * math.pow(10, places)) % 1 != 0) {
    places++;
  }
  return value
      .toStringAsFixed(places)
      .replaceFirst(RegExp(r'\.0+$'), '')
      .replaceFirst(RegExp(r'(\.\d*?)0+$'), r'$1');
}

/// Nice-number vertical scale shared by axis labels, grid lines and points.
@visibleForTesting
class LineChartAxisScale {
  const LineChartAxisScale({
    required this.minimum,
    required this.maximum,
    required this.interval,
    required this.ticks,
  });

  final double minimum;
  final double maximum;
  final double interval;
  final List<double> ticks;

  static LineChartAxisScale fromValues(Iterable<double> values) {
    final items = values.toList(growable: false);
    if (items.isEmpty) {
      return const LineChartAxisScale(
        minimum: 0,
        maximum: 1,
        interval: 0.2,
        ticks: [0, .2, .4, .6, .8, 1],
      );
    }
    final observedMin = items.reduce((a, b) => math.min(a, b).toDouble());
    final observedMax = items.reduce((a, b) => math.max(a, b).toDouble());
    final range = observedMax - observedMin;
    final pad = range == 0 ? math.max(observedMin.abs() * .05, 1) : range * .08;
    final rawMin = observedMin - pad;
    final rawMax = observedMax + pad;
    final rawRange = rawMax - rawMin;
    final target = rawRange / 5;
    final exponent = math
        .pow(10, (math.log(target) / math.ln10).floor())
        .toDouble();
    final candidates = [
      1.0,
      2.0,
      2.5,
      5.0,
      10.0,
    ].map((n) => n * exponent).toList();
    var interval = candidates.first;
    var bestScore = double.infinity;
    for (final candidate in candidates) {
      final low = (rawMin / candidate).floorToDouble() * candidate;
      final high = (rawMax / candidate).ceilToDouble() * candidate;
      final count = ((high - low) / candidate).round() + 1;
      final score = ((count - 6).abs() + (count < 4 || count > 6 ? 10 : 0))
          .toDouble();
      if (score < bestScore) {
        bestScore = score;
        interval = candidate;
      }
    }
    var minimum = (rawMin / interval).floorToDouble() * interval;
    var maximum = (rawMax / interval).ceilToDouble() * interval;
    if (minimum == maximum) {
      minimum -= interval;
      maximum += interval;
    }
    final count = ((maximum - minimum) / interval).round();
    final ticks = [for (var i = 0; i <= count; i++) minimum + interval * i];
    return LineChartAxisScale(
      minimum: minimum,
      maximum: maximum,
      interval: interval,
      ticks: ticks,
    );
  }

  double yFor(double value, double height, {double inset = 10}) =>
      inset +
      (height - 2 * inset) *
          (1 - ((value - minimum) / (maximum - minimum)).clamp(0.0, 1.0));
}

/// The date-to-screen transform used by labels, points, and touch hit testing.
@visibleForTesting
class LineChartGeometry {
  const LineChartGeometry({
    required this.rangeStart,
    required this.rangeEnd,
    required this.width,
    this.inset = 10,
    this.direction = TextDirection.ltr,
  });

  final DateTime rangeStart;
  final DateTime rangeEnd;
  final double width;
  final double inset;
  final TextDirection direction;

  double xFor(DateTime date) {
    final span = rangeEnd.difference(rangeStart).inMicroseconds;
    final fraction = span == 0
        ? .5
        : (date.difference(rangeStart).inMicroseconds / span).clamp(0.0, 1.0);
    final visual = direction == TextDirection.rtl ? 1 - fraction : fraction;
    return inset + (width - 2 * inset) * visual;
  }
}

/// A date-based line chart for Progress with real-date spacing and point details.
class InteractiveLineChart extends StatefulWidget {
  const InteractiveLineChart({
    super.key,
    required this.dates,
    required this.values,
    required this.rangeStart,
    required this.rangeEnd,
    required this.metric,
    required this.formatDate,
    this.formatTooltipDate,
    required this.formatValue,
    this.formatAxisValue,
    this.emptyText,
    this.semanticLabel,
    this.interactionHint,
  }) : assert(dates.length == values.length);

  final List<DateTime> dates;
  final List<double> values;
  final DateTime rangeStart;
  final DateTime rangeEnd;
  final String metric;
  final String Function(DateTime) formatDate;
  final String Function(DateTime)? formatTooltipDate;
  final String Function(double) formatValue;
  final String Function(double, double interval)? formatAxisValue;
  final String? emptyText;
  final String? semanticLabel;
  final String? interactionHint;

  @override
  State<InteractiveLineChart> createState() => _InteractiveLineChartState();
}

class _InteractiveLineChartState extends State<InteractiveLineChart> {
  static const _plotHeight = 180.0;
  static const _plotInset = 10.0;
  static const _leftGutter = 66.0;
  int? _selected;

  LineChartAxisScale get _axis => LineChartAxisScale.fromValues(widget.values);

  Offset _point(int index, Size size, TextDirection direction) => Offset(
    LineChartGeometry(
      rangeStart: widget.rangeStart,
      rangeEnd: widget.rangeEnd,
      width: size.width,
      inset: _plotInset,
      direction: direction,
    ).xFor(widget.dates[index]),
    _axis.yFor(widget.values[index], size.height, inset: _plotInset),
  );

  void _selectAt(Offset localPosition, Size size, TextDirection direction) {
    var nearest = -1;
    var nearestDistance = double.infinity;
    for (var i = 0; i < widget.values.length; i++) {
      final point = _point(i, size, direction);
      final distance = (point - localPosition).distanceSquared;
      if (distance < nearestDistance) {
        nearest = i;
        nearestDistance = distance;
      }
    }
    final hitRadius = math.min(38.0, math.max(26.0, size.width / 9));
    final selected = nearestDistance <= hitRadius * hitRadius ? nearest : null;
    if (selected != _selected) setState(() => _selected = selected);
  }

  String _tooltipValue(double value) => widget
      .formatValue(value)
      .replaceFirst(RegExp(r'(?<=[0-9٠-٩۰-۹])\s+(?=[^\d٠-٩۰-۹\s])'), '\u00a0');

  @override
  void didUpdateWidget(covariant InteractiveLineChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dates != widget.dates ||
        oldWidget.values != widget.values ||
        oldWidget.rangeStart != widget.rangeStart ||
        oldWidget.rangeEnd != widget.rangeEnd ||
        oldWidget.metric != widget.metric) {
      _selected = null;
    }
  }

  List<DateTime> _axisDates(double availableWidth) {
    final start = widget.rangeStart;
    final end = widget.rangeEnd;
    if (!end.isAfter(start)) return [start];
    final candidates = <DateTime>[start];
    var month = DateTime(start.year, start.month + 1);
    while (month.isBefore(end)) {
      candidates.add(month);
      month = DateTime(month.year, month.month + 1);
    }
    candidates.add(end);
    // Keep calendar-aligned ticks only when their labels have room. On narrow
    // charts use the selected range endpoints and midpoint instead.
    final monthlyPositions = [
      for (final date in candidates)
        date.difference(start).inMicroseconds /
            end.difference(start).inMicroseconds *
            availableWidth,
    ];
    final hasRoom =
        monthlyPositions.length > 2 &&
        monthlyPositions.every((x) => x >= 0) &&
        List.generate(
          math.max(0, monthlyPositions.length - 1),
          (i) => monthlyPositions[i + 1] - monthlyPositions[i],
        ).every((gap) => gap >= 72);
    if (!hasRoom) {
      return [start, start.add(end.difference(start) ~/ 2), end];
    }
    return candidates;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.values.isEmpty) {
      return SizedBox(
        height: _plotHeight,
        child: Center(
          child: Text(
            widget.emptyText ?? '',
            textAlign: TextAlign.center,
            style: context.secondaryText,
          ),
        ),
      );
    }
    final palette = context.palette;
    final axis = _axis;
    final direction = Directionality.of(context);
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    final scale = textScale.clamp(1.0, 1.5).toDouble();
    final leftGutter = _leftGutter * scale;
    final axisStyle = TextStyle(color: palette.textSecondary, fontSize: 11.5);
    final plotHeight = math
        .max(
          _plotHeight,
          5 * axisStyle.fontSize! * textScale * 1.5 + 2 * _plotInset,
        )
        .toDouble();
    return Semantics(
      container: true,
      label: widget.semanticLabel ?? widget.metric,
      child: TapRegion(
        onTapOutside: (_) {
          if (_selected != null) setState(() => _selected = null);
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: plotHeight,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: leftGutter,
                    child: LayoutBuilder(
                      builder: (context, axisConstraints) {
                        final labelHeight =
                            axisStyle.fontSize! * textScale * 1.3;
                        return Stack(
                          clipBehavior: Clip.hardEdge,
                          children: [
                            for (final tick in axis.ticks)
                              PositionedDirectional(
                                top:
                                    (axis.yFor(
                                              tick,
                                              axisConstraints.maxHeight,
                                              inset: _plotInset,
                                            ) -
                                            labelHeight / 2)
                                        .clamp(
                                          0.0,
                                          math.max(
                                            0.0,
                                            axisConstraints.maxHeight -
                                                labelHeight,
                                          ),
                                        ),
                                start: 0,
                                end: 0,
                                height: labelHeight,
                                child: Align(
                                  alignment: AlignmentDirectional.centerEnd,
                                  child: Padding(
                                    padding: const EdgeInsetsDirectional.only(
                                      end: 6,
                                    ),
                                    child: Text(
                                      widget.formatAxisValue?.call(
                                            tick,
                                            axis.interval,
                                          ) ??
                                          widget.formatValue(tick),
                                      maxLines: 1,
                                      overflow: TextOverflow.fade,
                                      softWrap: false,
                                      style: axisStyle,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final size = Size(
                          constraints.maxWidth,
                          constraints.maxHeight,
                        );
                        final selected = _selected;
                        final point = selected == null
                            ? null
                            : _point(selected, size, direction);
                        final tooltipDate = selected == null
                            ? ''
                            : (widget.formatTooltipDate ?? widget.formatDate)(
                                widget.dates[selected],
                              );
                        final tooltipMetric = selected == null
                            ? ''
                            : '${widget.metric}: ${_tooltipValue(widget.values[selected])}';
                        final maxTooltipWidth = math.max(1.0, size.width - 12);
                        final datePainter = TextPainter(
                          text: TextSpan(text: tooltipDate, style: axisStyle),
                          maxLines: 1,
                          textDirection: direction,
                          textScaler: MediaQuery.textScalerOf(context),
                        )..layout(maxWidth: maxTooltipWidth - 18);
                        final valueStyle = TextStyle(
                          color: palette.textPrimary,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        );
                        final valuePainter = TextPainter(
                          text: TextSpan(
                            text: tooltipMetric,
                            style: valueStyle,
                          ),
                          maxLines: 3,
                          textDirection: direction,
                          textScaler: MediaQuery.textScalerOf(context),
                        )..layout(maxWidth: maxTooltipWidth - 18);
                        final singleLineValuePainter = TextPainter(
                          text: TextSpan(
                            text: tooltipMetric,
                            style: valueStyle,
                          ),
                          maxLines: 1,
                          textDirection: direction,
                          textScaler: MediaQuery.textScalerOf(context),
                        )..layout();
                        final tooltipWidth = math.min(
                          maxTooltipWidth,
                          math.max(
                                datePainter.width,
                                singleLineValuePainter.width,
                              ) +
                              28,
                        );
                        // Allow for text-height rounding, card border and
                        // font metrics so the floating card clears the marker.
                        final tooltipHeight =
                            datePainter.height + valuePainter.height + 28;
                        final x = point?.dx ?? 0;
                        var left = (x - tooltipWidth / 2)
                            .clamp(
                              4.0,
                              math.max(4.0, size.width - tooltipWidth - 4),
                            )
                            .toDouble();
                        var top = 0.0;
                        if (point != null) {
                          if (point.dy >= tooltipHeight + 14) {
                            top = point.dy - tooltipHeight - 14;
                          } else if (size.height - point.dy >=
                              tooltipHeight + 14) {
                            top = point.dy + 14;
                          } else {
                            final rightRoom = size.width - point.dx;
                            left = rightRoom >= tooltipWidth + 18
                                ? point.dx + 14
                                : point.dx - tooltipWidth - 14;
                            left = left
                                .clamp(
                                  4.0,
                                  math.max(4.0, size.width - tooltipWidth - 4),
                                )
                                .toDouble();
                            top = (point.dy - tooltipHeight / 2)
                                .clamp(
                                  0.0,
                                  math.max(0.0, size.height - tooltipHeight),
                                )
                                .toDouble();
                          }
                          top = top
                              .clamp(
                                0.0,
                                math.max(0.0, size.height - tooltipHeight),
                              )
                              .toDouble();
                        }
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapDown: (event) =>
                              _selectAt(event.localPosition, size, direction),
                          child: Stack(
                            clipBehavior: Clip.hardEdge,
                            children: [
                              Positioned.fill(
                                child: CustomPaint(
                                  painter: _InteractiveLinePainter(
                                    dates: widget.dates,
                                    values: widget.values,
                                    rangeStart: widget.rangeStart,
                                    rangeEnd: widget.rangeEnd,
                                    axis: axis,
                                    selected: selected,
                                    direction: direction,
                                    line: palette.selectionEdge,
                                    grid: palette.glassBorder.withValues(
                                      alpha: .45,
                                    ),
                                    halo: palette.selectionEdge.withValues(
                                      alpha: .20,
                                    ),
                                    inset: _plotInset,
                                  ),
                                ),
                              ),
                              if (selected != null && point != null)
                                PositionedDirectional(
                                  start: direction == TextDirection.rtl
                                      ? size.width - left - tooltipWidth
                                      : left,
                                  top: top,
                                  width: tooltipWidth,
                                  child: IgnorePointer(
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: palette.cardSurface,
                                        borderRadius: BorderRadius.circular(
                                          AppRadii.sm,
                                        ),
                                        border: Border.all(
                                          color: palette.controlBorder,
                                        ),
                                        boxShadow: palette.floatShadow,
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 9,
                                          vertical: 6,
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              tooltipDate,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: axisStyle,
                                            ),
                                            Text(
                                              tooltipMetric,
                                              maxLines: 3,
                                              overflow: TextOverflow.ellipsis,
                                              style: valueStyle,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            LayoutBuilder(
              builder: (context, constraints) {
                final width = math.max(1.0, constraints.maxWidth - leftGutter);
                final dates = _axisDates(width);
                final geometry = LineChartGeometry(
                  rangeStart: widget.rangeStart,
                  rangeEnd: widget.rangeEnd,
                  width: width,
                  inset: _plotInset,
                  direction: direction,
                );
                Widget dateTick(DateTime date, double maxWidth) {
                  final x = geometry.xFor(date);
                  final visualLeft = x - .5;
                  final start = direction == TextDirection.rtl
                      ? maxWidth - visualLeft - 1
                      : visualLeft;
                  return PositionedDirectional(
                    start: start,
                    top: 0,
                    width: 1,
                    height: 4 * textScale,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: palette.glassBorder.withValues(alpha: .7),
                      ),
                    ),
                  );
                }

                Widget dateLabel(int index, double maxWidth) {
                  final labelWidth = math.min(68.0, maxWidth);
                  final x = geometry.xFor(dates[index]);
                  final isEndpoint =
                      dates.length > 1 &&
                      (dates[index] == widget.rangeStart ||
                          dates[index] == widget.rangeEnd);
                  final alignLeft = isEndpoint && x <= maxWidth / 2;
                  final alignRight = isEndpoint && x > maxWidth / 2;
                  final alignment = alignLeft
                      ? Alignment.centerLeft
                      : alignRight
                      ? Alignment.centerRight
                      : Alignment.center;
                  final visualLeft =
                      (alignLeft
                              ? x
                              : alignRight
                              ? x - labelWidth
                              : x - labelWidth / 2)
                          .clamp(0.0, math.max(0.0, maxWidth - labelWidth));
                  final startPosition =
                      (direction == TextDirection.rtl
                              ? maxWidth - visualLeft - labelWidth
                              : visualLeft)
                          .toDouble();
                  return PositionedDirectional(
                    start: startPosition,
                    width: labelWidth,
                    top: 4 * textScale,
                    height: 18 * textScale,
                    child: Align(
                      alignment: alignment,
                      child: Text(
                        widget.formatDate(dates[index]),
                        textAlign: alignLeft
                            ? TextAlign.left
                            : alignRight
                            ? TextAlign.right
                            : TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: axisStyle,
                      ),
                    ),
                  );
                }

                return Padding(
                  padding: EdgeInsetsDirectional.only(start: leftGutter),
                  child: SizedBox(
                    height: 22 * textScale,
                    child: LayoutBuilder(
                      builder: (context, axisConstraints) => Stack(
                        clipBehavior: Clip.hardEdge,
                        children: [
                          for (final date in dates)
                            dateTick(date, axisConstraints.maxWidth),
                          for (var i = 0; i < dates.length; i++)
                            dateLabel(i, axisConstraints.maxWidth),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
            if (widget.interactionHint != null) ...[
              const SizedBox(height: 3),
              Padding(
                padding: EdgeInsetsDirectional.only(start: leftGutter),
                child: Text(
                  widget.interactionHint!,
                  style: TextStyle(
                    color: palette.textTertiary,
                    fontSize: 10.5 * textScale,
                  ),
                  maxLines: 2,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _InteractiveLinePainter extends CustomPainter {
  const _InteractiveLinePainter({
    required this.dates,
    required this.values,
    required this.rangeStart,
    required this.rangeEnd,
    required this.axis,
    required this.selected,
    required this.direction,
    required this.line,
    required this.grid,
    required this.halo,
    required this.inset,
  });
  final List<DateTime> dates;
  final List<double> values;
  final DateTime rangeStart;
  final DateTime rangeEnd;
  final LineChartAxisScale axis;
  final int? selected;
  final TextDirection direction;
  final Color line;
  final Color grid;
  final Color halo;
  final double inset;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    final geometry = LineChartGeometry(
      rangeStart: rangeStart,
      rangeEnd: rangeEnd,
      width: size.width,
      inset: inset,
      direction: direction,
    );
    Offset point(int index) => Offset(
      geometry.xFor(dates[index]),
      axis.yFor(values[index], size.height, inset: inset),
    );
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (final tick in axis.ticks) {
      final y = axis.yFor(tick, size.height, inset: inset);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    final path = Path()..moveTo(point(0).dx, point(0).dy);
    for (var i = 1; i < values.length; i++) {
      path.lineTo(point(i).dx, point(i).dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = line
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round,
    );
    for (var i = 0; i < values.length; i++) {
      final p = point(i);
      if (i == selected) canvas.drawCircle(p, 10, Paint()..color = halo);
      canvas.drawCircle(p, i == selected ? 5.5 : 4, Paint()..color = line);
      if (i == selected) {
        canvas.drawCircle(
          p,
          7.5,
          Paint()
            ..color = line
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _InteractiveLinePainter old) =>
      old.dates != dates ||
      old.values != values ||
      old.rangeStart != rangeStart ||
      old.rangeEnd != rangeEnd ||
      old.axis != axis ||
      old.selected != selected ||
      old.direction != direction ||
      old.line != line ||
      old.grid != grid;
}
