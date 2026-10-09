// Feature.setTypePicker (roadmap §4.3): with it the SET cell opens the set
// type sheet; without it (a Beginner's default) the cell only shows the set,
// and the warm-ups a routine plans still show as W rows.
//
// The gate is in `lib/widgets/session/set_table.dart`, which is P4's while
// P4's UI is built in parallel, so P5a leaves it to the P4/P5 merge (the
// hunk is in docs/plan/manual-steps.md). The two tests that need the gate
// wait for it ([_atMerge]); the merge applies the hunk and removes the skip.
// The other two hold either way.
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_tracker/models/feature.dart';

import '../support/harness.dart';

/// Skips the tests that need the SET cell gate until the P4/P5 merge brings
/// it (manual-steps.md, "P5a review"). The merge deletes this and the skips.
const _atMerge = true;

void main() {
  /// Back Squat with two warm-ups before its 3 × 5.
  final warmedUp = [testRoutineItems.single.copyWith(warmupSets: 2)];

  final sheet = find.text('Set type');

  testWidgets("a Beginner's SET cell doesn't open the sheet; the routine's warm-ups still show",
      (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpSession(tester, items: warmedUp, prefs: {'training.level': 'beginner'});
    expect(find.text('W'), findsNWidgets(2), reason: 'warm_up_sets > 0 still plans W rows');
    expect(find.text('Log warm-up'), findsOneWidget);

    await tester.tap(find.text('W').first);
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    await tester.tap(find.text('1').first);
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);

    // Read as the set, not as a button that does nothing.
    expect(find.bySemanticsLabel('Warm-up 1'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Change set type')), findsNothing);
    expect(tester.getSemantics(find.bySemanticsLabel('Set 1, normal')),
        isSemantics(isButton: false, hasTapAction: false));
    semantics.dispose();
  }, skip: _atMerge);

  testWidgets('an Intermediate taps the SET cell for the sheet', (tester) async {
    await pumpSession(tester, items: warmedUp, prefs: {'training.level': 'intermediate'});
    await tester.tap(find.text('W').first);
    await tester.pumpAndSettle();
    expect(sheet, findsOneWidget);
  });

  testWidgets('a Beginner who turns set types on gets the sheet, mid-workout too', (tester) async {
    final s = await pumpSession(tester, items: warmedUp, prefs: {'training.level': 'beginner'});
    await s.app.training.setFlag(Feature.setTypePicker, true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('W').first);
    await tester.pumpAndSettle();
    expect(sheet, findsOneWidget, reason: 'the override wins over the level');
    expect(find.text('Remove set'), findsOneWidget);
  }, skip: _atMerge);

  testWidgets('without the picker a set still swipes away', (tester) async {
    final s = await pumpSession(tester, prefs: {'training.level': 'beginner'});
    expect(s.controller.exercises.single.rowCount, 3);
    await tester.drag(find.text('3').last, const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(s.controller.exercises.single.rowCount, 2);
  });
}
