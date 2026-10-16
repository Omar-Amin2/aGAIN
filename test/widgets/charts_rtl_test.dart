// The hand-painted charts in right-to-left (money.md §4.1: time runs right to
// left in Arabic): a line's oldest point is on the right, as the bar chart's
// oldest week and a date row's start date are, and a horizontal bar grows
// from its label, as a LinearProgressIndicator does.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/theme/app_palette.dart';
import 'package:workout_tracker/theme/app_theme.dart';
import 'package:workout_tracker/widgets/charts.dart';

Future<void> _pump(WidgetTester tester, Widget child, TextDirection direction) =>
    tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(AppPalettes.competition),
      home: Directionality(
        textDirection: direction,
        child: Scaffold(body: Center(child: SizedBox(width: 320, child: child))),
      ),
    ));

/// The x scale of each [Transform] under [of]: -1 where it is mirrored.
List<double> _xScales(WidgetTester tester, Finder of) => [
      for (final t in tester.widgetList<Transform>(find.descendant(of: of, matching: find.byType(Transform))))
        t.transform.storage[0],
    ];

void main() {
  for (final direction in TextDirection.values) {
    final mirrored = direction == TextDirection.rtl;
    testWidgets('a line chart is ${mirrored ? '' : 'not '}mirrored ${direction.name}', (tester) async {
      await _pump(tester, SparkLine(values: const [1, 2, 3], positions: const [0, 0.5, 1]), direction);
      expect(_xScales(tester, find.byType(SparkLine)), [mirrored ? -1.0 : 1.0]);
      await _pump(tester, const SizedBox(height: 200, child: SparkLine.fill(values: [1, 2])), direction);
      expect(_xScales(tester, find.byType(SparkLine)), [mirrored ? -1.0 : 1.0]);
    });

    testWidgets('a horizontal bar ${mirrored ? 'grows from the right' : 'grows from the left'} ${direction.name}',
        (tester) async {
      await _pump(
        tester,
        HorizontalBars(
          data: const [BarDatum('Chest', 12), BarDatum('Back', 4)],
          valueLabel: (v) => '$v',
          band: (low: 10, high: 20),
        ),
        direction,
      );
      expect(_xScales(tester, find.byType(HorizontalBars)), [for (final _ in [1, 2]) mirrored ? -1.0 : 1.0]);
      // The label is on the start side, so the bar grows away from it.
      final label = tester.getCenter(find.text('Chest')).dx;
      final value = tester.getCenter(find.text('12.0')).dx;
      expect(mirrored ? label > value : label < value, isTrue);
    });
  }
}
