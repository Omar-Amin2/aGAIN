// P2's acceptance for the logging loop, through real taps on the rebuilt
// glass widgets (`GlassIconButton` steppers on `IconButton`, the Log
// `PrimaryButton` on `ElevatedButton`): an unchanged set logs in one tap,
// and ±2.5 kg in two. A missed hit test fails instead of only warning, so
// a blur or a stack in front of a button would be caught.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/widgets/session/set_dock.dart';
import 'package:workout_tracker/widgets/session/set_table.dart';

import '../support/fonts.dart';
import '../support/harness.dart';

void main() {
  setUpAll(loadAppFonts);
  setUp(() => WidgetController.hitTestWarningShouldBeFatal = true);
  tearDown(() => WidgetController.hitTestWarningShouldBeFatal = false);

  testWidgets('an unchanged set logs in 1 tap; one 2.5 kg step and Log is 2', (tester) async {
    final s = await pumpSession(tester); // Back Squat 3 × 5 at 100 kg
    var taps = 0;
    Future<void> tap(Finder f) async {
      taps++;
      await tester.tap(f);
      await tester.pump();
    }

    Future<List<(int, int, double)>> stored() async => [
          for (final e in (await s.app.sessions.getAllSets())
            ..sort((a, b) => a.setNumber.compareTo(b.setNumber)))
            (e.setNumber, e.actualReps, e.actualWeight),
        ];

    await tap(find.text('Log set 1'));
    expect(taps, 1);
    expect(await stored(), [(1, 5, 100.0)], reason: 'the prefilled set, as shown');

    taps = 0;
    await tap(find.bySemanticsLabel('Increase Weight (kg)'));
    // P3's dock and the set table's current row both show it.
    expect(find.descendant(of: find.byType(SetDock), matching: find.text('102.5')), findsOneWidget);
    expect(find.descendant(of: find.byType(SetTable), matching: find.text('102.5')), findsOneWidget);
    await tap(find.text('Log set 2'));
    expect(taps, 2);
    expect(await stored(), [(1, 5, 100.0), (2, 5, 102.5)]);

    taps = 0;
    await tap(find.bySemanticsLabel('Decrease Weight (kg)'));
    await tap(find.text('Log set 3'));
    expect(taps, 2);
    expect((await stored()).last, (3, 5, 100.0), reason: 'and back down 2.5 kg');
  });

  testWidgets('the same in lb: one step is 5 lb', (tester) async {
    final s = await pumpSession(tester, prefs: {'settings.unit': 'lb'});
    await tester.tap(find.bySemanticsLabel('Increase Weight (lb)'));
    await tester.pump();
    await tester.tap(find.text('Log set 1'));
    await tester.pump();
    final set = (await s.app.sessions.getAllSets()).single;
    expect(set.actualWeight * 2.2046226218, closeTo(220.5 + 5, 0.05));
  });
}
