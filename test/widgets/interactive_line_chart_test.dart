import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/interactive_line_chart.dart';

import '../support/fonts.dart';

final _dates = [
  DateTime(2026, 11, 1),
  DateTime(2026, 11, 10),
  DateTime(2026, 11, 29),
];
const _values = [90.0, 96.5, 102.5];

Widget _app({
  required List<DateTime> dates,
  required List<double> values,
  DateTime? rangeStart,
  DateTime? rangeEnd,
  String mode = 'dark',
  TextDirection direction = TextDirection.ltr,
  String metric = 'Estimated 1RM',
  String Function(double)? formatValue,
}) => MaterialApp(
  theme: buildAppTheme(
    mode == 'dark'
        ? AppPalettes.competition
        : AppPalettes.resolve('competition', Brightness.light),
  ),
  home: Directionality(
    textDirection: direction,
    child: Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            InteractiveLineChart(
              key: const ValueKey('graph'),
              dates: dates,
              values: values,
              rangeStart: rangeStart ?? DateTime(2026, 11, 1),
              rangeEnd: rangeEnd ?? DateTime(2026, 11, 30),
              metric: metric,
              formatDate: (date) => '${date.month}/${date.day}',
              formatTooltipDate: (date) =>
                  '${['', 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][date.month]} ${date.day}, ${date.year}',
              formatValue:
                  formatValue ?? (value) => '${value.toStringAsFixed(1)} kg',
              emptyText: 'No entries in this range.',
            ),
            const SizedBox(height: 24),
            const Text('outside'),
          ],
        ),
      ),
    ),
  ),
);

Offset _point(WidgetTester tester, int index) {
  final graph = tester.widget<InteractiveLineChart>(
    find.byType(InteractiveLineChart),
  );
  final plot = find.descendant(
    of: find.byType(InteractiveLineChart),
    matching: find.byType(CustomPaint),
  );
  final size = tester.getSize(plot);
  final dates = graph.dates;
  final rtl =
      Directionality.of(tester.element(find.byType(InteractiveLineChart))) ==
      TextDirection.rtl;
  final x = LineChartGeometry(
    rangeStart: graph.rangeStart,
    rangeEnd: graph.rangeEnd,
    width: size.width,
    direction: rtl ? TextDirection.rtl : TextDirection.ltr,
  ).xFor(dates[index]);
  final y = LineChartAxisScale.fromValues(
    graph.values,
  ).yFor(graph.values[index], size.height);
  return tester.getTopLeft(plot) + Offset(x, y);
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets(
    'tapping points reveals their exact date and formatted value; outside tap dismisses',
    (tester) async {
      tester.view.physicalSize = const Size(390, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(_app(dates: _dates, values: _values));

      await tester.tapAt(_point(tester, 1));
      await tester.pumpAndSettle();
      expect(find.text('Nov 10, 2026'), findsOneWidget);
      expect(find.text('Estimated 1RM: 96.5\u00a0kg'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(InteractiveLineChart),
          matching: find.byType(CustomPaint),
        ),
        findsOneWidget,
      );

      await tester.tapAt(_point(tester, 2));
      await tester.pumpAndSettle();
      expect(find.text('Nov 29, 2026'), findsOneWidget);
      expect(find.text('Estimated 1RM: 102.5\u00a0kg'), findsOneWidget);
      expect(find.text('Nov 10, 2026'), findsNothing);

      await tester.tap(find.text('outside'));
      await tester.pumpAndSettle();
      expect(find.text('Nov 29, 2026'), findsNothing);
    },
  );

  testWidgets(
    'empty data has an empty state; one constant point remains selectable',
    (tester) async {
      await tester.pumpWidget(_app(dates: <DateTime>[], values: const []));
      expect(find.text('No entries in this range.'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(InteractiveLineChart),
          matching: find.byType(CustomPaint),
        ),
        findsNothing,
        reason: 'no fabricated zero point',
      );

      await tester.pumpWidget(
        _app(dates: [DateTime(2026, 11, 10)], values: const [72.0]),
      );
      await tester.tapAt(_point(tester, 0));
      await tester.pumpAndSettle();
      expect(find.text('Nov 10, 2026'), findsOneWidget);
      expect(find.text('Estimated 1RM: 72.0\u00a0kg'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'single point is plotted on its actual date in the selected range',
    (tester) async {
      tester.view.physicalSize = const Size(390, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final start = DateTime(2026, 8, 5);
      final end = DateTime(2026, 12, 5);
      final date = DateTime(2026, 10, 24);
      await tester.pumpWidget(
        _app(
          dates: [date],
          values: const [86.5],
          rangeStart: start,
          rangeEnd: end,
          metric: 'Waist',
        ),
      );
      final plot = find.descendant(
        of: find.byType(InteractiveLineChart),
        matching: find.byType(CustomPaint),
      );
      final size = tester.getSize(plot);
      final chart = tester.widget<InteractiveLineChart>(
        find.byType(InteractiveLineChart),
      );
      final point = _point(tester, 0);
      final plotLeft = tester.getTopLeft(plot).dx;
      final actualFraction =
          date.difference(start).inMicroseconds /
          end.difference(start).inMicroseconds;
      final expectedX = plotLeft + 10 + (size.width - 20) * actualFraction;
      final midpointDate = DateTime(2026, 10, 5);
      final midpointX =
          plotLeft +
          10 +
          (size.width - 20) *
              midpointDate.difference(start).inMicroseconds /
              end.difference(start).inMicroseconds;
      expect(point.dx, closeTo(expectedX, .01));
      expect((point.dx - midpointX).abs(), greaterThan(12));
      expect(chart.dates.single, date);
      await tester.tapAt(point);
      await tester.pumpAndSettle();
      expect(find.text('Oct 24, 2026'), findsOneWidget);
      expect(find.text('Waist: 86.5\u00a0kg'), findsOneWidget);
      final tooltip = tester.getRect(
        find
            .ancestor(
              of: find.text('Oct 24, 2026'),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      expect(
        tooltip.overlaps(Rect.fromCircle(center: point, radius: 10)),
        isFalse,
      );
    },
  );

  testWidgets(
    'endpoint and midpoint date labels align to their actual coordinates in LTR and RTL',
    (tester) async {
      tester.view.physicalSize = const Size(390, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final start = DateTime(2026, 11, 1);
      final end = DateTime(2026, 11, 30);
      final middle = start.add(end.difference(start) ~/ 2);

      for (final direction in [TextDirection.ltr, TextDirection.rtl]) {
        await tester.pumpWidget(
          _app(
            dates: [start, end],
            values: const [90, 102.5],
            rangeStart: start,
            rangeEnd: end,
            direction: direction,
          ),
        );
        final plot = find.descendant(
          of: find.byType(InteractiveLineChart),
          matching: find.byType(CustomPaint),
        );
        final plotRect = tester.getRect(plot);
        final startLabel = tester.getRect(find.text('11/1'));
        final middleLabel = tester.getRect(find.text('11/15'));
        final endLabel = tester.getRect(find.text('11/30'));
        final startX = _point(tester, 0).dx;
        final endX = _point(tester, 1).dx;
        final middleX =
            plotRect.left +
            LineChartGeometry(
              rangeStart: start,
              rangeEnd: end,
              width: plotRect.width,
              direction: direction,
            ).xFor(middle);

        if (direction == TextDirection.ltr) {
          expect(startLabel.left, closeTo(startX, 1));
          expect(endLabel.right, closeTo(endX, 1));
        } else {
          expect(startLabel.right, closeTo(startX, 1));
          expect(endLabel.left, closeTo(endX, 1));
        }
        expect(middleLabel.center.dx, closeTo(middleX, 1));

        final yLabels = find.descendant(
          of: find.byType(InteractiveLineChart),
          matching: find.byWidgetPredicate(
            (widget) => widget is Text && widget.data?.endsWith('kg') == true,
          ),
        );
        expect(yLabels, findsWidgets);
        for (final label in yLabels.evaluate()) {
          final text = (label.widget as Text).data!;
          final labelRect = tester.getRect(find.text(text));
          if (direction == TextDirection.ltr) {
            expect(labelRect.right, lessThanOrEqualTo(plotRect.left - 5));
          } else {
            expect(labelRect.left, greaterThanOrEqualTo(plotRect.right + 5));
          }
        }
      }
    },
  );

  testWidgets(
    'a formatted measurement keeps its numeric value and unit together',
    (tester) async {
      tester.view.physicalSize = const Size(320, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        _app(
          dates: [DateTime(2026, 11, 10)],
          values: const [86.5],
          metric: 'Waist',
          formatValue: (value) => '${value.toStringAsFixed(1)} cm',
        ),
      );
      await tester.tapAt(_point(tester, 0));
      await tester.pumpAndSettle();
      final valueLabel = find.text('Waist: 86.5\u00a0cm');
      expect(valueLabel, findsOneWidget);
      expect(tester.getSize(valueLabel).height, lessThan(20));
      final plot = tester.getRect(
        find.descendant(
          of: find.byType(InteractiveLineChart),
          matching: find.byType(CustomPaint),
        ),
      );
      final tooltip = tester.getRect(
        find
            .ancestor(
              of: find.text('Waist: 86.5\u00a0cm'),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      expect(plot.contains(tooltip.topLeft), isTrue);
      expect(plot.contains(tooltip.bottomRight), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  test('axis uses consistent nice ticks and shared vertical coordinates', () {
    final lifts = LineChartAxisScale.fromValues(const [213, 250]);
    expect(lifts.ticks.length, inInclusiveRange(4, 7));
    expect(lifts.interval, 10);
    expect(lifts.ticks, containsAll(<double>[210, 220, 230, 240, 250, 260]));
    for (var i = 1; i < lifts.ticks.length; i++) {
      expect(lifts.ticks[i] - lifts.ticks[i - 1], lifts.interval);
    }
    final small = LineChartAxisScale.fromValues(const [81.1, 82.4]);
    expect(small.interval, lessThanOrEqualTo(.5));
    final constant = LineChartAxisScale.fromValues(const [86.5]);
    expect(constant.maximum, greaterThan(constant.minimum));
    expect(constant.yFor(86.5, 180), inInclusiveRange(10, 170));
    expect(LineChartAxisScale.fromValues(const []).ticks, isNotEmpty);
  });

  test(
    'date coordinates preserve chronological spacing including a singleton',
    () {
      final start = DateTime(2026, 8, 5);
      final end = DateTime(2026, 12, 5);
      final chart = LineChartGeometry(
        rangeStart: start,
        rangeEnd: end,
        width: 320,
      );
      final oct24 = chart.xFor(DateTime(2026, 10, 24));
      final expected =
          10 +
          300 *
              (DateTime(2026, 10, 24).difference(start).inMicroseconds /
                  end.difference(start).inMicroseconds);
      expect(oct24, closeTo(expected, .001));
      expect(chart.xFor(DateTime(2026, 11, 1)), greaterThan(oct24));
      expect(
        LineChartGeometry(
          rangeStart: start,
          rangeEnd: start,
          width: 320,
        ).xFor(start),
        160,
      );
      expect(
        LineChartGeometry(
          rangeStart: start,
          rangeEnd: end,
          width: 320,
          direction: TextDirection.rtl,
        ).xFor(DateTime(2026, 11, 1)),
        lessThan(160),
      );
    },
  );

  testWidgets('first and last point tooltips stay inside chart boundaries', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_app(dates: _dates, values: _values));
    final plot = find.descendant(
      of: find.byType(InteractiveLineChart),
      matching: find.byType(CustomPaint),
    );
    final plotRect = tester.getRect(plot);
    for (final index in [0, 2]) {
      await tester.tapAt(_point(tester, index));
      await tester.pumpAndSettle();
      final dateText =
          '${['', 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][_dates[index].month]} ${_dates[index].day}, ${_dates[index].year}';
      final tooltip = find
          .ancestor(
            of: find.text(dateText),
            matching: find.byType(DecoratedBox),
          )
          .first;
      final tooltipRect = tester.getRect(tooltip);
      expect(plotRect.contains(tooltipRect.topLeft), isTrue);
      expect(plotRect.contains(tooltipRect.bottomRight), isTrue);
      expect(
        tooltipRect.overlaps(
          Rect.fromCircle(center: _point(tester, index), radius: 10),
        ),
        isFalse,
      );
    }
  });

  testWidgets(
    'narrow RTL layouts, large text and light theme do not overflow',
    (tester) async {
      tester.view.physicalSize = const Size(320, 760);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.7;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        _app(
          dates: _dates,
          values: _values,
          mode: 'light',
          direction: TextDirection.rtl,
          metric: 'وزن الجسم',
        ),
      );
      expect(tester.takeException(), isNull);
      await tester.tapAt(_point(tester, 1));
      await tester.pumpAndSettle();
      expect(find.textContaining('وزن الجسم'), findsOneWidget);
      expect(find.textContaining('96.5\u00a0kg'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('changing range or series clears the selected tooltip', (
    tester,
  ) async {
    await tester.pumpWidget(_app(dates: _dates, values: _values));
    await tester.tapAt(_point(tester, 0));
    await tester.pumpAndSettle();
    expect(find.text('Nov 1, 2026'), findsOneWidget);

    await tester.pumpWidget(
      _app(
        dates: [DateTime(2026, 11, 10), DateTime(2026, 11, 29)],
        values: const [80, 81],
        rangeStart: DateTime(2026, 11, 10),
      ),
    );
    expect(find.text('Nov 1, 2026'), findsNothing);
    expect(find.textContaining('Estimated 1RM:'), findsNothing);
  });
}
